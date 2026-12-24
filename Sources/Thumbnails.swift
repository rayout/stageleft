import AppKit
import ScreenCaptureKit

// One short-lived capture session per open panel.
final class Thumbnails {
    let sources = WindowSources()
    private typealias ImageResult = (image:CGImage,date:Date?)
    typealias Capture = @MainActor (SCWindow,Int,CGSize?) async throws -> CGImage?
    private let capture: Capture?
    private var candidates = [Candidate]()
    private weak var model: PickerState?
    private var revision: UInt64 = 0
    private var requests = [WindowID:Task<Void,Never>]()
    private var wanted = [WindowID]()
    private var visible = Set<WindowID>()
    private var completed = Set<WindowID>()
    private var hidden = Set<WindowID>()
    private var checking:Task<Void,Never>?
    private var recent = [WindowID]()
    private var maxPixels = 500
    private(set) var captureCount = 0
    var onUnavailable: (WindowID)->Void = { _ in }
    var onReady: (WindowID)->Void = { _ in }

    init(capture:Capture? = nil) {
        self.capture = capture
    }

    func clear() {
        revision &+= 1
        sources.clear()
        candidates.removeAll()
        for request in requests.values { request.cancel() }
        requests.removeAll()
        checking?.cancel()
        checking = nil
        hidden.removeAll()
        wanted.removeAll()
        visible.removeAll()
        completed.removeAll()
        recent.removeAll()
        model = nil
    }

    func begin(_ candidates:[Candidate],model:PickerState) {
        clear()
        model.visibility = { _,_ in }
        guard model.style != .list else { return }
        self.candidates = candidates
        self.model = model
        maxPixels = [420,550,680][model.profile.size]
        let stamp = revision
        // A disappearing view from the previous presentation can have the
        // same WindowID. Never let it cancel a newly visible card.
        model.visibility = { [weak self] id, visible in
            guard let self, self.revision == stamp else { return }
            self.display(id,visible:visible)
        }
        let initial = model.layout.visibleRange(selected:model.position,count:model.cards.count)
        for item in model.cards[initial] where item.enabled { display(item.id,visible:true) }
    }

    private func display(_ id:WindowID,visible onScreen:Bool) {
        guard let model, model.cards.contains(where:{ $0.id == id && $0.enabled }) else { return }
        if onScreen {
            visible.insert(id)
            if !completed.contains(id) && !wanted.contains(id) && requests[id] == nil { wanted.append(id) }
        } else {
            visible.remove(id)
            wanted.removeAll { $0 == id }
            onUnavailable(id)
        }
        pump()
    }

    func canPreview(_ id:WindowID) -> Bool {
        guard visible.contains(id),let window = candidates.first(where:{ $0.id == id && $0.selectable }),
              !window.app.isTerminated,let bundle = window.app.bundleIdentifier else { return false }
        return CGPreflightScreenCaptureAccess() && Access.allowed(bundle)
    }

    // At most one extra still, only for the already visible card. Do not warm
    // other apps, search all Spaces, or keep the larger image after hover.
    @MainActor func detail(for id:WindowID,pixels:Int) async -> CGImage? {
        guard !Task.isCancelled,canPreview(id),let entry = candidates.first(where:{ $0.id == id }),
              !entry.minimized,!entry.app.isHidden,!entry.isOtherSpace else { return nil }
        let stamp = revision
        let result:CGImage?
        guard let source = sources.visibleSource(for:id),source.owningApplication?.processID == id.pid,
              !WindowPerspective.projected(source.frame.size,original:entry.bounds?.size) else { return nil }
        captureCount += 1
        result = try? await (capture ?? Self.snapshot)(source,pixels,entry.bounds?.size)
        guard !Task.isCancelled,stamp == revision,canPreview(id) else { return nil }
        return result
    }

    private func loading(_ value:Bool,for id:WindowID) {
        guard let model, let i = model.cards.firstIndex(where:{ $0.id == id }),
              model.cards[i].loading != value else { return }
        model.cards[i].loading = value
    }


    @MainActor private func image(for entry:Candidate,pixels:Int) async throws -> ImageResult? {
        guard let bundle = entry.app.bundleIdentifier, !entry.app.isTerminated,
              Access.allowed(bundle),CGPreflightScreenCaptureAccess() else { return nil }
        do {
            if let frame = try await liveImage(for:entry,pixels:pixels,bundle:bundle) { return (frame,nil) }
        } catch {
            throw error
        }
        return nil
    }

    @MainActor private func liveImage(for entry:Candidate,pixels:Int,bundle:String) async throws -> CGImage? {
        return try await systemFrame(for:entry,pixels:pixels,bundle:bundle,includeAll:true)
    }


    @MainActor private func systemFrame(for entry:Candidate,pixels:Int,bundle:String,includeAll:Bool) async throws -> CGImage? {
        guard let source = try await sources.window(for:entry.id,among:candidates,includeAll:includeAll)
        else { return nil }
        for delay in [UInt64(0),100_000_000,230_000_000] {
            if delay > 0 { try await Task.sleep(nanoseconds:delay) }
            try Task.checkCancellation()
            guard visible.contains(entry.id), model?.cards.contains(where:{ $0.id == entry.id }) == true,
                  !entry.app.isTerminated,Access.allowed(bundle),CGPreflightScreenCaptureAccess() else { return nil }
            captureCount += 1
            do {
                if let frame = try await (capture ?? Self.snapshot)(source,pixels,entry.bounds?.size) { return frame }
            } catch { if !Self.retryable(error) { throw error } }
        }
        return nil
    }

    private func pump() {
        guard let model else { return }
        let stamp = revision
        while requests.count < 3, !wanted.isEmpty {
            let id = wanted.removeFirst()
            guard visible.contains(id), !completed.contains(id), requests[id] == nil,
                  let entry = candidates.first(where:{ $0.id == id }) else { continue }
            let pixels = maxPixels
            requests[id] = Task { @MainActor [weak self,weak model] in
                guard let self, self.revision == stamp, !Task.isCancelled, let model else { return }
                let image:ImageResult?
                do {
                    image = self.visible.contains(id) ? try await self.image(for:entry,pixels:pixels) : nil
                } catch {
                    guard !Task.isCancelled, self.revision == stamp else { return }
                    self.hidden.remove(id)
                    image = nil
                }
                guard !Task.isCancelled, self.revision == stamp else { return }
                self.requests[id] = nil
                guard self.visible.contains(id), let index = model.cards.firstIndex(where:{ $0.id == id }) else {
                    self.pump()
                    return
                }
                self.completed.insert(id)
                if let image, !entry.app.isTerminated, CGPreflightScreenCaptureAccess(),
                   let bundle = entry.app.bundleIdentifier,Access.allowed(bundle) {
                    self.hidden.remove(id)
                    model.cards[index].rememberedAt = image.date
                    model.cards[index].image = NSImage(cgImage:image.image,size:.zero)
                    self.recent.append(id)
                    while self.recent.count > 24, let i = self.recent.firstIndex(where:{ !self.visible.contains($0) }) {
                        let drop = self.recent.remove(at:i)
                        self.completed.remove(drop)
                        if let old = model.cards.firstIndex(where:{ $0.id == drop }) {
                            model.cards[old].image = nil
                            model.cards[old].rememberedAt = nil
                            model.cards[old].loading = true
                        }
                    }
                } else if model.cards[index].rememberedAt != nil {
                    model.cards[index].image = nil
                    model.cards[index].rememberedAt = nil
                    self.onUnavailable(id)
                }
                self.loading(false,for:id)
                if model.cards[index].image != nil { self.onReady(id) }
                self.pump()
            }
        }
    }

    static func retryable(_ error:Error) -> Bool {
        guard !(error is CancellationError) else { return false }
        let e = error as NSError
        guard e.domain == SCStreamErrorDomain else { return false }
        switch SCStreamError.Code(rawValue:e.code) {
        case .failedToStart, .failedApplicationConnectionInterrupted, .internalError, .noWindowList, .noCaptureSource:
            return true
        default: return false
        }
    }

    static func configuration(for size:CGSize,pixels:Int) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        let ratio = max(0.25,min(4.0,size.width/max(1,size.height)))
        config.width = Int(min(Double(pixels), Double(pixels)*ratio))
        config.height = Int(min(Double(pixels), Double(pixels)/ratio))
        config.showsCursor = false
        // Stage Manager may supply a ~95 pt surface even for a full-size
        // Finder window. Without upscaling the rest of the output is transparent.
        config.scalesToFit = true
        config.preservesAspectRatio = true
        config.ignoreShadowsSingleWindow = true
        config.capturesAudio = false
        return config
    }

    static func snapshot(_ window: SCWindow,_ pixels:Int,_ original:CGSize? = nil) async throws -> CGImage? {
        guard CGPreflightScreenCaptureAccess(),!Task.isCancelled else { return nil }
        let surface = window.frame.size
        let projected = window.isOnScreen && WindowPerspective.projected(surface,original:original)
        let filter = SCContentFilter(desktopIndependentWindow:window)
        // Avoid first enlarging a tiny raster and then resampling it again.
        let native = max(1,Int((max(surface.width,surface.height)*CGFloat(filter.pointPixelScale)).rounded()))
        let config = configuration(for:surface,pixels:min(native,pixels))
        let image:CGImage
        if #available(macOS 26,*) {
            // An off-Space full-screen window can reject the stream configuration
            // (-3811) while the single-screenshot API returns its complete image.
            let options = SCScreenshotConfiguration()
            options.width = config.width
            options.height = config.height
            options.dynamicRange = .sdr
            options.showsCursor = false
            options.ignoreClipping = true
            options.ignoreShadows = true
            options.includeChildWindows = false
            let output = try await SCScreenshotManager.captureScreenshot(contentFilter:filter,configuration:options)
            guard let frame = output.sdrImage else { return nil }
            image = frame
        } else {
            image = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
        }
        guard !Task.isCancelled,hasContent(image) else { return nil }
        if projected,let original {
            return WindowPerspective.corrected(image,original:original,pixels:pixels) ?? image
        }
        return image
    }

    static func hasContent(_ image:CGImage,minimumSamples:Int = 1) -> Bool {
        guard let c = CGContext(data:nil,width:8,height:8,bitsPerComponent:8,bytesPerRow:32,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        c.draw(image,in:CGRect(x:0,y:0,width:8,height:8))
        guard let data = c.data?.assumingMemoryBound(to:UInt8.self) else { return false }
        var count = 0
        for i in stride(from:0,to:256,by:4) where data[i+3]>4 && (data[i]>3 || data[i+1]>3 || data[i+2]>3) {
            count += 1
            if count >= minimumSamples { return true }
        }
        return false
    }
}
