import AVFoundation
import ImageIO
import XCTest
@testable import Video2Live

final class EffectSampleTests: XCTestCase {
    func testEffectSamples() async throws {
        var evidence = EffectEvidence()
        for sample in EffectVideo.allCases {
            let maxBytes: Int64 = 24_000_000
            let target = "JPEG + MOV ≤ 24 MB, valid paired metadata, 3 s motion, PSNR ≥ 18 dB"
            await evidence.sample(sample.rawValue, target: target, test: self) { folder, originalBytes, outputBytes in
                let original = folder.appendingPathComponent("source.mov")
                try await sample.write(original)
                originalBytes = try EffectEvidence.size(original)
                let source = try await MovieSource.open(original)
                var clip = Clip(length: source.range.duration)
                if sample == .long {
                    clip.end = Clip.ticks(source.range.duration)
                    clip.start = clip.end - 180_000
                    clip.cover = clip.start + 90_000
                }
                let pair = LivePair(folder: folder)
                let id = UUID()
                try await LivePhotoPipeline.make(source: source, clip: clip, ratio: 9.0 / 16.0,
                                                 pair: pair, id: id) { _ in }
                let size = try EffectEvidence.size(pair.photo) + EffectEvidence.size(pair.movie)
                outputBytes = size
                try await PairMetadata.validate(pair, id: id, clip: clip)
                let motion = try await AVURLAsset(url: pair.movie).load(.duration)
                let coverTime = source.range.start + clip.sampledSourceCover
                let before = try await EffectVideo.frame(original, at: coverTime, exact: true).image
                let image = try XCTUnwrap(CGImageSourceCreateWithURL(pair.photo as CFURL, nil))
                let after = try XCTUnwrap(CGImageSourceCreateImageAtIndex(image, 0, nil))
                let passed = size <= maxBytes && abs(motion.seconds - 3) <= 1.0 / 30 + 0.001
                    && PairMetadata.readJPEG(pair.photo) == id.uuidString
                return try EffectPixels.comparison(before, after, passed: passed, minimumPSNR: 18,
                                                   detail: "Source cover at \(clip.sampledSourceCover.seconds) s")
            }
        }
        try evidence.finish(self)
    }
}
