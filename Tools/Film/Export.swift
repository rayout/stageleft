import AVFoundation
import AppKit

enum FilmError: Error { case writer, buffer, context, track, export }

@main
struct Export {
    static func main() async throws {
        if CommandLine.arguments.contains("--proof") {
            Sequence().proof()
        } else if CommandLine.arguments.contains("--video") {
            try render(Sequence(), to: file(prefix + "video.mov"))
        } else {
            try await combine(video: file(prefix + "video.mov"), audio: file("track.wav"), to: file(prefix + "master.mp4"))
        }
    }

    static func render(_ sequence: Sequence, to url: URL) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 4_600_000, AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: fps, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? FilmError.writer }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw FilmError.buffer }
        for i in 0..<(seconds * fps) {
            try autoreleasepool {
                while !input.isReadyForMoreMediaData {
                    if writer.status != .writing { throw writer.error ?? FilmError.writer }
                    Thread.sleep(forTimeInterval: 0.001)
                }
                var output: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output) == kCVReturnSuccess, let b = output
                else { throw FilmError.buffer }
                try paint(b, sequence, Double(i) / Double(fps))
                let at = CMTime(value: Int64(i), timescale: Int32(fps))
                guard adaptor.append(b, withPresentationTime: at) else { throw writer.error ?? FilmError.writer }
                if i % fps == 0 { print("Rendered \(i / fps)s"); fflush(stdout) }
            }
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(seconds), timescale: 1))
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status != .completed { throw writer.error ?? FilmError.writer }
    }

    static func paint(_ b: CVPixelBuffer, _ sequence: Sequence, _ time: Double) throws {
        CVPixelBufferLockBaseAddress(b, [])
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        guard let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b),
                                space: rgb, bitmapInfo: bitmap) else { throw FilmError.context }
        c.topDown(height)
        sequence.render(c, time)
    }

    // Encode the PCM track directly in the final container. Passing an already compressed
    // audio edit list through a second export can trim the AAC priming interval twice.
    static func combine(video: URL, audio: URL, to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        var sources: [(AVAssetReader, AVAssetReaderTrackOutput, AVAssetWriterInput)] = []
        for (src, kind) in [(video, AVMediaType.video), (audio, AVMediaType.audio)] {
            let asset = AVURLAsset(url: src)
            guard let track = try await asset.loadTracks(withMediaType: kind).first,
                  let format = try await track.load(.formatDescriptions).first else { throw FilmError.track }
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            reader.add(output)
            let aac: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192000
            ]
            let input = AVAssetWriterInput(mediaType: kind, outputSettings: kind == .audio ? aac : nil,
                                           sourceFormatHint: format)
            writer.add(input)
            guard reader.startReading() else { throw reader.error ?? FilmError.track }
            sources.append((reader, output, input))
        }
        guard writer.startWriting() else { throw writer.error ?? FilmError.writer }
        writer.startSession(atSourceTime: .zero)
        while !sources.isEmpty {
            var progress = false
            for index in sources.indices.reversed() {
                let (reader, output, input) = sources[index]
                guard writer.status == .writing else { throw writer.error ?? FilmError.writer }
                guard input.isReadyForMoreMediaData else { continue }
                if let sample = output.copyNextSampleBuffer() {
                    guard input.append(sample) else { throw writer.error ?? FilmError.writer }
                } else {
                    guard reader.status == .completed else { throw reader.error ?? FilmError.track }
                    input.markAsFinished()
                    sources.remove(at: index)
                }
                progress = true
            }
            if !progress { try await Task.sleep(nanoseconds: 1_000_000) }
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(seconds), timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? FilmError.export }
    }
}
