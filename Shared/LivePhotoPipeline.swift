import AVFoundation
import Foundation
import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

struct LivePair {
    let folder: URL
    var photo: URL { folder.appendingPathComponent("still.jpg") }
    var movie: URL { folder.appendingPathComponent("motion.mov") }
}

enum PairMetadata {
    static let contentKey = "com.apple.quicktime.content.identifier"
    static let stillKey = "com.apple.quicktime.still-image-time"
    static let makerKey = "17"
    private static let stillIdentifier = "mdta/\(stillKey)"
    private static let stillDataType = kCMMetadataBaseDataType_SInt8 as String

    static func identifier(_ uuid: UUID) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.keySpace = .quickTimeMetadata
        item.key = contentKey as NSString
        item.value = uuid.uuidString as NSString
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        return item
    }

    static func stillInput() throws -> AVAssetWriterInput {
        let specification: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: stillIdentifier,
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: stillDataType
        ]
        var hint: CMMetadataFormatDescription?
        let status = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [specification] as CFArray, formatDescriptionOut: &hint
        )
        guard status == noErr, let hint else {
            throw Issue.identifiers.diagnostic(
                "CMMetadataFormatDescriptionCreateWithMetadataSpecifications(mebx, \(stillIdentifier), \(stillDataType)) did not create a format description (OSStatus=\(status))"
            )
        }
        let input = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: hint)
        input.mediaTimeScale = Clip.scale
        return input
    }

    static func stillGroup(time: CMTime, end: CMTime) -> AVTimedMetadataGroup {
        let item = AVMutableMetadataItem()
        item.keySpace = .quickTimeMetadata
        item.key = stillKey as NSString
        item.value = NSNumber(value: Int8(0))
        item.dataType = stillDataType
        let range = CMTimeRange(start: time, duration: min(Clip.frame, end - time))
        return AVTimedMetadataGroup(items: [item], timeRange: range)
    }

    static func writeJPEG(_ image: CGImage, id: UUID, to url: URL) throws {
        guard let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw Issue.storage.diagnostic("CGImageDestinationCreateWithURL(still.jpg, public.jpeg, count=1) returned nil")
        }
        let properties: [CFString: Any] = [
            kCGImagePropertyMakerAppleDictionary: [makerKey: id.uuidString],
            kCGImageDestinationLossyCompressionQuality: 0.96
        ]
        CGImageDestinationAddImage(output, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(output) else {
            throw Issue.storage.diagnostic("CGImageDestinationFinalize(still.jpg, MakerApple[\(makerKey)]) returned false")
        }
    }

    static func readJPEG(_ url: URL) -> String? {
        try? jpegIdentifier(in: jpegProperties(url))
    }

    private static func jpegProperties(_ url: URL) throws -> [CFString: Any] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw Issue.identifiers.diagnostic("CGImageSourceCreateWithURL(still.jpg) returned nil")
        }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            let status = CGImageSourceGetStatusAtIndex(source, 0).rawValue
            throw Issue.identifiers.diagnostic("CGImageSourceCopyPropertiesAtIndex(still.jpg, 0) failed (CGImageSourceStatus=\(status))")
        }
        return properties
    }

    private static func jpegIdentifier(in properties: [CFString: Any]) throws -> String {
        guard let maker = properties[kCGImagePropertyMakerAppleDictionary] as? [String: Any] else {
            throw Issue.identifiers.diagnostic("CGImageSourceCopyPropertiesAtIndex(still.jpg, 0) has no Apple MakerNote dictionary")
        }
        guard let identifier = maker[makerKey] as? String, !identifier.isEmpty else {
            throw Issue.identifiers.diagnostic("CGImageSourceCopyPropertiesAtIndex(still.jpg, 0) has no string at MakerApple[\(makerKey)]")
        }
        return identifier
    }

    static func matches(_ photo: String?, _ movie: String?, expected: UUID) -> Bool {
        photo == expected.uuidString && movie == expected.uuidString
    }

    static func validate(_ pair: LivePair, id: UUID, clip: Clip) async throws {
        let asset = AVURLAsset(url: pair.movie, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let properties = try jpegProperties(pair.photo)
        let photoID = try jpegIdentifier(in: properties)
        let tags = try await Issue.identifiers.diagnosing("AVURLAsset.loadMetadata(for: .quickTimeMetadata)") {
            try await asset.loadMetadata(for: .quickTimeMetadata)
        }
        guard let tag = tags.first(where: { $0.key as? String == contentKey || $0.identifier?.rawValue == "mdta/\(contentKey)" }) else {
            throw Issue.identifiers.diagnostic("AVURLAsset.loadMetadata(for: .quickTimeMetadata) has no mdta/\(contentKey) (\(tags.count) items)")
        }
        let movieID = try await Issue.identifiers.diagnosing("AVMetadataItem.load(.stringValue) for mdta/\(contentKey)") {
            try await tag.load(.stringValue)
        }
        guard let movieID, !movieID.isEmpty else {
            throw Issue.identifiers.diagnostic("AVMetadataItem.load(.stringValue) for mdta/\(contentKey) returned no string")
        }
        guard matches(photoID, movieID, expected: id) else {
            throw Issue.identifiers.diagnostic("Pair identifier mismatch (MakerApple[\(makerKey)]=\(photoID), mdta/\(contentKey)=\(movieID), expected=\(id.uuidString))")
        }

        let duration = try await Issue.validation.diagnosing("AVURLAsset.load(.duration)") {
            try await asset.load(.duration)
        }
        let durationTolerance = Clip.frame.seconds + 0.001
        guard duration.isNumeric, duration > .zero, duration <= Clip.time(180_000),
              abs((duration - clip.duration).seconds) <= durationTolerance else {
            throw Issue.validation.diagnostic(
                "AVURLAsset.load(.duration) returned \(duration.seconds) s (expected \(clip.duration.seconds) s ± \(durationTolerance) s, maximum 3 s)"
            )
        }
        let videos = try await Issue.validation.diagnosing("AVURLAsset.loadTracks(withMediaType: .video)") {
            try await asset.loadTracks(withMediaType: .video)
        }
        guard let video = videos.first else {
            throw Issue.validation.diagnostic("AVURLAsset.loadTracks(withMediaType: .video) found no video track")
        }
        let metadataTracks = try await Issue.validation.diagnosing("AVURLAsset.loadTracks(withMediaType: .metadata)") {
            try await asset.loadTracks(withMediaType: .metadata)
        }
        guard let metadata = metadataTracks.first else {
            throw Issue.validation.diagnostic("AVURLAsset.loadTracks(withMediaType: .metadata) found no track for \(stillIdentifier)")
        }
        let dimensions = try await Issue.validation.diagnosing("AVAssetTrack.load(.naturalSize) for the video track") {
            try await video.load(.naturalSize)
        }
        let width = properties[kCGImagePropertyPixelWidth] as? Int
        let height = properties[kCGImagePropertyPixelHeight] as? Int
        guard let width, let height, CGFloat(width) == dimensions.width, CGFloat(height) == dimensions.height else {
            throw Issue.validation.diagnostic("JPEG pixel size \(String(describing: width)) × \(String(describing: height)) differs from AVAssetTrack.load(.naturalSize) \(dimensions)")
        }
        try await validateMotion(asset, video: video, metadata: metadata, duration: duration, clip: clip)
    }

    private static func validateMotion(_ asset: AVURLAsset, video: AVAssetTrack, metadata: AVAssetTrack,
                                       duration: CMTime, clip: Clip) async throws {
        let reader = try await Issue.validation.diagnosing("AVAssetReader(asset: motion.mov)") {
            try AVAssetReader(asset: asset)
        }
        let timed = AVAssetReaderTrackOutput(track: metadata, outputSettings: nil)
        let frames = AVAssetReaderTrackOutput(track: video, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        guard reader.canAdd(timed) else {
            throw Issue.validation.diagnostic("AVAssetReader.canAdd returned false for the metadata track (outputSettings=nil)")
        }
        reader.add(timed)
        guard reader.canAdd(frames) else {
            throw Issue.validation.diagnostic("AVAssetReader.canAdd returned false for the video track (outputSettings=nil)")
        }
        reader.add(frames)
        let adaptor = AVAssetReaderOutputMetadataAdaptor(assetReaderTrackOutput: timed)
        guard reader.startReading() else {
            throw Issue.validation.diagnostic("AVAssetReader.startReading() returned false (status=\(reader.status.rawValue))",
                                              underlying: reader.error)
        }
        defer { if reader.status == .reading { reader.cancelReading() } }
        let markerTime = try await readStillTime(adaptor, reader: reader, expected: clip.stillTime, duration: duration)
        var last = CMTime.invalid
        var count = 0
        var hasCover = false
        while let sample = frames.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard CMSampleBufferGetNumSamples(sample) > 0, CMSampleBufferGetImageBuffer(sample) != nil else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            guard time.isNumeric, time >= .zero, !last.isValid || time > last else {
                throw Issue.validation.diagnostic("CMSampleBufferGetPresentationTimeStamp(video frame \(count)) returned \(time.seconds) s (previous=\(last.seconds) s, expected increasing nonnegative PTS)")
            }
            last = time
            count += 1
            hasCover = hasCover || abs((markerTime - time).seconds) < 0.001
        }
        guard reader.status != .failed else {
            throw Issue.validation.diagnostic("AVAssetReaderTrackOutput.copyNextSampleBuffer() failed on the video track",
                                              underlying: reader.error)
        }
        guard count >= 2, count == clip.frameCount else {
            throw Issue.validation.diagnostic("AVAssetReaderTrackOutput.copyNextSampleBuffer() read \(count) video frames (expected \(clip.frameCount))")
        }
        guard hasCover else {
            throw Issue.validation.diagnostic("No video sample PTS matches \(stillIdentifier) at \(markerTime.seconds) s")
        }
    }

    private static func readStillTime(_ adaptor: AVAssetReaderOutputMetadataAdaptor, reader: AVAssetReader,
                                      expected: CMTime, duration: CMTime) async throws -> CMTime {
        var stillTime: CMTime?
        var emptyGroups = 0
        while let group = adaptor.nextTimedMetadataGroup() {
            try Task.checkCancellation()
            if group.items.isEmpty {
                emptyGroups += 1
                continue
            }
            guard group.items.count == 1, let marker = group.items.first else {
                throw Issue.validation.diagnostic("AVAssetReaderOutputMetadataAdaptor returned \(group.items.count) items at \(group.timeRange.start.seconds) s (expected one \(stillIdentifier))")
            }
            guard marker.identifier?.rawValue == stillIdentifier
                    || (marker.keySpace == .quickTimeMetadata && marker.key as? String == stillKey) else {
                throw Issue.validation.diagnostic("Timed metadata has identifier=\(marker.identifier?.rawValue ?? "nil"), keySpace=\(marker.keySpace?.rawValue ?? "nil"), key=\(String(describing: marker.key)) (expected \(stillIdentifier))")
            }
            guard stillTime == nil else {
                throw Issue.validation.diagnostic("AVAssetReaderOutputMetadataAdaptor returned more than one \(stillIdentifier) group")
            }
            guard marker.dataType == stillDataType else {
                throw Issue.validation.diagnostic("\(stillIdentifier) has dataType=\(marker.dataType ?? "nil") (expected \(stillDataType))")
            }
            let number = try await Issue.validation.diagnosing("AVMetadataItem.load(.numberValue) for \(stillIdentifier)") {
                try await marker.load(.numberValue)
            }
            guard number?.doubleValue == 0 else {
                throw Issue.validation.diagnostic("\(stillIdentifier) has numberValue=\(number?.stringValue ?? "nil") (expected 0)")
            }
            let range = group.timeRange
            guard range.start.isNumeric, range.start >= .zero, abs((range.start - expected).seconds) < 0.001 else {
                throw Issue.validation.diagnostic("\(stillIdentifier) starts at \(range.start.seconds) s (expected \(expected.seconds) s)")
            }
            guard range.duration.isNumeric, range.duration > .zero, CMTimeRangeGetEnd(range) <= duration else {
                throw Issue.validation.diagnostic("\(stillIdentifier) range starts at \(range.start.seconds) s with duration \(range.duration.seconds) s (expected a positive range within the \(duration.seconds) s MOV)")
            }
            stillTime = range.start
        }
        guard reader.status != .failed else {
            throw Issue.validation.diagnostic("AVAssetReaderOutputMetadataAdaptor.nextTimedMetadataGroup() failed for \(stillIdentifier)",
                                              underlying: reader.error)
        }
        guard let stillTime else {
            throw Issue.validation.diagnostic("AVAssetReaderOutputMetadataAdaptor.nextTimedMetadataGroup() found no \(stillIdentifier) (\(emptyGroups) empty groups)")
        }
        return stillTime
    }
}

enum LivePhotoPipeline {
    struct Plan {
        let asset: AVMutableComposition
        let video: AVMutableCompositionTrack
        let audio: AVMutableCompositionTrack?
        let composition: AVVideoComposition
    }

    static func plan(_ source: MovieSource, clip: Clip, screenRatio: CGFloat, maxSide: CGFloat = 1920) async throws -> Plan {
        try clip.validate(length: source.range.duration)
        guard clip.frameCount >= 2 else { throw Issue.noVideo }
        let asset = AVMutableComposition()
        guard let video = asset.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw Issue.encode }
        let cut = CMTimeRange(start: source.range.start + clip.sourceRange.start, duration: clip.sourceRange.duration)
        try video.insertTimeRange(cut, of: source.video, at: .zero)
        var audio: AVMutableCompositionTrack?
        if !clip.effectiveMute, let original = try await source.asset.loadTracks(withMediaType: .audio).first {
            let intersection = CMTimeRangeGetIntersection(cut, otherRange: try await original.load(.timeRange))
            if intersection.isValid, intersection.duration > .zero {
                guard let track = asset.addMutableTrack(withMediaType: .audio,
                                                        preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Issue.encode }
                try track.insertTimeRange(intersection, of: original, at: intersection.start - cut.start)
                audio = track
            }
        }
        if clip.accelerated { asset.scaleTimeRange(CMTimeRange(start: .zero, duration: cut.duration), toDuration: clip.duration) }
        let composition = source.composition(clip, screenRatio: screenRatio, maxSide: maxSide,
                                              track: video, range: CMTimeRange(start: .zero, duration: clip.duration))
        return Plan(asset: asset, video: video, audio: audio, composition: composition)
    }

    static func make(source: MovieSource, clip: Clip, ratio: CGFloat, pair: LivePair, id: UUID, maxSide: CGFloat = 1920,
                     progress: @escaping @Sendable (Double) -> Void) async throws {
        let plan = try await plan(source, clip: clip, screenRatio: ratio, maxSide: maxSide)
        let size = plan.composition.renderSize
        let reader = try await Issue.encode.diagnosing("AVAssetReader(asset: clip composition)") {
            try AVAssetReader(asset: plan.asset)
        }
        reader.timeRange = CMTimeRange(start: .zero, duration: clip.duration)
        let video = AVAssetReaderVideoCompositionOutput(videoTracks: [plan.video], videoSettings: VideoEncoding.bgra)
        video.videoComposition = plan.composition
        video.alwaysCopiesSampleData = false
        guard reader.canAdd(video) else {
            throw Issue.encode.diagnostic("AVAssetReader.canAdd returned false for AVAssetReaderVideoCompositionOutput (32BGRA)")
        }
        reader.add(video)
        let writer = try await Issue.encode.diagnosing("AVAssetWriter(outputURL: motion.mov, fileType: .mov)") {
            try AVAssetWriter(outputURL: pair.movie, fileType: .mov)
        }
        writer.movieTimeScale = Clip.scale
        writer.metadata = [PairMetadata.identifier(id)]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: VideoEncoding.videoSettings(size))
        input.mediaTimeScale = Clip.scale
        let pixels = VideoEncoding.adaptor(input, size: size)
        let timed = try PairMetadata.stillInput()
        let metadata = AVAssetWriterInputMetadataAdaptor(assetWriterInput: timed)
        guard writer.canAdd(input) else {
            throw Issue.encode.diagnostic("AVAssetWriter.canAdd returned false for H.264 video (\(size))")
        }
        writer.add(input)
        guard writer.canAdd(timed) else {
            throw Issue.identifiers.diagnostic("AVAssetWriter.canAdd returned false for mdta/\(PairMetadata.stillKey) (mebx)")
        }
        writer.add(timed)
        let audio = try plan.audio.map { try audioIO(track: $0, reader: reader, writer: writer) }
        defer {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
        }
        guard reader.startReading() else {
            throw Issue.encode.diagnostic("AVAssetReader.startReading() failed on the clip composition (status=\(reader.status.rawValue))",
                                          underlying: reader.error)
        }
        guard writer.startWriting() else {
            throw Issue.encode.diagnostic("AVAssetWriter.startWriting() failed on motion.mov (status=\(writer.status.rawValue))",
                                          underlying: writer.error)
        }
        writer.startSession(atSourceTime: .zero)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await writeVideo(video, input: input, pixels: pixels, writer: writer, clip: clip,
                                     folder: pair.folder, progress: progress)
            }
            group.addTask {
                let marker = PairMetadata.stillGroup(time: clip.stillTime, end: clip.duration)
                let range = marker.timeRange
                guard range.start.isNumeric, range.start >= .zero, range.duration.isNumeric,
                      range.duration > .zero, CMTimeRangeGetEnd(range) <= clip.duration else {
                    throw Issue.identifiers.diagnostic("Invalid write range for mdta/\(PairMetadata.stillKey) (start=\(range.start.seconds) s, duration=\(range.duration.seconds) s, clip=\(clip.duration.seconds) s)")
                }
                try await Issue.identifiers.diagnosing("AVAssetWriterInput.isReadyForMoreMediaData for mdta/\(PairMetadata.stillKey)") {
                    try await VideoEncoding.wait(timed, writer: writer)
                }
                guard metadata.append(marker) else {
                    throw Issue.identifiers.diagnostic(
                        "AVAssetWriterInputMetadataAdaptor.append(mdta/\(PairMetadata.stillKey), start=\(range.start.seconds) s, duration=\(range.duration.seconds) s) returned false (writer status=\(writer.status.rawValue))",
                        underlying: writer.error
                    )
                }
                timed.markAsFinished()
            }
            if let (output, audioInput) = audio {
                group.addTask {
                    while let sample = output.copyNextSampleBuffer() {
                        try await VideoEncoding.wait(audioInput, writer: writer)
                        guard audioInput.append(sample) else { throw writer.error ?? Issue.encode }
                    }
                    audioInput.markAsFinished()
                }
            }
            do {
                for try await _ in group {}
            } catch {
                group.cancelAll()
                if reader.status == .reading { reader.cancelReading() }
                if writer.status == .writing { writer.cancelWriting() }
                throw error
            }
        }
        guard reader.status != .failed else {
            throw Issue.encode.diagnostic("AVAssetReader failed while reading the clip composition", underlying: reader.error)
        }
        try await Issue.encode.diagnosing("AVAssetWriter.finishWriting() for motion.mov (session end=\(clip.duration.seconds) s)") {
            try await VideoEncoding.finish(writer, at: clip.duration)
        }
        let motion = AVURLAsset(url: pair.movie, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let generator = AVAssetImageGenerator(asset: motion)
        generator.requestedTimeToleranceAfter = .zero
        generator.requestedTimeToleranceBefore = .zero
        let (cover, actual) = try await Issue.validation.diagnosing(
            "AVAssetImageGenerator.image(at: \(clip.stillTime.seconds) s, toleranceBefore=0, toleranceAfter=0)"
        ) {
            try await generator.image(at: clip.stillTime)
        }
        guard actual.isNumeric, abs((actual - clip.stillTime).seconds) < 0.001 else {
            throw Issue.validation.diagnostic("AVAssetImageGenerator.image(at: \(clip.stillTime.seconds) s) returned a frame at \(actual.seconds) s")
        }
        try PairMetadata.writeJPEG(cover, id: id, to: pair.photo)
        try await PairMetadata.validate(pair, id: id, clip: clip)
    }

    private static func audioIO(track: AVAssetTrack, reader: AVAssetReader, writer: AVAssetWriter)
        throws -> (AVAssetReaderAudioMixOutput, AVAssetWriterInput) {
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2
        ])
        output.audioTimePitchAlgorithm = .spectral
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVEncoderBitRateKey: 128_000,
            AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2
        ])
        guard reader.canAdd(output), writer.canAdd(input) else { throw Issue.encode }
        reader.add(output)
        writer.add(input)
        return (output, input)
    }

    private static func writeVideo(_ video: AVAssetReaderVideoCompositionOutput, input: AVAssetWriterInput,
                                   pixels: AVAssetWriterInputPixelBufferAdaptor, writer: AVAssetWriter,
                                   clip: Clip, folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        var spool: ReverseFrames?
        if clip.reversed { spool = try ReverseFrames(folder: folder) }
        defer { spool?.close() }
        var last: CVPixelBuffer?
        let looks = clip.look.map { LookRenderer(look: $0) }
        for index in 0..<clip.frameCount {
            try Task.checkCancellation()
            var buffer = autoreleasepool { video.copyNextSampleBuffer().flatMap { CMSampleBufferGetImageBuffer($0) } }
            if let looks, let source = buffer { buffer = try looks.apply(source, into: VideoEncoding.makeBuffer(pixels)) }
            if let buffer { last = buffer }
            guard let last, buffer != nil || index == clip.frameCount - 1 else { throw Issue.noVideo }
            if let spool {
                try spool.write(last)
                progress(Double(index + 1) / Double(clip.frameCount) * 0.5)
            } else {
                try await append(last, index: index, end: clip.duration, input: input, writer: writer)
                progress(Double(index + 1) / Double(clip.frameCount))
            }
        }
        if let spool {
            for index in stride(from: clip.frameCount - 1, through: 0, by: -1) {
                try Task.checkCancellation()
                let buffer = try VideoEncoding.makeBuffer(pixels)
                try spool.read(index: index, into: buffer)
                let outputIndex = clip.frameCount - 1 - index
                try await append(buffer, index: outputIndex, end: clip.duration, input: input, writer: writer)
                progress(0.5 + Double(outputIndex + 1) / Double(clip.frameCount) * 0.5)
            }
        }
        while video.copyNextSampleBuffer() != nil { try Task.checkCancellation() }
        input.markAsFinished()
    }

    private static func append(_ buffer: CVPixelBuffer, index: Int, end: CMTime, input: AVAssetWriterInput,
                               writer: AVAssetWriter) async throws {
        try await VideoEncoding.wait(input, writer: writer)
        let time = CMTime(value: Int64(index), timescale: Clip.fps)
        try VideoEncoding.append(buffer, at: time, duration: min(Clip.frame, end - time), to: input, writer: writer)
    }
}

private final class ReverseFrames {
    private let url: URL
    private let file: FileHandle
    private var frameBytes = 0
    private var rowBytes = 0

    init(folder: URL) throws {
        url = folder.appendingPathComponent("reverse.tmp")
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw Issue.storage }
        file = try FileHandle(forUpdating: url)
    }

    func close() {
        try? file.close()
        try? FileManager.default.removeItem(at: url)
    }

    func write(_ buffer: CVPixelBuffer) throws {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { throw Issue.encode }
        rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        frameBytes = rowBytes * CVPixelBufferGetHeight(buffer)
        try file.write(contentsOf: Data(bytesNoCopy: address, count: frameBytes, deallocator: .none))
    }

    func read(index: Int, into buffer: CVPixelBuffer) throws {
        try file.seek(toOffset: UInt64(index * frameBytes))
        guard let data = try file.read(upToCount: frameBytes), data.count == frameBytes else { throw Issue.storage }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let destination = CVPixelBufferGetBaseAddress(buffer) else { throw Issue.encode }
        let outputStride = CVPixelBufferGetBytesPerRow(buffer)
        let bytes = CVPixelBufferGetWidth(buffer) * 4
        data.withUnsafeBytes { source in
            guard let base = source.baseAddress else { return }
            for row in 0..<CVPixelBufferGetHeight(buffer) {
                destination.advanced(by: row * outputStride).copyMemory(from: base.advanced(by: row * rowBytes),
                                                                        byteCount: bytes)
            }
        }
    }
}

enum PhotoLibrary {
    static func validate(_ pair: LivePair) async throws -> PHLivePhoto {
        let stream = AsyncThrowingStream<PHLivePhoto, Error> { continuation in
            let request = PHLivePhoto.request(withResourceFileURLs: [pair.photo, pair.movie],
                                              placeholderImage: nil, targetSize: .zero, contentMode: .aspectFit) { live, info in
                if (info[PHLivePhotoInfoCancelledKey] as? Bool) == true {
                    continuation.finish(throwing: CancellationError())
                } else if let problem = info[PHLivePhotoInfoErrorKey] {
                    continuation.finish(throwing: Issue.validation.diagnostic(
                        "PHLivePhoto.request(still.jpg, motion.mov) reported PHLivePhotoInfoErrorKey",
                        underlying: problem as? Error
                    ))
                } else if (info[PHLivePhotoInfoIsDegradedKey] as? Bool) != true {
                    if let live { continuation.yield(live) }
                    continuation.finish()
                }
            }
            continuation.onTermination = { reason in
                if case .cancelled = reason { PHLivePhoto.cancelRequest(withRequestID: request) }
            }
        }
        return try await withThrowingTaskGroup(of: PHLivePhoto.self) { group in
            group.addTask {
                for try await live in stream { return live }
                try Task.checkCancellation()
                throw Issue.validation.diagnostic("PHLivePhoto.request(still.jpg, motion.mov) returned no non-degraded Live Photo")
            }
            group.addTask {
                try await Task.sleep(for: .seconds(25))
                throw Issue.validation.diagnostic("PHLivePhoto.request(still.jpg, motion.mov) timed out after 25 s")
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else {
                throw Issue.validation.diagnostic("PHLivePhoto.request(still.jpg, motion.mov) ended without a result")
            }
            return result
        }
    }

    static func authorize() async throws {
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let status = current == .notDetermined ? await PHPhotoLibrary.requestAuthorization(for: .addOnly) : current
        guard status == .authorized || status == .limited else { throw Issue.permission }
    }

    static func save(_ pair: LivePair) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let creation = PHAssetCreationRequest.forAsset()
            creation.addResource(with: .photo, fileURL: pair.photo, options: nil)
            creation.addResource(with: .pairedVideo, fileURL: pair.movie, options: nil)
        }
    }
}

struct LookRenderer {
    let look: Look
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let color = CGColorSpace(name: CGColorSpace.itur_709)!

    init(look: Look) { self.look = look }

    func apply(_ source: CVPixelBuffer, into target: CVPixelBuffer) throws -> CVPixelBuffer {
        let image = CIImage(cvPixelBuffer: source).applyingFilter(look.filterName)
        context.render(image, to: target, bounds: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(source),
                                                         height: CVPixelBufferGetHeight(source)), colorSpace: color)
        return target
    }

    static func preview(_ image: CGImage, look: Look?) -> CGImage {
        guard let look else { return image }
        let output = CIImage(cgImage: image).applyingFilter(look.filterName)
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(output, from: output.extent) ?? image
    }
}
