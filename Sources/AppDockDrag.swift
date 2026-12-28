import AppKit

// The lifted tile is never a mouse destination. AppKit continues sending
// mouseDragged and mouseUp to the original, stationary control.
final class AppDockDrag {
    private let lift = AppDockWindow()
    private var monitors = [Any]()
    private var caption:String?
    private var anchor:CGRect?
    var active:Bool { lift.isVisible }

    func show(_ item:AppDockItem,on host:AppDockHost,at point:CGPoint,title:String?) {
        guard let tile = host.strip.tiles[item] else { return }
        show(on:host,at:point,title:title,side:tile.bounds.width) {
            NSImage(size:tile.bounds.size,flipped:false) { [weak tile] _ in
                tile?.paint()
                return true
            }
        }
    }

    func show(on host:AppDockHost,at point:CGPoint,title:String?,side:CGFloat,image:()->NSImage) {
        if !active {
            host.strip.resetHover()
            host.dismissHint()
            host.dock?.undo.dismiss()
            host.dock?.engine?.cancel()
            host.dock?.engine?.dock.suppress()
            let imageView = NSImageView(frame:CGRect(x:0,y:0,width:side,height:side))
            imageView.image = image()
            imageView.imageScaling = .scaleProportionallyUpOrDown
            lift.ignoresMouseEvents = true
            lift.canHide = false
            lift.level = NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue+2)
            lift.contentView = imageView
            lift.alphaValue = 0.94
            if let local = NSEvent.addLocalMonitorForEvents(matching:.keyDown,handler:{ [weak host] event in
                guard event.keyCode == 53 else { return event }
                host?.dock?.cancelGestures()
                return nil
            }) { monitors.append(local) }
            if let global = NSEvent.addGlobalMonitorForEvents(matching:.keyDown,handler:{ [weak host] event in
                if event.keyCode == 53 { host?.dock?.cancelGestures() }
            }) { monitors.append(global) }
        }
        lift.setFrame(CGRect(x:(point.x-side/2).rounded(),y:(point.y-side/2).rounded(),width:side,height:side),display:true)
        if !active { lift.orderFrontRegardless() }
        let rect = host.layout.item(at:point).flatMap { host.layout.rect(for:$0) } ?? host.layout.frame
        if caption != title || rect != anchor {
            caption = title
            anchor = rect
            if let title { host.showHint(title,at:rect) }
            else { host.dismissHint() }
        }
    }

    func end(on host:AppDockHost) {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if active { lift.orderOut(nil) }
        lift.contentView = nil
        caption = nil
        anchor = nil
        host.dismissHint()
        host.strip.clearInsertion()
    }
    deinit { monitors.forEach(NSEvent.removeMonitor) }
}

extension AppDockOptions {
    func sameShortcuts(as other:Self) -> Bool {
        pinned == other.pinned && groups == other.groups && folders == other.folders &&
            hidden == other.hidden && favoriteOrder == other.favoriteOrder
    }
}

// One short-lived undo. A later shortcut edit invalidates it. Restoring
// shortcuts must not replace unrelated appearance, key or privacy settings.
final class AppDockUndo {
    private let panel = AppDockWindow()
    private var action:(()->Void)?
    private var expiry:DispatchWorkItem?
    var visible:Bool { panel.isVisible }

    func offer(on host:AppDockHost,restore:@escaping ()->Void) {
        dismiss()
        guard host.window.isVisible else { return }
        action = restore
        let button = NSButton(title:tr("Вернуть на панель","Undo unpin"),target:self,action:#selector(restorePin))
        button.bezelStyle = .inline
        button.isBordered = false
        button.font = .systemFont(ofSize:13,weight:.semibold)
        button.image = NSImage(systemSymbolName:"arrow.uturn.backward",accessibilityDescription:nil)
        button.imagePosition = .imageLeading
        button.contentTintColor = host.strip.tint
        button.sizeToFit()
        button.wantsLayer = true
        button.layer?.cornerRadius = 13
        button.layer?.backgroundColor = Brand.color(host.strip.dark ? 0x191A22:0xFAFAFD).cgColor
        button.layer?.borderColor = host.strip.tint.withAlphaComponent(0.52).cgColor
        button.layer?.borderWidth = 1
        let size = CGSize(width:button.frame.width+28,height:36)
        let bar = host.layout.frame,area = host.layout.area
        var rect = CGRect(x:bar.midX-size.width/2,y:bar.maxY+10,width:size.width,height:size.height)
        if host.layout.vertical {
            rect.origin.x = host.layout.edge == .left ? bar.maxX+10:bar.minX-size.width-10
            rect.origin.y = bar.minY
        }
        rect.origin.x = max(area.minX,min(area.maxX-size.width,rect.minX)).rounded()
        rect.origin.y = max(area.minY,min(area.maxY-size.height,rect.minY)).rounded()
        panel.appearance = host.window.effectiveAppearance
        panel.canHide = false
        panel.level = NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue+1)
        panel.contentView = button
        panel.setFrame(rect,display:true)
        panel.orderFrontRegardless()
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        expiry = work
        DispatchQueue.main.asyncAfter(deadline:.now()+7,execute:work)
    }
    @objc func restorePin() {
        let run = action
        dismiss()
        run?()
    }
    func dismiss() {
        expiry?.cancel()
        expiry = nil
        action = nil
        if visible { panel.orderOut(nil) }
        panel.contentView = nil
    }
}
