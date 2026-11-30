import StoreKit
import SwiftUI

struct Paywall: View {
    var model: AppModel
    let feature: Feature?
    let first: Bool

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "purchase.title") {
                IconButton(symbol: "xmark", label: L.t("common.close"), id: "paywall.close") {
                    model.closeModal()
                }
                .disabled(model.purchases.busy)
            }
            ScrollContent {
                Card(inset: 0) {
                    VStack(spacing: 9) {
                        Image("HeroArtwork").resizable().scaledToFit().frame(height: 105).accessibilityHidden(true)
                        Copy(feature?.title ?? "purchase.title").font(.title2.bold())
                            .accessibilityIdentifier("paywall.title")
                        Copy(feature?.detail ?? "purchase.tagline").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(16)
                    .background(Theme.hero)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                }
                Card {
                    VStack(alignment: .leading, spacing: 9) {
                        if let feature {
                            Pill(text: L.t(model.permits(feature, existing: model.paywallForExistingWork)
                                            ? "purchase.one" : "purchase.used"))
                        } else {
                            ForEach(Feature.allCases) { item in
                                HStack(spacing: 9) {
                                    Token(symbol: item.symbol, teal: item == .full || item == .batch)
                                    Copy(item.title).font(.subheadline.weight(.semibold))
                                }
                            }
                        }
                        Copy("purchase.free").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                if let message = model.purchases.message {
                    Copy(message).font(.footnote).foregroundStyle(Theme.action)
                        .accessibilityIdentifier("paywall.message")
                }
            }
            VStack(spacing: 4) {
                if model.purchases.pro {
                    if feature != nil {
                        ActionButton(title: L.t("purchase.use"), symbol: "checkmark", id: "paywall.use") {
                            model.closeModal(useFeature: true)
                        }
                    } else { Pill(text: L.t("purchase.unlocked")) }
                } else {
                    if let product = model.purchases.product {
                        let title = String.localizedStringWithFormat(L.t("purchase.price"), product.displayPrice)
                        ActionButton(title: title, symbol: "lock.open", id: "paywall.buy") {
                            Task { await model.purchases.buy() }
                        }
                        .disabled(model.purchases.busy)
                    } else if model.purchases.loading {
                        ProgressView().accessibilityLabel(Text(verbatim: L.t("purchase.loading")))
                    } else {
                        TextAction(title: L.t("purchase.reload"), id: "paywall.reload") {
                            Task { await model.purchases.load() }
                        }
                    }
                    if let feature, model.permits(feature, existing: model.paywallForExistingWork) {
                        TextAction(title: L.t("purchase.sample"), id: "paywall.sample") { model.closeModal(useFeature: true) }
                            .disabled(model.purchases.busy)
                    }
                }
                HStack {
                    TextAction(title: L.t(first ? "purchase.continue" : "common.close"), id: "paywall.done") {
                        model.closeModal()
                    }
                    Spacer(minLength: 5)
                    TextAction(title: L.t("purchase.restore"), id: "paywall.restore") {
                        Task { await model.purchases.restore() }
                    }
                }
                .disabled(model.purchases.busy)
                Link(destination: Launch.terms) {
                    Copy("purchase.terms").font(.caption).frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("paywall.terms")
            }
            .padding(.horizontal, 18).padding(.top, 6)
        }
        .background(Theme.paper.ignoresSafeArea())
        .task {
            model.purchases.message = nil
            if !Launch.seeded || Launch.storeKitTest { await model.purchases.load() }
        }
    }
}

struct SettingsView: View {
    var model: AppModel
    @State private var askClear = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "settings.title", back: model.home) { EmptyView() }
            ScrollContent {
                ActionButton(title: L.t("purchase.title"), symbol: "lock.open", id: "settings.pro") {
                    model.modal = .paywall(nil, first: false)
                }
                ActionButton(title: L.t("preset.title"), symbol: "text.badge.plus", id: "settings.preset", secondary: true) {
                    model.openPreset()
                }
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Copy("settings.history").font(.headline)
                        Copy("settings.history-note").font(.footnote).foregroundStyle(Theme.muted)
                        if askClear {
                            TextAction(title: L.t("settings.clear-confirm"), id: "settings.clear-confirm") {
                                model.clearHistory()
                                askClear = false
                            }
                            TextAction(title: L.t("common.cancel"), id: "settings.clear-cancel") { askClear = false }
                        } else {
                            TextAction(title: L.t("settings.clear"), id: "settings.clear") { askClear = true }
                                .disabled(model.store.recent.isEmpty)
                        }
                    }
                }
                StatusCard(model: model)
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
                let feedbackAddress: URLComponents? = {
                    var components = URLComponents(string: "mailto:2522855586@qq.com")
                    components?.queryItems = [URLQueryItem(name: "subject", value: "Video to Live Photo \(version) Feedback")]
                    return components
                }()
                if let feedbackAddress, let feedbackURL = feedbackAddress.url {
                    let email = feedbackAddress.path
                    Link(destination: feedbackURL) {
                        Card {
                            HStack(spacing: 10) {
                                Image(systemName: "envelope").accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(L.t("settings.feedback")).font(.subheadline.weight(.semibold))
                                    Text(email).font(.caption).foregroundStyle(Theme.muted)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.feedback")
                }
            }
        }
    }
}

struct PresetView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "preset.title", back: { model.page = .settings; model.issue = nil }) { EmptyView() }
            ScrollContent {
                Card {
                    VStack(alignment: .leading, spacing: 9) {
                        Copy("preset.about").font(.subheadline)
                        TextField("LIVE1:O,3,1", text: $model.presetInput)
                            .textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.body, design: .monospaced))
                            .accessibilityLabel(Text(verbatim: L.t("preset.field")))
                            .accessibilityIdentifier("preset.input")
                            .onChange(of: model.presetInput) { _, _ in model.presetChanged() }
                        HStack {
                            TextAction(title: L.t("preset.paste"), id: "preset.paste") {
                                if let string = UIPasteboard.general.string {
                                    model.presetInput = string
                                }
                            }
                            Spacer()
                            TextAction(title: L.t("preset.preview"), id: "preset.preview", action: model.inspectPreset)
                        }
                    }
                }
                if let preset = model.presetPreview {
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            Copy("preset.preview").font(.headline)
                            presetInfo(preset)
                            if preset.aspect == .full {
                                Copy("preset.premium-note").font(.footnote).foregroundStyle(Theme.muted)
                            }
                            ActionButton(title: L.t("preset.apply"), symbol: "checkmark", id: "preset.apply",
                                         action: model.applyPreset)
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("preset.preview-card")
                    }
                }
                if let message = model.presetMessage {
                    Copy(message).font(.footnote).accessibilityIdentifier("preset.message")
                }
                if let current = model.store.preset {
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            Copy("preset.current").font(.headline)
                            presetInfo(current)
                            if current.aspect == .full && !model.permits(.full, existing: false) {
                                Copy("preset.premium-note").font(.footnote).foregroundStyle(Theme.muted)
                            }
                            TextAction(title: L.t("preset.reset"), id: "preset.reset", action: model.clearPreset)
                        }
                    }
                }
                StatusCard(model: model)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func presetInfo(_ preset: Preset) -> some View {
        HStack {
            Copy(preset.aspect == .full ? "feature.full" : "edit.original")
            Spacer()
            Text(verbatim: L.seconds(Double(preset.centiseconds) / 100))
            Spacer()
            Copy(preset.muted ? "edit.muted" : "edit.sound")
        }
        .font(.subheadline)
    }
}
