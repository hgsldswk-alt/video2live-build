import CoreGraphics
import CoreMedia
import Foundation
import ImageIO

final class GIFFrames {
    private struct Control {
        var disposal: UInt8 = 0
        var transparentIndex: UInt8?
        var delay = 0.1
    }

    private let data: Data
    private let screenFlags: UInt8
    private let backgroundIndex: UInt8
    private let table: Data
    private let sourceHeight: Int
    private let canvas: CGContext
    private let scaleX: CGFloat
    private let scaleY: CGFloat
    private var cursor = 0
    private var control = Control()
    private var first = true
    private var ended = false

    let size: CGSize

    init(url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count >= 13, let header = String(data: data.prefix(6), encoding: .ascii),
              header == "GIF87a" || header == "GIF89a" else { throw Issue.input }
        let width = Int(data[6]) | Int(data[7]) << 8
        let height = Int(data[8]) | Int(data[9]) << 8
        guard width > 0, height > 0, width * height <= 32_000_000 else { throw Issue.input }
        let flags = data[10]
        let paletteLength = Self.tableSize(flags)
        guard data.count >= 13 + paletteLength else { throw Issue.input }
        let factor = min(1, 1920 / CGFloat(max(width, height)))
        let targetWidth = max(2, Int(CGFloat(width) * factor) / 2 * 2)
        let targetHeight = max(2, Int(CGFloat(height) * factor) / 2 * 2)
        guard let canvas = CGContext(data: nil, width: targetWidth, height: targetHeight,
                                     bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Issue.storage }

        self.data = data
        screenFlags = flags
        backgroundIndex = data[11]
        table = data.subdata(in: 13..<(13 + paletteLength))
        cursor = 13 + paletteLength
        sourceHeight = height
        self.canvas = canvas
        size = CGSize(width: targetWidth, height: targetHeight)
        scaleX = CGFloat(targetWidth) / CGFloat(width)
        scaleY = CGFloat(targetHeight) / CGFloat(height)
    }

    func next() throws -> (CGImage, CMTime)? {
        if ended { return nil }
        while cursor < data.count {
            try Task.checkCancellation()
            switch try byte() {
            case 0x21: try readExtension()
            case 0x2C: return try readImage()
            case 0x3B: ended = true; return nil
            default: throw Issue.input
            }
        }
        throw Issue.input
    }

    private func readExtension() throws {
        let label = try byte()
        if label == 0xF9 {
            guard try byte() == 4 else { throw Issue.input }
            let flags = try byte()
            let hundredths = try word()
            let index = try byte()
            guard try byte() == 0 else { throw Issue.input }
            control = Control(disposal: (flags >> 2) & 7, transparentIndex: flags & 1 == 1 ? index : nil,
                              delay: hundredths > 0 ? Double(hundredths) / 100 : 0.1)
        } else {
            try skipBlocks()
            if label == 0x01 { control = Control() }
        }
    }

    private func readImage() throws -> (CGImage, CMTime) {
        let left = try word(), top = try word(), width = try word(), height = try word()
        let flags = try byte()
        guard width > 0, height > 0, width * height <= 32_000_000 else { throw Issue.input }
        let paletteStart = cursor
        try advance(Self.tableSize(flags))
        try advance(1)
        try skipBlocks()
        let frameRange = paletteStart..<cursor

        var patch = Data("GIF89a".utf8)
        patch.append(contentsOf: Self.bytes(width) + Self.bytes(height))
        patch.append(contentsOf: [screenFlags, control.transparentIndex ?? backgroundIndex, 0])
        patch.append(table)
        if let transparent = control.transparentIndex {
            patch.append(contentsOf: [0x21, 0xF9, 4, 1, 0, 0, transparent, 0])
        }
        patch.append(contentsOf: [0x2C, 0, 0, 0, 0])
        patch.append(contentsOf: Self.bytes(width) + Self.bytes(height) + [flags])
        patch.append(data[frameRange])
        patch.append(0x3B)
        guard let source = CGImageSourceCreateWithData(patch as CFData, nil),
              let frame = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Issue.input }

        let rect = CGRect(x: CGFloat(left) * scaleX, y: CGFloat(sourceHeight - top - height) * scaleY,
                          width: CGFloat(width) * scaleX, height: CGFloat(height) * scaleY)
        let full = CGRect(origin: .zero, size: size)
        if first {
            clear(full, transparent: control.transparentIndex != nil)
            first = false
        }
        let previous = control.disposal == 3 ? canvas.makeImage() : nil
        canvas.draw(frame, in: rect)
        guard let result = canvas.makeImage() else { throw Issue.input }
        if control.disposal == 2 {
            clear(rect, transparent: control.transparentIndex != nil)
        } else if let previous {
            canvas.clear(full)
            canvas.draw(previous, in: full)
        }
        let duration = CMTime(seconds: control.delay, preferredTimescale: Clip.scale)
        control = Control()
        return (result, duration)
    }

    private func clear(_ rectangle: CGRect, transparent: Bool) {
        canvas.clear(rectangle)
        let index = Int(backgroundIndex) * 3
        guard !transparent, table.count >= index + 3 else { return }
        canvas.setFillColor(red: CGFloat(table[index]) / 255, green: CGFloat(table[index + 1]) / 255,
                            blue: CGFloat(table[index + 2]) / 255, alpha: 1)
        canvas.fill(rectangle)
    }

    private func skipBlocks() throws {
        var size = Int(try byte())
        while size > 0 {
            try advance(size)
            size = Int(try byte())
        }
    }

    private func byte() throws -> UInt8 {
        try advance(1)
        return data[cursor - 1]
    }

    private func word() throws -> Int { Int(try byte()) | Int(try byte()) << 8 }

    private func advance(_ count: Int) throws {
        guard count <= data.count - cursor else { throw Issue.input }
        cursor += count
    }

    private static func tableSize(_ flags: UInt8) -> Int {
        flags & 0x80 == 0 ? 0 : 3 * (1 << (Int(flags & 7) + 1))
    }

    private static func bytes(_ value: Int) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]
    }
}
