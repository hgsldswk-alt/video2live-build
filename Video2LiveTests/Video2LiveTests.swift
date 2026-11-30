import AVFoundation
import CoreImage
import ImageIO
import XCTest
@testable import Video2Live

final class Video2LiveTests: XCTestCase {
    private func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: Clip.scale) }

    func testThreeSecondBoundaryAndShortSource() throws {
        var clip = Clip(length: time(5))
        XCTAssertEqual(clip.start, 0)
        XCTAssertEqual(clip.end, 180_000)
        XCTAssertEqual(clip.cover, 90_000)
        XCTAssertEqual(clip.frameCount, 90)
        XCTAssertNoThrow(try clip.validate(length: time(5)))
        clip.end += 1
        XCTAssertThrowsError(try clip.validate(length: time(5))) { XCTAssertEqual($0 as? Issue, .tooLong) }

        let short = Clip(length: time(2.4))
        XCTAssertEqual(short.duration.seconds, 2.4, accuracy: 0.0001)
        XCTAssertEqual(short.frameCount, 72)
        clip.setCover(500_000)
        XCTAssertEqual(clip.cover, clip.end - 1)
        clip.setEnd(30_000, length: 300_000)
        XCTAssertEqual(clip.cover, 29_999)
    }

    func testSpeedCapAndCoverMapping() throws {
        var clip = Clip(length: time(20))
        clip.start = 60_000
        clip.end = 780_000
        clip.cover = 300_000
        clip.accelerated = true
        XCTAssertNoThrow(try clip.validate(length: time(20)))
        XCTAssertEqual(clip.rate, 4, accuracy: 0.0001)
        XCTAssertEqual(clip.duration, time(3))
        XCTAssertEqual(clip.outputCoverFrame, 30)
        XCTAssertEqual(clip.sampledSourceCover, time(5))
        XCTAssertEqual(clip.stillTime, time(1))
        clip.reversed = true
        XCTAssertTrue(clip.effectiveMute)
        XCTAssertEqual(clip.outputCoverFrame, 59)
        XCTAssertEqual(clip.stillTime.seconds, 59.0 / 30.0, accuracy: 0.0001)
        XCTAssertEqual(clip.sampledSourceCover, time(5))
        clip.setCover(clip.start)
        XCTAssertEqual(clip.outputCoverFrame, 89)
        clip.setCover(clip.end - 1)
        XCTAssertEqual(clip.outputCoverFrame, 0)
        clip.end += 1
        XCTAssertThrowsError(try clip.validate(length: time(20))) { XCTAssertEqual($0 as? Issue, .tooFast) }
    }

    func testMetadataKeysAndMarkerTime() throws {
        let id = UUID()
        let content = PairMetadata.identifier(id)
        XCTAssertEqual(content.keySpace, .quickTimeMetadata)
        XCTAssertEqual(content.key as? String, "com.apple.quicktime.content.identifier")
        XCTAssertEqual(content.stringValue, id.uuidString)
        XCTAssertEqual(content.dataType, kCMMetadataBaseDataType_UTF8 as String)
        let markerTime = CMTime(value: 89, timescale: Clip.fps)
        let group = PairMetadata.stillGroup(time: markerTime, end: time(2.98))
        let marker = try XCTUnwrap(group.items.first)
        XCTAssertEqual(marker.keySpace, .quickTimeMetadata)
        XCTAssertEqual(marker.key as? String, "com.apple.quicktime.still-image-time")
        XCTAssertEqual(marker.dataType, kCMMetadataBaseDataType_SInt8 as String)
        XCTAssertEqual(marker.numberValue?.intValue, 0)
        XCTAssertEqual(group.timeRange.start, markerTime)
        XCTAssertEqual(CMTimeRangeGetEnd(group.timeRange), time(2.98))
        XCTAssertTrue(PairMetadata.matches(id.uuidString, id.uuidString, expected: id))
        XCTAssertFalse(PairMetadata.matches(UUID().uuidString, id.uuidString, expected: id))
        XCTAssertFalse(PairMetadata.matches(nil, id.uuidString, expected: id))
    }

    func testWritesAndReadsRealPairedMetadata() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.9, green: 0.3, blue: 0.12, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let frame = try XCTUnwrap(context.makeImage())
        let movie = folder.appendingPathComponent("fixture.mov")
        try await AnimatedInput.writeSeed(frame, to: movie)
        let source = try await MovieSource.open(movie)
        XCTAssertEqual(source.range.duration.seconds, 5, accuracy: 0.035)
        let clip = Clip(length: source.range.duration)
        let pair = LivePair(folder: folder)
        let id = UUID()
        try await LivePhotoPipeline.make(source: source, clip: clip, ratio: 0.5, pair: pair,
                                         id: id, maxSide: 480, progress: { _ in })
        XCTAssertEqual(PairMetadata.readJPEG(pair.photo), id.uuidString)
        try await PairMetadata.validate(pair, id: id, clip: clip)
    }

    func testStillPhotoWithFilterMakesValidPair() async throws {
        for look in Look.allCases { XCTAssertNotNil(CIFilter(name: look.filterName), look.filterName) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        let still = folder.appendingPathComponent("still.png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(still as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let movie = folder.appendingPathComponent("still.mov")
        try await AnimatedInput.writeGIF(still, to: movie)
        let source = try await MovieSource.open(movie)
        XCTAssertEqual(source.range.duration.seconds, 3, accuracy: 0.05)
        var clip = Clip(length: source.range.duration)
        clip.look = .mono
        let pair = LivePair(folder: folder)
        let id = UUID()
        try await LivePhotoPipeline.make(source: source, clip: clip, ratio: 0.5, pair: pair,
                                         id: id, maxSide: 480, progress: { _ in })
        try await PairMetadata.validate(pair, id: id, clip: clip)
    }

    func testPresetValidationAndCanonicalRoundTrip() throws {
        let standard = try Preset(code: "LIVE1:O,3,1")
        XCTAssertEqual(standard.aspect, .original)
        XCTAssertEqual(standard.centiseconds, 300)
        XCTAssertTrue(standard.muted)
        let cropped = try Preset(code: "LIVE1:F,2.4,0")
        XCTAssertEqual(cropped.aspect, .full)
        XCTAssertEqual(cropped.centiseconds, 240)
        XCTAssertEqual(try Preset(code: cropped.code), cropped)
        for code in ["LIVE2:O,3,1", "LIVE1:S,3,1", "LIVE1:O,3,X", "LIVE1:O,0,1", "LIVE1:O,3.01,1",
                     "LIVE1:O,7,0", "LIVE1:O,-1,0", "LIVE1:O,1e0,0", "LIVE1:O,２,0", "LIVE1:O,2.000,0",
                     "LIVE1:O,2,0,1", "LIVE1:O,,1", "LIVE1:O,2,0" + String(repeating: " ", count: 70)] {
            XCTAssertThrowsError(try Preset(code: code), code)
        }
    }

    func testGIFPatchPositionsTransparencyDisposalAndDelays() throws {
        let fixture = "R0lGODlhCAAIAIEAAAAAAP8AAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQFDAAAACwAAAAACAAIAAAIGAADCAwAoCCAgQQNIjR4cCDDhxAjSoQYEAAh+QQNFAAAACwAAAAACAAEAIEAAAAAgAAAAAAAAAAIEgABCAQQoGCAgQQNIjR4cCDDgAAh+QQJBwAAACwAAAAACAAIAIEAAAAAAP8AAAAAAAAIFwABCBxIsKDBgwQDKAyQcGFDhQ8ZDgwIACH5BAUNAAAALAAAAAAIAAgAgQAAAP//AAAAAAAAAAgXAAEIHEiwoMGDCAMoDEBwIcOBDhsuDAgAOw=="
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try XCTUnwrap(Data(base64Encoded: fixture)).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let frames = try GIFFrames(url: source)
        XCTAssertEqual(frames.size, CGSize(width: 8, height: 8))
        let expected: [[UInt8]] = [[255, 0, 0, 0], [255, 255, 0, 0], [255, 0, 255, 0], [0, 0, 0, 255]]
        for (index, delay) in [0.12, 0.20, 0.07, 0.13].enumerated() {
            let (image, actual) = try XCTUnwrap(frames.next())
            XCTAssertEqual(actual.seconds, delay, accuracy: 0.001)
            let points = [(1, 1), (6, 1), (1, 6), (6, 6)]
            let alpha = try points.map { try opacity(image, x: $0.0, y: $0.1) }
            XCTAssertEqual(alpha, expected[index], "GIF frame \(index)")
        }
        XCTAssertNil(try frames.next())
    }

    private func opacity(_ image: CGImage, x: Int, y: Int) throws -> UInt8 {
        let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        var buffer: [UInt8] = [0, 0, 0, 0]
        try buffer.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                  bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return buffer[3]
    }

    func testTrialIsCountedOnlyForSuccessfulFeaturesAndBatchRetainsAccess() throws {
        var usage = Usage()
        XCTAssertTrue(usage.permits(.batch, pro: false))
        XCTAssertTrue(usage.permits(.gif, pro: false))
        usage.record(date: .now, features: [])
        XCTAssertTrue(usage.permits(.batch, pro: false))
        usage.record(date: .now, features: [.batch, .full])
        XCTAssertFalse(usage.permits(.batch, pro: false))
        XCTAssertFalse(usage.permits(.full, pro: false))
        XCTAssertTrue(usage.permits(.batch, pro: false, reserved: [.batch]))
        XCTAssertTrue(usage.permits(.batch, pro: true))
        XCTAssertTrue(usage.permits(.gif, pro: false))
    }

    func testMilestoneOnlyAtTenAndPersists() throws {
        var usage = Usage()
        for _ in 0..<9 { usage.record(date: .now, features: []) }
        XCTAssertFalse(usage.milestone)
        usage.record(date: .now, features: [])
        XCTAssertTrue(usage.milestone)
        for _ in 0..<15 { usage.record(date: .now, features: []) }
        let record = try JSONDecoder().decode(Usage.self, from: JSONEncoder().encode(usage))
        XCTAssertTrue(record.milestone)
        XCTAssertEqual(record.count, 25)
    }

    func testReviewRequiresTwoDifferentDaysAndOccursOncePerVersion() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let first = Date(timeIntervalSince1970: 100_000)
        let next = first.addingTimeInterval(86_400)
        var usage = Usage()
        usage.record(date: first, features: [], calendar: calendar)
        XCTAssertFalse(usage.shouldReview(version: "1"))
        var twoDays = usage
        twoDays.record(date: next, features: [], calendar: calendar)
        XCTAssertTrue(twoDays.shouldReview(version: "1"))
        usage.record(date: first.addingTimeInterval(1), features: [], calendar: calendar)
        XCTAssertFalse(usage.shouldReview(version: "1"))
        usage.record(date: next, features: [], calendar: calendar)
        XCTAssertTrue(usage.shouldReview(version: "1"))
        usage.markReviewed(version: "1")
        XCTAssertFalse(usage.shouldReview(version: "1"))
        XCTAssertTrue(usage.shouldReview(version: "2"))
    }
}
