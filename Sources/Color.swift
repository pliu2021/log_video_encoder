import Foundation
import simd

struct Grade: Equatable, Sendable {
    var exposure = 0.0
    var temperature = 6500.0
    var tint = 0.0
    var shadows = 0.0
    var highlights = 0.0
    var saturation = 0.0
    var vibrance = 0.0

    static let neutral = Grade()
}

enum SourceGamut: String, CaseIterable, Identifiable, Sendable {
    case cine = "S-Gamut3.Cine"
    case wide = "S-Gamut3"

    var id: Self { self }

    var rgbToXYZ: simd_double3x3 {
        let primaries: simd_double3x3
        switch self {
        case .cine:
            primaries = simd_double3x3(xyz(0.766, 0.275), xyz(0.225, 0.800), xyz(0.089, -0.087))
        case .wide:
            primaries = simd_double3x3(xyz(0.730, 0.280), xyz(0.140, 0.855), xyz(0.100, -0.050))
        }
        let scale = primaries.inverse * xyz(0.3127, 0.3290)
        return simd_double3x3(primaries.columns.0 * scale.x,
                              primaries.columns.1 * scale.y,
                              primaries.columns.2 * scale.z)
    }
}

private func xyz(_ x: Double, _ y: Double) -> SIMD3<Double> {
    SIMD3(x / y, 1, (1 - x - y) / y)
}

private func blackbodyXY(_ kelvin: Double) -> SIMD2<Double> {
    let t = 1000 / kelvin
    let x = kelvin < 4000
        ? ((-0.2661239 * t - 0.2343580) * t + 0.8776956) * t + 0.179910
        : ((-3.0258469 * t + 2.1070379) * t + 0.2226347) * t + 0.240390
    let y: Double
    if kelvin <= 2222 {
        y = ((-1.1063814 * x - 1.34811020) * x + 2.18555832) * x - 0.20219683
    } else if kelvin <= 4000 {
        y = ((-0.9549476 * x - 1.37418593) * x + 2.09137015) * x - 0.16748867
    } else {
        y = ((3.0817580 * x - 5.87338670) * x + 3.75112997) * x - 0.37001483
    }
    return SIMD2(x, y)
}

private struct LogCorrection {
    private let grade: Grade
    private let matrix: simd_double3x3
    private let luminanceWeights: SIMD3<Double>
    private let saturationGain: Double
    private let vibranceStrength: Double

    init(grade: Grade, gamut: SourceGamut) {
        self.grade = grade
        saturationGain = 1 + grade.saturation / 100
        vibranceStrength = grade.vibrance / 100
        let rgbToXYZ = gamut.rgbToXYZ
        luminanceWeights = SIMD3(rgbToXYZ.columns.0.y, rgbToXYZ.columns.1.y, rgbToXYZ.columns.2.y)

        let exposure = exp2(grade.exposure)
        guard grade.temperature != 6500 || grade.tint != 0 else {
            matrix = matrix_identity_double3x3 * exposure
            return
        }

        let neutralWhite = SIMD2(0.3127, 0.3290)
        var estimatedWhite = neutralWhite + blackbodyXY(grade.temperature) - blackbodyXY(6500)
        estimatedWhite.y += grade.tint * 0.0004

        let bradford = simd_double3x3(rows: [
            SIMD3(0.8951, 0.2664, -0.1614),
            SIMD3(-0.7502, 1.7135, 0.0367),
            SIMD3(0.0389, -0.0685, 1.0296)
        ])
        let source = bradford * xyz(estimatedWhite.x, estimatedWhite.y)
        let neutral = bradford * xyz(neutralWhite.x, neutralWhite.y)
        let adaptation = bradford.inverse * simd_double3x3(diagonal: neutral / source) * bradford
        matrix = (rgbToXYZ.inverse * adaptation * rgbToXYZ) * exposure
    }

    func apply(_ linear: SIMD3<Double>) -> SIMD3<Double> {
        var rgb = matrix * linear
        let adjustTone = grade.shadows != 0 || grade.highlights != 0
        let adjustSaturation = saturationGain != 1 || vibranceStrength != 0
        guard adjustTone || adjustSaturation else { return rgb }

        var luminance = simd_dot(rgb, luminanceWeights)
        if adjustTone {
            // Fade each adjustment over four stops from 18% scene gray.
            let stops = log2(max(luminance, 0.18 / 16) / 0.18)
            let shadows = smoothstep(-stops / 4)
            let highlights = smoothstep(stops / 4)
            let gain = exp2(grade.shadows * shadows + grade.highlights * highlights)
            rgb *= gain
            luminance *= gain
        }

        if adjustSaturation {
            let peak = simd_reduce_max(rgb)
            let low = simd_reduce_min(rgb)
            let chroma = min(1, (peak - low) / max(peak, 1e-8))
            let naturalGain = 1 + vibranceStrength * (1 - chroma)
            let gray = SIMD3(repeating: luminance)
            rgb = gray + (rgb - gray) * (saturationGain * naturalGain)
        }
        return rgb
    }

    private func smoothstep(_ value: Double) -> Double {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }

    // Sony S-Log3 equations use normalized 10-bit code values.
    static func decode(_ value: Double) -> Double {
        let code = value * 1023
        if code >= 171.2102946929 {
            return pow(10, (code - 420) / 261.5) * 0.19 - 0.01
        }
        return (code - 95) * 0.01125 / (171.2102946929 - 95)
    }

    static func encode(_ linear: Double) -> Float {
        if linear >= 0.01125 {
            return Float((420 + 261.5 * log10((linear + 0.01) / 0.19)) / 1023)
        }
        return Float((linear * (171.2102946929 - 95) / 0.01125 + 95) / 1023)
    }
}

struct CubeLUT: Sendable {
    let name: String
    private let size: Int
    private let lower: SIMD3<Float>
    private let upper: SIMD3<Float>
    private let values: [SIMD3<Float>]

    init(url: URL) throws {
        name = url.lastPathComponent
        let file = try String(contentsOf: url, encoding: .utf8)
        var size = 0
        var lower = SIMD3<Float>(repeating: 0)
        var upper = SIMD3<Float>(repeating: 1)
        var values: [SIMD3<Float>] = []

        func invalid() -> ToolError {
            ToolError("“\(url.lastPathComponent)”需要使用有效的 3D .cube LUT（2–128 格点）。")
        }

        for line in file.split(whereSeparator: \.isNewline) {
            let content = line.prefix { $0 != "#" }
            let fields = content.split(whereSeparator: \.isWhitespace)
            guard let first = fields.first else { continue }
            switch first {
            case "TITLE":
                continue
            case "LUT_3D_SIZE":
                guard size == 0, fields.count == 2, let count = Int(fields[1]),
                      (2...128).contains(count) else { throw invalid() }
                size = count
                values.reserveCapacity(size * size * size)
            case "LUT_1D_SIZE", "LUT_1D_INPUT_RANGE":
                throw ToolError("“\(name)”包含 1D shaper。请选择仅包含 3D 表的 .cube LUT。")
            case "LUT_3D_INPUT_RANGE":
                guard fields.count == 3, let min = Float(fields[1]), let max = Float(fields[2]),
                      min.isFinite, max.isFinite else { throw invalid() }
                lower = SIMD3(repeating: min)
                upper = SIMD3(repeating: max)
            default:
                let isDomain = first == "DOMAIN_MIN" || first == "DOMAIN_MAX"
                let offset = isDomain ? 1 : 0
                guard fields.count == offset + 3,
                      let r = Float(fields[offset]), let g = Float(fields[offset + 1]),
                      let b = Float(fields[offset + 2]),
                      r.isFinite, g.isFinite, b.isFinite else { throw invalid() }
                let triplet = SIMD3(r, g, b)
                if first == "DOMAIN_MIN" {
                    lower = triplet
                } else if first == "DOMAIN_MAX" {
                    upper = triplet
                } else {
                    guard size > 0, values.count < size * size * size else { throw invalid() }
                    values.append(triplet)
                }
            }
        }

        guard size > 0, values.count == size * size * size,
              upper.x > lower.x, upper.y > lower.y, upper.z > lower.z else { throw invalid() }
        self.size = size
        self.lower = lower
        self.upper = upper
        self.values = values
    }

    func write(grade: Grade, gamut: SourceGamut, to url: URL) throws {
        let neutral = grade == .neutral
        let direct = neutral && lower == .zero && upper == SIMD3(repeating: 1)
        let grid = direct ? size : 65
        var output = "LUT_3D_SIZE \(grid)\n"
        output.reserveCapacity(grid * grid * grid * 34)

        if direct {
            for (index, value) in values.enumerated() {
                if index.isMultiple(of: size * size) { try Task.checkCancellation() }
                output += "\(value.x) \(value.y) \(value.z)\n"
            }
        } else {
            let correction = LogCorrection(grade: grade, gamut: gamut)
            let linear = (0..<grid).map { LogCorrection.decode(Double($0) / Double(grid - 1)) }
            for b in 0..<grid {
                try Task.checkCancellation()
                for g in 0..<grid {
                    for r in 0..<grid {
                        let adjusted = correction.apply(SIMD3(linear[r], linear[g], linear[b]))
                        let value = sample(SIMD3(LogCorrection.encode(adjusted.x),
                                                 LogCorrection.encode(adjusted.y),
                                                 LogCorrection.encode(adjusted.z)))
                        output += "\(value.x) \(value.y) \(value.z)\n"
                    }
                }
            }
        }
        try output.write(to: url, atomically: true, encoding: .utf8)
    }

    // The .cube table lists red fastest. Match FFmpeg's tetrahedral interpolation.
    private func sample(_ rgb: SIMD3<Float>) -> SIMD3<Float> {
        let normalized = simd_clamp((rgb - lower) / (upper - lower), .zero, SIMD3(repeating: 1))
        let position = normalized * Float(size - 1)
        let r = min(Int(position.x), size - 2)
        let g = min(Int(position.y), size - 2)
        let b = min(Int(position.z), size - 2)
        let f = position - SIMD3(Float(r), Float(g), Float(b))
        let offset = (b * size + g) * size + r
        let green = size
        let blue = size * size
        let low = values[offset]
        let high = values[offset + blue + green + 1]
        let first: SIMD3<Float>
        let second: SIMD3<Float>
        let weights: SIMD3<Float>
        if f.x >= f.y {
            if f.y >= f.z {
                (first, second, weights) = (values[offset + 1], values[offset + green + 1], f)
            } else if f.x >= f.z {
                (first, second, weights) = (values[offset + 1], values[offset + blue + 1], SIMD3(f.x, f.z, f.y))
            } else {
                (first, second, weights) = (values[offset + blue], values[offset + blue + 1], SIMD3(f.z, f.x, f.y))
            }
        } else if f.x >= f.z {
            (first, second, weights) = (values[offset + green], values[offset + green + 1], SIMD3(f.y, f.x, f.z))
        } else if f.y >= f.z {
            (first, second, weights) = (values[offset + green], values[offset + blue + green], SIMD3(f.y, f.z, f.x))
        } else {
            (first, second, weights) = (values[offset + blue], values[offset + blue + green], SIMD3(f.z, f.y, f.x))
        }
        return low + (first - low) * weights.x + (second - first) * weights.y + (high - second) * weights.z
    }
}
