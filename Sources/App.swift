import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct LogVideoEncoderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = WorkspaceModel()

    @AppStorage(AppLanguage.preferenceKey) private var language = AppLanguage.system

    var body: some Scene {
        let ui = InterfaceText(language)
        Window(ui("app.name"), id: "main") {
            WorkspaceView(model: model, language: $language, ui: ui)
                .navigationTitle(ui("app.name"))
                .environment(\.locale, ui.locale)
                .frame(minWidth: 970, minHeight: 610)
                .task {
                    delegate.model = model
                    await model.initialize()
                }
        }
        .defaultSize(width: 1180, height: 740)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(ui("app.about")) { showAbout(ui) }
            }
        }
    }

    private func showAbout(_ ui: InterfaceText) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .paragraphStyle: paragraph
        ]
        let credits = NSMutableAttributedString(string: ui("app.credits"), attributes: attributes)
        var linkAttributes = attributes
        linkAttributes[.link] = "https://github.com/pliu2021/log_video_encoder"
        credits.append(NSAttributedString(string: "GitHub", attributes: linkAttributes))

        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .applicationName: ui("app.name"),
            .credits: credits
        ])
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: WorkspaceModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        if model.isEncoding {
            let ui = InterfaceText(.saved)
            let alert = NSAlert()
            alert.messageText = ui("quit.title")
            alert.informativeText = ui("quit.message")
            alert.addButton(withTitle: ui("quit.continue"))
            alert.addButton(withTitle: ui("quit.stop"))
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        Task {
            await model.finishBeforeQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

private struct WorkspaceView: View {
    @ObservedObject var model: WorkspaceModel
    @Binding var language: AppLanguage
    let ui: InterfaceText
    @State private var showToneAndSaturation = true

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                queue
                    .frame(minWidth: 192, idealWidth: 228, maxWidth: 310)
                previewPane
                    .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
                inspector
                    .frame(minWidth: 288, idealWidth: 304, maxWidth: 380)
            }
            Divider()
            statusBar
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button(action: chooseVideos) { Label(ui("action.videos"), systemImage: "plus") }
                    .disabled(!model.readyToImport)
                    .keyboardShortcut("o")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker(ui("language.title"), selection: $language) {
                        ForEach(AppLanguage.allCases, id: \.self) { choice in
                            Text(choice.title(in: ui)).tag(choice)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(ui("language.title"), systemImage: "globe")
                        .labelStyle(.iconOnly)
                }
                .help(ui("language.title"))
                Button(action: chooseOutput) { Label(ui("action.folder"), systemImage: "folder") }
                    .disabled(model.isEncoding)
                    .help(model.outputDirectory?.path ?? ui("action.chooseFolder"))
                if model.isEncoding {
                    Button(action: model.stopEncoding) {
                        Label(model.isStopping ? ui("action.stopping") : ui("action.stop"), systemImage: "stop.circle")
                    }
                    .disabled(model.isStopping)
                } else {
                    Button(action: model.startEncoding) {
                        Label(ui("action.export"), systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canEncode)
                    .keyboardShortcut("e")
                }
            }
        }
        .alert(ui("app.name"), isPresented: Binding(
            get: { model.notice != nil },
            set: { if !$0 { model.notice = nil } }
        )) {
            Button(ui("app.ok")) { model.notice = nil }
        } message: {
            Text(model.notice?.message(in: ui) ?? "")
        }
    }

    private var queue: some View {
        VStack(spacing: 0) {
            HStack {
                Text(ui("queue.title")).font(.headline)
                Spacer()
                Text(model.jobs.count, format: .number)
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)

            List(selection: Binding(get: { model.selectedID }, set: { model.select($0) })) {
                ForEach(model.jobs) { job in
                    queueRow(job)
                        .tag(job.id)
                        .contextMenu {
                            Button(ui("queue.source")) {
                                NSWorkspace.shared.activateFileViewerSelecting([job.url])
                            }
                            if case .completed(let video) = job.status {
                                Button(ui("queue.result")) {
                                    NSWorkspace.shared.activateFileViewerSelecting([video.url])
                                }
                            }
                        }
                }
            }
            .listStyle(.inset)
            .disabled(model.isEncoding)

            Divider()
            HStack {
                Button(action: chooseVideos) { Image(systemName: "plus") }
                    .accessibilityLabel(ui("action.videos"))
                    .disabled(!model.readyToImport)
                Button(action: model.removeSelected) { Image(systemName: "minus") }
                    .accessibilityLabel(ui("queue.remove"))
                    .disabled(model.selectedID == nil || model.isEncoding || model.isImporting)
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
        }
        .background(.regularMaterial)
        .dropDestination(for: URL.self) { urls, _ in
            guard model.readyToImport else { return false }
            let files = urls.filter { $0.isFileURL && !$0.hasDirectoryPath }
            guard !files.isEmpty else { return false }
            model.add(files)
            return true
        }
    }

    private func queueRow(_ job: VideoJob) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(job.url.lastPathComponent)
                .font(.system(.body, weight: .medium))
                .lineLimit(1).truncationMode(.middle)
            HStack(spacing: 5) {
                switch job.status {
                case .completed:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed, .invalid:
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                case .encoding:
                    Image(systemName: "arrow.trianglehead.clockwise").foregroundStyle(Color.accentColor)
                default:
                    EmptyView()
                }
                Text(ui(job.status.statusKey))
                if let info = job.info {
                    Text("·")
                    Text(timestamp(info.duration))
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            if case .completed(let video) = job.status {
                outputNameLabel(video.url.lastPathComponent)
                outputStatistics(video)
            } else if model.outputNameErrors[job.id] != nil {
                Text(ui("queue.fixName")).font(.caption).foregroundStyle(.orange)
            } else if let plan = model.plannedOutputs[job.id] {
                outputNameLabel(plan.filename, renamed: plan.number > 1)
            }
        }
        .padding(.vertical, 6)
        .help(job.url.path)
    }

    private func outputNameLabel(_ filename: String, renamed: Bool = false) -> some View {
        Label(filename, systemImage: renamed ? "exclamationmark.circle" : "arrow.turn.down.right")
            .font(.caption)
            .foregroundStyle(renamed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            .lineLimit(1).truncationMode(.middle)
            .help(renamed ? ui("queue.renamed", filename) : ui("queue.saveAs", filename))
    }

    private func outputStatistics(_ video: EncodedVideo) -> some View {
        let size = video.bytes.map { $0.formatted(.byteCount(style: .file).locale(ui.locale)) } ?? "—"
        let ratio = video.sizeRatio.map { $0.formatted(.percent.locale(ui.locale).precision(.fractionLength(0...2))) } ?? "—"
        let bitrate = video.averageBitrate.map { rate in
            let megabits = rate >= 1_000_000
            let value = rate / (megabits ? 1_000_000 : 1000)
            return value.formatted(.number.locale(ui.locale).precision(.fractionLength(0...2))) + (megabits ? " Mbps" : " kbps")
        } ?? "—"

        return VStack(alignment: .leading, spacing: 3) {
            Text(ui("queue.size", size, ratio))
            Text(ui("queue.bitrate", bitrate))
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .help(ui("queue.statsHelp"))
    }

    private var previewPane: some View {
        VStack(spacing: 0) {
            previewHeading
            ZStack {
                Rectangle().fill(Color(white: 0.08))
                if let image = model.preview {
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFit()
                        .accessibilityLabel(ui("preview.current"))
                } else if !model.previewLoading {
                    previewPlaceholder
                }
                if model.previewLoading {
                    ProgressView().controlSize(.small)
                        .padding(11)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
                        .accessibilityLabel(ui("preview.rendering"))
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 17)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            samples
                .padding(.horizontal, 17)
                .padding(.vertical, 12)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var previewHeading: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.selected?.url.lastPathComponent ?? ui("preview.title"))
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                if let info = model.selected?.info {
                    let rate = info.fps > 0 ? " · \(info.fps.formatted(.number.locale(ui.locale).precision(.fractionLength(0...3)))) fps" : ""
                    Text("\(info.width) × \(info.height)\(rate)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if model.selected?.info != nil {
                Picker(ui("preview.mode"), selection: Binding(
                    get: { model.comparison }, set: { model.setComparison($0) }
                )) {
                    Text(ui("preview.lut")).tag(true)
                    Text(ui("preview.grade")).tag(false)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(model.lutName == nil || model.isEncoding)
            }
        }
        .padding(.horizontal, 17)
        .frame(height: 58)
    }

    private var previewPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: model.selected == nil ? "film" : "photo.on.rectangle")
                .font(.system(size: 29, weight: .light))
                .foregroundStyle(.white.opacity(0.7))
            if let error = model.previewError {
                Text(error.message(in: ui)).font(.callout).lineLimit(6)
            } else if model.selected == nil {
                Text(ui("preview.add")).font(.headline)
                Button(ui("preview.choose"), action: chooseVideos).disabled(!model.readyToImport)
                    .padding(.top, 4)
            } else if model.selected?.info == nil {
                Text(model.selected.map { ui($0.status.statusKey) } ?? "")
            } else if model.lutName == nil {
                Text(ui("preview.needLUT", model.look.rawValue))
                Button(ui("lut.choose"), action: chooseLUT).disabled(model.isLoadingLUT || model.isEncoding)
            }
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .padding(20)
    }

    @ViewBuilder
    private var samples: some View {
        if let info = model.selected?.info {
            VStack(spacing: 9) {
                HStack(spacing: 7) {
                    Text(ui("preview.samples")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    ForEach(info.samples, id: \.self) { time in
                        Button {
                            model.setSampleTime(time)
                        } label: {
                            Text(timestamp(time)).font(.caption.monospacedDigit())
                        }
                        .tint(time == model.sampleTime ? Color.accentColor : nil)
                        .buttonStyle(.bordered)
                        .overlay(alignment: .bottom) {
                            if time == model.sampleTime {
                                Capsule().fill(Color.accentColor).frame(width: 13, height: 2)
                            }
                        }
                        .help(ui("preview.time", timestamp(time)))
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    Slider(value: Binding(get: { model.sampleTime }, set: { model.setSampleTime($0) }),
                           in: 0...max(info.latestSample, 0.001)) {
                        Text(ui("preview.custom"))
                    }
                    .labelsHidden()
                    .disabled(info.latestSample < 0.001)
                    Text(timestamp(model.sampleTime, precise: true))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if model.preview != nil, let error = model.previewError {
                    Text(error.message(in: ui)).font(.caption).foregroundStyle(.orange).lineLimit(2)
                }
            }
            .disabled(model.isEncoding)
        }
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                section(ui("lut.section")) {
                    Picker(ui("lut.look"), selection: Binding(get: { model.look }, set: { model.setLook($0) })) {
                        ForEach(OutputLook.allCases) { look in Text(look.rawValue).tag(look) }
                    }
                    .labelsHidden().pickerStyle(.segmented)
                    HStack(spacing: 6) {
                        Image(systemName: "square.stack.3d.up")
                        Text(model.lutName ?? ui("lut.none"))
                            .lineLimit(1).truncationMode(.middle)
                            .help(model.lutName ?? ui("lut.help"))
                        Spacer(minLength: 0)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    adaptiveButtons {
                        Button(model.isLoadingLUT ? ui("lut.loading") : ui("lut.choose"), action: chooseLUT)
                            .disabled(model.isLoadingLUT)
                        if model.hasCustomDefault {
                            Button(ui("lut.restore"), action: model.restoreDefaultLUT)
                        }
                    }
                }
                Divider()
                if let job = model.selected, job.info != nil {
                    section(ui("output.name")) { outputNameControls(job) }
                    Divider()
                }
                section(ui("grade.section")) { gradeControls }
                Divider()
                section(ui("encode.section")) { encodingControls }
            }
            .disabled(model.isEncoding)
            .padding(.bottom, 5)
        }
        .background(.regularMaterial)
    }

    private func outputNameControls(_ job: VideoJob) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(ui("output.name"), text: Binding(
                get: { model.selected?.customOutputName ?? "" },
                set: { model.setCustomOutputName($0, for: job.id) }
            ), prompt: Text(job.defaultOutputStem(for: model.look) + OutputFileName.fileExtension))
            .textFieldStyle(.roundedBorder)
            .help(ui("output.help"))
            .id(job.id)
            if let error = model.outputNameErrors[job.id] {
                problem(error)
            } else if let plan = model.plannedOutputs[job.id], plan.number > 1 {
                Label(ui("output.conflict"), systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange)
                Text(ui("output.planned", plan.filename))
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle)
                    .help(plan.filename)
            }
        }
    }

    @ViewBuilder
    private var gradeControls: some View {
        if let job = model.selected, job.info != nil {
            gradeSlider(ui("grade.exposure"), key: \.exposure, range: -3...3, step: 0.05,
                        display: evLabel(job.grade.exposure, locale: ui.locale))
            gradeSlider(ui("grade.temperature"), key: \.temperature, range: 2500...12000, step: 50,
                        display: "\(Int(job.grade.temperature)) K")
            gradeSlider(ui("grade.tint"), key: \.tint, range: -50...50, step: 1,
                        display: Int(job.grade.tint).formatted(.number.sign(strategy: .always(includingZero: false))))
                .help(ui("grade.tintHelp"))
            DisclosureGroup(ui("grade.tone"), isExpanded: $showToneAndSaturation) {
                VStack(spacing: 8) {
                    gradeSlider(ui("grade.shadows"), key: \.shadows, range: -2...2, step: 0.05,
                                display: evLabel(job.grade.shadows, locale: ui.locale))
                    gradeSlider(ui("grade.highlights"), key: \.highlights, range: -2...2, step: 0.05,
                                display: evLabel(job.grade.highlights, locale: ui.locale))
                    gradeSlider(ui("grade.saturation"), key: \.saturation, range: -100...100, step: 1,
                                display: saturationLabel(job.grade.saturation, locale: ui.locale))
                    gradeSlider(ui("grade.vibrance"), key: \.vibrance, range: -100...100, step: 1,
                                display: saturationLabel(job.grade.vibrance, locale: ui.locale))
                        .help(ui("grade.vibranceHelp"))
                }
                .padding(.top, 6)
            }
            .font(.callout)
            adaptiveButtons {
                Button(ui("grade.reset")) { model.setGrade(.neutral) }.disabled(job.grade == .neutral)
                Button(ui("grade.all"), action: model.applyGradeToAll).disabled(model.jobs.count < 2)
            }
            DisclosureGroup(ui("grade.source")) {
                VStack(spacing: 7) {
                    Picker(ui("grade.gamut"), selection: Binding(get: { model.selected?.gamut ?? .cine }, set: model.setGamut)) {
                        ForEach(SourceGamut.allCases) { gamut in Text(gamut.rawValue).tag(gamut) }
                    }
                    .help(ui("grade.gamutHelp"))
                    Picker(ui("grade.range"), selection: Binding(get: { model.selected?.range ?? .automatic }, set: model.setRange)) {
                        ForEach(InputRange.allCases) { range in Text(ui(range.rawValue)).tag(range) }
                    }
                    .help(ui("grade.rangeHelp"))
                }
                .padding(.top, 6)
            }
            .font(.callout)
            if case .completed(let video) = job.status {
                adaptiveButtons {
                    Button(ui("grade.reveal")) { NSWorkspace.shared.activateFileViewerSelecting([video.url]) }
                    Button(ui("grade.requeue"), action: model.requeueSelected)
                }
            }
            if case .failed(let reason) = job.status { problem(reason) }
        } else if let job = model.selected, case .invalid(let reason) = job.status {
            problem(reason)
        } else {
            Text(ui("grade.hint"))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var encodingControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Stepper(value: $model.settings.crf, in: 0...51) {
                LabeledContent("CRF") { Text(model.settings.crf, format: .number).monospacedDigit() }
            }
            .help(ui("encode.crfHelp"))
            Picker(ui("encode.preset"), selection: $model.settings.preset) {
                ForEach(Preset.allCases) { preset in Text(preset.rawValue).tag(preset) }
            }
            Stepper(value: $model.settings.workers, in: 1...EncodingSettings.maxWorkers) {
                LabeledContent(ui("encode.workers")) {
                    Text(model.settings.workers, format: .number).monospacedDigit()
                }
            }
            .help(ui("encode.threadsHelp"))
            processorInfo
            Toggle(ui("encode.psy"), isOn: $model.settings.psychoVisual)
                .help(ui("encode.psyHelp"))
            Picker(ui("encode.denoise"), selection: Binding(
                get: { model.settings.denoise }, set: model.setDenoise
            )) {
                ForEach(Denoise.allCases) { denoise in Text(ui(denoise.rawValue)).tag(denoise) }
            }
            .help(ui("encode.denoiseHelp"))
            Picker(ui("encode.audio"), selection: $model.settings.audioBitrate) {
                ForEach([96, 128, 160, 192, 256, 320], id: \.self) { rate in
                    Text("\(rate) kbps").tag(rate)
                }
            }
            Text(ui("encode.summary"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var processorInfo: some View {
        let cpu = ProcessorProfile.current
        return VStack(alignment: .leading, spacing: 3) {
            Label(cpu.name, systemImage: "cpu")
                .lineLimit(1).truncationMode(.middle).help(cpu.name)
            HStack {
                Text(ui("encode.recommended", String(cpu.recommendedWorkers)))
                if model.settings.workers != cpu.recommendedWorkers {
                    Button(ui("encode.use")) {
                        model.settings.workers = cpu.recommendedWorkers
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            if let directory = model.outputDirectory {
                Button {
                    NSWorkspace.shared.open(directory)
                } label: {
                    Label(directory.lastPathComponent, systemImage: "folder")
                        .lineLimit(1).truncationMode(.middle)
                }
                .buttonStyle(.borderless)
                .help(directory.path)
            } else {
                Button(ui("status.folder"), action: chooseOutput).buttonStyle(.link)
            }
            Spacer(minLength: 4)
            if let error = model.toolError {
                let message = error.message(in: ui)
                Text(message).foregroundStyle(.orange).lineLimit(1).help(message)
            } else if model.isEncoding {
                if let job = model.jobs.first(where: { $0.id == model.activeID }),
                   let total = job.info?.duration, let progress = model.activeProgress {
                    Text(job.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    ProgressView(value: min(max(progress.seconds / total, 0), 1))
                        .controlSize(.small).frame(width: 108)
                    if let speed = progress.speed { Text(speed).monospacedDigit() }
                } else {
                    ProgressView().controlSize(.small)
                }
            } else if model.isImporting {
                Text(ui("status.reading"))
            } else if let error = model.outputDirectoryError {
                let message = error.message(in: ui)
                Text(message).foregroundStyle(.orange).lineLimit(1).help(message)
            } else if !model.outputNameErrors.isEmpty {
                Text(ui("status.invalidNames", String(model.outputNameErrors.count)))
                    .foregroundStyle(.orange)
            } else if !model.jobs.isEmpty {
                Text(ui("status.summary", String(model.finishedCount), String(model.pendingCount)))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 33)
        .background(.bar)
    }

    private func adaptiveButtons<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { content() }.fixedSize()
            VStack(alignment: .leading) { content() }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
    }

    private func gradeSlider(_ label: String, key: WritableKeyPath<Grade, Double>, range: ClosedRange<Double>,
                             step: Double, display: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent(label) { Text(display).monospacedDigit() }
            Slider(value: Binding(get: { (model.selected?.grade ?? .neutral)[keyPath: key] }, set: { value in
                guard var grade = model.selected?.grade else { return }
                let rounded = (value / step).rounded() * step
                grade[keyPath: key] = min(max(rounded, range.lowerBound), range.upperBound)
                model.setGrade(grade)
            }), in: range) { Text(label) }
            .labelsHidden()
        }
    }

    private func problem(_ error: ToolError) -> some View {
        let reason = error.message(in: ui)
        return Text(reason)
            .font(.caption)
            .foregroundStyle(.orange)
            .lineLimit(6)
            .textSelection(.enabled)
            .help(reason)
    }

    private func chooseVideos() {
        let panel = NSOpenPanel()
        panel.title = ui("preview.add")
        panel.prompt = ui("panel.add")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.movie] + ["mp4", "mxf", "mov", "mkv", "m4v"]
            .compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK { model.add(panel.urls) }
    }

    private func chooseOutput() {
        let panel = NSOpenPanel()
        panel.title = ui("action.chooseFolder")
        panel.prompt = ui("panel.choose")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = model.outputDirectory
        if panel.runModal() == .OK, let url = panel.url { model.setOutputDirectory(url) }
    }

    private func chooseLUT() {
        let panel = NSOpenPanel()
        panel.title = ui("panel.lut", model.look.rawValue)
        panel.prompt = ui("panel.choose")
        panel.canChooseDirectories = false
        if let cube = UTType(filenameExtension: "cube") { panel.allowedContentTypes = [cube] }
        if panel.runModal() == .OK, let url = panel.url { model.setLUT(url) }
    }
}

private func evLabel(_ value: Double, locale: Locale) -> String {
    value.formatted(.number.locale(locale).sign(strategy: .always(includingZero: false))
        .precision(.fractionLength(2))) + " EV"
}

private func saturationLabel(_ value: Double, locale: Locale) -> String {
    (value / 100).formatted(.percent.locale(locale).sign(strategy: .always(includingZero: false))
        .precision(.fractionLength(0)))
}

private func timestamp(_ seconds: Double, precise: Bool = false) -> String {
    let milliseconds = Int((seconds * 1000).rounded())
    let whole = milliseconds / 1000
    let time = String(format: "%02d:%02d", whole / 60, whole % 60)
    if precise { return time + String(format: ".%03d", milliseconds % 1000) }
    return time
}
