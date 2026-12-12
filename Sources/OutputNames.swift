import Darwin
import Foundation

struct OutputFileName: Sendable {
    static let fileExtension = ".mp4"
    static let lastNumber = 9999
    let stem: String

    init(custom: String, defaultStem: String) throws {
        let trimmed = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            stem = defaultStem
            return
        }

        let base = trimmed.lowercased().hasSuffix(Self.fileExtension)
            ? String(trimmed.dropLast(Self.fileExtension.count)) : trimmed
        let forbidden = CharacterSet(charactersIn: "/:").union(.controlCharacters)
        guard !base.isEmpty, base != ".", base != "..",
              base.rangeOfCharacter(from: forbidden) == nil else {
            throw ToolError("请输入有效的文件名。文件名不能包含路径或控制字符。")
        }
        guard base.utf8.count + Self.fileExtension.utf8.count <= Int(NAME_MAX) else {
            throw ToolError("输出文件名过长，请缩短后再导出。")
        }
        stem = base
    }

    func filename(number: Int = 1) -> String {
        let suffix = (number == 1 ? "" : "_\(number)") + Self.fileExtension
        var base = stem
        if base.utf8.count + suffix.utf8.count > Int(NAME_MAX) {
            var bytes = 0
            base = String(stem.prefix { character in
                bytes += character.utf8.count
                return bytes + suffix.utf8.count <= Int(NAME_MAX)
            })
        }
        return base + suffix
    }
}

struct PlannedOutput: Sendable {
    let name: OutputFileName
    let number: Int
    var filename: String { name.filename(number: number) }
}

struct OutputFolder: Sendable {
    let url: URL
    private let caseSensitive: Bool

    init(_ url: URL) throws {
        var isDirectory = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw ToolError("找不到输出目录，请重新选择。")
        }
        guard FileManager.default.isWritableFile(atPath: url.path) else {
            throw ToolError("输出目录不可写，请选择其他目录。")
        }
        self.url = url
        caseSensitive = (try? url.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            .volumeSupportsCaseSensitiveNames) ?? false
    }

    func key(for filename: String) -> String {
        caseSensitive ? filename : filename.folding(options: .caseInsensitive, locale: nil)
    }

    func isAvailable(_ filename: String, excluding reserved: Set<String>) throws -> Bool {
        if reserved.contains(key(for: filename)) { return false }
        let path = url.appendingPathComponent(filename).path
        var info = stat()
        if lstat(path, &info) == 0 { return false }
        if errno == ENOENT { return true }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    func nextAvailable(_ name: OutputFileName, excluding reserved: Set<String>) throws -> PlannedOutput {
        for number in 2...OutputFileName.lastNumber {
            if try isAvailable(name.filename(number: number), excluding: reserved) {
                return PlannedOutput(name: name, number: number)
            }
        }
        throw ToolError("找不到可用的输出文件名，请修改文件名。")
    }

    func publish(_ partial: URL, as plan: PlannedOutput, excluding reserved: Set<String>) throws -> URL {
        for number in plan.number...OutputFileName.lastNumber {
            try Task.checkCancellation()
            let filename = plan.name.filename(number: number)
            if reserved.contains(key(for: filename)) { continue }
            let target = url.appendingPathComponent(filename)
            // The exclusive rename closes the race with files added during encoding.
            if renamex_np(partial.path, target.path, UInt32(RENAME_EXCL)) == 0 { return target }
            if errno != EEXIST { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        throw ToolError("找不到可用的输出文件名，请修改文件名。")
    }
}
