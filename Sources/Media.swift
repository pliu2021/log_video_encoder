import Foundation
import Darwin

struct ToolError: LocalizedError {
    let message: String

    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

final class ScratchDirectory: @unchecked Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("log-video-encoder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

private final class Command: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var cancelled = false

    static func run(
        _ executable: URL, _ arguments: [String], in directory: URL? = nil,
        lines: (@Sendable (String) -> Void)? = nil
    ) async throws -> Data {
        let command = Command()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Data, Error>) in
                DispatchQueue.global(qos: lines == nil ? .userInitiated : .utility).async {
                    do {
                        reply.resume(returning: try command.execute(executable, arguments, directory, lines))
                    } catch {
                        reply.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            command.cancel()
        }
    }

    private func execute(
        _ executable: URL, _ arguments: [String], _ directory: URL?,
        _ lines: (@Sendable (String) -> Void)?
    ) throws -> Data {
        let scratch = try ScratchDirectory()
        let log = scratch.url.appendingPathComponent("stderr")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let errors = try FileHandle(forUpdating: log)
        defer { try? errors.close() }

        let output = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.qualityOfService = lines == nil ? .userInitiated : .utility
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        try lock.withLock {
            if cancelled { throw CancellationError() }
            try process.run()
        }
        try? output.fileHandleForWriting.close()

        var collected = Data()
        var pending = Data()
        let reader = output.fileHandleForReading
        defer { try? reader.close() }
        while true {
            let bytes = reader.availableData
            if bytes.isEmpty { break }
            if let lines {
                pending.append(bytes)
                while let end = pending.firstIndex(of: 10) {
                    lines(String(decoding: pending[..<end], as: UTF8.self))
                    pending.removeSubrange(...end)
                }
            } else {
                collected.append(bytes)
            }
        }
        process.waitUntilExit()

        if lock.withLock({ cancelled }) { throw CancellationError() }
        guard process.terminationStatus == 0 else {
            let end = try errors.seekToEnd()
            try errors.seek(toOffset: end > 8192 ? end - 8192 : 0)
            let details = String(decoding: try errors.readToEnd() ?? Data(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw ToolError(details.isEmpty
                ? "\(executable.lastPathComponent) 退出（状态 \(process.terminationStatus)）。"
                : details)
        }
        return collected
    }

    private func cancel() {
        lock.withLock {
            cancelled = true
            guard process.isRunning else { return }
            process.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) { [self] in
                lock.withLock {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
            }
        }
    }
}

enum InputRange: String, CaseIterable, Identifiable, Sendable {
    case automatic = "自动"
    case full = "全范围"
    case limited = "视频范围"

    var id: Self { self }

    func ffmpeg(tag: String?) -> String {
        switch self {
        case .automatic: tag == "tv" ? "tv" : "pc"
        case .full: "pc"
        case .limited: "tv"
        }
    }
}

struct MediaInfo: Sendable {
    let width: Int
    let height: Int
    let duration: Double
    let fps: Double
    let colorRange: String?
    let matrix: String

    var latestSample: Double { max(0, duration - (fps > 0 ? 1 / fps : 0.04)) }
    var samples: [Double] {
        let candidates = [0.1, 0.3, 0.5, 0.7, 0.9].map { fraction in
            (min(latestSample, duration * fraction) * 1000).rounded(.down) / 1000
        }
        return candidates.enumerated().compactMap { index, value in
            index == 0 || value != candidates[index - 1] ? value : nil
        }
    }
}

enum Preset: String, CaseIterable, Identifiable, Sendable {
    case ultrafast, superfast, veryfast, faster, fast, medium, slow, slower, veryslow, placebo
    var id: Self { self }

    var usesPsyRD: Bool { Self.allCases.firstIndex(of: self)! >= 5 }
    var usesPsyRDOQ: Bool { Self.allCases.firstIndex(of: self)! >= 6 }
}

enum Denoise: String, CaseIterable, Identifiable, Sendable {
    case off = "关闭"
    case light = "轻"
    case medium = "中"
    case strong = "强"

    var id: Self { self }
    var filter: String? {
        switch self {
        case .off: nil
        case .light: "hqdn3d=1.4:1.0:2.0:1.5"
        case .medium: "hqdn3d=2.5:1.7:3.5:2.5"
        case .strong: "hqdn3d=4.0:3.0:6.0:4.5"
        }
    }
}

struct EncodingSettings: Sendable {
    static let maxWorkers = min(16, max(1, ProcessInfo.processInfo.activeProcessorCount))
    var crf = 30
    var preset: Preset = .slower
    var workers = min(4, maxWorkers)
    var denoise: Denoise = .light
    var psychoVisual = true
    var audioBitrate = 192

    var x265Parameters: String {
        var parameters = [
            "pools=\(workers == 1 ? "none" : String(workers))",
            "frame-threads=1", "lookahead-threads=0", "log-level=error"
        ]
        if preset.usesPsyRDOQ { parameters.append("rc-lookahead=24") }
        if psychoVisual {
            parameters += ["aq-mode=3", "aq-strength=0.9"]
            if preset.usesPsyRD { parameters.append("psy-rd=1.6") }
            if preset.usesPsyRDOQ { parameters.append("psy-rdoq=0.8") }
        } else {
            parameters += ["psy-rd=0", "psy-rdoq=0"]
        }
        return parameters.joined(separator: ":")
    }
}

struct EncodeProgress: Sendable {
    let seconds: Double
    let speed: String?
}

struct EncodedVideo: Sendable {
    let url: URL
    let bytes: Int64?
    let sizeRatio: Double?
    let averageBitrate: Double?
}

struct MediaTools: Sendable {
    let ffmpeg: URL
    let ffprobe: URL

    static func locate() throws -> Self {
        let environment = ProcessInfo.processInfo.environment
        let paths = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let directories = [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("ffmpeg").path]
            + paths + ["/usr/local/bin", "/opt/homebrew/bin", "/opt/local/bin"]
        for path in directories {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            let ffmpeg = directory.appendingPathComponent("ffmpeg")
            let ffprobe = directory.appendingPathComponent("ffprobe")
            if FileManager.default.isExecutableFile(atPath: ffmpeg.path),
               FileManager.default.isExecutableFile(atPath: ffprobe.path) {
                return Self(ffmpeg: ffmpeg, ffprobe: ffprobe)
            }
        }
        throw ToolError("找不到 FFmpeg 和 FFprobe。请将两个可执行文件置于 ~/ffmpeg 或 /usr/local/bin。")
    }

    func checkEncoder() async throws {
        let help = try await Command.run(ffmpeg, ["-hide_banner", "-h", "encoder=libx265"])
        guard String(decoding: help, as: UTF8.self).split(whereSeparator: \.isWhitespace).contains("yuv420p")
        else {
            throw ToolError("当前 FFmpeg 缺少支持 8-bit 的 libx265 编码器。")
        }
    }

    func probe(_ input: URL) async throws -> MediaInfo {
        struct Probe: Decodable {
            struct Stream: Decodable {
                let width: Int
                let height: Int
                let duration: String?
                let avg_frame_rate: String?
                let r_frame_rate: String?
                let color_range: String?
                let color_space: String?
            }
            struct Format: Decodable { let duration: String? }
            let streams: [Stream]
            let format: Format?
        }
        let result = try await Command.run(ffprobe, [
            "-v", "error", "-select_streams", "V:0", "-show_entries",
            "stream=width,height,duration,avg_frame_rate,r_frame_rate,color_range,color_space:format=duration",
            "-of", "json", input.path
        ])
        let info = try JSONDecoder().decode(Probe.self, from: result)
        guard let video = info.streams.first else { throw ToolError("文件中没有可用的视频轨道。") }
        guard video.width > 0, video.height > 0, video.width.isMultiple(of: 2), video.height.isMultiple(of: 2)
        else { throw ToolError("4:2:0 HEVC 需要偶数宽高。") }
        let duration = [video.duration, info.format?.duration].compactMap { $0.flatMap(Double.init) }
            .first { $0.isFinite && $0 > 0 } ?? 0
        guard duration > 0 else { throw ToolError("无法读取视频的时长。") }
        let fps = [video.avg_frame_rate, video.r_frame_rate].compactMap { rate -> Double? in
            guard let rate else { return nil }
            let parts = rate.split(separator: "/").compactMap { Double($0) }
            guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
            return parts[0] / parts[1]
        }.first ?? 0
        let matrix: String
        switch video.color_space {
        case "smpte170m", "bt470bg": matrix = "bt601"
        case "bt2020nc": matrix = "bt2020"
        case "fcc": matrix = "fcc"
        case "smpte240m": matrix = "smpte240m"
        default: matrix = "bt709"
        }
        return MediaInfo(width: video.width, height: video.height, duration: duration, fps: fps,
                         colorRange: video.color_range, matrix: matrix)
    }

    func sampleFrame(_ input: URL, info: MediaInfo, range: InputRange, denoise: Denoise,
                     seconds: Double, into frame: URL) async throws {
        let filters = [
            denoise.filter, inputRGB(info: info, range: range, preview: true), "format=rgb48be"
        ].compactMap { $0 }.joined(separator: ",")
        _ = try await Command.run(ffmpeg, [
            "-hide_banner", "-nostdin", "-loglevel", "error", "-y",
            "-filter_threads", "2", "-threads", "2", "-ss", String(seconds), "-i", input.path,
            "-map", "0:V:0", "-frames:v", "1", "-vf", filters, "-c:v", "pam",
            "-f", "image2", "-update", "1", frame.path
        ])
        guard FileManager.default.fileExists(atPath: frame.path) else {
            throw ToolError("该时间点没有可用画面，请选择更早的时间。")
        }
    }

    func renderSample(_ base: URL, scratch: ScratchDirectory) async throws -> Data {
        try await Command.run(ffmpeg, [
            "-hide_banner", "-nostdin", "-loglevel", "error", "-filter_threads", "2", "-i", base.path,
            "-frames:v", "1", "-vf", "format=gbrp16le,\(Self.lutFilter),format=rgb24",
            "-threads:v", "1", "-c:v", "png", "-compression_level", "1", "-f", "image2pipe", "pipe:1"
        ], in: scratch.url)
    }

    func encode(
        _ input: URL, info: MediaInfo, range: InputRange, settings: EncodingSettings,
        scratch: ScratchDirectory, folder: OutputFolder, plan: PlannedOutput, reservedNames: Set<String>,
        onProgress: @escaping @Sendable (EncodeProgress) -> Void
    ) async throws -> EncodedVideo {
        let partial = folder.url.appendingPathComponent(".\(UUID().uuidString).partial.mp4")
        defer { try? FileManager.default.removeItem(at: partial) }
        let filters = [
            settings.denoise.filter, inputRGB(info: info, range: range, preview: false),
            "format=gbrp16le", Self.lutFilter,
            "scale=in_range=pc:out_range=tv:out_color_matrix=bt709:flags=bilinear+accurate_rnd",
            "format=yuv420p", "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709"
        ].compactMap { $0 }.joined(separator: ",")
        let arguments = [
            "-hide_banner", "-nostdin", "-loglevel", "warning", "-nostats", "-stats_period", "0.5",
            "-progress", "pipe:1", "-xerror", "-n", "-filter_threads", String(min(2, settings.workers)),
            "-threads", String(min(2, settings.workers)), "-i", input.path,
            "-map", "0:V:0", "-map", "0:a?", "-vf", filters, "-fps_mode", "passthrough",
            "-c:v", "libx265", "-profile:v", "main", "-crf", String(settings.crf),
            "-preset", settings.preset.rawValue, "-x265-params", settings.x265Parameters,
            "-pix_fmt", "yuv420p", "-tag:v", "hvc1", "-color_range", "tv",
            "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709",
            "-c:a", "aac", "-b:a", "\(settings.audioBitrate)k", "-threads:a", "1",
            "-movflags", "+faststart+write_colr", partial.path
        ]

        let inputBytes = fileBytes(input)
        let stats = ProgressReader(onProgress: onProgress)
        _ = try await Command.run(ffmpeg, arguments, in: scratch.url, lines: { stats.read($0) })
        let outputBytes = fileBytes(partial)
        let duration = await containerDuration(partial)
        let url = try folder.publish(partial, as: plan, excluding: reservedNames)

        var sizeRatio: Double?
        var averageBitrate: Double?
        if let outputBytes {
            if let inputBytes, inputBytes > 0 { sizeRatio = Double(outputBytes) / Double(inputBytes) }
            if let duration { averageBitrate = Double(outputBytes) * 8 / duration }
        }
        return EncodedVideo(url: url, bytes: outputBytes, sizeRatio: sizeRatio, averageBitrate: averageBitrate)
    }

    private static let lutFilter = "lut3d=file=grade.cube:interp=tetrahedral"

    private func fileBytes(_ url: URL) -> Int64? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value
    }

    private func containerDuration(_ url: URL) async -> Double? {
        guard let result = try? await Command.run(ffprobe, [
            "-v", "error", "-show_entries", "format=duration",
            "-of", "default=noprint_wrappers=1:nokey=1", url.path
        ]),
        let value = Double(String(decoding: result, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
        value.isFinite, value > 0 else { return nil }
        return value
    }

    private func inputRGB(info: MediaInfo, range: InputRange, preview: Bool) -> String {
        let size = preview ? "w=1200:h=720:force_original_aspect_ratio=decrease:reset_sar=1:" : ""
        return "scale=\(size)in_range=\(range.ffmpeg(tag: info.colorRange)):out_range=pc:in_color_matrix=\(info.matrix):flags=bilinear+accurate_rnd+full_chroma_int"
    }
}

private final class ProgressReader: @unchecked Sendable {
    private var seconds = 0.0
    private var speed: String?
    private let onProgress: @Sendable (EncodeProgress) -> Void

    init(onProgress: @escaping @Sendable (EncodeProgress) -> Void) {
        self.onProgress = onProgress
    }

    // Command drains a single stdout stream on one worker.
    func read(_ line: String) {
        if line.hasPrefix("out_time_us="), let value = Double(line.dropFirst(12)) {
            seconds = value / 1_000_000
        } else if line.hasPrefix("speed=") {
            let value = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            speed = value == "N/A" ? nil : value
        } else if line.hasPrefix("progress=") {
            onProgress(EncodeProgress(seconds: seconds, speed: speed))
        }
    }
}
