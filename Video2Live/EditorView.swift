import AVFoundation
import SwiftUI

struct EditorView: View {
    var model: AppModel
    let id: UUID

    var body: some View {
        VStack(spacing: 0) {
            header
            editorContent
        }
    }

    private var header: PageHeader<EmptyView> {
        let back: (() -> Void)?
        if model.isBusy {
            back = nil
        } else {
            back = { () -> Void in model.backFromEditor() }
        }
        return PageHeader(title: "edit.title", back: back) { () -> EmptyView in
            EmptyView()
        }
    }

    @ViewBuilder
    private var editorContent: some View {
        if let item = model.item(id) {
            if item.pending {
                pendingContent(for: item)
            } else if let clip = item.clip, let source = model.movie {
                ClipControls(model: model, item: item, source: source, clip: clip)
            } else {
                importStatus(for: item)
            }
        }
    }

    private func pendingContent(for item: WorkItem) -> ScrollContent<PendingCard> {
        ScrollContent { () -> PendingCard in
            PendingCard(model: model, item: item)
        }
    }

    private func importStatus(for item: WorkItem) -> ScrollContent<StatusCard> {
        let issue: Issue? = item.issue ?? (model.isBusy ? nil : Issue.input)
        let retry: () -> Void = { () -> Void in model.retryImport(id) }
        return ScrollContent { () -> StatusCard in
            StatusCard(model: model, issue: issue, retry: retry)
        }
    }
}

private struct ClipControls: View {
    var model: AppModel
    let item: WorkItem
    let source: MovieSource
    @State var clip: Clip

    private var ratio: CGFloat { model.screenRatio }
    private var length: Int64 { Clip.ticks(source.range.duration) }
    private var overLimit: Bool { clip.end - clip.start > 180_000 && !clip.accelerated }

    var body: some View {
        editingContent
            .safeAreaInset(edge: .bottom, spacing: 0) { saveBar }
            .onChange(of: item.clip) { (_: Clip?, value: Clip?) -> Void in
                if let value { clip = value }
            }
    }

    private var editingContent: some View {
        ScrollContent {
            EditorPreview(source: source, clip: $clip, screenRatio: ratio,
                          commit: commit, disabled: model.isBusy)
            Timeline(source: source, clip: $clip, commit: commit, speed: speed)
                .disabled(model.isBusy)
            if source.isHDR {
                Label { Copy("edit.hdr") } icon: { Image(systemName: "sun.max") }
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            options.disabled(model.isBusy)
            if overLimit {
                Copy("error.tooLong").font(.footnote).foregroundStyle(Theme.action)
            } else if clip.frameCount < 2 {
                Copy("error.noVideo").font(.footnote).foregroundStyle(Theme.action)
            }
        }
    }

    private var saveBar: some View {
        let saveAction: () -> Void = save
        let retry: (() -> Void)? = item.issue == nil ? nil : saveAction
        return VStack(spacing: 5) {
            StatusCard(model: model, issue: item.issue, retry: retry)
            trialChargeNote
            ActionButton(title: L.t("edit.save"), symbol: "square.and.arrow.down", id: "edit.save", action: saveAction)
                .disabled(model.isBusy || overLimit || clip.frameCount < 2)
            Copy("edit.save-note").font(.caption2).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 4)
        .background(Theme.paper)
    }

    @ViewBuilder
    private var trialChargeNote: some View {
        let charges = model.trialFeatures(item)
        if !model.isBusy && !charges.isEmpty {
            let names = charges.map { (feature: Feature) -> String in L.t(feature.title) }
            VStack(alignment: .leading, spacing: 3) {
                Copy("purchase.charged-on-save").font(.caption.weight(.semibold))
                Text(verbatim: names.formatted(.list(type: .and)))
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 6) {
            Copy("edit.aspect").font(.headline)
            HStack(spacing: 5) {
                option("edit.original", symbol: "rectangle", active: clip.aspect == .original, id: "edit.original") {
                    change { $0.aspect = .original }
                }
                option("feature.full", symbol: "iphone", active: clip.aspect == .full, id: "edit.full",
                       lock: !model.purchases.pro) {
                    if clip.aspect != .full {
                        model.request(.full) { change { $0.aspect = .full } }
                    }
                }
            }
            .padding(4)
            .background(.white, in: RoundedRectangle(cornerRadius: 13))
            HStack(spacing: 6) {
                option(clip.effectiveMute ? "edit.muted" : "edit.sound", symbol: clip.effectiveMute ? "speaker.slash" : "speaker.wave.2",
                       active: clip.effectiveMute, id: "edit.mute") { change { $0.muted.toggle() } }
                    .disabled(clip.reversed)
                option("feature.reverse", symbol: "arrow.counterclockwise", active: clip.reversed, id: "edit.reverse",
                       lock: !model.purchases.pro && !clip.reversed) {
                    if clip.reversed { change { $0.reversed = false } }
                    else { model.request(.reverse) { change { $0.reversed = true } } }
                }
            }
            if clip.reversed { Copy("edit.reverse-muted").font(.caption).foregroundStyle(Theme.muted) }
            Copy("edit.look").font(.headline).padding(.top, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    lookChip(nil)
                    ForEach(Look.allCases) { lookChip($0) }
                }
                .padding(2)
            }
            if clip.aspect == .full { Copy("edit.pan").font(.caption).foregroundStyle(Theme.muted) }
        }
    }

    private func lookChip(_ look: Look?) -> some View {
        let active = clip.look == look
        return Button { change { $0.look = look } } label: {
            Text(L.t(look?.title ?? "look.none"))
                .font(.subheadline.weight(active ? .semibold : .regular))
                .foregroundStyle(active ? .white : Theme.ink)
                .padding(.horizontal, 13).frame(minHeight: 40)
                .background(active ? Theme.action : .white, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("edit.look." + (look?.rawValue ?? "none"))
    }

    private func option(_ title: String, symbol: String, active: Bool, id: String,
                        lock: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).accessibilityHidden(true)
                Copy(title)
                if lock { Image(systemName: "lock").font(.caption2).accessibilityHidden(true) }
            }
            .font(.caption.weight(.semibold)).multilineTextAlignment(.center)
            .padding(5)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(active ? Theme.action : Theme.ink)
            .background(active ? Theme.peach : .white, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func speed() {
        if clip.accelerated {
            change { $0.accelerated = false }
        } else {
            model.request(.speed) { change { $0.accelerated = true } }
        }
    }

    private func change(_ update: (inout Clip) -> Void) {
        var next = clip
        update(&next)
        clip = next
        commit()
    }

    private func commit() { model.updateClip(item.id, clip) }
    private func save() {
        commit()
        model.save([item.id], batch: model.editorReturn == .batch)
    }
}

private struct EditorPreview: View {
    let source: MovieSource
    @Binding var clip: Clip
    let screenRatio: CGFloat
    let commit: () -> Void
    let disabled: Bool
    @State private var cover: UIImage?
    @State private var player: AVPlayer?
    @State private var preparing = false
    @State private var playTask: Task<Void, Never>?
    @State private var file: URL?
    @State private var playbackIssue = false
    @State private var panStart: CGSize?

    var body: some View {
        ZStack(alignment: .center) {
            GeometryReader { proxy in
                let size = source.geometry(clip, screenRatio: screenRatio, maxSide: 800).0
                let scale = min(proxy.size.width / size.width, proxy.size.height / size.height)
                ZStack {
                    if let player { MoviePlayer(player: player).allowsHitTesting(false) }
                    else if let cover {
                        Image(uiImage: cover).resizable().scaledToFit().accessibilityHidden(true)
                    } else { Image(systemName: "film").foregroundStyle(.white) }
                }
                .frame(width: size.width * scale, height: size.height * scale)
                .clipped()
                .contentShape(Rectangle())
                .accessibilityIdentifier("edit.crop-preview")
                .gesture(DragGesture().onChanged { gesture in
                    guard clip.aspect == .full, !disabled, player == nil else { return }
                    let baseline = panStart ?? CGSize(width: CGFloat(clip.panX), height: CGFloat(clip.panY))
                    panStart = baseline
                    clip.panX = Double(min(1, max(-1, baseline.width - 2 * gesture.translation.width / proxy.size.width)))
                    clip.panY = Double(min(1, max(-1, baseline.height - 2 * gesture.translation.height / proxy.size.height)))
                }.onEnded { _ in if panStart != nil { panStart = nil; commit() } })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack {
                HStack {
                    Pill(text: L.t(player == nil ? "edit.cover" : "edit.playing"), dark: true)
                    Spacer()
                }
                Spacer()
                HStack {
                    if playbackIssue { Pill(text: L.t("error.encode"), dark: true) }
                    Spacer()
                    Pill(text: L.timecode(clip.sampledSourceCover.seconds), dark: true)
                        .accessibilityIdentifier("edit.cover-time")
                }
            }
            .padding(10)
            .allowsHitTesting(false)
            Button {
                if player != nil || preparing { stop() }
                else { play() }
            } label: {
                Group {
                    if preparing { ProgressView().tint(.white) }
                    else { Image(systemName: player == nil ? "play.fill" : "stop.fill") }
                }
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(.black.opacity(0.65), in: Circle())
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: L.t(player == nil ? "edit.play" : "edit.stop")))
            .accessibilityIdentifier("edit.play")
            .disabled(disabled)
        }
        .frame(height: clip.aspect == .full ? 217 : 151)
        .background(Theme.ink)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .task(id: clip) {
            stop()
            playbackIssue = false
            do {
                try await Task.sleep(for: .milliseconds(45))
                let (generator, time) = try await coverGenerator(clip)
                let (frame, _) = try await generator.image(at: time)
                try Task.checkCancellation()
                cover = UIImage(cgImage: LookRenderer.preview(frame, look: clip.look))
            } catch { }
        }
        .onChange(of: disabled) { _, value in if value { stop() } }
        .onDisappear(perform: stop)
    }

    private func coverGenerator(_ selection: Clip) async throws -> (AVAssetImageGenerator, CMTime) {
        var visual = selection
        visual.muted = true
        return (source.generator(clip: visual, screenRatio: screenRatio, maxSide: 720),
                source.range.start + visual.sampledSourceCover)
    }

    private func stop() {
        playTask?.cancel()
        playTask = nil
        player?.pause()
        player = nil
        preparing = false
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }

    private func play() {
        let selection = clip
        playbackIssue = false
        preparing = true
        playTask = Task {
            do {
                let item: AVPlayerItem
                if selection.reversed {
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Video2LivePreview")
                        .appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let pair = LivePair(folder: folder)
                    let worker = Task.detached(priority: .userInitiated) {
                        try await LivePhotoPipeline.make(source: source, clip: selection, ratio: screenRatio,
                                                         pair: pair, id: UUID(), maxSide: 720, progress: { _ in })
                    }
                    do {
                        try await withTaskCancellationHandler {
                            try await worker.value
                        } onCancel: { worker.cancel() }
                        try Task.checkCancellation()
                        file = folder
                    } catch {
                        try? FileManager.default.removeItem(at: folder)
                        throw error
                    }
                    item = AVPlayerItem(url: pair.movie)
                } else {
                    let plan = try await LivePhotoPipeline.plan(source, clip: selection, screenRatio: screenRatio, maxSide: 720)
                    item = AVPlayerItem(asset: plan.asset)
                    item.videoComposition = plan.composition
                    item.audioTimePitchAlgorithm = .spectral
                }
                try Task.checkCancellation()
                let preview = AVPlayer(playerItem: item)
                preview.isMuted = selection.effectiveMute
                preparing = false
                player = preview
                preview.play()
                for await _ in NotificationCenter.default.notifications(named: .AVPlayerItemDidPlayToEndTime, object: item) {
                    break
                }
                if !Task.isCancelled { stop() }
            } catch {
                if !Task.isCancelled {
                    stop()
                    playbackIssue = true
                }
            }
        }
    }
}

private struct MoviePlayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ view: Surface, context: Context) {
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
    }

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
