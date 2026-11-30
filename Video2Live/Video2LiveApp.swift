import StoreKit
import SwiftUI
import UniformTypeIdentifiers

@main @MainActor
struct Video2LiveApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .preferredColorScheme(.light)
                .tint(Theme.action)
        }
    }
}

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview

    var body: some View {
        Group {
            switch model.page {
            case .home: HomeView(model: model)
            case .editor(let id): EditorView(model: model, id: id).id(id)
            case .batch: BatchView(model: model)
            case .done: DoneView(model: model)
            case .wallpaper: WallpaperView(model: model)
            case .settings: SettingsView(model: model)
            case .preset: PresetView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Theme.ink)
        .background(Theme.paper.ignoresSafeArea())
        .sheet(item: $model.modal, onDismiss: model.afterDismiss) { route in modal(route) }
        .fileImporter(isPresented: $model.filePicker, allowedContentTypes: [.gif, .image], allowsMultipleSelection: false) {
            model.didChooseFile($0)
        }
        .onOpenURL(perform: model.incoming)
        .task { await model.start() }
        .task(id: model.reviewReady && scenePhase == .active) {
            guard model.reviewReady, scenePhase == .active else { return }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard scenePhase == .active, model.markReviewed() else { return }
            requestReview()
        }
    }

    @ViewBuilder private func modal(_ route: Modal) -> some View {
        switch route {
        case .picker(let kind):
            if Launch.seeded && kind != .gif {
                SeedPicker(kind: kind) { model.didPick($0, kind: kind) }
            } else {
                SystemPicker(kind: kind) { model.didPick($0.map(ImportSource.photos), kind: kind) }
                    .ignoresSafeArea()
            }
        case .paywall(let feature, let first):
            Paywall(model: model, feature: feature, first: first)
                .interactiveDismissDisabled(model.purchases.busy)
        case .gifSource:
            GIFSourceView(model: model).presentationDetents([.medium, .large])
        case .share(let id):
            ShareMenu(model: model, id: id).presentationDetents([.large])
        case .activity(let payload):
            ActivitySheet(payload: payload)
                .onDisappear { model.activityFinished() }
        }
    }
}

struct SeedPicker: View {
    let kind: InputKind
    let finish: ([ImportSource]) -> Void

    var body: some View {
        VStack(spacing: 12) {
            PageHeader(title: "home.select", back: { finish([]) }) { EmptyView() }
            ActionButton(title: L.t("seed.name"), symbol: "film", id: "seed.movie") {
                finish(kind == .batch ? [.seed, .seed] : [.seed])
            }
            .padding(.horizontal, 18)
            Spacer()
        }
        .background(Theme.paper.ignoresSafeArea())
    }
}

struct GIFSourceView: View {
    var model: AppModel
    var body: some View {
        VStack(spacing: 12) {
            PageHeader(title: "feature.gif", back: { model.closeModal() }) { EmptyView() }
            ActionButton(title: L.t("source.photos"), symbol: "photo", id: "gif.photos") {
                model.chooseGIFSource(files: false)
            }
            ActionButton(title: L.t("source.files"), symbol: "folder", id: "gif.files", secondary: true) {
                model.chooseGIFSource(files: true)
            }
            Spacer()
        }
        .padding(18)
        .padding(.top, 10)
        .background(Theme.paper.ignoresSafeArea())
    }
}
