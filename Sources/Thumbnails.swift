import AppKit
import ScreenCaptureKit

// One short-lived capture session per open panel.
final class Thumbnails {
    let sources = WindowSources()
    let memory = FocusedPreviews()
    private typealias ImageResult = (image:CGImage,date:Date?)
    typealias Capture = @MainActor (SCWindow,Int,CGSize?) async throws -> CGImage?
    private let capture: Capture?
    private var candidates = [Candidate]()
    private weak var model: PickerState?
    private(set) var revision: UInt64 = 0
    private var requests = [WindowID:Task<Void,Never>]()
    private var restoring = [WindowID:Task<Void,Never>]()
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
        memory.updated = { [weak self] window,image,date in
            // Focus and launch can finish after the panel has started a cold
            // request. Fill the exact card immediately, even after a miss.
            guard let self,self.capture == nil,let model = self.model,
                  let candidate = self.candidates.first(where:{ window.matches($0) }),
                  self.canPreview(candidate.id),
                  let i = model.cards.firstIndex(where:{ $0.id == candidate.id && $0.enabled }) else { return }
            if let live = model.cards[i].image,model.cards[i].rememberedAt == nil,
               !model.layout.preferSaved(live:live.size,saved:CGSize(width:image.width,height:image.height)) { return }
            model.cards[i].rememberedAt = date
            model.cards[i].image = NSImage(cgImage:image,size:.zero)
            self.onReady(candidate.id)
        }
        memory.removed = { [weak self] window in
            guard let self, let model = self.model,
                  let target = self.candidates.first(where:{ window.matches($0) }),
                  let i = model.cards.firstIndex(where:{ $0.id == target.id && $0.rememberedAt != nil }) else { return }
            model.cards[i].image = nil
            model.cards[i].rememberedAt = nil
            self.onUnavailable(target.id)
        }
    }

    func clear() {
        revision &+= 1
        sources.clear()
        candidates.removeAll()
        for request in requests.values { request.cancel() }
        requests.removeAll()
        for task in restoring.values { task.cancel() }
        restoring.removeAll()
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
        // A group can contain protected and unprotected apps. Keep protected
        // windows out of both source matching and in-memory preview lookup.
        self.candidates = candidates.filter { candidate in
            guard let bundle = candidate.app.bundleIdentifier else { return false }
            return model.options.privacy(for:bundle) == .normal
        }
        guard !self.candidates.isEmpty else { return }
        self.model = model
        maxPixels = model.layout.previewPixels
        let stamp = revision
        // A disappearing view from the previous presentation can have the
        // same WindowID. Never let it cancel a newly visible card.
        model.visibility = { [weak self] id, visible in
            guard let self, self.revision == stamp else { return }
            self.display(id,visible:visible)
        }
        let initial = model.layout.visibleRange(selected:model.position,count:model.cards.count)
        // Collect the whole range before filling the three slots. The
        // keyboard selection can be at the far end of this range.
        for item in model.cards[initial] where item.enabled { display(item.id,visible:true,batch:true) }
        pump()
    }

    private func display(_ id:WindowID,visible onScreen:Bool,batch:Bool = false) {
        guard let model, model.cards.contains(where:{ $0.id == id && $0.enabled && !$0.previewHidden }) else { return }
        if onScreen {
            visible.insert(id)
            if !completed.contains(id),!wanted.contains(id),requests[id] == nil,restoring[id] == nil {
                if capture == nil,let entry = candidates.first(where:{ $0.id == id }),memory.storedWindow(for:entry) != nil {
                    restore(entry)
                } else { wanted.append(id) }
            }
        } else {
            visible.remove(id)
            restoring.removeValue(forKey:id)?.cancel()
            wanted.removeAll { $0 == id }
            onUnavailable(id)
        }
        if !batch { pump() }
    }

    // Validate saved cards separately from the three live capture slots.
    // A cold ScreenCaptureKit enumeration must not block the fourth tile.
    private func restore(_ entry:Candidate) {
        let id = entry.id
        let stamp = revision
        restoring[id] = Task { @MainActor [weak self] in
            guard let self,!Task.isCancelled else { return }
            let saved = await self.memory.preview(entry,hiddenOnly:false)
            guard !Task.isCancelled,self.revision == stamp else { return }
            self.restoring[id] = nil
            guard self.visible.contains(id),let model = self.model,
                  let index = model.cards.firstIndex(where:{ $0.id == id && $0.enabled }) else { return }
            if let saved,self.canPreview(id) {
                model.cards[index].rememberedAt = saved.date
                model.cards[index].image = NSImage(cgImage:saved.image,size:.zero)
                if saved.preferSaved {
                    self.completed.insert(id)
                    self.keep(id,in:model)
                    self.loading(false,for:id)
                }
                self.onReady(id)
                if saved.preferSaved { return }
            }
            self.wanted.append(id)
            self.pump()
        }
    }

    func canPreview(_ id:WindowID) -> Bool {
        guard visible.contains(id),let window = candidates.first(where:{ $0.id == id && $0.selectable }),
              !window.app.isTerminated,let bundle = window.app.bundleIdentifier else { return false }
        return model?.options.privacy(for:bundle) == .normal && CGPreflightScreenCaptureAccess() && Access.allowed(bundle)
    }

    // A card can already contain a full-density frame, including an off-Space
    // snapshot. Recheck the live AX handle and server ID before reusing it.
    // Do not request pixels or resolve a menu-only window by title here.
    @MainActor func existingFrame(for id:WindowID) async -> CGImage? {
        guard capture == nil, !Task.isCancelled, canPreview(id),
              let entry = candidates.first(where:{ $0.id == id }),let target = entry.handle,
              let number = entry.captureID ?? sources.sourceID(for:id) else { return nil }
        let stamp = revision
        let state = await PreviewCapture().availability(PreviewWindow(target:target,id:number),original:entry.bounds?.size)
        guard state != .invalid, stamp == revision, !Task.isCancelled, canPreview(id),
              let card = model?.cards.first(where:{ $0.id == id && $0.enabled }),
              !card.loading, card.rememberedAt == nil, card.image != nil
        else { return nil }
        return card.liveFrame
    }

    // At most one extra still, only for the already visible card. Do not warm
    // other apps, search all Spaces, or keep the larger image after hover.
    @MainActor func detail(for id:WindowID,pixels:Int,rememberedAt:Date? = nil) async -> CGImage? {
        guard !Task.isCancelled,canPreview(id),let entry = candidates.first(where:{ $0.id == id }) else { return nil }
        let stamp = revision
        if let rememberedAt {
            // Revalidate the exact cached window. Never activate it or try
            // to take a second, larger screenshot of a hidden surface.
            guard capture == nil,let saved = await memory.preview(entry,hiddenOnly:false),
                  saved.date == rememberedAt,!Task.isCancelled,stamp == revision,canPreview(id)
            else { return nil }
            return saved.image
        }
        guard !entry.isOtherSpace,!entry.minimized,!entry.app.isHidden else { return nil }
        let result:CGImage?
        guard let source = sources.visibleSource(for:id),source.owningApplication?.processID == id.pid,
              !WindowPerspective.projected(source.frame.size,original:entry.bounds?.size) else { return nil }
        captureCount += 1
        let read = capture ?? { try await Self.snapshot($0,$1,$2) }
        result = try? await read(source,pixels,entry.bounds?.size)
        guard !Task.isCancelled,stamp == revision,canPreview(id) else { return nil }
        return result
    }

    private func loading(_ value:Bool,for id:WindowID) {
        guard let model, let i = model.cards.firstIndex(where:{ $0.id == id }),
              model.cards[i].loading != value else { return }
        model.cards[i].loading = value
    }


    @MainActor private func image(for entry:Candidate,pixels:Int) async throws -> ImageResult? {
        // The first window lookup checks screen access for the batch.
        // A later queued read or a retry must start a fresh check.
        guard let bundle = entry.app.bundleIdentifier, !entry.app.isTerminated,
              Access.allowed(bundle) else { return nil }
        try Task.checkCancellation()
        do {
            if let frame = try await liveImage(for:entry,pixels:pixels,bundle:bundle) {
                // Focus may finish or the app may move into the strip while
                // this request is in flight. Validate the latest entry again.
                if capture == nil, max(frame.width,frame.height) < pixels,
                   let model,let saved = await memory.preview(entry,hiddenOnly:false),
                   model.layout.preferSaved(live:CGSize(width:frame.width,height:frame.height),
                                            saved:CGSize(width:saved.image.width,height:saved.image.height)) {
                    return (saved.image,saved.date)
                }
                return (frame,nil)
            }
        } catch {
            // A transient WindowServer error must not erase a verified
            // snapshot. Recheck sharing and identity before retaining it.
            if !Task.isCancelled,capture == nil,let saved = await memory.preview(entry,hiddenOnly:false) {
                return (saved.image,saved.date)
            }
            throw error
        }
        if capture == nil, let saved = await memory.preview(entry,hiddenOnly:false) {
            return (saved.image,saved.date)
        }
        return nil
    }

    @MainActor private func liveImage(for entry:Candidate,pixels:Int,bundle:String) async throws -> CGImage? {
        return try await systemFrame(for:entry,pixels:pixels,bundle:bundle,includeAll:true)
    }


    @MainActor private func systemFrame(for entry:Candidate,pixels:Int,bundle:String,includeAll:Bool) async throws -> CGImage? {
        let firstLookup = sources.sourceID(for:entry.id) == nil
        guard var source = try await sources.window(for:entry.id,among:candidates,includeAll:includeAll)
        else { return nil }
        for delay in [UInt64(0),100_000_000,230_000_000] {
            if delay > 0 {
                try await Task.sleep(nanoseconds:delay)
                try Task.checkCancellation()
                if sources.invalidateReuse(entry.id,source:source) {
                    guard visible.contains(entry.id),let next = try await sources.window(for:entry.id,
                        among:candidates,includeAll:includeAll) else { return nil }
                    source = next
                }
            }
            try Task.checkCancellation()
            guard visible.contains(entry.id), model?.cards.contains(where:{ $0.id == entry.id }) == true,
                  !entry.app.isTerminated,Access.allowed(bundle) else { return nil }
            // Screen access is checked when resolving a fresh batch and at
            // delivery. Keep the WindowServer checks per window on both sides.
            if (!firstLookup || delay != 0 || capture != nil) && !CGPreflightScreenCaptureAccess() { return nil }
            captureCount += 1
            do {
                let ordinary = delay == 0 && !entry.fullScreen && !entry.minimized && !entry.isOtherSpace
                let read = capture ?? { try await Self.readSharedWindow($0,$1,$2,ordinaryCard:ordinary) }
                if let frame = try await read(source,pixels,entry.bounds?.size) { return frame }
            } catch { if !Self.retryable(error) { throw error } }
        }
        return nil
    }

    // Decide when a slot actually opens, so a pointer that has already
    // moved on cannot promote the previous card. Never interrupt a read
    // that's already in progress or let a fourth one run in parallel.
    private func dequeue(_ model:PickerState) -> WindowID {
        if let target = model.dragTarget,let i = wanted.firstIndex(of:target) { return wanted.remove(at:i) }
        if let hover = model.hover,let i = wanted.firstIndex(of:hover) { return wanted.remove(at:i) }
        if let selected = model.selected,let i = wanted.firstIndex(of:selected) { return wanted.remove(at:i) }
        return wanted.removeFirst()
    }

    private func pump() {
        guard let model else { return }
        let stamp = revision
        while requests.count < 3, !wanted.isEmpty {
            let id = dequeue(model)
            guard visible.contains(id), !completed.contains(id), requests[id] == nil,
                  let entry = candidates.first(where:{ $0.id == id }) else { continue }
            // These windows cannot supply a second still in detail(for:).
            // Keep enough pixels on the first read if no cached frame exists.
            let singleRead = entry.isOtherSpace || entry.minimized || entry.app.isHidden
            let pixels = singleRead && model.profile.showsPeek ? PeekLayout.maximumPixels:maxPixels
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
                    if image.date == nil { model.cards[index].liveFrame = image.image }
                    self.keep(id,in:model)
                } else if model.cards[index].rememberedAt != nil {
                    model.cards[index].image = nil
                    model.cards[index].rememberedAt = nil
                    self.onUnavailable(id)
                }
                self.loading(false,for:id)
                if model.cards[index].image != nil { self.onReady(id) }
                else { Diagnostics.current?.record(.imageFailed) }
                self.pump()
            }
        }
    }

    private func keep(_ id:WindowID,in model:PickerState) {
        recent.append(id)
        while recent.count > 24, let i = recent.firstIndex(where:{ !visible.contains($0) }) {
            let drop = recent.remove(at:i)
            completed.remove(drop)
            if let old = model.cards.firstIndex(where:{ $0.id == drop }) {
                model.cards[old].image = nil
                model.cards[old].rememberedAt = nil
                model.cards[old].loading = true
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

    static func snapshot(_ window: SCWindow,_ pixels:Int,_ original:CGSize? = nil,
                         ordinaryCard:Bool = false) async throws -> CGImage? {
        guard CGPreflightScreenCaptureAccess() else { throw CancellationError() }
        let result = try await readSharedWindow(window,pixels,original,ordinaryCard:ordinaryCard)
        guard CGPreflightScreenCaptureAccess() else { throw CancellationError() }
        return result
    }

    private static func readSharedWindow(_ window:SCWindow,_ pixels:Int,_ original:CGSize?,
                                         ordinaryCard:Bool) async throws -> CGImage? {
        guard WindowSources.stillShared(window) else { throw CancellationError() }
        let surface = window.frame.size
        let projected = window.isOnScreen && WindowPerspective.projected(surface,original:original)
        let filter = SCContentFilter(desktopIndependentWindow:window)
        // Avoid first enlarging a tiny raster and then resampling it again.
        let native = max(1,Int((max(surface.width,surface.height)*CGFloat(filter.pointPixelScale)).rounded()))
        let config = configuration(for:surface,pixels:min(native,pixels))
        let image:CGImage
        // captureImage has steadier latency for ordinary on-screen cards.
        // Keep the clipping-aware path for other surfaces, detail and retries.
        if #available(macOS 26,*), !ordinaryCard || !window.isOnScreen || projected {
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
        guard WindowSources.stillShared(window) else { throw CancellationError() }
        guard hasContent(image) else { return nil }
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
