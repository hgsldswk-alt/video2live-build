import SwiftUI

struct HomeView: View {
    var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "app.title") {
                IconButton(symbol: "ellipsis", label: L.t("settings.title"), id: "home.settings") {
                    model.issue = nil
                    model.page = .settings
                }
            }
            ScrollContent {
                hero
                ActionButton(title: L.t("home.select"), symbol: "video", id: "home.select") { model.pick(.movie) }
                HStack(spacing: 10) {
                    tile(.gif, kind: .gif)
                    tile(.batch, kind: .batch)
                }
                StatusCard(model: model)
                if let work = model.store.work, work.items.contains(where: { $0.result == nil }) {
                    TextAction(title: L.t("home.resume"), id: "home.resume") {
                        if work.kind == .batch { model.page = .batch }
                        else if let item = work.items.first { model.openEditor(item.id) }
                    }
                }
                recent
                if model.store.usage.milestone { milestone }
            }
        }
    }

    private var hero: some View {
        Card(inset: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Image("HeroArtwork")
                    .resizable().scaledToFit()
                    .frame(height: 166)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity)
                    .background(Theme.hero)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Copy("home.hero").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Copy("home.tagline").font(.subheadline).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 15).padding(.vertical, 12)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
    }

    private func tile(_ feature: Feature, kind: InputKind) -> some View {
        Button {
            model.request(feature, existing: false) { model.pick(kind) }
        } label: {
            Card(inset: 9) {
                HStack(spacing: 8) {
                    Token(symbol: feature.symbol, teal: feature == .batch)
                    Copy(feature.title).font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.\(feature.rawValue)")
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 7) {
            Copy("home.recent").font(.headline).foregroundStyle(Theme.muted)
            Card(inset: 10) {
                if model.store.recent.isEmpty {
                    empty
                } else {
                    VStack(spacing: 1) {
                        ForEach(model.store.recent) { result in
                            Button { model.showResult(result) } label: {
                                HStack(spacing: 10) {
                                    if let cover = UIImage(contentsOfFile: model.store.pair(result.id).photo.path) {
                                        Image(uiImage: cover).resizable().scaledToFill().frame(width: 38, height: 38)
                                            .clipShape(RoundedRectangle(cornerRadius: 9)).accessibilityHidden(true)
                                    } else { Token(symbol: "livephoto", teal: true) }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(verbatim: result.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        Text(result.date, style: .date).font(.caption2).foregroundStyle(Theme.muted)
                                        Text(verbatim: L.seconds(result.clip.duration.seconds))
                                            .font(.caption2).foregroundStyle(Theme.muted)
                                    }
                                    Spacer(minLength: 4)
                                    Pill(text: L.t("done.saved"))
                                }
                                .frame(minHeight: 48)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("history.\(result.id)")
                            if result.id != model.store.recent.last?.id { Divider().overlay(Theme.line) }
                        }
                    }
                }
            }
        }
    }

    private var empty: some View {
        HStack(spacing: 9) {
            ZStack {
                Image(systemName: "rectangle.stack").foregroundStyle(Theme.coral).offset(x: -10, y: 7)
                Image(systemName: "film").foregroundStyle(Theme.tealInk).offset(x: 8, y: -5)
                Image(systemName: "livephoto").foregroundStyle(Theme.action).offset(x: -8, y: -10)
            }
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 50, height: 46)
            .accessibilityHidden(true)
            Copy("home.empty").font(.subheadline).foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 5)
    }

    private var milestone: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Token(symbol: "sparkles", teal: true)
                    Copy("milestone.title").font(.headline)
                }
                ActionButton(title: L.t("milestone.share"), symbol: "square.and.arrow.up",
                             id: "home.milestone", secondary: true) {
                    model.share(SharePayload(items: ShareArtwork.items(milestone: true)))
                }
            }
        }
    }
}
