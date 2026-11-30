import CoreGraphics
import XCTest

enum EffectPixels {
    static func context(_ width: Int, _ height: Int) throws -> CGContext {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        return try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                       bytesPerRow: width * 4, space: space,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    static func comparison(_ a: CGImage, _ b: CGImage, passed: Bool, minimumPSNR: Double,
                           detail: String? = nil) throws -> EffectResult {
        let width = min(360, a.width, b.width)
        let height = min(280, a.height, b.height)
        func crop(_ image: CGImage) throws -> CGImage {
            try XCTUnwrap(image.cropping(to: CGRect(x: (image.width - width) / 2,
                                                   y: (image.height - height) / 2,
                                                   width: width, height: height)))
        }
        let before = try crop(a)
        let after = try crop(b)
        let psnr = try score(a, b)
        return EffectResult(before: before, after: after, passed: passed && psnr >= minimumPSNR,
                            metric: "PSNR dB (100 = identical)",
                            error: psnr, detail: detail)
    }

    private static func score(_ a: CGImage, _ b: CGImage) throws -> Double {
        let width = min(512, a.width, b.width)
        let height = max(1, Int((CGFloat(width) * CGFloat(b.height) / CGFloat(b.width)).rounded()))
        let boundedHeight = min(height, 512)
        let boundedWidth = max(1, width * boundedHeight / height)
        let first = try context(boundedWidth, boundedHeight)
        let second = try context(boundedWidth, boundedHeight)
        let rect = CGRect(x: 0, y: 0, width: boundedWidth, height: boundedHeight)
        first.interpolationQuality = .high
        second.interpolationQuality = .high
        first.draw(a, in: rect)
        second.draw(b, in: rect)
        let lhs = try XCTUnwrap(first.data).assumingMemoryBound(to: UInt8.self)
        let rhs = try XCTUnwrap(second.data).assumingMemoryBound(to: UInt8.self)
        let count = boundedWidth * boundedHeight * 4
        var squared = 0.0
        for index in 0..<count {
            let delta = Double(Int(lhs[index]) - Int(rhs[index]))
            squared += delta * delta
        }
        return squared == 0 ? 100 : 10 * log10(65_025 * Double(count) / squared)
    }
}
