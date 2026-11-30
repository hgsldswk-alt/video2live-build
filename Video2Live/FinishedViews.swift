import AVFoundation
import CoreImage
import PhotosUI
import SwiftUI

struct DoneView: View {
    var model: AppModel
    @State private var playCount = 0

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "done.title", back: model.isBusy ? Optional<() -> Void>.none : Optional<() -> Void>.some({ model.backFromResult() })) { EmptyView() }
            ScrollContent {
                if let result = model.displayedResult {
                    resultCard(result)
                    StatusCard(model: model)
                    WallpaperGuide {
                        TextAction(title: L.t("wallpaper.more"), id: "done.guide") { model.page = .wallpaper }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { another; share(result) }
                        VStack(spacing: 8) { another; share(result) }
                    }
                }
            }
        }
    }

    private func resultCard(_ result: SavedLive) -> some View {
        Card(inset: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    GeometryReader { proxy in
                        if let live = model.live {
                            LiveSurface(live: live, playCount: playCount)
                        } else if let cover = UIImage(contentsOfFile: model.store.pair(result.id).photo.path) {
                            Image(uiImage: cover).resizable().scaledToFill()
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .clipped()
                        }
                    }
                    .frame(height: 149)
                    .background(Theme.ink)
                    Pill(text: String.localizedStringWithFormat(L.t("done.live-duration"), result.clip.duration.seconds), dark: true)
                        .padding(10)
                    if model.live != nil {
                        IconButton(symbol: "play.fill", label: L.t("done.play"), id: "done.play") { playCount += 1 }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .padding(8)
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    Token(symbol: "checkmark.circle", teal: true)
                    VStack(alignment: .leading, spacing: 3) {
                        Copy("done.saved").font(.headline)
                            .accessibilityIdentifier("done.saved")
                        Copy("done.press").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
                .padding(13)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
    }

    private var another: some View {
        ActionButton(title: L.t("done.another"), symbol: "video", id: "done.another", action: model.another)
            .disabled(model.isBusy)
    }

    private func share(_ result: SavedLive) -> some View {
        ActionButton(title: L.t("done.share"), symbol: "square.and.arrow.up", id: "done.share", secondary: true) {
            model.modal = .share(result.id)
        }
        .disabled(model.isBusy)
    }
}

struct WallpaperGuide<Footer: View>: View {
    @ViewBuilder var footer: Footer

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 9) {
                Label {
                    Copy("wallpaper.title").font(.headline)
                } icon: {
                    Image(systemName: "lock.open").foregroundStyle(Theme.action)
                }
                    .accessibilityIdentifier("done.wallpaper")
                ForEach(1...3, id: \.self) { index in
                    HStack(alignment: .top, spacing: 10) {
                        Text(verbatim: L.number(index)).font(.system(.caption, design: .rounded).bold())
                            .foregroundStyle(Theme.action)
                            .frame(width: 22, height: 22)
                            .background(Theme.peach, in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Copy("wallpaper.\(index)").font(.subheadline.weight(.semibold))
                            Copy("wallpaper.\(index).detail").font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                }
                Label { Copy("wallpaper.fallback") } icon: { Image(systemName: "info.circle") }
                    .font(.caption).foregroundStyle(Theme.muted)
                footer
            }
        }
    }
}

struct WallpaperView: View {
    var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "wallpaper.more", back: model.backFromWallpaper) { EmptyView() }
            ScrollContent {
                WallpaperGuide { EmptyView() }
                Card {
                    HStack(alignment: .top, spacing: 10) {
                        Token(symbol: "iphone", teal: true)
                        Copy("wallpaper.help").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
            }
        }
    }
}

private struct LiveSurface: UIViewRepresentable {
    let live: PHLivePhoto
    let playCount: Int

    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFit
        view.accessibilityIdentifier = "done.live"
        return view
    }

    func updateUIView(_ view: PHLivePhotoView, context: Context) {
        if view.livePhoto !== live { view.livePhoto = live }
        if context.coordinator.played != playCount {
            context.coordinator.played = playCount
            view.startPlayback(with: .full)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var played = 0 }
}

struct PendingCard: View {
    var model: AppModel
    let item: WorkItem

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label { Copy("pending.title").font(.headline) } icon: { Image(systemName: "clock.badge.questionmark") }
                Text(verbatim: item.name).font(.subheadline.weight(.semibold))
                Copy("pending.detail").font(.subheadline).foregroundStyle(Theme.muted)
                ActionButton(title: L.t("pending.saved"), symbol: "checkmark", id: "pending.saved.\(item.id)") {
                    model.resolve(item.id, saved: true)
                }
                ActionButton(title: L.t("pending.again"), symbol: "arrow.clockwise",
                             id: "pending.again.\(item.id)", secondary: true) { model.resolve(item.id, saved: false) }
            }
            .disabled(model.isBusy)
        }
        StatusCard(model: model)
    }
}

struct BatchView: View {
    var model: AppModel

    private var items: [WorkItem] { model.store.work?.items ?? [] }
    private var ready: [UUID] { items.filter { $0.clip != nil && $0.result == nil && !$0.pending }.map(\.id) }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "feature.batch", back: model.isBusy ? Optional<() -> Void>.none : Optional<() -> Void>.some({ model.home() })) { EmptyView() }
            ScrollContent {
                if !model.isBusy { StatusCard(model: model) }
                ForEach(items) { item in
                    if item.pending { PendingCard(model: model, item: item) }
                    else { row(item) }
                }
                if !ready.isEmpty {
                    let features = Feature.allCases.filter { feature in
                        items.contains { ready.contains($0.id) && model.trialFeatures($0).contains(feature) }
                    }
                    if !features.isEmpty {
                        Copy("purchase.charged-on-save").font(.caption.weight(.semibold))
                        Text(verbatim: features.map { L.t($0.title) }.formatted(.list(type: .and)))
                            .font(.caption).foregroundStyle(Theme.muted)
                    }
                    ActionButton(title: L.t("batch.save"), symbol: "square.and.arrow.down.on.square", id: "batch.save") {
                        model.save(ready, batch: true)
                    }
                    .disabled(model.isBusy)
                } else if items.contains(where: { $0.result != nil }) {
                    ActionButton(title: L.t("done.another"), symbol: "video", id: "batch.another", action: model.another)
                        .disabled(model.isBusy)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if model.isBusy { StatusCard(model: model).padding(.horizontal, 18).padding(.bottom, 6) }
            }
        }
    }

    private func row(_ item: WorkItem) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Token(symbol: item.result == nil ? "film" : "checkmark.circle", teal: item.result != nil)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if let clip = item.clip {
                            Text(verbatim: L.seconds(clip.duration.seconds)).font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    Spacer()
                    if let result = item.result {
                        TextAction(title: L.t("done.saved"), id: "batch.saved.\(item.id)") {
                            model.showResult(result, from: .batch)
                        }
                    } else if item.clip != nil {
                        TextAction(title: L.t("edit.title"), id: "batch.edit.\(item.id)") {
                            model.openEditor(item.id, from: .batch)
                        }
                    }
                }
                if let issue = item.issue, !model.isBusy {
                    StatusCard(model: model, issue: issue, retry: {
                        if item.clip != nil { model.save([item.id], batch: true) }
                        else { model.retryImport(item.id) }
                    })
                } else if item.clip == nil {
                    TextAction(title: L.t("common.retry"), id: "batch.import.\(item.id)") {
                        model.retryImport(item.id)
                    }
                }
            }
            .disabled(model.isBusy)
        }
    }
}

struct ShareMenu: View {
    var model: AppModel
    let id: UUID
    @State private var preparing = false
    @State private var notice: String?
    @State private var movieTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "done.share", back: { model.closeModal() }) { EmptyView() }
            ScrollContent {
                Copy("share.compatibility").font(.subheadline).foregroundStyle(Theme.muted)
                if model.live != nil {
                    ActionButton(title: L.t("share.live"), symbol: "livephoto", id: "share.live", action: shareLive)
                }
                if FileManager.default.fileExists(atPath: model.store.pair(id).movie.path) {
                    ActionButton(title: L.t("share.video"), symbol: "film", id: "share.video", secondary: true, action: shareVideo)
                        .disabled(preparing)
                } else {
                    Copy("share.unavailable").font(.caption).foregroundStyle(Theme.muted)
                }
                ActionButton(title: L.t("share.still"), symbol: "photo", id: "share.still", secondary: true) {
                    model.share(SharePayload(items: [model.store.pair(id).photo, ShareArtwork.caption]))
                }
                ActionButton(title: L.t("share.card"), symbol: "rectangle", id: "share.card", secondary: true) {
                    model.share(SharePayload(items: ShareArtwork.items(milestone: false)))
                }
                if let result = model.displayedResult {
                    ActionButton(title: L.t("share.code"), symbol: "doc.on.doc", id: "share.code", secondary: true) {
                        UIPasteboard.general.string = Preset(clip: result.clip).code
                        notice = "share.copied"
                    }
                }
                if preparing { ProgressView() }
                if let notice { Copy(notice).font(.footnote).accessibilityIdentifier("share.notice") }
            }
        }
        .background(Theme.paper)
        .onDisappear { movieTask?.cancel() }
    }

    private func shareLive() {
        guard let live = model.live else { return }
        let surface = PHLivePhotoView()
        surface.livePhoto = live
        if let providers = surface.activityItemsConfiguration?.itemProvidersForActivityItemsConfiguration,
           !providers.isEmpty {
            model.share(SharePayload(providers: providers, liveSource: surface))
        } else {
            notice = "share.unavailable"
        }
    }

    private func shareVideo() {
        preparing = true
        notice = nil
        let input = model.store.pair(id).movie
        movieTask = Task {
            defer { preparing = false }
            do {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Video2LiveShare", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let output = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
                do {
                    try await exportVideo(input, to: output)
                    try Task.checkCancellation()
                    model.share(SharePayload(items: [output, ShareArtwork.caption], cleanup: output))
                } catch {
                    try? FileManager.default.removeItem(at: output)
                    throw error
                }
            } catch { if !Task.isCancelled { notice = "error.encode" } }
        }
    }

    private func exportVideo(_ input: URL, to file: URL) async throws {
        let source = AVURLAsset(url: input)
        let composition = AVMutableComposition()
        let range = CMTimeRange(start: .zero, duration: try await source.load(.duration))
        for type in [AVMediaType.video, .audio] {
            if let original = try await source.loadTracks(withMediaType: type).first,
               let track = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) {
                let intersection = CMTimeRangeGetIntersection(range, otherRange: try await original.load(.timeRange))
                if intersection.duration > .zero { try track.insertTimeRange(intersection, of: original, at: intersection.start) }
            }
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough),
              session.supportedFileTypes.contains(.mp4) else { throw Issue.encode }
        session.outputURL = file
        session.outputFileType = .mp4
        await withTaskCancellationHandler {
            await session.export()
        } onCancel: { session.cancelExport() }
        guard session.status == .completed else { throw session.error ?? Issue.encode }
    }
}

struct ActivitySheet: UIViewControllerRepresentable {
    let payload: SharePayload

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller: UIActivityViewController
        if payload.providers.isEmpty {
            controller = UIActivityViewController(activityItems: payload.items, applicationActivities: nil)
        } else {
            let text = NSItemProvider(object: ShareArtwork.caption as NSString)
            let config = UIActivityItemsConfiguration(itemProviders: payload.providers + [text])
            controller = UIActivityViewController(activityItemsConfiguration: config)
        }
        controller.completionWithItemsHandler = { _, _, _, _ in
            if let url = payload.cleanup { try? FileManager.default.removeItem(at: url) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

@MainActor
enum ShareArtwork {
    static var caption: String {
        [L.t("share.caption"), L.t("share.tag"), Launch.storeURL?.absoluteString].compactMap { $0 }.joined(separator: "\n")
    }

    static func items(milestone: Bool) -> [Any] {
        let view = artwork(milestone: milestone)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        if let image = renderer.uiImage { return [image, caption] }
        return [caption]
    }

    private static func artwork(milestone: Bool) -> some View {
        VStack(spacing: 12) {
            Image("HeroArtwork").resizable().scaledToFit().frame(height: 152)
            Copy(milestone ? "milestone.title" : "home.hero").font(.title2.bold())
            Copy("app.title").font(.subheadline).foregroundStyle(Theme.muted)
            if let url = Launch.storeURL, let qr = qrImage(url) {
                Image(uiImage: qr).interpolation(.none).resizable().frame(width: 76, height: 76)
                    .padding(6).background(.white)
            }
        }
        .multilineTextAlignment(.center)
        .padding(20)
        .frame(width: 320)
        .foregroundStyle(Theme.ink)
        .background(Theme.hero)
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.coral.opacity(0.65), lineWidth: 2) }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .padding(12)
        .background(Theme.paper)
    }

    private static func qrImage(_ url: URL) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(url.absoluteString.utf8), forKey: "inputMessage")
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
