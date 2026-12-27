import CoreGraphics
import Foundation

// Pressure affects only the small working set, never the number of open
// windows retained. Don't scan or decode the cold cache on a pressure event.
struct PreviewBudget {
    private(set) var recent = [CGWindowID]()
    private(set) var capacity = 4

    mutating func record(_ id:CGWindowID) -> [CGWindowID] {
        forget(id)
        recent.append(id)
        return trim()
    }

    mutating func forget(_ id:CGWindowID) {
        recent.removeAll { $0 == id }
    }

    mutating func adjust(_ pressure:DispatchSource.MemoryPressureEvent) -> [CGWindowID] {
        capacity = pressure.contains(.critical) ? 0 : pressure.contains(.warning) ? 1 : 4
        return trim()
    }

    private mutating func trim() -> [CGWindowID] {
        let count = recent.count - capacity
        guard count > 0 else { return [] }
        let cold = Array(recent.prefix(count))
        recent.removeFirst(count)
        return cold
    }
}

// Only the remembered window cache uses this representation. Visible
// cards keep their decoded image until their picker session ends.
final class PreviewPixels {
    private enum Storage {
        case raw(CGImage)
        case packed(Packed)
    }

    private var storage:Storage
    private var encoding:Task<Void,Never>?
    let longEdge:Int

    init(_ image:CGImage) {
        longEdge = max(image.width,image.height)
        storage = .raw(image)
    }
    deinit { encoding?.cancel() }

    var byteCount:Int {
        switch storage {
        case .raw(let image):return image.bytesPerRow * image.height
        case .packed(let packed):return packed.data.length
        }
    }

    func compact(constrained:Bool = false) {
        guard encoding == nil, case .raw(let image) = storage,
              byteCount >= (constrained ? 16 : 128)*1024 else { return }
        encoding = Task(priority:.utility) { @MainActor [weak self] in
            guard !Task.isCancelled,let packed = await Encoder.shared.pack(image),!Task.isCancelled else { return }
            self?.storage = .packed(packed)
        }
    }

    @MainActor func read() async -> CGImage? {
        switch storage {
        case .raw(let image):return image
        case .packed(let packed):return await packed.unpack()
        }
    }

    // Serialize writes so that preloading many windows needs only one
    // scratch buffer. Reads run independently and never wait for the writer.
    private actor Encoder {
        static let shared = Encoder()
        func pack(_ image:CGImage) -> Packed? {
            guard !Task.isCancelled else { return nil }
            return autoreleasepool { Packed(image) }
        }
    }

    private struct Packed {
        let data:NSData
        let width,height,stride:Int
        let space:CGColorSpace
        let format:CGBitmapInfo
        let interpolate:Bool
        let intent:CGColorRenderingIntent

        init?(_ image:CGImage) {
            let size = image.bytesPerRow * image.height
            guard image.bitsPerComponent == 8,image.bitsPerPixel == 32,
                  image.decode == nil,let space = image.colorSpace,space.model == .rgb,
                  let bytes = image.dataProvider?.data,CFDataGetLength(bytes) == size,
                  let data = try? (bytes as NSData).compressed(using:.lz4),
                  data.length <= size - size/8 else { return nil }
            self.data = data
            self.space = space
            width = image.width
            height = image.height
            stride = image.bytesPerRow
            format = image.bitmapInfo
            interpolate = image.shouldInterpolate
            intent = image.renderingIntent
        }

        func unpack() async -> CGImage? {
            guard !Task.isCancelled,let bytes = try? data.decompressed(using:.lz4),
                  bytes.length == stride * height,let provider = CGDataProvider(data:bytes as CFData)
            else { return nil }
            return CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,
                bytesPerRow:stride,space:space,bitmapInfo:format,provider:provider,decode:nil,
                shouldInterpolate:interpolate,intent:intent)
        }
    }
}
