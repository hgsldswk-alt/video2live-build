import SwiftUI

enum Theme {
    static let coral = Color(red: 1, green: 122 / 255, blue: 89 / 255)
    static let action = Color(red: 194 / 255, green: 65 / 255, blue: 45 / 255)
    static let ink = Color(red: 34 / 255, green: 34 / 255, blue: 59 / 255)
    static let teal = Color(red: 91 / 255, green: 192 / 255, blue: 190 / 255)
    static let tealInk = Color(red: 28 / 255, green: 96 / 255, blue: 91 / 255)
    static let paper = Color(red: 250 / 255, green: 247 / 255, blue: 243 / 255)
    static let peach = Color(red: 1, green: 239 / 255, blue: 229 / 255)
    static let muted = Color(red: 92 / 255, green: 88 / 255, blue: 103 / 255)
    static let line = Color(red: 235 / 255, green: 226 / 255, blue: 219 / 255)
    static let hero = LinearGradient(colors: [peach, Color(red: 1, green: 248 / 255, blue: 238 / 255)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct Copy: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View { Text(verbatim: L.t(key)) }
}

struct Card<Content: View>: View {
    var inset: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: Theme.ink.opacity(0.07), radius: 12, x: 0, y: 4)
    }
}

struct Token: View {
    let symbol: String
    var teal = false
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 38, height: 38)
            .foregroundStyle(teal ? Theme.tealInk : Theme.action)
            .background(teal ? Theme.teal.opacity(0.22) : Theme.peach, in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}

struct Pill: View {
    let text: String
    var dark = false
    var body: some View {
        Text(verbatim: text)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 8).padding(.vertical, 5)
            .foregroundStyle(dark ? .white : Theme.tealInk)
            .background(dark ? Theme.ink.opacity(0.91) : Theme.teal.opacity(0.20), in: Capsule())
    }
}

struct ActionButton: View {
    let title: String
    let symbol: String
    let id: String
    var secondary = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Label {
                Text(verbatim: title).fixedSize(horizontal: false, vertical: true)
            } icon: { Image(systemName: symbol) }
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(secondary ? Theme.action : .white)
            .background(secondary ? Theme.peach : Theme.action, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.5)
        .accessibilityIdentifier(id)
    }
}

struct TextAction: View {
    let title: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 4)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.action)
        .accessibilityIdentifier(id)
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(.white, in: RoundedRectangle(cornerRadius: 13))
                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.line) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityIdentifier(id)
    }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    var back: (() -> Void)?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            if let back {
                IconButton(symbol: "chevron.backward", label: L.t("common.back"), id: "page.back", action: back)
            }
            Copy(title)
                .font(back == nil ? .title2.bold() : .headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("page.\(title)")
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 18).padding(.vertical, 6)
        .frame(minHeight: 52)
    }
}

struct StatusCard: View {
    var model: AppModel
    var issue: Issue?
    var retry: (() -> Void)?
    @Environment(\.openURL) private var openURL

    var body: some View {
        if model.isBusy {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    if let value = model.progress {
                        ProgressView(value: value) { Copy(model.operation.key) }
                            .tint(Theme.action)
                    } else {
                        HStack(spacing: 10) { ProgressView(); Copy(model.operation.key) }
                    }
                    if model.operation.cancellable {
                        TextAction(title: L.t("common.cancel"), id: "progress.cancel", action: model.cancel)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("progress.status")
            }
        } else if let problem = issue ?? model.issue {
            Card {
                VStack(alignment: .leading, spacing: 4) {
                    Label {
                        Copy("error.\(problem.rawValue)").font(.subheadline)
                    } icon: { Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.action) }
                    .accessibilityIdentifier("error.\(problem.rawValue)")
                    if problem == .permission, let url = URL(string: UIApplication.openSettingsURLString) {
                        TextAction(title: L.t("common.open-settings"), id: "permission.settings") { openURL(url) }
                    }
                    if let retry {
                        TextAction(title: L.t("common.retry"), id: "error.retry", action: retry)
                    }
                }
            }
        }
    }
}

struct ScrollContent<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 14)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
