import AVFoundation
import SwiftUI

struct Timeline: View {
    let source: MovieSource
    @Binding var clip: Clip
    let commit: () -> Void
    let speed: () -> Void
    @State private var images: [UIImage?] = Array(repeating: nil, count: 8)
    @State private var windowStart: Int64 = 0
    private var length: Int64 { Clip.ticks(source.range.duration) }
    private var span: Int64 { min(720_000, length) }
    private var offsetLimit: Int64 { max(0, length - span) }

    private enum Mark: String, CaseIterable {
        case start, end, cover
        func time(_ clip: Clip) -> Int64 {
            switch self {
            case .start: clip.start
            case .end: clip.end
            case .cover: clip.cover
            }
        }
    }

    var body: some View {
        Card(inset: 12) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Copy("edit.choose").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 5)
                    Pill(text: L.seconds(clip.duration.seconds))
                        .accessibilityIdentifier("edit.duration")
                }
                ruler
                HStack {
                    Text(verbatim: L.timecode(Clip.time(windowStart).seconds))
                    Spacer()
                    Text(verbatim: L.timecode(Clip.time(clip.start).seconds))
                    Spacer()
                    Text(verbatim: L.timecode(Clip.time(clip.end).seconds))
                    Spacer()
                    Text(verbatim: L.timecode(Clip.time(windowStart + span).seconds))
                }
                .font(.caption2.monospacedDigit()).foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
                if offsetLimit > 0 {
                    Slider(value: Binding(get: { Double(windowStart) }, set: moveWindow), in: 0...Double(offsetLimit),
                           onEditingChanged: { active in if !active { commit() } }) {
                        Copy("edit.range")
                    }
                    .accessibilityIdentifier("timeline.range")
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { spacerHint; Spacer(minLength: 2); speedControl }
                    VStack(alignment: .leading, spacing: 0) { spacerHint; speedControl }
                }
                if clip.accelerated {
                    Text(verbatim: String.localizedStringWithFormat(L.t("edit.rate"), clip.rate, clip.duration.seconds))
                        .font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.tealInk)
                        .accessibilityIdentifier("edit.rate")
                }
            }
        }
        .onAppear { windowStart = min(offsetLimit, clip.start) }
        .task(id: windowStart) {
            do {
                try await Task.sleep(for: .milliseconds(75))
                let layout = Clip(length: source.range.duration)
                let generator = source.generator(clip: layout, screenRatio: 1, maxSide: 180)
                var thumbs: [UIImage?] = []
                for index in 0..<8 {
                    let time = min(length - 1, windowStart + span * Int64(2 * index + 1) / 16)
                    let frame = try? await generator.image(at: source.range.start + Clip.time(time)).image
                    try Task.checkCancellation()
                    thumbs.append(frame.map { UIImage(cgImage: $0) })
                }
                images = thumbs
            } catch { }
        }
    }

    private var spacerHint: some View {
        Copy(length > 180_000 && clip.start == 0 && clip.end == 180_000 ? "edit.default" : "edit.drag")
            .font(.caption).foregroundStyle(Theme.muted)
    }

    private var speedControl: some View {
        TextAction(title: clip.accelerated ? L.t("edit.speed-off") : L.t("feature.speed"),
                   id: "edit.speed", action: speed)
    }

    private var ruler: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width - 30)
            let frameWidth = width / 8
            let start = x(clip.start, width: width)
            let end = x(clip.end, width: width)
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(images.indices, id: \.self) { index in
                        ZStack {
                            Theme.ink.opacity(0.88)
                            if let image = images[index] {
                                Image(uiImage: image).resizable().scaledToFill()
                            }
                        }
                        .frame(width: frameWidth, height: 45)
                        .clipped()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .position(x: 15 + width / 2, y: 23)
                .accessibilityHidden(true)
                Theme.ink.opacity(0.38).frame(width: max(0, start - 15), height: 45)
                    .position(x: (start + 15) / 2, y: 23)
                    .allowsHitTesting(false)
                Theme.ink.opacity(0.38).frame(width: max(0, 15 + width - end), height: 45)
                    .position(x: (end + 15 + width) / 2, y: 23)
                    .allowsHitTesting(false)
                RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.coral, lineWidth: 2)
                    .frame(width: max(1, end - start), height: 45)
                    .position(x: (end + start) / 2, y: 23)
                    .allowsHitTesting(false)
                ForEach(Mark.allCases, id: \.self) { mark in
                    handle(mark, width: width)
                }
            }
            .coordinateSpace(name: "timeline")
        }
        .frame(height: 46)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("edit.timeline")
    }

    private func x(_ time: Int64, width: CGFloat) -> CGFloat {
        15 + width * CGFloat(min(span, max(0, time - windowStart))) / CGFloat(max(1, span))
    }

    private func handle(_ mark: Mark, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: mark == .cover ? 1 : 3)
            .fill(mark == .cover ? .white : Theme.coral)
            .frame(width: mark == .cover ? 3 : 9, height: mark == .cover ? 42 : 45)
            .overlay {
                if mark != .cover {
                    Capsule().fill(Theme.ink.opacity(0.70)).frame(width: 2, height: 14)
                }
            }
            .frame(width: mark == .cover ? 24 : 28, height: 46)
            .contentShape(Rectangle())
            .position(x: x(mark.time(clip), width: width), y: 23)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline"))
                .onChanged { value in
                    let percentage = min(1, max(0, (value.location.x - 15) / width))
                    adjust(mark, to: windowStart + Int64(percentage * CGFloat(span)))
                }
                .onEnded { _ in commit() })
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: L.t("timeline.\(mark.rawValue)")))
            .accessibilityValue(Text(verbatim: L.timecode(Clip.time(mark.time(clip)).seconds)))
            .accessibilityIdentifier("timeline.\(mark.rawValue)")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: adjust(mark, to: mark.time(clip) + 2_000)
                case .decrement: adjust(mark, to: mark.time(clip) - 2_000)
                @unknown default: return
                }
                commit()
            }
    }

    private func adjust(_ mark: Mark, to time: Int64) {
        var changed = clip
        switch mark {
        case .start: changed.setStart(time, length: length)
        case .end: changed.setEnd(time, length: length)
        case .cover: changed.setCover(time)
        }
        clip = changed
    }

    private func moveWindow(_ position: Double) {
        let next = Int64(position)
        let delta = next - windowStart
        let shift = min(length - clip.end, max(-clip.start, delta))
        var moved = clip
        moved.start += shift
        moved.end += shift
        moved.cover += shift
        windowStart = next
        clip = moved
    }
}
