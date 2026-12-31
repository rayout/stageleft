import AppKit
import UniformTypeIdentifiers

struct AppDockIcon {
    let name:String
    let image:NSImage
    var running = false
    var active = false
    var hidden = false
    var count:Int?
    var pinned = false
    var members = [AppDockMember]()

    var description:String {
        var parts = [name]
        if !members.isEmpty { parts.append(tr("Приложений \(members.count)","Apps \(members.count)")) }
        if active { parts.append(tr("Активно","Active")) }
        else if running { parts.append(tr("Запущено","Running")) }
        if let count,count > 0 { parts.append(tr("Окон \(count)","Windows \(count)")) }
        if pinned { parts.append(tr("Закреплено","Pinned")) }
        return parts.joined(separator:", ")
    }

    static func utility(_ item:AppDockItem,launcherName:String,extra:Int = 0) -> AppDockIcon {
        let title:String, symbol:String
        switch item {
        case .launcher: title = launcherName;symbol = "square.grid.3x3.fill"
        case .more: title = tr("Ещё приложения (\(extra))","More apps (\(extra))");symbol = "ellipsis"
        case .group: title = tr("Группа","Group");symbol = "square.grid.2x2.fill"
        case .folder: title = tr("Папка","Folder");symbol = "folder.fill"
        case .downloads: title = tr("Загрузки","Downloads");symbol = "folder.fill"
        case .trash: title = tr("Корзина","Trash");symbol = "trash"
        case .app(let id): title = id;symbol = "app"
        }
        let icon = NSImage(systemSymbolName:symbol,accessibilityDescription:nil) ?? Brand.icon
        return AppDockIcon(name:title,image:icon)
    }
}

final class AppDockWindow:NSPanel {
    override var canBecomeKey:Bool { false }
    override var canBecomeMain:Bool { false }
    init() {
        super.init(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        isOpaque = false
        backgroundColor = .clear
        isFloatingPanel = true
        hasShadow = true
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        hidesOnDeactivate = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.canJoinAllApplications,.ignoresCycle,.stationary]
        setAccessibilityLabel(tr("Панель StageLeft","StageLeft Dock"))
    }
}

// One control per icon. The drawn icon can lift, but its hit box and the
// geometry used by the window picker remain fixed, even during a file drag.
final class AppDockTile:NSControl {
    private var wheel = AppDockScroll()
    let item:AppDockItem
    private(set) var icon:AppDockIcon
    private var start:CGPoint?
    private var keys:UInt32 = 0
    private var dragging = false
    private var middleDown = false
    private var tracking:NSTrackingArea?
    private var region:AppDockStrip? { superview as? AppDockStrip }
    var hot = false { didSet { if oldValue != hot { repaint() } } }
    var emphasis:CGFloat = 0 { didSet { if oldValue != emphasis { repaint() } } }
    private(set) var attentionSince:TimeInterval?
    private var pulse:Timer?
    private var attentionLift:CGFloat = 0
    private func repaint() { region?.invalidate(frame) }

    // Two short, diminishing hops towards the screen. Neither the hit area
    // nor the location of a pending preview moves with the drawing.
    static func lift(at age:TimeInterval) -> CGFloat {
        guard age >= 0,age < 0.85 else { return 0 }
        let t = age < 0.48 ? age/0.48:(age-0.48)/0.37
        return (age < 0.48 ? 1:0.6)*CGFloat(4*t*(1-t))
    }

    func showAttention(since start:TimeInterval?) {
        guard attentionSince != start else { return }
        attentionSince = start
        pulse?.invalidate()
        pulse = nil
        attentionLift = 0
        refreshLabel()
        repaint()
        guard let start,region?.motion == true,window?.isVisible == true,
              ProcessInfo.processInfo.systemUptime-start < 0.85 else { return }
        let timer = Timer(timeInterval:1.0/60,repeats:true) { [weak self] timer in
            guard let self else { timer.invalidate();return }
            let age = ProcessInfo.processInfo.systemUptime-start
            if age >= 0.85 || self.window?.isVisible != true || self.region?.motion != true {
                self.attentionLift = 0
                self.pulse = nil
                timer.invalidate()
            } else { self.attentionLift = Self.lift(at:age) }
            self.repaint()
        }
        pulse = timer
        RunLoop.main.add(timer,forMode:.common)
    }

    private func refreshLabel() {
        let suffix = attentionSince == nil ? "":tr(", Требует внимания",", Needs attention")
        setAccessibilityLabel(icon.description+suffix)
    }

    deinit { pulse?.invalidate() }

    func cancelPress() {
        guard start != nil || dragging || middleDown else { return }
        start = nil
        dragging = false
        middleDown = false
        repaint()
    }

    init(_ item:AppDockItem,icon:AppDockIcon,frame:CGRect) {
        self.item = item
        self.icon = icon
        super.init(frame:frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(icon.description)
        if case .group = item {
            setAccessibilityHelp(tr("Открыть группу приложений","Open app group"))
        } else if case .folder = item {
            setAccessibilityHelp(tr("Нажмите для просмотра файлов. ⌘ и щелчок для Finder.",
                                    "Click to browse files. Command-click to open in Finder."))
        } else if item == .launcher {
            setAccessibilityHelp(tr("Нажмите, чтобы открыть приложения. Правый щелчок открывает меню панели.",
                                    "Press to open apps. Right-click for Dock options."))
        } else {
            setAccessibilityHelp(item.identifier == nil ? icon.name:tr(
                "Нажмите для перехода. ⌥ и щелчок для выбора окна. Откройте меню для закрепления.",
                "Press to switch. Option-click to choose a window. Open the menu to pin this app."))
        }
    }
    required init?(coder:NSCoder) { nil }

    func update(_ next:AppDockIcon) {
        guard icon.name != next.name || icon.image !== next.image || icon.running != next.running ||
              icon.active != next.active || icon.hidden != next.hidden || icon.count != next.count ||
              icon.pinned != next.pinned || icon.members != next.members else { return }
        icon = next
        refreshLabel()
        repaint()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect:.zero,options:[.activeAlways,.inVisibleRect,.mouseEnteredAndExited],
                                  owner:self,userInfo:nil)
        addTrackingArea(area)
        tracking = area
    }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    private func containsWindowPoint(_ point:CGPoint) -> Bool {
        bounds.contains(convert(point,from:nil))
    }
    override func mouseEntered(with event:NSEvent) { region?.aim(at:item) }
    override func mouseExited(with event:NSEvent) {
        wheel = AppDockScroll()
        if hot { region?.aim(at:nil) }
    }
    override func scrollWheel(with event:NSEvent) {
        guard let region,item.identifier != nil,region.layoutInfo.scrollEnabled,!region.pressed,
              NSEvent.pressedMouseButtons == 0,
              event.modifierFlags.intersection([.option,.command,.shift,.control]).isEmpty else {
            wheel = AppDockScroll();super.scrollWheel(with:event);return
        }
        // Synthesized wheel events can all arrive with a zero timestamp.
        // Throttle actual switches on one monotonic clock for every device.
        if let step = wheel.step(x:event.scrollingDeltaX,y:event.scrollingDeltaY,
            precise:event.hasPreciseScrollingDeltas,phase:event.phase,momentum:!event.momentumPhase.isEmpty,
            now:ProcessInfo.processInfo.systemUptime) {
            region.activate(item,.scroll(step))
        }
    }
    override func mouseDown(with event:NSEvent) {
        guard event.modifierFlags.intersection([.control]) == [] else { rightMouseDown(with:event);return }
        if item == .more { rightMouseDown(with:event);return }
        start = event.locationInWindow
        keys = CGEventSource.counterForEventType(.combinedSessionState,eventType:.keyDown)
        region?.pressed = true
        repaint()
    }
    override func mouseDragged(with event:NSEvent) {
        guard let start,item.movable,let region else { return }
        let p = event.locationInWindow
        if !dragging && hypot(p.x-start.x,p.y-start.y) < 5 { return }
        dragging = true
        region.move(item,window?.convertPoint(toScreen:p),false,event.modifierFlags.contains(.option))
        repaint()
    }
    override func mouseUp(with event:NSEvent) {
        guard let start,let region else { return }
        let drag = dragging
        self.start = nil
        dragging = false
        region.pressed = false
        repaint()
        let valid = keys == CGEventSource.counterForEventType(.combinedSessionState,eventType:.keyDown)
        if drag {
            region.move(item,valid ? window?.convertPoint(toScreen:event.locationInWindow):nil,true,
                        event.modifierFlags.contains(.option))
        } else if valid,containsWindowPoint(start),containsWindowPoint(event.locationInWindow) {
            if item.movable,event.modifierFlags.contains(.command) { region.activate(item,.finder) }
            else { region.activate(item,item.identifier != nil && event.modifierFlags.contains(.option) ? .choose:.click) }
        }
        region.released()
    }
    override func rightMouseDown(with event:NSEvent) { region?.menuFor(item,self) }
    override func otherMouseDown(with event:NSEvent) {
        guard event.buttonNumber == 2,containsWindowPoint(event.locationInWindow),let region,
              !region.pressed,region.layoutInfo.style.middle != .none,item.identifier != nil else { return }
        middleDown = true
        region.pressed = true
    }
    override func otherMouseUp(with event:NSEvent) {
        guard event.buttonNumber == 2,middleDown,let region else { return }
        middleDown = false
        region.pressed = false
        defer { region.released() }
        guard containsWindowPoint(event.locationInWindow) else { return }
        switch region.layoutInfo.style.middle {
        case .choose: region.activate(item,.choose)
        case .hide: region.activate(item,.hide)
        case .finder: region.activate(item,.finder)
        case .none: break
        }
    }
    override func accessibilityPerformPress() -> Bool {
        guard let region else { return false }
        if item == .more { region.menuFor(item,self) }
        else { region.activate(item,.click) }
        return true
    }
    override func accessibilityPerformShowMenu() -> Bool {
        guard let region else { return false }
        region.menuFor(item,self)
        return true
    }

    static func isFolder(_ url:URL) -> Bool {
        guard url.isFileURL,url.pathExtension.lowercased() != "app",
              let info = try? url.resourceValues(forKeys:[.isDirectoryKey,.isPackageKey,.isSymbolicLinkKey]) else { return false }
        return info.isDirectory == true && info.isPackage != true && info.isSymbolicLink != true
    }

    static func droppedApplications(_ urls:[URL]) -> [String] {
        AppDockOptions.identifiers(urls.compactMap { url -> String? in
            guard url.isFileURL,url.pathExtension.lowercased() == "app",
                  let id = Bundle(url:url)?.bundleIdentifier,
                  let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id),
                  installed.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() else { return nil }
            return id
        })
    }

    func paint() {
        guard let region else { return }
        let accent = region.tint
        let dark = region.dark
        let ink = dark ? NSColor.white:.black
        let side = bounds.width
        let over = hot || start != nil
        let scale:CGFloat = 1+emphasis*0.225
        let active = icon.active
        let cell = bounds.insetBy(dx:1.5,dy:1.5)
        let merging = region.mergeTarget == item
        let shell = NSBezierPath(roundedRect:cell,xRadius:side*0.25,yRadius:side*0.25)
        if region.separateTiles {
            let paper = Brand.color(dark ? 0x1B1C24:0xFAF9F6)
            paper.withAlphaComponent(max(0.76,region.style.opacity*0.9)).setFill()
            shell.fill()
            ink.withAlphaComponent(0.15).setStroke()
            shell.lineWidth = 0.75
            shell.stroke()
        }
        if over || active || merging {
            (active || merging ? accent:ink).withAlphaComponent(merging ? 0.36:(active ? (over ? 0.24:0.15):0.09)).setFill()
            shell.fill()
            if active || merging {
                accent.withAlphaComponent(merging ? 1:(dark ? 0.43:0.30)).setStroke()
                shell.lineWidth = merging ? 2:0.8
                shell.stroke()
            }
        }
        let utility = item.identifier == nil
        let push:CGFloat = start != nil && region.motion && !dragging ? 0.91:1
        let dimension = min(side+4,(side-8)*(dragging ? 1:scale))*push*(utility ? 0.70:1)
        let hop = over || region.pressed ? 0:attentionLift*min(6,side*0.11)
        let lift:CGFloat = dragging ? 0:max(emphasis*3.5,hop)
        let direction:CGPoint
        switch region.layoutInfo.edge {
        case .bottom: direction = CGPoint(x:0,y:1)
        case .left: direction = CGPoint(x:1,y:0)
        case .right: direction = CGPoint(x:-1,y:0)
        }
        let center = CGPoint(x:bounds.midX+(lift+1)*direction.x,y:bounds.midY+(lift+1)*direction.y)
        let fade:CGFloat = icon.hidden && !over ? 0.64:1
        if !icon.members.isEmpty {
            let size = dimension*1.22
            let box = CGRect(x:center.x-size/2,y:center.y-size/2,width:size,height:size)
            let path = NSBezierPath(roundedRect:box,xRadius:size*0.25,yRadius:size*0.25)
            ink.withAlphaComponent(dark ? 0.15:0.09).setFill()
            path.fill()
            ink.withAlphaComponent(0.20).setStroke()
            path.lineWidth = 0.75
            path.stroke()
            let d = size*0.44
            for (i,member) in icon.members.prefix(4).enumerated() {
                let x = box.minX+size*0.06+CGFloat(i%2)*d
                let y = box.minY+size*0.06+CGFloat(1-i/2)*d
                member.image.draw(in:CGRect(x:x,y:y,width:d,height:d),from:.zero,operation:.sourceOver,
                    fraction:member.available ? 1:0.45,respectFlipped:true,hints:nil)
            }
        } else if case .folder = item {
            let d = dimension*1.16
            let box = CGRect(x:center.x-d/2,y:center.y-d*0.39,width:d,height:d*0.74)
            let tab = NSBezierPath(roundedRect:CGRect(x:box.minX,y:box.midY,width:d*0.46,height:d*0.47),
                                   xRadius:d*0.10,yRadius:d*0.10)
            accent.setFill()
            tab.fill()
            let shell = NSBezierPath(roundedRect:box,xRadius:d*0.11,yRadius:d*0.11)
            NSGradient(starting:accent,ending:accent.blended(withFraction:0.22,of:.white) ?? accent)?.draw(in:shell,angle:90)
            let first = NSAttributedString(string:String(icon.name.prefix(1)).uppercased(),attributes:[
                .font:NSFont.systemFont(ofSize:d*0.43,weight:.bold),.foregroundColor:Brand.color(dark ? 0x171820:0xffffff)])
            first.draw(at:CGPoint(x:box.midX-first.size().width/2,y:box.midY-first.size().height/2))
        } else if item == .downloads {
            let d = dimension*1.07
            let box = CGRect(x:center.x-d*0.5,y:center.y-d*0.405,width:d,height:d*0.81)
            let tab = NSBezierPath(roundedRect:CGRect(x:box.minX,y:box.midY,width:d*0.46,height:d*0.44),
                                   xRadius:d*0.095,yRadius:d*0.095)
            Brand.color(0x429DE0).setFill()
            tab.fill()
            let back = NSBezierPath(roundedRect:box,xRadius:d*0.11,yRadius:d*0.11)
            back.fill()
            Brand.color(0xC0E9FF).setFill()
            NSBezierPath(roundedRect:box.insetBy(dx:2,dy:2),xRadius:3,yRadius:3).fill()
            let front = NSBezierPath(roundedRect:CGRect(x:box.minX,y:box.minY,width:d,height:d*0.68),
                                     xRadius:d*0.11,yRadius:d*0.11)
            NSGradient(starting:Brand.color(0x36A6EE),ending:Brand.color(0x8DD7FF))?.draw(in:front,angle:90)
            let arrow = NSBezierPath()
            arrow.move(to:CGPoint(x:center.x,y:center.y+d*0.12))
            arrow.line(to:CGPoint(x:center.x,y:center.y-d*0.23))
            arrow.move(to:CGPoint(x:center.x-d*0.14,y:center.y-d*0.10))
            arrow.line(to:CGPoint(x:center.x,y:center.y-d*0.24))
            arrow.line(to:CGPoint(x:center.x+d*0.14,y:center.y-d*0.10))
            arrow.lineCapStyle = .round
            arrow.lineJoinStyle = .round
            arrow.lineWidth = max(1.7,d*0.061)
            Brand.color(0x145D9E).setStroke()
            arrow.stroke()
        } else if utility {
            let color:NSColor
            switch item {
            case .launcher: color = accent
            default: color = ink.withAlphaComponent(0.78)
            }
            let point = NSImage.SymbolConfiguration(pointSize:dimension*0.82,weight:.medium)
            let config = point.applying(.init(paletteColors:[color]))
            let image = icon.image.withSymbolConfiguration(config) ?? icon.image
            let ratio = min(1.0,dimension/max(image.size.width,image.size.height,1))
            let w = image.size.width*ratio,h = image.size.height*ratio
            image.draw(in:CGRect(x:center.x-w/2,y:center.y-h/2,width:w,height:h))
        } else {
            NSGraphicsContext.current?.imageInterpolation = .high
            icon.image.draw(in:CGRect(x:center.x-dimension/2,y:center.y-dimension/2,width:dimension,height:dimension),
                from:.zero,operation:.sourceOver,fraction:fade,respectFlipped:true,hints:nil)
        }
        let indicator = region.layoutInfo.style.indicator
        let numeric = indicator == .number && (icon.count ?? 0) > 1
        if attentionSince != nil {
            let d = min(19,max(13,round(side*0.32)))
            let left = (region.layoutInfo.edge == .right) != numeric
            let box = CGRect(x:left ? 1:bounds.maxX-d-1,y:bounds.maxY-d-1,width:d,height:d)
            let disk = NSBezierPath(ovalIn:box)
            Brand.color(0xDA3D23).setFill()
            disk.fill()
            NSColor.white.setStroke()
            disk.lineWidth = 1.25
            disk.stroke()
            let mark = NSAttributedString(string:"!",attributes:[
                .font:NSFont.systemFont(ofSize:d*0.77,weight:.heavy),.foregroundColor:NSColor.white])
            mark.draw(at:CGPoint(x:box.midX-mark.size().width/2,y:box.midY-mark.size().height/2))
        }
        guard icon.running,icon.count != 0 else { return }
        if numeric,let total = icon.count {
            let value = total > 99 ? "99+":String(total)
            let font = NSFont.monospacedDigitSystemFont(ofSize:side >= 50 ? 10:9,weight:.bold)
            let paper = active ? accent:Brand.color(dark ? 0xECEBF3:0x30303D)
            let fg = active ? Brand.color(dark ? 0x111217:0xFFFFFF):Brand.color(dark ? 0x191A22:0xFFFFFF)
            let label = NSAttributedString(string:value,attributes:[.font:font,.foregroundColor:fg])
            let size = label.size(),height = max(15,size.height+3),width = max(height,size.width+7)
            let badge = CGRect(x:region.layoutInfo.edge == .right ? 2:bounds.maxX-width-2,
                               y:bounds.maxY-height-1,width:width,height:height)
            let pill = NSBezierPath(roundedRect:badge,xRadius:height/2,yRadius:height/2)
            paper.setFill()
            pill.fill()
            label.draw(at:CGPoint(x:badge.midX-size.width/2,y:badge.midY-size.height/2))
        }
        let count = indicator == .dots ? max(1,min(4,icon.count ?? 1)):1
        let diameter:CGFloat = side >= 50 ? 3.8:3.1
        let width:CGFloat = indicator == .line ? side*(active ? 0.49:0.21):(active && count == 1 ? 12:diameter)
        (active ? accent:ink.withAlphaComponent(dark ? 0.66:0.56)).setFill()
        for i in 0..<count {
            let offset = (CGFloat(i)-CGFloat(count-1)/2)*(diameter+2.6)
            let x = bounds.midX-direction.x*(side/2-2) + (direction.x == 0 ? offset:0)
            let y = bounds.midY-direction.y*(side/2-2) + (direction.y == 0 ? offset:0)
            let w = direction.x == 0 ? width:diameter, h = direction.y == 0 ? width:diameter
            NSBezierPath(roundedRect:CGRect(x:x-w/2,y:y-h/2,width:w,height:h),
                         xRadius:diameter/2,yRadius:diameter/2).fill()
        }
    }
}

private final class DockGlass:NSVisualEffectView {
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
}

private final class DockArtwork:NSView {
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect:NSRect) {
        (superview as? AppDockStrip)?.paint(dirtyRect)
    }
}

final class AppDockStrip:NSView {
    let layoutInfo:AppDockLayout
    let style:Options
    let language = InterfaceLanguage.current
    var dark:Bool { style.theme == .dark || (style.theme == .system &&
        effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua) }
    var tint:NSColor { Brand.color(dark ? style.accent.pair.0:style.accent.pair.1) }
    var motion:Bool { style.motion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var separateTiles:Bool {
        layoutInfo.style.surface == .minimal && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency &&
            !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
    var pressed = false
    var tiles = [AppDockItem:AppDockTile]()
    private let artwork = DockArtwork()
    private var animation:Timer?
    private var pointed:AppDockItem?
    var insertion:CGRect? { didSet { if oldValue != insertion { artwork.needsDisplay = true } } }
    var mergeTarget:AppDockItem? { didSet { if oldValue != mergeTarget { artwork.needsDisplay = true } } }
    var activate:(AppDockItem,AppDockGesture)->Void = { _,_ in }
    var menuFor:(AppDockItem,NSView)->Void = { _,_ in }
    var move:(AppDockItem,CGPoint?,Bool,Bool)->Void = { _,_,_,_ in }
    var hover:(AppDockItem?)->Void = { _ in }
    var released:()->Void = {}
    var pinDrop:((AppDockItem,[String])->Bool)?
    var dropFiles:(([URL],AppDockSlot)->Bool)?
    private var dragSlot:AppDockSlot?
    private var lifted:AppDockItem?
    private var offsets = [AppDockItem:CGPoint]()
    private var dragSequence:Int?
    private var droppedURLs = [URL]()
    var dropping:Bool { dragSlot != nil || mergeTarget != nil || lifted != nil }

    init(layout:AppDockLayout,style:Options,icons:[String:AppDockIcon],groups:[UUID:AppDockIcon] = [:],sample:Bool = false) {
        layoutInfo = layout
        self.style = style
        super.init(frame:CGRect(origin:.zero,size:layout.frame.size))
        wantsLayer = true
        layer?.cornerRadius = layout.style.surface == .solid ? min(20,layout.iconSize*0.32):min(27,(layout.iconSize+16)*0.37)
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        setAccessibilityElement(false)
        if layout.style.surface == .glass,!sample {
            let glass = DockGlass(frame:bounds)
            glass.material = .popover
            glass.blendingMode = .behindWindow
            glass.state = .active
            glass.setAccessibilityElement(false)
            addSubview(glass)
        }
        artwork.frame = bounds
        artwork.setAccessibilityElement(false)
        addSubview(artwork)
        if !sample { registerForDraggedTypes([.fileURL]) }
        for (item,box) in layout.cells {
            var data = item.identifier.flatMap { icons[$0] }
            if case .group(let key) = item { data = groups[key] }
            if case .folder(let key) = item,let folder = layout.style.folders.first(where:{ $0.id == key }) {
                data = AppDockIcon(name:folder.name,image:NSImage(systemSymbolName:"folder.fill",accessibilityDescription:nil) ?? Brand.icon,pinned:true)
            }
            let icon = data ?? AppDockIcon.utility(item,launcherName:layout.launcherName,extra:layout.overflow.count)
            let tile = AppDockTile(item,icon:icon,frame:box)
            tiles[item] = tile
            addSubview(tile)
        }
    }
    required init?(coder:NSCoder) { nil }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        artwork.needsDisplay = true
    }

    func clearInsertion() {
        dragSequence = nil
        droppedURLs = []
        suggest(slot:nil)
    }

    func suggest(slot:AppDockSlot?,moving:AppDockItem? = nil,merge:AppDockItem? = nil) {
        guard lifted != moving || mergeTarget != merge || dragSlot != slot else { return }
        lifted = moving
        mergeTarget = merge
        dragSlot = slot
        insertion = slot?.line
        offsets.removeAll(keepingCapacity:true)
        artwork.needsDisplay = true
        guard let slot else { return }
        let boxes = layoutInfo.cells.filter { $0.item.movable }
        let hasSource = boxes.contains { $0.item == moving }
        let others = boxes.filter { $0.item != moving }
        if hasSource,boxes.indices.contains(slot.index) {
            let gap = boxes[slot.index].rect
            insertion = layoutInfo.vertical ?
                CGRect(x:gap.minX+5,y:gap.midY-1.5,width:gap.width-10,height:3):
                CGRect(x:gap.midX-1.5,y:gap.minY+5,width:3,height:gap.height-10)
        }
        for (index,cell) in others.enumerated() {
            if hasSource {
                let box = boxes[index+(index >= slot.index ? 1:0)].rect
                offsets[cell.item] = CGPoint(x:box.minX-cell.rect.minX,y:box.minY-cell.rect.minY)
            } else if index == slot.index || index == slot.index-1 {
                let n:CGFloat = index == slot.index ? 5:-5
                offsets[cell.item] = layoutInfo.vertical ? CGPoint(x:0,y:-n):CGPoint(x:n,y:0)
            }
        }
    }

    // One destination spans the gaps as well as the buttons. Never accept a
    // move operation: the app or directory stays in its original location.
    func fileDrag(_ board:NSPasteboard,operations:NSDragOperation,at point:CGPoint,sequence:Int) -> NSDragOperation {
        let allowed = operations.intersection([.copy,.link,.generic])
        guard !allowed.isEmpty,dropFiles != nil,let slot = layoutInfo.slot(at:point) else { endDrop();return [] }
        if dragSequence != sequence {
            dragSequence = sequence
            let files = board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []
            droppedURLs = !files.isEmpty && files.count == board.pasteboardItems?.count &&
                files.allSatisfy({ $0.pathExtension.lowercased() == "app" || AppDockTile.isFolder($0) }) ? files:[]
        }
        guard !droppedURLs.isEmpty else { return [] }
        var target:AppDockItem?
        if droppedURLs.allSatisfy({ $0.pathExtension.lowercased() == "app" }),let item = layoutInfo.item(at:point),
           let box = layoutInfo.rect(for:item),box.insetBy(dx:box.width*0.2,dy:box.height*0.2).contains(point) {
            switch item {
            case .launcher,.group: target = item
            default: break
            }
        }
        suggest(slot:target == nil ? slot:nil,merge:target)
        if allowed.contains(.link) { return .link }
        return allowed.contains(.copy) ? .copy:.generic
    }

    override func draggingEntered(_ sender:NSDraggingInfo) -> NSDragOperation {
        guard let window else { return [] }
        return fileDrag(sender.draggingPasteboard,operations:sender.draggingSourceOperationMask,
                        at:window.convertPoint(toScreen:sender.draggingLocation),sequence:sender.draggingSequenceNumber)
    }
    override func draggingUpdated(_ sender:NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }
    private func endDrop() {
        guard dragSequence != nil else { return }
        clearInsertion()
        released()
    }
    override func draggingExited(_ sender:NSDraggingInfo?) { endDrop() }
    override func draggingEnded(_ sender:NSDraggingInfo) { endDrop() }
    override func prepareForDragOperation(_ sender:NSDraggingInfo) -> Bool {
        !draggingEntered(sender).isEmpty && dropping
    }
    override func performDragOperation(_ sender:NSDraggingInfo) -> Bool { completeDrop(sender.draggingSequenceNumber) }
    func completeDrop(_ sequence:Int) -> Bool {
        guard dragSequence == sequence,!droppedURLs.isEmpty else { return false }
        defer { endDrop() }
        if let item = mergeTarget {
            let ids = AppDockTile.droppedApplications(droppedURLs)
            return ids.count == droppedURLs.count && pinDrop?(item,ids) == true
        }
        guard let slot = dragSlot else { return false }
        return dropFiles?(droppedURLs,slot) == true
    }
    func invalidate(_ rect:CGRect) {
        artwork.setNeedsDisplay(rect.insetBy(dx:-7,dy:-7))
    }

    func showAttention(_ since:[String:TimeInterval],launcher:String? = nil) {
        // A running app can have both its own tile and a group shortcut.
        // Indicate each request once, on its most direct visible target.
        var marks = [AppDockItem:TimeInterval]()
        for (id,start) in since {
            let group = layoutInfo.style.groups.first { $0.apps.contains(id) }.map { AppDockItem.group($0.id) }
            let target:AppDockItem
            if tiles[.app(id)] != nil { target = .app(id) }
            else if id == launcher { target = .launcher }
            else if let group,tiles[group] != nil { target = group }
            else if layoutInfo.overflow.contains(.app(id)) || group.map(layoutInfo.overflow.contains) == true { target = .more }
            else { continue }
            marks[target] = max(start,marks[target] ?? start)
        }
        for (item,tile) in tiles { tile.showAttention(since:marks[item]) }
    }

    // Interpolate the artwork, never the buttons or the preview anchors.
    // No timer runs when the pointer rests, including on a magnified tile.
    func aim(at item:AppDockItem?) {
        guard pointed != item else { return }
        pointed = item
        hover(item)
        animation?.invalidate()
        animation = nil
        let zoom = motion ? layoutInfo.style.zoom:.off
        let index = layoutInfo.cells.firstIndex { $0.item == item }
        var changes = [(AppDockTile,CGFloat,CGFloat)]()
        for (i,pair) in layoutInfo.cells.enumerated() {
            guard let tile = tiles[pair.item] else { continue }
            tile.hot = item == pair.item
            let distance = index.map { abs($0-i) } ?? 3
            let end:CGFloat
            switch zoom {
            case .off: end = 0
            case .lift: end = distance == 0 ? 0.45:0
            case .wave: end = distance == 0 ? 1:(distance == 1 ? 0.32:0)
            }
            if tile.emphasis == end { continue }
            if zoom == .off { tile.emphasis = 0 }
            else { changes.append((tile,tile.emphasis,end)) }
        }
        guard !changes.isEmpty else { return }
        let start = ProcessInfo.processInfo.systemUptime
        let duration = item == nil ? 0.17:0.14
        let updates = changes
        let timer = Timer(timeInterval:1.0/90,repeats:true) { [weak self] timer in
            guard let self, self.animation === timer else { timer.invalidate();return }
            let t = min(1,(ProcessInfo.processInfo.systemUptime-start)/duration)
            let f = CGFloat(1-pow(1-t,3))
            for (tile,initial,end) in updates { tile.emphasis = t >= 1 ? end:initial+(end-initial)*f }
            if t >= 1 { timer.invalidate();self.animation = nil }
        }
        animation = timer
        RunLoop.main.add(timer,forMode:.common)
    }

    func resetHover() {
        animation?.invalidate()
        animation = nil
        pointed = nil
        for tile in tiles.values where tile.hot || tile.emphasis > 0 {
            tile.hot = false
            tile.emphasis = 0
        }
    }

    deinit { animation?.invalidate() }

    fileprivate func paint(_ dirtyRect:NSRect) {
        let ink = dark ? NSColor.white:NSColor.black
        let face = layoutInfo.style.surface
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let opaque = face == .solid || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency || contrast
        let base = Brand.color(dark ? 0x191A22:0xF9F8F5)
        let edge = NSBezierPath(roundedRect:bounds.insetBy(dx:0.5,dy:0.5),
                                xRadius:layer?.cornerRadius ?? 16,yRadius:layer?.cornerRadius ?? 16)
        let strength = separateTiles ? 0.01:max(0.48,style.opacity*0.66)
        let fill = base.withAlphaComponent(opaque ? 1:strength)
        if !opaque,face == .glass,let top = fill.blended(withFraction:dark ? 0.12:0.055,of:ink) {
            NSGradient(starting:fill,ending:top)?.draw(in:edge,angle:90)
        } else { fill.setFill();edge.fill() }
        ink.withAlphaComponent(contrast ? 0.55:(face == .glass ? (dark ? 0.22:0.14):0.10)).setStroke()
        edge.lineWidth = 1
        if !separateTiles {
            edge.stroke()
            ink.withAlphaComponent(contrast ? 0.5:0.19).setFill()
            for line in layoutInfo.separators { line.fill() }
        }
        for (item,box) in layoutInfo.cells where dirtyRect.intersects(box.insetBy(dx:-7,dy:-7)) {
            guard item != lifted,let tile = tiles[item] else { continue }
            let shift = offsets[item] ?? .zero
            NSGraphicsContext.saveGraphicsState()
            let matrix = NSAffineTransform()
            matrix.translateX(by:box.minX+shift.x,yBy:box.minY+shift.y)
            matrix.concat()
            tile.paint()
            NSGraphicsContext.restoreGraphicsState()
        }
        if let insertion {
            tint.setFill()
            NSBezierPath(roundedRect:insertion,xRadius:2,yRadius:2).fill()
        }
    }
}
