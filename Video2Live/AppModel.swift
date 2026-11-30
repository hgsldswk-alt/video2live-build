import AVFoundation
import Foundation
import Observation
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers

enum Page: Equatable {
    case home, editor(UUID), batch, done(UUID), wallpaper, settings, preset
}

enum Modal: Identifiable {
    case picker(InputKind), paywall(Feature?, first: Bool), gifSource, share(UUID)
    case activity(SharePayload)

    var id: String {
        switch self {
        case .picker(let kind): "picker.\(kind.rawValue)"
        case .paywall: "paywall"
        case .gifSource: "gif-source"
        case .share: "share"
        case .activity(let payload): payload.id.uuidString
        }
    }
}

struct SharePayload: Identifiable {
    let id = UUID()
    var items: [Any] = []
    var providers: [NSItemProvider] = []
    var cleanup: URL?
    var liveSource: PHLivePhotoView?
}

enum Operation: Equatable {
    case idle, importing, making, authorizing, writing, opening
    var key: String {
        switch self {
        case .idle: ""
        case .importing: "progress.import"
        case .making: "progress.make"
        case .authorizing: "progress.authorize"
        case .writing: "progress.write"
        case .opening: "progress.open"
        }
    }
    var cancellable: Bool { self == .importing || self == .making || self == .opening }
}

@Observable @MainActor
final class AppModel {
    let store = WorkStore()
    let purchases = Purchases()
    var page = Page.home
    var modal: Modal?
    var filePicker = false
    var issue: Issue?
    var progress: Double?
    var operation = Operation.idle
    var presetInput = ""
    var presetPreview: Preset?
    var presetMessage: String?
    private(set) var live: PHLivePhoto?
    private(set) var movie: MovieSource?
    private(set) var displayedResult: SavedLive?
    private(set) var editorReturn = Page.home
    private(set) var resultReturn = Page.home
    private(set) var paywallForExistingWork = true
    private var sourceID: UUID?
    private var imports: [UUID: ImportSource] = [:]
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var serial = UUID()
    @ObservationIgnored private var queued: (@MainActor () -> Void)?
    @ObservationIgnored private var replacementID: UUID?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var reviewBlockedUntilDismissal = false

    private var defaults: UserDefaults {
        Launch.seeded ? UserDefaults(suiteName: "Video2LiveUITests")! : .standard
    }

    var screenRatio: CGFloat {
        let size = UIScreen.main.bounds.size
        return min(size.width, size.height) / max(1, max(size.width, size.height))
    }
    var isBusy: Bool { operation != .idle }
    var reviewReady: Bool {
        guard !Launch.seeded, page == .home, modal == nil, issue == nil, !filePicker,
              !isBusy, !reviewBlockedUntilDismissal else { return false }
        return store.usage.shouldReview(version: version)
    }
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }

    func markReviewed() -> Bool {
        guard reviewReady else { return false }
        do { try store.markReviewed(version); return true }
        catch { issue = Issue.classify(error, fallback: .journal); return false }
    }

    func start() async {
        guard !started else { return }
        started = true
        purchases.start()
        for name in ["Video2LiveShare", "Video2LivePreview"] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: folder)
        }
        Task { await purchases.refresh() }
        if Launch.seeded && Launch.reset { defaults.removePersistentDomain(forName: "Video2LiveUITests") }
        try? await Task.sleep(for: .milliseconds(220))
        guard page == .home, modal == nil else { return }
        if let initial = store.initialIssue { issue = initial; return }
        if Launch.forcePaywall {
            showFirstPaywall()
            return
        }
        if let work = store.work, work.items.contains(where: { $0.result == nil }) {
            if work.kind == .batch { page = .batch }
            else if let item = work.items.first {
                openEditor(item.id)
            }
            return
        }
        if store.work != nil { home() }
        if !Launch.skipPaywall && !defaults.bool(forKey: "seenFirstPaywall") {
            showFirstPaywall()
        } else if !Launch.stayHome {
            pick(.movie)
        }
    }

    private func showFirstPaywall() {
        defaults.set(true, forKey: "seenFirstPaywall")
        modal = .paywall(nil, first: true)
        if !Launch.stayHome { queued = { [weak self] in self?.pick(.movie) } }
    }

    func permits(_ feature: Feature, existing: Bool = true) -> Bool {
        let reserved = existing ? store.work?.reserved ?? [] : []
        return store.usage.permits(feature, pro: purchases.pro, reserved: reserved)
    }

    func request(_ feature: Feature, existing: Bool = true, apply: @escaping @MainActor () -> Void) {
        guard !isBusy else { return }
        if purchases.pro || (existing && store.work?.reserved.contains(feature) == true) {
            apply()
        } else {
            paywallForExistingWork = existing
            modal = .paywall(feature, first: false)
            featureAction = apply
        }
    }

    @ObservationIgnored private var featureAction: (@MainActor () -> Void)?

    func closeModal(useFeature: Bool = false) {
        if useFeature, let action = featureAction { queued = action }
        featureAction = nil
        modal = nil
    }

    func afterDismiss() {
        featureAction = nil
        replacementID = nil
        let action = queued
        queued = nil
        action?()
    }

    func pick(_ kind: InputKind) {
        guard !isBusy else { return }
        issue = nil
        if let work = store.work, let pending = work.items.first(where: \.pending) {
            if work.kind == .batch { page = .batch }
            else { openEditor(pending.id) }
            return
        }
        if kind == .gif { modal = .gifSource }
        else { modal = .picker(kind) }
    }

    func chooseGIFSource(files: Bool) {
        queued = { [weak self] in
            if files { self?.filePicker = true }
            else { self?.modal = .picker(.gif) }
        }
        closeModal()
    }

    func didPick(_ sources: [ImportSource], kind: InputKind) {
        let replacement = replacementID
        replacementID = nil
        let next: @MainActor () -> Void = { [weak self] in
            guard let self, let first = sources.first else { return }
            if let replacement, var old = item(replacement), old.result == nil, !old.pending {
                old.name = first.name
                old.clip = nil
                old.prepared = false
                old.issue = nil
                do {
                    try store.update(old)
                    store.removePair(replacement)
                    try? FileManager.default.removeItem(at: store.source(replacement))
                    imports[replacement] = first
                    runImport([replacement])
                } catch { issue = Issue.classify(error, fallback: .journal) }
            } else {
                begin(sources, kind: kind)
            }
        }
        if modal != nil {
            if !sources.isEmpty { queued = next }
            closeModal()
        } else if !sources.isEmpty {
            next()
        }
    }

    private func begin(_ sources: [ImportSource], kind: InputKind) {
        guard !isBusy, !sources.isEmpty else { return }
        if (kind == .gif && !permits(.gif, existing: false)) || (kind == .batch && !permits(.batch, existing: false)) {
            issue = .locked
            return
        }
        let selections = Array(sources.prefix(kind == .batch ? 10 : 1))
        let items = selections.map { WorkItem(name: $0.name) }
        do {
            try store.setWork(Work(kind: kind, items: items))
            store.clean()
        } catch { issue = Issue.classify(error, fallback: .journal); return }
        imports = Dictionary(uniqueKeysWithValues: zip(items.map(\.id), selections))
        live = nil
        movie = nil
        sourceID = nil
        displayedResult = nil
        page = kind == .batch ? .batch : .editor(items[0].id)
        editorReturn = .home
        runImport(items.map(\.id))
    }

    func item(_ id: UUID) -> WorkItem? { store.work?.items.first { $0.id == id } }
    func didChooseFile(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls): didPick(urls.map(ImportSource.file), kind: .gif)
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError { issue = Issue.classify(error, fallback: .input) }
        }
    }

    func retryImport(_ id: UUID) {
        let failed = item(id)?.issue
        if imports[id] != nil || (failed != .input && failed != .noVideo &&
           FileManager.default.fileExists(atPath: store.source(id).path)) ||
           (store.work?.kind == .gif && FileManager.default.fileExists(atPath: store.animated(id).path)) {
            runImport([id])
        } else {
            let kind = store.work?.kind ?? .movie
            if kind == .batch {
                replacementID = id
                modal = .picker(.movie)
            } else { pick(kind) }
        }
    }

    private func runImport(_ ids: [UUID]) {
        let token = beginJob(.importing)
        job = Task { [weak self] in
            guard let self else { return }
            defer { finishJob(token) }
            for id in ids {
                guard !Task.isCancelled, var item = item(id), item.result == nil, !item.pending else { continue }
                do {
                    let gif = store.work?.kind == .gif
                    let sourceURL = store.source(id)
                    try store.prepare(id)
                    let exists = FileManager.default.fileExists(atPath: sourceURL.path)
                    if !exists {
                        let input = imports[id]
                        let destination = gif ? store.animated(id) : sourceURL
                        let report = reporter(token)
                        let seed: CGImage?
                        if case .seed? = input { seed = UIImage(named: "Sunset")?.cgImage }
                        else { seed = nil }
                        try await background {
                            do {
                                if !FileManager.default.fileExists(atPath: destination.path) {
                                    switch input {
                                    case .photos(let provider)?:
                                        try await Transfer.fetch(provider, type: gif ? .image : .movie, to: destination,
                                                                 progress: report)
                                    case .file(let url)?: try await Transfer.copy(url, to: destination)
                                    case .seed?:
                                        #if DEBUG
                                        guard let seed, !gif else { throw Issue.input }
                                        try await AnimatedInput.writeSeed(seed, to: sourceURL)
                                        #else
                                        throw Issue.input
                                        #endif
                                    case nil: throw Issue.input
                                    }
                                }
                                if gif { try await AnimatedInput.writeGIF(destination, to: sourceURL) }
                                try Task.checkCancellation()
                            } catch {
                                if !exists { try? FileManager.default.removeItem(at: sourceURL) }
                                throw error
                            }
                        }
                    }
                    let source = try await background { try await MovieSource.open(sourceURL) }
                    try Task.checkCancellation()
                    let preset = store.preset
                    var clip = item.clip ?? Clip(length: source.range.duration, preset: preset)
                    if clip.aspect == .full && !permits(.full) { clip.aspect = .original }
                    item.clip = clip
                    item.issue = nil
                    try store.update(item)
                    imports.removeValue(forKey: id)
                    if page == .editor(id) {
                        movie = source
                        sourceID = id
                    }
                } catch is CancellationError {
                    if item.clip == nil { item.issue = .interrupted; try? store.update(item) }
                    break
                } catch {
                    item.issue = Issue.classify(error, fallback: .input)
                    if item.issue == .input || item.issue == .noVideo {
                        try? FileManager.default.removeItem(at: store.source(id))
                        try? FileManager.default.removeItem(at: store.animated(id))
                        imports.removeValue(forKey: id)
                    }
                    try? store.update(item)
                }
            }
        }
    }

    func openEditor(_ id: UUID, from origin: Page = .home) {
        guard !isBusy, let item = item(id), item.result == nil else { return }
        issue = nil
        page = .editor(id)
        editorReturn = origin
        guard !item.pending else { return }
        if item.clip == nil || sourceID != id {
            movie = nil
            sourceID = nil
            if item.clip != nil { runImport([id]) }
        }
    }

    func updateClip(_ id: UUID, _ clip: Clip) {
        guard !isBusy, var item = item(id), !item.pending, item.clip != clip else { return }
        if item.prepared {
            item.prepared = false
            item.charge = []
        }
        item.clip = clip
        item.issue = nil
        do {
            try store.update(item)
            store.removePair(id)
            issue = nil
        } catch { issue = Issue.classify(error, fallback: .journal) }
    }

    func trialFeatures(_ item: WorkItem) -> [Feature] {
        guard !purchases.pro else { return [] }
        return Feature.allCases.filter { features(for: item).contains($0) && !store.usage.redeemed.contains($0) }
    }

    private func features(for item: WorkItem) -> Set<Feature> {
        var features = item.clip?.features ?? []
        if store.work?.kind == .gif { features.insert(.gif) }
        if store.work?.kind == .batch { features.insert(.batch) }
        return features
    }

    func save(_ ids: [UUID], batch: Bool = false) {
        guard !isBusy, !ids.isEmpty else { return }
        let token = beginJob(.making)
        let ratio = screenRatio
        job = Task { [weak self] in
            guard let self else { return }
            defer { finishJob(token) }
            for id in ids {
                guard !Task.isCancelled, var item = item(id), let clip = item.clip,
                      item.result == nil, !item.pending else { continue }
                operation = .making
                progress = nil
                do {
                    let required = features(for: item)
                    guard required.allSatisfy({ permits($0) }) else { throw Issue.locked }
                    let pair = store.pair(id)
                    let sourceURL = store.source(id)
                    if !item.prepared || !FileManager.default.fileExists(atPath: pair.photo.path) ||
                        !FileManager.default.fileExists(atPath: pair.movie.path) {
                        let report = reporter(token)
                        store.removePair(id)
                        try await background {
                            let source = try await MovieSource.open(sourceURL)
                            try await LivePhotoPipeline.make(source: source, clip: clip, ratio: ratio, pair: pair,
                                                             id: id, progress: { report($0) })
                        }
                    }
                    let verified = try await PhotoLibrary.validate(pair)
                    try Task.checkCancellation()
                    item.prepared = true
                    item.issue = nil
                    item.charge = purchases.pro ? [] : required.subtracting(store.usage.redeemed)
                    try store.update(item)
                    operation = .authorizing
                    progress = nil
                    try await PhotoLibrary.authorize()
                    try Task.checkCancellation()
                    item.pending = true
                    try store.update(item)
                    operation = .writing
                    do { try await PhotoLibrary.save(pair) }
                    catch {
                        item.pending = false
                        try store.update(item)
                        throw Issue.classify(error, fallback: .write)
                    }
                    let result = try store.record(item)
                    live = verified
                    if batch {
                        page = .batch
                    } else {
                        displayedResult = result
                        resultReturn = .home
                        page = .done(result.id)
                    }
                } catch is CancellationError {
                    if !item.prepared { store.removePair(id) }
                    break
                } catch {
                    if !item.prepared { store.removePair(id) }
                    if var current = self.item(id) {
                        current.issue = current.pending ? .interrupted : Issue.classify(error, fallback: .encode)
                        do { try store.update(current) }
                        catch { issue = Issue.classify(error, fallback: .journal) }
                        if current.pending || current.issue == .permission || current.issue == .storage { break }
                    }
                }
            }
        }
    }

    func resolve(_ id: UUID, saved: Bool) {
        guard !isBusy, var item = item(id), item.pending else { return }
        do {
            if saved {
                let result = try store.record(item)
                if store.work?.kind != .batch { showResult(result) }
            } else {
                item.pending = false
                item.issue = nil
                try store.update(item)
                save([id], batch: store.work?.kind == .batch)
            }
        } catch { issue = Issue.classify(error, fallback: .journal) }
    }

    func showResult(_ result: SavedLive, from origin: Page = .home) {
        guard !isBusy else { return }
        movie = nil
        sourceID = nil
        live = nil
        displayedResult = result
        resultReturn = origin
        page = .done(result.id)
        let pair = store.pair(result.id)
        guard FileManager.default.fileExists(atPath: pair.movie.path) else { return }
        let token = beginJob(.opening)
        job = Task { [weak self] in
            guard let self else { return }
            defer { finishJob(token) }
            live = try? await PhotoLibrary.validate(pair)
        }
    }

    func home() {
        guard !isBusy else { return }
        page = .home
        issue = nil
        movie = nil
        live = nil
        sourceID = nil
        displayedResult = nil
        if let work = store.work, work.items.allSatisfy({ $0.result != nil }) {
            do { try store.setWork(nil); store.clean() }
            catch { issue = Issue.classify(error, fallback: .journal) }
        }
    }

    func backFromEditor() {
        guard !isBusy else { return }
        if editorReturn == .batch { page = .batch; issue = nil }
        else { home() }
    }

    func backFromResult() {
        if resultReturn == .batch && !isBusy { page = .batch }
        else { home() }
    }

    func backFromWallpaper() {
        if let displayedResult { page = .done(displayedResult.id) }
        else { home() }
    }

    func another() {
        home()
        pick(.movie)
    }

    func openPreset(_ code: String? = nil) {
        guard !isBusy else { return }
        if modal != nil {
            queued = { [weak self] in self?.openPreset(code) }
            closeModal()
            return
        }
        issue = nil
        presetMessage = nil
        presetInput = code ?? ""
        presetPreview = nil
        page = .preset
        if code != nil { inspectPreset() }
    }

    func incoming(_ url: URL) {
        guard url.scheme == "video2live", url.host == "preset",
              let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first(where: { $0.name == "code" })?.value else { return }
        openPreset(code)
    }

    func inspectPreset() {
        do { presetPreview = try Preset(code: presetInput); presetMessage = nil }
        catch { presetPreview = nil; presetMessage = "error.preset" }
    }

    func presetChanged() {
        if presetPreview?.code != (try? Preset(code: presetInput))?.code { presetPreview = nil }
    }

    func applyPreset() {
        guard let preset = presetPreview else { return }
        let action: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            do {
                try store.setPreset(preset)
                presetMessage = "preset.applied"
                presetPreview = nil
            } catch { issue = Issue.classify(error, fallback: .journal) }
        }
        if preset.aspect == .full { request(.full, existing: false, apply: action) }
        else { action() }
    }

    func clearHistory() {
        do { try store.clearHistory() }
        catch { issue = Issue.classify(error, fallback: .journal) }
    }

    func clearPreset() {
        do { try store.setPreset(nil); presetMessage = nil }
        catch { issue = Issue.classify(error, fallback: .journal) }
    }

    func cancel() { if operation.cancellable { job?.cancel() } }

    func share(_ payload: SharePayload) {
        reviewBlockedUntilDismissal = true
        if modal == nil { modal = .activity(payload) }
        else {
            queued = { [weak self] in self?.modal = .activity(payload) }
            closeModal()
        }
    }

    func activityFinished() { reviewBlockedUntilDismissal = false }

    private func beginJob(_ phase: Operation) -> UUID {
        serial = UUID()
        operation = phase
        issue = nil
        progress = nil
        return serial
    }

    private func finishJob(_ token: UUID) {
        guard serial == token else { return }
        serial = UUID()
        job = nil
        progress = nil
        operation = .idle
    }

    nonisolated private func reporter(_ token: UUID) -> @Sendable (Double?) -> Void {
        { [weak self] value in
            Task { @MainActor in
                guard let self, self.serial == token, self.operation.cancellable else { return }
                self.progress = value
            }
        }
    }

    private func background<T>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let task = Task.detached(priority: .userInitiated, operation: work)
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
    }
}
