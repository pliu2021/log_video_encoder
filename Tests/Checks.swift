import Foundation

@main
struct Checks {
    static func main() throws {
        let app = Bundle.main
        let languages = AppLanguage.allCases.filter { $0 != .system }
        let expected = Set(languages.map(\.rawValue))
        precondition(Set(app.localizations) == expected)
        let system = InterfaceText(.system)
        print("System language:", system("queue.title"))
        if let requested = ProcessInfo.processInfo.environment["EXPECTED_LANGUAGE"],
           let language = AppLanguage(rawValue: requested) {
            precondition(system("queue.title") == InterfaceText(language)("queue.title"))
            return
        }

        let savedError = ToolError("error.invalidLUT", "100%.cube")
        var reference: [String: Int]?
        var titles = Set<String>()
        for language in languages {
            let ui = InterfaceText(language)
            let url = app.resourceURL!.appendingPathComponent("\(language.rawValue).lproj/Localizable.strings")
            let entries = try PropertyListSerialization.propertyList(
                from: Data(contentsOf: url), format: nil
            ) as! [String: String]
            let placeholders = entries.mapValues { $0.components(separatedBy: "%@").count - 1 }
            if let reference { precondition(placeholders == reference, language.rawValue) }
            reference = placeholders
            for (key, value) in entries {
                precondition(!value.isEmpty && ui(key) == value, "\(language) \(key)")
                precondition(!value.replacingOccurrences(of: "%@", with: "").contains("%"))
            }
            precondition(savedError.message(in: ui).contains("100%.cube"))
            precondition(ToolError(verbatim: "FFmpeg 100% %@").message(in: ui) == "FFmpeg 100% %@")
            precondition(ui("status.summary", "17", "32").contains("32"))
            titles.insert(ui("queue.title"))
            print(language.rawValue, entries.count, ui("queue.title"))
        }
        precondition(titles.count == languages.count)

        func check(_ logical: Int, _ physical: Int?, _ performance: Int?, _ expected: Int) {
            let cpu = ProcessorProfile(name: "test", logical: logical, physical: physical, performance: performance)
            precondition(cpu.recommendedWorkers == expected)
            precondition((1...cpu.maxWorkers).contains(expected))
        }
        check(8, 4, nil, 4)
        check(12, 12, 8, 8)
        check(24, 24, 20, 16)
        check(2, 8, nil, 2)
        check(1, nil, nil, 1)
        check(8, nil, nil, 4)
        let cpu = ProcessorProfile.current
        var settings = EncodingSettings()
        precondition(settings.workers == cpu.recommendedWorkers)
        settings.workers = 1
        precondition(settings.x265Parameters.contains("pools=none"))
        settings.workers = 4
        precondition(settings.x265Parameters.contains("pools=4"))
        print(cpu.name, "logical", cpu.logical, "physical", cpu.physical ?? 0, "recommended", cpu.recommendedWorkers)
    }
}
