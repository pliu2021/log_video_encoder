import Darwin
import Foundation

struct ProcessorProfile {
    static let current = detect()

    let name: String
    let logical: Int
    let physical: Int?
    let performance: Int?

    var maxWorkers: Int { min(16, max(1, logical)) }

    // A conservative starting point for x265. FFmpeg also runs decode and
    // filter threads. This is a pool size, not an affinity or scheduling rule.
    var recommendedWorkers: Int {
        let cores = performance ?? physical ?? min(4, logical)
        return min(maxWorkers, max(1, cores))
    }

    private static func detect() -> Self {
        #if arch(arm64)
        let fallback = "Apple Silicon"
        #else
        let fallback = "Intel x86_64"
        #endif
        let levels = count("hw.nperflevels") ?? 1
        return Self(name: brand() ?? fallback,
                    logical: ProcessInfo.processInfo.activeProcessorCount,
                    physical: count("hw.physicalcpu"),
                    performance: levels > 1 ? count("hw.perflevel0.physicalcpu") : nil)
    }

    private static func count(_ key: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout.size(ofValue: value)
        guard sysctlbyname(key, &value, &size, nil, 0) == 0, value > 0 else { return nil }
        return Int(value)
    }

    private static func brand() -> String? {
        var size = 0
        let key = "machdep.cpu.brand_string"
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var bytes = [CChar](repeating: 0, count: size + 1)
        guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else { return nil }
        let name = String(cString: bytes).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }
}
