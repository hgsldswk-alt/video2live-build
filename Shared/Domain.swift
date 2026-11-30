import AVFoundation
import Foundation

enum Feature: String, CaseIterable, Codable, Identifiable, Sendable {
    case full, speed, reverse, gif, batch
    var id: String { rawValue }
    var title: String { "feature.\(rawValue)" }
    var detail: String { "feature.\(rawValue).detail" }
    var symbol: String {
        switch self {
        case .full: "iphone"
        case .speed: "speedometer"
        case .reverse: "arrow.counterclockwise"
        case .gif: "photo.on.rectangle"
        case .batch: "square.stack"
        }
    }
}

enum Aspect: String, Codable, Sendable { case original = "O", full = "F" }

enum Look: String, Codable, CaseIterable, Identifiable, Sendable {
    case chrome, fade, instant, process, transfer, tonal, mono, noir
    var id: String { rawValue }
    var title: String { "look.\(rawValue)" }
    var filterName: String { "CIPhotoEffect" + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}
enum InputKind: String, Codable, Sendable { case movie, gif, batch }

enum Issue: String, LocalizedError, Codable, Sendable {
    case input, timeout, noVideo, tooLong, tooFast, storage, encode, identifiers
    case validation, permission, write, journal, preset, locked, interrupted
    var errorDescription: String? { L.t("error.\(rawValue)") }

    struct Diagnostic: LocalizedError, CustomStringConvertible {
        let issue: Issue
        let detail: String
        let underlying: Error?

        var description: String {
            var message = detail
            var cause = underlying.map { $0 as NSError }
            while let error = cause {
                message += " [\(error.domain) code=\(error.code): \(error.localizedDescription)]"
                cause = error.userInfo[NSUnderlyingErrorKey] as? NSError
            }
            return message
        }

        var errorDescription: String? { description }
    }

    func diagnostic(_ detail: String, underlying: Error? = nil) -> Diagnostic {
        Diagnostic(issue: self, detail: detail, underlying: underlying)
    }

    func diagnosing<T>(_ operation: String, _ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw diagnostic(operation, underlying: error)
        }
    }

    static func classify(_ problem: Error, fallback: Self) -> Self {
        if let issue = problem as? Self { return issue }
        if let diagnostic = problem as? Diagnostic {
            guard let underlying = diagnostic.underlying else { return diagnostic.issue }
            return classify(underlying, fallback: diagnostic.issue)
        }
        var cause: NSError? = problem as NSError
        while let current = cause {
            if (current.domain == NSCocoaErrorDomain && current.code == NSFileWriteOutOfSpaceError)
                || (current.domain == NSPOSIXErrorDomain && current.code == Int(ENOSPC)) { return .storage }
            cause = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return fallback
    }
}

struct Clip: Codable, Equatable, Sendable {
    static let scale: CMTimeScale = 60_000
    static let fps: CMTimeScale = 30
    static let frame = CMTime(value: 1, timescale: fps)
    var start: Int64
    var end: Int64
    var cover: Int64
    var aspect = Aspect.original
    var muted = false
    var reversed = false
    var accelerated = false
    var panX = 0.0
    var panY = 0.0
    var look: Look? = nil

    init(length: CMTime, preset: Preset? = nil) {
        start = 0
        end = min(Self.ticks(length), Int64((preset?.centiseconds ?? 300) * 600))
        cover = end / 2
        aspect = preset?.aspect ?? .original
        muted = preset?.muted ?? false
    }

    static func ticks(_ time: CMTime) -> Int64 {
        guard time.isNumeric else { return 0 }
        return CMTimeConvertScale(time, timescale: scale, method: .roundTowardZero).value
    }

    static func time(_ value: Int64) -> CMTime { CMTime(value: value, timescale: scale) }
    var sourceRange: CMTimeRange { CMTimeRange(start: Self.time(start), end: Self.time(end)) }
    var duration: CMTime { Self.time(accelerated ? min(end - start, 180_000) : end - start) }
    var rate: Double { Double(end - start) / Double(max(1, Self.ticks(duration))) }
    var effectiveMute: Bool { muted || reversed }
    var features: Set<Feature> {
        var features = Set<Feature>()
        if aspect == .full { features.insert(.full) }
        if accelerated && end - start > 180_000 { features.insert(.speed) }
        if reversed { features.insert(.reverse) }
        return features
    }

    func validate(length: CMTime) throws {
        guard start >= 0, end <= Self.ticks(length), end > start, cover >= start, cover < end else {
            throw Issue.noVideo
        }
        if end - start > 180_000 && !accelerated { throw Issue.tooLong }
        if end - start > 720_000 { throw Issue.tooFast }
    }

    var frameCount: Int { Int((Self.ticks(duration) + 1_999) / 2_000) }
    var forwardCoverFrame: Int {
        let position = Double(cover - start) / max(1, rate) / 2_000
        return min(max(0, Int(position.rounded())), max(0, frameCount - 1))
    }
    var outputCoverFrame: Int { reversed ? frameCount - 1 - forwardCoverFrame : forwardCoverFrame }
    var stillTime: CMTime { CMTime(value: Int64(outputCoverFrame), timescale: Self.fps) }
    var sampledSourceCover: CMTime {
        let sample = start + Int64((Double(forwardCoverFrame * 2_000) * rate).rounded())
        return Self.time(min(end - 1, max(start, sample)))
    }

    mutating func setStart(_ position: Int64, length: Int64) {
        let minimum = min(2_001, length)
        start = max(0, min(position, end - minimum))
        if end - start > 720_000 { start = end - 720_000 }
        clampCover()
    }

    mutating func setEnd(_ position: Int64, length: Int64) {
        let minimum = min(2_001, length)
        end = min(length, max(start + minimum, min(position, start + 720_000)))
        clampCover()
    }

    mutating func setCover(_ position: Int64) {
        cover = min(end - 1, max(start, position))
    }

    mutating func clampCover() { setCover(cover) }
}

struct Preset: Codable, Equatable, Sendable {
    let aspect: Aspect
    let centiseconds: Int
    let muted: Bool

    init(clip: Clip) {
        aspect = clip.aspect
        centiseconds = min(300, max(1, Int((clip.duration.seconds * 100).rounded())))
        muted = clip.effectiveMute
    }

    init(code: String) throws {
        let token = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.utf8.count <= 64, token.hasPrefix("LIVE1:") else { throw Issue.preset }
        let fields = token.dropFirst(6).split(separator: ",", omittingEmptySubsequences: false)
        guard fields.count == 3, let aspect = Aspect(rawValue: String(fields[0])),
              fields[2] == "0" || fields[2] == "1" else { throw Issue.preset }
        let digits = fields[1].split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(digits.count), digits[0].utf8.count == 1,
              digits.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              digits.count == 1 || (1...2).contains(digits[1].utf8.count),
              let seconds = Int(digits[0]) else { throw Issue.preset }
        let fraction = digits.count == 2 ? (Int(digits[1]) ?? 0) * (digits[1].count == 1 ? 10 : 1) : 0
        let value = seconds * 100 + fraction
        guard (1...300).contains(value) else { throw Issue.preset }
        self.aspect = aspect
        centiseconds = value
        muted = fields[2] == "1"
    }

    var code: String {
        let duration = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), Double(centiseconds) / 100)
        return "LIVE1:\(aspect.rawValue),\(duration),\(muted ? 1 : 0)"
    }
}

struct Usage: Codable, Sendable {
    private(set) var count = 0
    private(set) var firstDay: Date?
    private(set) var multipleDays = false
    private(set) var redeemed = Set<Feature>()
    private(set) var milestone = false
    private(set) var reviewedVersions = Set<String>()

    mutating func record(date: Date, features: Set<Feature>, calendar: Calendar = .current) {
        count += 1
        if let firstDay {
            multipleDays = multipleDays || !calendar.isDate(firstDay, inSameDayAs: date)
        } else { firstDay = date }
        redeemed.formUnion(features)
        if count == 10 { milestone = true }
    }

    func permits(_ feature: Feature, pro: Bool, reserved: Set<Feature> = []) -> Bool {
        pro || reserved.contains(feature) || !redeemed.contains(feature)
    }

    func shouldReview(version: String) -> Bool {
        count >= 2 && multipleDays && !reviewedVersions.contains(version)
    }

    mutating func markReviewed(version: String) { reviewedVersions.insert(version) }
}

enum L {
    static func t(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: key, table: nil) }
    static func seconds(_ seconds: Double) -> String {
        String.localizedStringWithFormat(t("format.seconds"), seconds)
    }
    static func number(_ value: Int) -> String { value.formatted() }
    static func timecode(_ seconds: Double) -> String {
        let value = max(0, Int((seconds * 100).rounded()))
        return "\(value / 6000):" + String(format: "%02d.%02d", (value / 100) % 60, value % 100)
    }
}

enum Launch {
    static let arguments = ProcessInfo.processInfo.arguments
    #if DEBUG
    static let seeded = arguments.contains("-seed")
    static let skipPaywall = arguments.contains("-skip-first-paywall")
    static let forcePaywall = arguments.contains("-first-paywall")
    static let stayHome = arguments.contains("-home")
    static let reset = arguments.contains("-reset")
    static let storeKitTest = arguments.contains("-storekit-test")
    #else
    static let seeded = false
    static let skipPaywall = false
    static let forcePaywall = false
    static let stayHome = false
    static let reset = false
    static let storeKitTest = false
    #endif

    static var storeURL: URL? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "APP_STORE_ID") as? String,
              !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return URL(string: "https://apps.apple.com/app/id\(id)")
    }

    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
}
