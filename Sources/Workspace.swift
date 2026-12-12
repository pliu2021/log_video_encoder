import AppKit
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import Combine

enum OutputLook: String, CaseIterable, Identifiable {
    case scinetone = "S-Cinetone"
    case rec709 = "Rec.709"

    var id: Self { self }
    var suffix: String { self == .scinetone ? "SCinetone" : "Rec709" }
}

enum JobStatus {
    case inspecting, ready, encoding, cancelled
    case invalid(String), failed(String), completed(EncodedVideo)

    var pending: Bool {
        switch self {
        case .ready, .cancelled, .failed: true
        default: false
        }
    }

    var needsOutputName: Bool {
        if case .inspecting = self { return true }
        return pending
    }

    var name: String {
        switch self {
        case .inspecting: "读取中"
        case .ready: "待导出"
        case .encoding: "编码中"
        case .cancelled: "已取消"
        case .invalid: "读取失败"
        case .failed: "导出失败"
        case .completed: "已导出"
        }
    }
}

struct VideoJob: Identifiable {
    let id = UUID()
    let url: URL
    var grade: Grade
    var gamut: SourceGamut = .cine
    var range: InputRange = .automatic
    var info: MediaInfo?
    var status: JobStatus = .inspecting
    var customOutputName = ""

    func defaultOutputStem(for look: OutputLook) -> String {
        "\(url.deletingPathExtension().lastPathComponent)_\(look.suffix)"
    }
}

private struct LUTSelection {
    let id = UUID()
    let lut: CubeLUT
}

private struct LUTGrade: Equatable {
    let selection: UUID
    let grade: Grade
    let gamut: SourceGamut
}

@MainActor
private final class FrameCache {
    let scratch: ScratchDirectory
    private var frames: [Double: URL] = [:]
    private var prepared: LUTGrade?

    init() throws { scratch = try ScratchDirectory() }

    func frame(
        for job: VideoJob, info: MediaInfo, time: Double, denoise: Denoise, tools: MediaTools
    ) async throws -> URL {
        if let frame = frames[time] { return frame }
        if !info.samples.contains(time) {
            for custom in frames.keys.filter({ !info.samples.contains($0) }) {
                if let old = frames.removeValue(forKey: custom) {
                    try? FileManager.default.removeItem(at: old)
                }
            }
        }
        let file = scratch.url.appendingPathComponent("\(UUID().uuidString).pam")
        do {
            try await tools.sampleFrame(job.url, info: info, range: job.range, denoise: denoise,
                                        seconds: time, into: file)
            try Task.checkCancellation()
            frames[time] = file
            return file
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    func render(
        _ frame: URL, selection: LUTSelection, grade: Grade, gamut: SourceGamut, tools: MediaTools
    ) async throws -> CGImage {
        let key = LUTGrade(selection: selection.id, grade: grade, gamut: gamut)
        if prepared != key {
            try await stageLUT(selection.lut, grade: grade, gamut: gamut, in: scratch)
            prepared = key
        }
        let data = try await tools.renderSample(frame, scratch: scratch)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw ToolError("无法显示该样帧。") }
        if let rec709 = CGColorSpace(name: CGColorSpace.itur_709) {
            return image.copy(colorSpace: rec709) ?? image
        }
        return image
    }
}

private func stageLUT(_ lut: CubeLUT, grade: Grade, gamut: SourceGamut,
                      in scratch: ScratchDirectory) async throws {
    try lut.write(grade: grade, gamut: gamut, to: scratch.url.appendingPathComponent("grade.cube"))
}

@MainActor
final class WorkspaceModel: ObservableObject {
    @Published private(set) var jobs: [VideoJob] = []
    @Published private(set) var selectedID: UUID?
    @Published private(set) var look: OutputLook = .scinetone
    @Published private(set) var outputDirectory: URL?
    @Published private(set) var plannedOutputs: [UUID: PlannedOutput] = [:]
    @Published private(set) var outputNameErrors: [UUID: String] = [:]
    @Published private(set) var outputDirectoryError: String?
    @Published var settings = EncodingSettings()
    @Published private(set) var sampleTime = 0.0
    @Published private(set) var comparison = false
    @Published private(set) var preview: CGImage?
    @Published private(set) var previewLoading = false
    @Published private(set) var previewError: String?
    @Published private(set) var isImporting = false
    @Published private(set) var isLoadingLUT = false
    @Published private(set) var isEncoding = false
    @Published private(set) var isStopping = false
    @Published private(set) var activeProgress: EncodeProgress?
    @Published private(set) var activeID: UUID?
    @Published private(set) var toolError: String?
    @Published var notice: String?

    @Published private var tools: MediaTools?
    @Published private var luts: [OutputLook: LUTSelection] = [:]
    private var defaultLUT: LUTSelection?
    private var sharedGrade = Grade.neutral
    private var outputFolder: OutputFolder?
    private var outputWatcher: DispatchSourceFileSystemObject?
    private var cache: FrameCache?
    private var previewTask: Task<Void, Never>?
    private var queueTask: Task<Void, Never>?
    private var probeTask: Task<Void, Never>?
    private var initialized = false

    var selected: VideoJob? { jobs.first { $0.id == selectedID } }
    var lutName: String? { luts[look]?.lut.name }
    var hasCustomDefault: Bool {
        guard look == .scinetone, let defaultLUT else { return false }
        return defaultLUT.id != luts[look]?.id
    }
    var readyToImport: Bool { tools != nil && !isImporting && !isEncoding }
    var pendingCount: Int { jobs.filter { $0.status.pending }.count }
    var finishedCount: Int {
        jobs.filter { if case .completed = $0.status { true } else { false } }.count
    }
    var canEncode: Bool {
        tools != nil && lutName != nil && outputFolder != nil && pendingCount > 0 && outputNameErrors.isEmpty
            && !isImporting && !isEncoding && !isLoadingLUT
    }

    func initialize() async {
        guard !initialized else { return }
        initialized = true
        do {
            let tools = try MediaTools.locate()
            try await tools.checkEncoder()
            self.tools = tools
        } catch {
            toolError = error.localizedDescription
        }
        do {
            guard let url = Bundle.main.url(forResource: "SONY_SCinetone_Emulation", withExtension: "cube")
            else { throw ToolError("找不到随应用提供的 S-Cinetone LUT。") }
            let selection = LUTSelection(lut: try await readLUT(url))
            defaultLUT = selection
            if luts[.scinetone] == nil { luts[.scinetone] = selection }
            refreshPreview()
        } catch {
            notice = error.localizedDescription
        }
    }

    func add(_ urls: [URL]) {
        guard let tools, readyToImport else { return }
        var existing = Set(jobs.map(\.url))
        let newJobs = urls.map { $0.resolvingSymlinksInPath() }.compactMap { url -> VideoJob? in
            guard existing.insert(url).inserted else { return nil }
            return VideoJob(url: url, grade: sharedGrade)
        }
        guard !newJobs.isEmpty else { return }
        jobs += newJobs
        refreshOutputNames()
        if selectedID == nil { select(newJobs.first?.id) }
        isImporting = true
        probeTask = Task {
            defer {
                isImporting = false
                refreshOutputNames()
            }
            for job in newJobs {
                if Task.isCancelled { break }
                do {
                    let info = try await tools.probe(job.url)
                    if let index = jobs.firstIndex(where: { $0.id == job.id }) {
                        jobs[index].info = info
                        jobs[index].status = .ready
                        if selectedID == job.id { select(job.id, force: true) }
                    }
                } catch {
                    if let index = jobs.firstIndex(where: { $0.id == job.id }) {
                        jobs[index].status = .invalid(error.localizedDescription)
                    }
                }
            }
        }
    }

    func select(_ id: UUID?, force: Bool = false) {
        guard force || id != selectedID else { return }
        selectedID = id
        cache = nil
        comparison = false
        sampleTime = selected?.info?.samples.first ?? 0
        refreshPreview(clear: true)
    }

    func removeSelected() {
        guard !isEncoding, !isImporting,
              let index = jobs.firstIndex(where: { $0.id == selectedID }) else { return }
        jobs.remove(at: index)
        refreshOutputNames()
        select(jobs.isEmpty ? nil : jobs[min(index, jobs.count - 1)].id)
    }

    func setSampleTime(_ seconds: Double) {
        guard let info = selected?.info else { return }
        let time = (min(max(0, seconds), info.latestSample) * 1000).rounded(.down) / 1000
        guard time != sampleTime else { return }
        sampleTime = time
        refreshPreview(clear: true)
    }

    func setComparison(_ enabled: Bool) {
        comparison = enabled
        refreshPreview()
    }

    func setGrade(_ grade: Grade) {
        guard let index = jobs.firstIndex(where: { $0.id == selectedID }),
              jobs[index].grade != grade else { return }
        jobs[index].grade = grade
        if requeueIfNeeded(index) { refreshOutputNames() }
        refreshPreview()
    }

    func applyGradeToAll() {
        guard let grade = selected?.grade else { return }
        sharedGrade = grade
        for index in jobs.indices where jobs[index].grade != grade {
            jobs[index].grade = grade
            requeueIfNeeded(index)
        }
        refreshOutputNames()
    }

    func setGamut(_ gamut: SourceGamut) {
        guard let index = jobs.firstIndex(where: { $0.id == selectedID }),
              jobs[index].gamut != gamut else { return }
        jobs[index].gamut = gamut
        if requeueIfNeeded(index) { refreshOutputNames() }
        refreshPreview()
    }

    func setRange(_ range: InputRange) {
        guard let index = jobs.firstIndex(where: { $0.id == selectedID }),
              jobs[index].range != range else { return }
        jobs[index].range = range
        if requeueIfNeeded(index) { refreshOutputNames() }
        cache = nil
        refreshPreview(clear: true)
    }

    func setDenoise(_ denoise: Denoise) {
        settings.denoise = denoise
        cache = nil
        refreshPreview()
    }

    func setLook(_ look: OutputLook) {
        self.look = look
        refreshOutputNames()
        refreshPreview(clear: true)
    }

    func setLUT(_ url: URL) {
        guard !isLoadingLUT else { return }
        let target = look
        isLoadingLUT = true
        Task {
            defer { isLoadingLUT = false }
            do {
                luts[target] = LUTSelection(lut: try await readLUT(url))
                if look == target { refreshPreview(clear: true) }
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    func restoreDefaultLUT() {
        luts[.scinetone] = defaultLUT
        refreshPreview(clear: true)
    }

    func setOutputDirectory(_ url: URL) {
        guard !isEncoding else { return }
        outputDirectory = url
        watchOutputDirectory(url)
        refreshOutputNames()
    }

    func setCustomOutputName(_ name: String, for id: UUID) {
        guard !isEncoding, let index = jobs.firstIndex(where: { $0.id == id }),
              jobs[index].customOutputName != name else { return }
        jobs[index].customOutputName = name
        requeueIfNeeded(index)
        refreshOutputNames()
    }

    func requeueSelected() {
        guard let index = jobs.firstIndex(where: { $0.id == selectedID }) else { return }
        requeueIfNeeded(index)
        refreshOutputNames()
    }

    func startEncoding() {
        guard !isEncoding else { return }
        refreshOutputNames()
        guard canEncode, let tools, let selection = luts[look], let folder = outputFolder else { return }
        let waiting = jobs.compactMap { job -> (job: VideoJob, plan: PlannedOutput)? in
            guard job.status.pending, job.info != nil, let plan = plannedOutputs[job.id] else { return nil }
            return (job, plan)
        }
        let settings = self.settings
        isEncoding = true
        let preview = previewTask
        preview?.cancel()
        previewLoading = false
        queueTask = Task {
            defer {
                isEncoding = false
                isStopping = false
                activeID = nil
                activeProgress = nil
                refreshOutputNames()
                refreshPreview()
            }
            await preview?.value
            do {
                let scratch = try ScratchDirectory()
                var prepared: LUTGrade?
                var reserved = Set(waiting.map { folder.key(for: $0.plan.filename) })
                for (job, plan) in waiting {
                    if Task.isCancelled { break }
                    guard let info = job.info, let index = jobs.firstIndex(where: { $0.id == job.id })
                    else { continue }
                    jobs[index].status = .encoding
                    activeID = job.id
                    activeProgress = EncodeProgress(seconds: 0, speed: nil)
                    reserved.remove(folder.key(for: plan.filename))
                    do {
                        let key = LUTGrade(selection: selection.id, grade: job.grade, gamut: job.gamut)
                        if prepared != key {
                            try await stageLUT(selection.lut, grade: job.grade, gamut: job.gamut, in: scratch)
                            prepared = key
                        }
                        let result = try await tools.encode(job.url, info: info, range: job.range,
                                                           settings: settings, scratch: scratch,
                                                           folder: folder, plan: plan, reservedNames: reserved) { [weak self] value in
                            Task { @MainActor in
                                guard let self, self.activeID == job.id, self.isEncoding else { return }
                                self.activeProgress = value
                            }
                        }
                        jobs[index].status = .completed(result)
                    } catch is CancellationError {
                        jobs[index].status = .cancelled
                        break
                    } catch {
                        jobs[index].status = .failed(error.localizedDescription)
                    }
                }
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    func stopEncoding() {
        guard isEncoding else { return }
        isStopping = true
        queueTask?.cancel()
    }

    func finishBeforeQuit() async {
        stopEncoding()
        await queueTask?.value
        previewTask?.cancel()
        await previewTask?.value
        probeTask?.cancel()
        await probeTask?.value
        outputWatcher?.cancel()
        outputWatcher = nil
        cache = nil
    }

    @discardableResult
    private func requeueIfNeeded(_ index: Int) -> Bool {
        switch jobs[index].status {
        case .completed:
            jobs[index].status = .ready
            return true
        case .failed, .cancelled: jobs[index].status = .ready
        default: break
        }
        return false
    }

    private func refreshOutputNames() {
        guard !isEncoding else { return }
        var requests: [(id: UUID, name: OutputFileName)] = []
        var errors: [UUID: String] = [:]
        for job in jobs where job.status.needsOutputName {
            do {
                let name = try OutputFileName(custom: job.customOutputName, defaultStem: job.defaultOutputStem(for: look))
                requests.append((job.id, name))
            } catch {
                errors[job.id] = error.localizedDescription
            }
        }
        outputNameErrors = errors
        outputDirectoryError = nil
        do {
            outputFolder = try outputDirectory.map(OutputFolder.init)
            guard let folder = outputFolder else {
                plannedOutputs = Dictionary(uniqueKeysWithValues: requests.map {
                    ($0.id, PlannedOutput(name: $0.name, number: 1))
                })
                return
            }

            var plans: [UUID: PlannedOutput] = [:]
            var reserved: Set<String> = []
            var collisions: [(id: UUID, name: OutputFileName)] = []
            // Reserve available exact names before assigning numeric suffixes.
            for request in requests {
                let filename = request.name.filename()
                if try folder.isAvailable(filename, excluding: reserved) {
                    reserved.insert(folder.key(for: filename))
                    plans[request.id] = PlannedOutput(name: request.name, number: 1)
                } else {
                    collisions.append(request)
                }
            }
            for request in collisions {
                let plan = try folder.nextAvailable(request.name, excluding: reserved)
                reserved.insert(folder.key(for: plan.filename))
                plans[request.id] = plan
            }
            plannedOutputs = plans
        } catch {
            outputFolder = nil
            plannedOutputs = [:]
            outputDirectoryError = error.localizedDescription
        }
    }

    private func watchOutputDirectory(_ url: URL) {
        outputWatcher?.cancel()
        outputWatcher = nil
        let descriptor = open(url.path, O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return }
        let watcher = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .revoke], queue: .main
        )
        watcher.setEventHandler { [weak self] in
            Task { @MainActor in
                guard let self, self.outputDirectory == url else { return }
                self.refreshOutputNames()
            }
        }
        watcher.setCancelHandler { close(descriptor) }
        outputWatcher = watcher
        watcher.resume()
    }

    private func readLUT(_ url: URL) async throws -> CubeLUT {
        try await Task.detached(priority: .userInitiated) { try CubeLUT(url: url) }.value
    }

    private func refreshPreview(clear: Bool = false) {
        let previous = previewTask
        previous?.cancel()
        if clear { preview = nil }
        previewError = nil
        guard !isEncoding, let job = selected, let info = job.info,
              let selection = luts[look], let tools else {
            previewLoading = false
            return
        }
        do {
            if cache == nil { cache = try FrameCache() }
        } catch {
            previewLoading = false
            previewError = error.localizedDescription
            return
        }
        guard let cache else { return }
        let time = sampleTime
        let denoise = settings.denoise
        let grade = comparison ? .neutral : job.grade
        previewLoading = true
        previewTask = Task { [weak self] in
            await previous?.value
            do {
                try await Task.sleep(for: .milliseconds(130))
                let frame = try await cache.frame(for: job, info: info, time: time, denoise: denoise, tools: tools)
                let preview = try await cache.render(frame, selection: selection, grade: grade, gamut: job.gamut, tools: tools)
                try Task.checkCancellation()
                self?.preview = preview
                self?.previewLoading = false
            } catch {
                if !Task.isCancelled {
                    self?.previewLoading = false
                    self?.previewError = error.localizedDescription
                }
                return
            }
            // Warm the other samples sequentially, keeping only this clip's frames.
            for sample in info.samples where sample != time {
                if Task.isCancelled { break }
                _ = try? await cache.frame(for: job, info: info, time: sample, denoise: denoise, tools: tools)
            }
        }
    }
}
