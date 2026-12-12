import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct LogVideoEncoderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = WorkspaceModel()

    var body: some Scene {
        Window("Log 视频转码", id: "main") {
            WorkspaceView(model: model)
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
                Button("关于 Log 视频转码", action: showAbout)
            }
        }
    }

    private func showAbout() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .paragraphStyle: paragraph
        ]
        let credits = NSMutableAttributedString(string: "作者 Pengfei\nMIT 许可证\n", attributes: attributes)
        var linkAttributes = attributes
        linkAttributes[.link] = "https://github.com/pliu2021/log_video_encoder"
        credits.append(NSAttributedString(string: "GitHub", attributes: linkAttributes))

        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .applicationName: "Log 视频转码",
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
            let alert = NSAlert()
            alert.messageText = "停止当前导出并退出？"
            alert.informativeText = "已经导出完成的视频会保存在输出目录中。"
            alert.addButton(withTitle: "继续导出")
            alert.addButton(withTitle: "停止并退出")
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
    @State private var showToneAndSaturation = true

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                queue
                    .frame(minWidth: 192, idealWidth: 228, maxWidth: 310)
                previewPane
                    .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
                inspector
                    .frame(minWidth: 265, idealWidth: 282, maxWidth: 330)
            }
            Divider()
            statusBar
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button(action: chooseVideos) { Label("添加视频", systemImage: "plus") }
                    .disabled(!model.readyToImport)
                    .keyboardShortcut("o")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: chooseOutput) { Label("输出目录", systemImage: "folder") }
                    .disabled(model.isEncoding)
                    .help(model.outputDirectory?.path ?? "选择输出目录")
                if model.isEncoding {
                    Button(action: model.stopEncoding) {
                        Label(model.isStopping ? "正在停止" : "停止队列", systemImage: "stop.circle")
                    }
                    .disabled(model.isStopping)
                } else {
                    Button(action: model.startEncoding) {
                        Label("开始导出", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canEncode)
                    .keyboardShortcut("e")
                }
            }
        }
        .alert("Log 视频转码", isPresented: Binding(
            get: { model.notice != nil },
            set: { if !$0 { model.notice = nil } }
        )) {
            Button("好") { model.notice = nil }
        } message: {
            Text(model.notice ?? "")
        }
    }

    private var queue: some View {
        VStack(spacing: 0) {
            HStack {
                Text("转码队列").font(.headline)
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
                            Button("在 Finder 中显示源文件") {
                                NSWorkspace.shared.activateFileViewerSelecting([job.url])
                            }
                            if case .completed(let video) = job.status {
                                Button("在 Finder 中显示输出文件") {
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
                    .accessibilityLabel("添加视频")
                    .disabled(!model.readyToImport)
                Button(action: model.removeSelected) { Image(systemName: "minus") }
                    .accessibilityLabel("移出队列")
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
                Text(job.status.name)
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
                Text("请修改输出文件名").font(.caption).foregroundStyle(.orange)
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
            .help(renamed ? "发现重名，将导出为 \(filename)" : "导出为 \(filename)")
    }

    private func outputStatistics(_ video: EncodedVideo) -> some View {
        let size = video.bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        let ratio = video.sizeRatio.map { $0.formatted(.percent.precision(.fractionLength(0...2))) } ?? "—"
        let bitrate = video.averageBitrate.map { rate in
            let megabits = rate >= 1_000_000
            let value = rate / (megabits ? 1_000_000 : 1000)
            return value.formatted(.number.precision(.fractionLength(0...2))) + (megabits ? " Mbps" : " kbps")
        } ?? "—"

        return VStack(alignment: .leading, spacing: 3) {
            Text("成片 \(size) · 占原片 \(ratio)")
            Text("平均码率 \(bitrate)")
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .help("占原片按文件大小计算。平均码率包含音频与封装开销。")
    }

    private var previewPane: some View {
        VStack(spacing: 0) {
            previewHeading
            ZStack {
                Rectangle().fill(Color(white: 0.08))
                if let image = model.preview {
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFit()
                        .accessibilityLabel("当前样帧")
                } else if !model.previewLoading {
                    previewPlaceholder
                }
                if model.previewLoading {
                    ProgressView().controlSize(.small)
                        .padding(11)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
                        .accessibilityLabel("正在生成样帧")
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
                Text(model.selected?.url.lastPathComponent ?? "样帧预览")
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                if let info = model.selected?.info {
                    let rate = info.fps > 0 ? " · \(info.fps.formatted(.number.precision(.fractionLength(0...3)))) fps" : ""
                    Text("\(info.width) × \(info.height)\(rate)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if model.selected?.info != nil {
                Picker("预览方式", selection: Binding(
                    get: { model.comparison }, set: { model.setComparison($0) }
                )) {
                    Text("仅 LUT").tag(true)
                    Text("应用调色").tag(false)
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
                Text(error).font(.callout).lineLimit(6)
            } else if model.selected == nil {
                Text("添加 Log 视频").font(.headline)
                Button("选择视频…", action: chooseVideos).disabled(!model.readyToImport)
                    .padding(.top, 4)
            } else if model.selected?.info == nil {
                Text(model.selected?.status.name ?? "")
            } else if model.lutName == nil {
                Text("选择 \(model.look.rawValue) 的 3D LUT")
                Button("选择 LUT…", action: chooseLUT).disabled(model.isLoadingLUT || model.isEncoding)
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
                    Text("样帧").font(.caption.weight(.medium)).foregroundStyle(.secondary)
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
                        .help("预览 \(timestamp(time)) 的画面")
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    Slider(value: Binding(get: { model.sampleTime }, set: { model.setSampleTime($0) }),
                           in: 0...max(info.latestSample, 0.001)) {
                        Text("自选时间点")
                    }
                    .labelsHidden()
                    .disabled(info.latestSample < 0.001)
                    Text(timestamp(model.sampleTime, precise: true))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if model.preview != nil, let error = model.previewError {
                    Text(error).font(.caption).foregroundStyle(.orange).lineLimit(2)
                }
            }
            .disabled(model.isEncoding)
        }
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                section("目标与 LUT") {
                    Picker("输出效果", selection: Binding(get: { model.look }, set: { model.setLook($0) })) {
                        ForEach(OutputLook.allCases) { look in Text(look.rawValue).tag(look) }
                    }
                    .labelsHidden().pickerStyle(.segmented)
                    HStack(spacing: 6) {
                        Image(systemName: "square.stack.3d.up")
                        Text(model.lutName ?? "未选择 LUT")
                            .lineLimit(1).truncationMode(.middle)
                            .help(model.lutName ?? "请选择匹配素材的 3D .cube LUT")
                        Spacer(minLength: 0)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    HStack {
                        Button(model.isLoadingLUT ? "读取中…" : "选择 LUT…", action: chooseLUT)
                            .disabled(model.isLoadingLUT)
                        if model.hasCustomDefault {
                            Button("恢复默认", action: model.restoreDefaultLUT)
                        }
                    }
                }
                Divider()
                if let job = model.selected, job.info != nil {
                    section("输出文件名") { outputNameControls(job) }
                    Divider()
                }
                section("LUT 前调色") { gradeControls }
                Divider()
                section("编码设置") { encodingControls }
            }
            .disabled(model.isEncoding)
            .padding(.bottom, 5)
        }
        .background(.regularMaterial)
    }

    private func outputNameControls(_ job: VideoJob) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("输出文件名", text: Binding(
                get: { model.selected?.customOutputName ?? "" },
                set: { model.setCustomOutputName($0, for: job.id) }
            ), prompt: Text(job.defaultOutputStem(for: model.look) + OutputFileName.fileExtension))
            .textFieldStyle(.roundedBorder)
            .help("留空使用默认文件名。输入时可以省略 .mp4。")
            .id(job.id)
            if let error = model.outputNameErrors[job.id] {
                problem(error)
            } else if let plan = model.plannedOutputs[job.id], plan.number > 1 {
                Label("发现重名", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange)
                Text("将导出为 \(plan.filename)")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle)
                    .help(plan.filename)
            }
        }
    }

    @ViewBuilder
    private var gradeControls: some View {
        if let job = model.selected, job.info != nil {
            gradeSlider("曝光", key: \.exposure, range: -3...3, step: 0.05,
                        display: evLabel(job.grade.exposure))
            gradeSlider("色温", key: \.temperature, range: 2500...12000, step: 50,
                        display: "\(Int(job.grade.temperature)) K")
            gradeSlider("色调", key: \.tint, range: -50...50, step: 1,
                        display: Int(job.grade.tint).formatted(.number.sign(strategy: .always(includingZero: false))))
                .help("负值偏绿，正值偏洋红")
            DisclosureGroup("阴影、高光与饱和度", isExpanded: $showToneAndSaturation) {
                VStack(spacing: 8) {
                    gradeSlider("阴影", key: \.shadows, range: -2...2, step: 0.05,
                                display: evLabel(job.grade.shadows))
                    gradeSlider("高光", key: \.highlights, range: -2...2, step: 0.05,
                                display: evLabel(job.grade.highlights))
                    gradeSlider("饱和度", key: \.saturation, range: -100...100, step: 1,
                                display: saturationLabel(job.grade.saturation))
                    gradeSlider("自然饱和度", key: \.vibrance, range: -100...100, step: 1,
                                display: saturationLabel(job.grade.vibrance))
                        .help("低饱和度的颜色受影响更大")
                }
                .padding(.top, 6)
            }
            .font(.callout)
            HStack {
                Button("重置") { model.setGrade(.neutral) }.disabled(job.grade == .neutral)
                Button("应用调色到全部", action: model.applyGradeToAll).disabled(model.jobs.count < 2)
            }
            DisclosureGroup("素材颜色") {
                VStack(spacing: 7) {
                    Picker("色域", selection: Binding(get: { model.selected?.gamut ?? .cine }, set: model.setGamut)) {
                        ForEach(SourceGamut.allCases) { gamut in Text(gamut.rawValue).tag(gamut) }
                    }
                    .help("LUT 前调色按 Sony S-Log3 和这里选择的 Sony 色域计算")
                    Picker("范围", selection: Binding(get: { model.selected?.range ?? .automatic }, set: model.setRange)) {
                        ForEach(InputRange.allCases) { range in Text(range.rawValue).tag(range) }
                    }
                    .help("自动使用视频的范围标记，未标记时按 Sony S-Log3 全范围处理")
                }
                .padding(.top, 6)
            }
            .font(.callout)
            if case .completed(let video) = job.status {
                HStack {
                    Button("查看导出文件") { NSWorkspace.shared.activateFileViewerSelecting([video.url]) }
                    Button("重新排队", action: model.requeueSelected)
                }
            }
            if case .failed(let reason) = job.status { problem(reason) }
        } else if let job = model.selected, case .invalid(let reason) = job.status {
            problem(reason)
        } else {
            Text("选择队列中的视频以调节样帧。")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var encodingControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Stepper(value: $model.settings.crf, in: 0...51) {
                LabeledContent("CRF") { Text(model.settings.crf, format: .number).monospacedDigit() }
            }
            .help("较低的 CRF 通常保留更多细节，也会增加文件大小")
            Picker("Preset", selection: $model.settings.preset) {
                ForEach(Preset.allCases) { preset in Text(preset.rawValue).tag(preset) }
            }
            Stepper(value: $model.settings.workers, in: 1...EncodingSettings.maxWorkers) {
                LabeledContent("编码工作线程") {
                    Text(model.settings.workers, format: .number).monospacedDigit()
                }
            }
            .help("限制 x265 工作线程池。FFmpeg 解码和滤镜分别使用最多两个线程。")
            Toggle("心理视觉优化", isOn: $model.settings.psychoVisual)
                .help("使用自适应量化，并在适用的 preset 启用 psy-rd 和 psy-rdoq")
            Picker("高频降噪", selection: Binding(
                get: { model.settings.denoise }, set: model.setDenoise
            )) {
                ForEach(Denoise.allCases) { denoise in Text(denoise.rawValue).tag(denoise) }
            }
            .help("导出时对相邻帧做时域降噪。单张样帧显示空间降噪。")
            Picker("AAC 音频", selection: $model.settings.audioBitrate) {
                ForEach([96, 128, 160, 192, 256, 320], id: \.self) { rate in
                    Text("\(rate) kbps").tag(rate)
                }
            }
            Text("MP4 · 8-bit HEVC Main · 源尺寸与帧率")
                .font(.caption).foregroundStyle(.secondary)
        }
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
                Button("选择输出目录…", action: chooseOutput).buttonStyle(.link)
            }
            Spacer(minLength: 4)
            if let error = model.toolError {
                Text(error).foregroundStyle(.orange).lineLimit(1).help(error)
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
                Text("读取视频信息…")
            } else if let error = model.outputDirectoryError {
                Text(error).foregroundStyle(.orange).lineLimit(1).help(error)
            } else if !model.outputNameErrors.isEmpty {
                Text("\(model.outputNameErrors.count) 条视频的输出文件名需要修改")
                    .foregroundStyle(.orange)
            } else if !model.jobs.isEmpty {
                Text("已导出 \(model.finishedCount) · 待导出 \(model.pendingCount)")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 33)
        .background(.bar)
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

    private func problem(_ reason: String) -> some View {
        Text(reason)
            .font(.caption)
            .foregroundStyle(.orange)
            .lineLimit(6)
            .textSelection(.enabled)
            .help(reason)
    }

    private func chooseVideos() {
        let panel = NSOpenPanel()
        panel.title = "添加 Log 视频"
        panel.prompt = "添加"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.movie] + ["mp4", "mxf", "mov", "mkv", "m4v"]
            .compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK { model.add(panel.urls) }
    }

    private func chooseOutput() {
        let panel = NSOpenPanel()
        panel.title = "选择输出目录"
        panel.prompt = "选择"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = model.outputDirectory
        if panel.runModal() == .OK, let url = panel.url { model.setOutputDirectory(url) }
    }

    private func chooseLUT() {
        let panel = NSOpenPanel()
        panel.title = "选择 \(model.look.rawValue) LUT"
        panel.prompt = "选择"
        panel.canChooseDirectories = false
        if let cube = UTType(filenameExtension: "cube") { panel.allowedContentTypes = [cube] }
        if panel.runModal() == .OK, let url = panel.url { model.setLUT(url) }
    }
}

private func evLabel(_ value: Double) -> String {
    value.formatted(.number.sign(strategy: .always(includingZero: false))
        .precision(.fractionLength(2))) + " EV"
}

private func saturationLabel(_ value: Double) -> String {
    (value / 100).formatted(.percent.sign(strategy: .always(includingZero: false))
        .precision(.fractionLength(0)))
}

private func timestamp(_ seconds: Double, precise: Bool = false) -> String {
    let milliseconds = Int((seconds * 1000).rounded())
    let whole = milliseconds / 1000
    let time = String(format: "%02d:%02d", whole / 60, whole % 60)
    if precise { return time + String(format: ".%03d", milliseconds % 1000) }
    return time
}
