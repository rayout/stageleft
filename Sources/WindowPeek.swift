import AppKit
import SwiftUI

enum PeekLayout {
    static let maximumSide:CGFloat = 900
    static let maximumPixels = Int(maximumSide*2)

    private static func usable(_ width:CGFloat,_ height:CGFloat) -> Bool {
        max(width,height) >= 360 && min(width,height) >= 110
    }

    // The minimum applies to source pixels, not to the free screen area.
    // A 520 pt gap on a 1x display can show a downsampled 600 px image.
    static func requestedPixels(_ rect:CGRect,scale:CGFloat) -> Int {
        min(maximumPixels,max(600,Int(ceil(max(rect.width,rect.height)*scale))))
    }

    // Fit using source pixels rather than the size of the SwiftUI card.
    // At 2x a 1400 px capture can fill at most 700 screen points.
    static func sharpFrame(_ frame:CGRect,pixels:CGSize,scale:CGFloat) -> CGRect? {
        guard scale >= 1,frame.width > 0,frame.height > 0,
              max(pixels.width,pixels.height) >= 600 else { return nil }
        let fit = min(1,pixels.width/(scale*frame.width),pixels.height/(scale*frame.height))
        let w = floor(frame.width*fit),h = floor(frame.height*fit)
        guard usable(w,h) else { return nil }
        return CGRect(x:floor(frame.midX-w/2),y:floor(frame.midY-h/2),width:w,height:h)
    }

    // All coordinates are AppKit screen points, including on an external
    // display above or to the left of the primary screen. Leave the picker
    // and its hit targets completely unobstructed.
    static func image(in screen:CGRect,avoiding picker:CGRect,size:CGSize) -> CGRect? {
        guard screen.width > 100, screen.height > 100, size.width > 0, size.height > 0 else { return nil }
        let box = screen.insetBy(dx:24,dy:24)
        let gap:CGFloat = 18
        let rooms = [
            CGRect(x:box.minX,y:picker.maxY+gap,width:box.width,height:max(0,box.maxY-picker.maxY-gap)),
            CGRect(x:box.minX,y:box.minY,width:box.width,height:max(0,picker.minY-box.minY-gap)),
            CGRect(x:picker.maxX+gap,y:box.minY,width:max(0,box.maxX-picker.maxX-gap),height:box.height),
            CGRect(x:box.minX,y:box.minY,width:max(0,picker.minX-box.minX-gap),height:box.height)
        ]
        let caption:CGFloat = 42
        var best:CGRect?
        var distance = CGFloat.infinity
        for room in rooms {
            let area = room.intersection(box)
            guard !area.isNull,area.width >= 120,area.height > caption else { continue }
            let scale = min(area.width/size.width,(area.height-caption)/size.height,maximumSide/max(size.width,size.height))
            let w = floor((size.width*scale).nextUp), h = floor((size.height*scale).nextUp)
            guard usable(w,h) else { continue }
            // Among equal fits, keep the image as close to screen center as
            // possible. The caption sits below the image in AppKit coordinates.
            let x = min(max(floor(screen.midX-w/2),area.minX),area.maxX-w)
            let y = min(max(floor(screen.midY-h/2),area.minY+caption),area.maxY-h)
            let frame = CGRect(x:x,y:y,width:w,height:h)
            let offset = hypot(frame.midX-screen.midX,frame.midY-screen.midY)
            if let best {
                let previous = best.width*best.height
                if w*h < previous || (w*h == previous && offset >= distance) { continue }
            }
            best = frame
            distance = offset
        }
        return best
    }
}

struct PeekView: View {
    let image:NSImage
    let frame:CGRect
    let screen:CGRect
    let title:String
    let note:String
    @Environment(\.accessibilityReduceTransparency) var opaque

    var body: some View {
        let x = frame.midX-screen.minX
        let y = screen.maxY-frame.midY
        ZStack(alignment:.topLeading) {
            Color.black.opacity(opaque ? 0.88:0.64)
            Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
                .frame(width:frame.width,height:frame.height)
                .clipShape(RoundedRectangle(cornerRadius:12,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:12,style:.continuous)
                    .strokeBorder(.white.opacity(0.24),lineWidth:1))
                .shadow(color:.black.opacity(0.52),radius:22,y:11)
                .position(x:x,y:y)
            HStack(spacing:8) {
                Text(title).lineLimit(1).truncationMode(.middle)
                if !note.isEmpty {
                    Text(note).monospacedDigit().foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1).layoutPriority(1)
                }
            }
            .font(.system(size:13,weight:.medium))
            .foregroundStyle(.white)
            .padding(.horizontal,13).padding(.vertical,7)
            .background(.black.opacity(0.78),in:Capsule())
            .frame(width:min(690,max(80,frame.width)))
            .position(x:x,y:y+frame.height/2+26)
        }
        .frame(width:screen.width,height:screen.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum PeekInput {
    case pointer, keyboard

    func target(in model:PickerState) -> WindowID? {
        guard model.profile.showsPeek,model.style != .list,!model.fileDrag,model.windowFilter == nil else { return nil }
        let id:WindowID?
        switch self {
        case .pointer:
            id = model.peekableHover
        case .keyboard:
            guard model.edge == nil else { return nil }
            if let apps = model.applications {
                guard apps.inWindows,apps.status == .ready,model.options.privacy(for:apps.selected.id) == .normal
                else { return nil }
            }
            id = model.selected
        }
        guard let id,model.cards.contains(where:{ $0.id == id && $0.enabled }) else { return nil }
        return id
    }
}

// One disposable, mouse-transparent surface below the picker. Neither
// pointer nor keyboard dwell changes the focus of another app's windows.
final class WindowPeek {
    private var request:Task<Void,Never>?
    private var notice:Task<Void,Never>?
    private weak var state:PickerState?
    private var waiting:(id:WindowID,deadline:ContinuousClock.Instant)?
    private var preparing:(revision:UInt64,date:Date?)?
    private var input = PeekInput.pointer
    private var stationaryPointer:CGPoint?
    private var movement:Any?
    private(set) var overlay:PassivePanel?
    private(set) var target:WindowID?
    private(set) var imageSize:CGSize?
    var shown:Bool { overlay?.isVisible == true }

    deinit {
        if let movement { NSEvent.removeMonitor(movement) }
    }

    func hide() {
        if let movement { NSEvent.removeMonitor(movement);self.movement = nil }
        stationaryPointer = nil
        clearFrame()
    }

    private func clearFrame() {
        request?.cancel()
        request = nil
        notice?.cancel()
        notice = nil
        if let state,state.thumbnailOnly != nil { state.thumbnailOnly = nil }
        waiting = nil
        preparing = nil
        overlay?.orderOut(nil)
        overlay?.contentView = nil
        overlay = nil
        target = nil
        imageSize = nil
    }

    func invalidate(_ id:WindowID) {
        guard let dwell = waiting,dwell.id == id else { return }
        clearFrame()
        // A replaced frame doesn't change the input or restart the dwell.
        waiting = dwell
    }

    func schedule(_ id:WindowID?,in picker:PickerPanel) {
        // Scrolling into view can move a card under a stationary mouse.
        // Do not let a synthetic enter/exit steal keyboard selection.
        if let stationaryPointer,stationaryPointer == NSEvent.mouseLocation { return }
        hide()
        guard let id,picker.shown,PeekInput.pointer.target(in:picker.model) == id else { return }
        input = .pointer
        start(id,in:picker)
    }

    func scheduleSelection(in picker:PickerPanel) {
        hide()
        guard picker.shown,let id = PeekInput.keyboard.target(in:picker.model) else { return }
        input = .keyboard
        let point = NSEvent.mouseLocation
        if !picker.panel.ignoresMouseEvents,picker.panel.frame.contains(point) {
            stationaryPointer = point
            // A movement within the same tile doesn't fire SwiftUI onHover.
            // Observe only our picker until the mouse actually moves again.
            movement = NSEvent.addLocalMonitorForEvents(matching:.mouseMoved) { [weak self,weak picker] event in
                if let picker,event.window === picker.panel,NSEvent.mouseLocation != point {
                    self?.schedule(picker.model.peekableHover,in:picker)
                }
                return event
            }
        }
        start(id,in:picker)
    }

    private func start(_ id:WindowID,in picker:PickerPanel) {
        state = picker.model
        let start = ContinuousClock.now
        request = Task { @MainActor [weak self,weak picker] in
            // Prepare one detailed still while the last part of the dwell
            // elapses. No dimming or small placeholder between the two.
            try? await Task.sleep(until:start.advanced(by:.milliseconds(250)),clock:.continuous)
            guard !Task.isCancelled,let self,let picker else { return }
            self.waiting = (id,start.advanced(by:.milliseconds(400)))
            self.imageReady(id,in:picker)
        }
    }

    func imageReady(_ id:WindowID,in picker:PickerPanel) {
        guard let (pending,deadline) = waiting,pending == id,let card = card(id,in:picker),
              !card.loading || card.rememberedAt != nil,let image = card.image,
              let screen = picker.panel.screen else { return }
        let revision = picker.thumbnails.revision
        let rememberedAt = card.rememberedAt
        if let preparing,preparing.revision == revision && preparing.date == rememberedAt { return }
        if preparing != nil { invalidate(id) }
        preparing = (revision,rememberedAt)
        let scale = screen.backingScaleFactor
        let goal = PeekLayout.image(in:screen.visibleFrame,avoiding:picker.panel.frame,size:image.size)
        let pixels = goal.map { PeekLayout.requestedPixels($0,scale:scale) }
        // Never race a small card against a larger capture. A validated live
        // frame can replace the request only if it already fills the target.
        let reuse = rememberedAt == nil && card.liveFrame.map { frame in
            guard let goal else { return false }
            let size = CGSize(width:frame.width,height:frame.height)
            return PeekLayout.sharpFrame(goal,pixels:size,scale:scale)?.size == goal.size
        } == true

        request = Task { @MainActor [weak self,weak picker] in
            guard !Task.isCancelled,let picker else { return }
            var detail:CGImage?
            if let pixels {
                if reuse { detail = await picker.thumbnails.existingFrame(for:id) }
                if detail == nil,!Task.isCancelled {
                    detail = await picker.thumbnails.detail(for:id,pixels:pixels,rememberedAt:rememberedAt)
                }
                // A window on another Space can have a usable card but no
                // current surface. Never use an unverified or stale bitmap.
                if detail == nil,!reuse,rememberedAt == nil,!Task.isCancelled {
                    detail = await picker.thumbnails.existingFrame(for:id)
                }
            }
            try? await Task.sleep(until:deadline,clock:.continuous)
            guard !Task.isCancelled,let self,!self.shown,picker.panel.screen == screen,
                  picker.thumbnails.revision == revision,let latest = self.card(id,in:picker),
                  latest.image != nil,latest.rememberedAt == rememberedAt else { return }
            self.notice?.cancel()
            if let detail {
                let size = CGSize(width:detail.width,height:detail.height)
                if let box = PeekLayout.image(in:screen.visibleFrame,avoiding:picker.panel.frame,size:size),
                   let frame = PeekLayout.sharpFrame(box,pixels:size,scale:scale) {
                    if picker.model.thumbnailOnly != nil { picker.model.thumbnailOnly = nil }
                    self.show(latest,image:NSImage(cgImage:detail,size:.zero),rect:frame,picker:picker,screen:screen)
                    return
                }
            }
            // A better frame may arrive while the pointer is stationary.
            // Keep the original deadline, but allow that frame to retry.
            self.preparing = nil
            if picker.model.thumbnailOnly != id { picker.model.thumbnailOnly = id }
        }
        // A system read can stall. Acknowledge the hover without cancelling
        // the higher-resolution image or dimming the screen in the meantime.
        notice?.cancel()
        notice = Task { @MainActor [weak self,weak picker] in
            try? await Task.sleep(until:deadline.advanced(by:.milliseconds(600)),clock:.continuous)
            guard !Task.isCancelled,let self,!self.shown,let picker,picker.thumbnails.revision == revision,
                  let latest = self.card(id,in:picker),latest.image != nil,latest.rememberedAt == rememberedAt,
                  picker.model.thumbnailOnly != id else { return }
            picker.model.thumbnailOnly = id
        }
    }

    private func card(_ id:WindowID,in picker:PickerPanel) -> Card? {
        guard !Task.isCancelled,picker.shown,input.target(in:picker.model) == id,
              picker.thumbnails.canPreview(id) else { return nil }
        return picker.model.cards.first { $0.id == id && $0.enabled }
    }

    private func show(_ card:Card,image:NSImage,rect:CGRect,picker:PickerPanel,screen:NSScreen) {
        let surface = PeekView(image:image,frame:rect,screen:screen.visibleFrame,title:card.title,note:card.previewNote)
        imageSize = image.size
        if let host = overlay?.contentView as? NSHostingView<PeekView> {
            host.rootView = surface
            return
        }
        let panel = PassivePanel(contentRect:screen.visibleFrame,styleMask:[.borderless,.nonactivatingPanel],
                                 backing:.buffered,defer:false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.sharingType = .none
        panel.level = NSWindow.Level(rawValue:picker.panel.level.rawValue-1)
        panel.collectionBehavior = picker.panel.collectionBehavior
        panel.animationBehavior = .none
        panel.alphaValue = picker.panel.alphaValue
        let host = NSHostingView(rootView:surface)
        host.sizingOptions = []
        host.wantsLayer = true
        panel.contentView = host
        panel.setFrame(screen.visibleFrame,display:true)
        if picker.model.options.motion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CABasicAnimation(keyPath:"opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.12
            host.layer?.add(fade,forKey:"peek")
        }
        target = card.id
        overlay = panel
        panel.orderFrontRegardless()
    }
}
