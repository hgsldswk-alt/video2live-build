import AVFoundation
import CoreImage
import ImageIO
import Foundation

struct MovieSource {
    let asset: AVURLAsset
    let video: AVAssetTrack
    let range: CMTimeRange
    let size: CGSize
    let transform: CGAffineTransform
    let isHDR: Bool

    static func open(_ url: URL) async throws -> Self {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard try await asset.load(.isReadable), !(try await asset.load(.hasProtectedContent)),
              let video = try await asset.loadTracks(withMediaType: .video).first else { throw Issue.noVideo }
        async let duration = asset.load(.duration)
        async let timeRange = video.load(.timeRange)
        async let size = video.load(.naturalSize)
        async let matrix = video.load(.preferredTransform)
        async let formats = video.load(.formatDescriptions)
        let (assetDuration, trackRange, dimensions, orientation, descriptions) =
            try await (duration, timeRange, size, matrix, formats)
        let range = CMTimeRangeGetIntersection(trackRange, otherRange: CMTimeRange(start: .zero, duration: assetDuration))
        guard Clip.ticks(range.duration) > 0, dimensions.width.isFinite, dimensions.height.isFinite,
              dimensions.width > 0, dimensions.height > 0 else { throw Issue.noVideo }
        let hdr = descriptions.contains { description in
            let transfer = CMFormatDescriptionGetExtension(description,
                extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
            return transfer == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String
                || transfer == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String
        }
        var transform = orientation
        if let description = descriptions.first {
            let pixels = CMVideoFormatDescriptionGetPresentationDimensions(description, usePixelAspectRatio: false,
                                                                            useCleanAperture: true)
            let display = CMVideoFormatDescriptionGetPresentationDimensions(description, usePixelAspectRatio: true,
                                                                             useCleanAperture: true)
            if pixels.height > 0, pixels.width > 0, display.height > 0, display.width > 0 {
                let pixelRatio = pixels.width / pixels.height
                let correction = (display.width / display.height) / pixelRatio
                if abs(dimensions.width / dimensions.height - pixelRatio) < 0.005 && abs(correction - 1) > 0.005 {
                    transform = CGAffineTransform(scaleX: correction, y: 1).concatenating(orientation)
                }
            }
        }
        return Self(asset: asset, video: video, range: range, size: dimensions, transform: transform,
                    isHDR: hdr || video.hasMediaCharacteristic(.containsHDRVideo))
    }

    func geometry(_ clip: Clip, screenRatio: CGFloat, maxSide: CGFloat) -> (CGSize, CGAffineTransform) {
        let bounds = CGRect(origin: .zero, size: size).applying(transform).standardized
        let target = clip.aspect == .full
            ? CGSize(width: maxSide * min(1, screenRatio), height: maxSide / max(1, screenRatio))
            : CGSize(width: bounds.width, height: bounds.height)
        let canvas = VideoEncoding.canvas(target, maxSide: maxSide)
        let horizontal = canvas.width / bounds.width
        let vertical = canvas.height / bounds.height
        let zoom = clip.aspect == .full ? max(horizontal, vertical) : min(horizontal, vertical)
        let overflowX = canvas.width - bounds.width * zoom
        let overflowY = canvas.height - bounds.height * zoom
        let positionX = overflowX * (0.5 + CGFloat(clip.panX) / 2)
        let positionY = overflowY * (0.5 + CGFloat(clip.panY) / 2)
        let matrix = transform
            .concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
            .concatenating(CGAffineTransform(scaleX: zoom, y: zoom))
            .concatenating(CGAffineTransform(translationX: positionX, y: positionY))
        return (canvas, matrix)
    }

    func composition(_ clip: Clip, screenRatio: CGFloat, maxSide: CGFloat,
                     track: AVAssetTrack, range: CMTimeRange) -> AVVideoComposition {
        let (canvas, matrix) = geometry(clip, screenRatio: screenRatio, maxSide: maxSide)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(matrix, at: range.start)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = range
        instruction.layerInstructions = [layer]
        let video = AVMutableVideoComposition()
        video.renderSize = canvas
        video.frameDuration = Clip.frame
        video.instructions = [instruction]
        video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return video
    }

    func generator(clip: Clip, screenRatio: CGFloat, maxSide: CGFloat) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.videoComposition = composition(clip, screenRatio: screenRatio, maxSide: maxSide,
                                                  track: video, range: range)
        generator.requestedTimeToleranceBefore = Clip.frame
        generator.requestedTimeToleranceAfter = .zero
        return generator
    }
}

enum VideoEncoding {
    static let sdr: [String: String] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
    ]
    static let bgra = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]

    static func canvas(_ size: CGSize, maxSide: CGFloat) -> CGSize {
        let fit = maxSide / max(size.width, size.height)
        let scale = min(fit, max(1, 64 / min(size.width, size.height)))
        return CGSize(width: max(2, floor(size.width * scale / 2) * 2),
                      height: max(2, floor(size.height * scale / 2) * 2))
    }

    static func videoSettings(_ size: CGSize) -> [String: Any] {
        [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height), AVVideoColorPropertiesKey: sdr,
            AVVideoCompressionPropertiesKey: [
                AVVideoExpectedSourceFrameRateKey: 30, AVVideoAllowFrameReorderingKey: false,
                AVVideoAverageBitRateKey: max(1_000_000, Int(size.width * size.height * 4))
            ]
        ]
    }

    static func adaptor(_ input: AVAssetWriterInput, size: CGSize) -> AVAssetWriterInputPixelBufferAdaptor {
        var attributes = bgra
        attributes[kCVPixelBufferWidthKey as String] = UInt32(size.width)
        attributes[kCVPixelBufferHeightKey as String] = UInt32(size.height)
        return AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attributes)
    }

    static func wait(_ input: AVAssetWriterInput, writer: AVAssetWriter) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing, ContinuousClock.now < deadline else { throw writer.error ?? Issue.encode }
            try await Task.sleep(for: .milliseconds(5))
        }
        try Task.checkCancellation()
    }

    static func makeBuffer(_ adaptor: AVAssetWriterInputPixelBufferAdaptor) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let buffer else { throw Issue.encode }
        return buffer
    }

    static func append(_ buffer: CVPixelBuffer, at time: CMTime, duration: CMTime,
                       to input: AVAssetWriterInput, writer: AVAssetWriter) throws {
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey,
                              kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey,
                              kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey,
                              kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                           formatDescriptionOut: &format) == noErr,
              let format else { throw Issue.encode }
        var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: format,
            sampleTiming: &timing, sampleBufferOut: &sample
        ) == noErr, let sample, input.append(sample) else { throw writer.error ?? Issue.encode }
    }

    static func finish(_ writer: AVAssetWriter, at end: CMTime) async throws {
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Issue.encode }
        try Task.checkCancellation()
    }
}

enum AnimatedInput {
    static func writeGIF(_ url: URL, to output: URL) async throws {
        let head = try FileHandle(forReadingFrom: url).read(upToCount: 6) ?? Data()
        if String(data: head, encoding: .ascii)?.hasPrefix("GIF8") != true {
            try await writeStill(url, to: output)
            return
        }
        let frames = try GIFFrames(url: url)
        try await writeFrames(to: output, size: VideoEncoding.canvas(frames.size, maxSide: 1920)) { _ in
            guard let (frame, delay) = try frames.next() else { return nil }
            return (CIImage(cgImage: frame), delay)
        }
    }

    static func writeStill(_ url: URL, to output: URL) async throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1920,
              ] as CFDictionary) else { throw Issue.input }
        let still = CIImage(cgImage: image)
        let extent = still.extent
        let size = VideoEncoding.canvas(extent.size, maxSide: 1920)
        let frames = 90
        try await writeFrames(to: output, size: size) { index in
            guard index < frames else { return nil }
            let inset = CGFloat(index) / CGFloat(frames) * 0.04
            return (still.cropped(to: extent.insetBy(dx: extent.width * inset, dy: extent.height * inset)), Clip.frame)
        }
    }

    #if DEBUG
    static func writeSeed(_ image: CGImage, to output: URL) async throws {
        let source = CIImage(cgImage: image)
        let size = CGSize(width: 720, height: 480)
        let extent = source.extent
        try await writeFrames(to: output, size: size) { index in
            guard index < 150 else { return nil }
            let inset = CGFloat(index) / 150 * extent.width * 0.07
            return (source.cropped(to: extent.insetBy(dx: inset, dy: inset * 2 / 3)), Clip.frame)
        }
    }
    #endif

    private static func writeFrames(to output: URL, size: CGSize,
                                    frame: (Int) throws -> (CIImage, CMTime)?) async throws {
        let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
        defer { if writer.status == .writing { writer.cancelWriting() } }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: VideoEncoding.videoSettings(size))
        let adaptor = VideoEncoding.adaptor(input, size: size)
        guard writer.canAdd(input) else { throw Issue.encode }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Issue.encode }
        writer.startSession(atSourceTime: .zero)
        let context = CIContext()
        let color = CGColorSpace(name: CGColorSpace.itur_709)!
        let canvas = CGRect(origin: .zero, size: size)
        let background = CIImage(color: .black).cropped(to: canvas)
        var time = CMTime.zero
        var index = 0
        while true {
            try await VideoEncoding.wait(input, writer: writer)
            let delay: CMTime? = try autoreleasepool {
                guard let (image, delay) = try frame(index) else { return nil }
                let moved = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
                let scaled = moved.transformed(by: CGAffineTransform(scaleX: size.width / moved.extent.width,
                                                                      y: size.height / moved.extent.height))
                let buffer = try VideoEncoding.makeBuffer(adaptor)
                context.render(scaled.composited(over: background), to: buffer, bounds: canvas, colorSpace: color)
                try VideoEncoding.append(buffer, at: time, duration: delay, to: input, writer: writer)
                return delay
            }
            guard let delay else { break }
            index += 1
            time = time + delay
        }
        guard index >= 2 else { throw Issue.noVideo }
        input.markAsFinished()
        try await VideoEncoding.finish(writer, at: time)
    }
}
