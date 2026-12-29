import AppKit
import SwiftUI

// Use the property wrapper on command-line SDKs that lack the SwiftUI State macro.
typealias ViewState<Value> = SwiftUI.State<Value>

enum Edge:String, Codable, CaseIterable { case bottom, left, right }
struct Anchor {
    let edge: Edge
    let icon: CGRect
    let display: NSScreen
    var appDock = false
    var group:(id:UUID,name:String)?
}

struct Card: Identifiable {
    let id: WindowID
    let title: String
    let status: String
    let current: Bool
    var enabled = true
    var canClose = false
    var actions = WindowActions()
    var controlCount: Int {
        (canClose ? 1:0) + (actions.canMinimize ? 1:0) + (actions.canZoom ? 1:0) + (actions.canPin ? 1:0)
    }
    // Keep the original pixels together with the live card. AppKit's cached
    // Retina representation can be twice as wide as the actual capture.
    var image: NSImage? { didSet { liveFrame = nil } }
    var liveFrame: CGImage?
    var loading = false
    var rememberedAt: Date?
    var appIcon:NSImage?
    var previewHidden = false
    var previewNote: String {
        guard enabled else { return "" }
        if previewHidden { return tr("Снимок скрыт","Preview hidden") }
        if image != nil {
            guard let date = rememberedAt else { return "" }
            let time = date.formatted(date:Calendar.current.isDateInToday(date) ? .omitted : .numeric,time:.shortened)
            return tr("Снимок · \(time)","Snapshot · \(time)")
        }
        return loading ? "" : tr("Снимок недоступен","Preview unavailable")
    }
}

final class PickerState: ObservableObject {
    @Published var applications: ApplicationBar?
    var selectApp: (String)->Void = { _ in }
    var stepApp: (Int)->Void = { _ in }
    @Published var cards: [Card] = []
    @Published var selected: WindowID?
    @Published var hover: WindowID?
    @Published var thumbnailOnly: WindowID?
    @Published var pinned = Set<WindowID>()
    var act: (WindowID,WindowAction)->Void = { _,_ in }
    // Keep the dwell highlight separate from selection. Changing selection
    // scrolls the picker and would move the file's destination under the pointer.
    var fileDrag = false
    @Published var dragTarget: WindowID?
    @Published var windowFilter: WindowFilter?
    var beginFiltering: () -> Void = {}
    var cancelFiltering: () -> Void = {}
    var highlighted: WindowID? { fileDrag ? dragTarget : (windowFilter == nil ? selected:windowFilter?.chosen) }
    private var overControls: WindowID?
    var peekableHover: WindowID? { overControls == nil ? hover:nil }
    var requestActions: (WindowID)->Void = { _ in }
    var requestPeek: (WindowID?)->Void = { _ in }

    func point(at id:WindowID,inside:Bool,close:Bool = false) {
        guard !fileDrag else { return }
        if close {
            if inside { overControls = id }
            else if overControls == id { overControls = nil } else { return }
        } else if inside {
            if hover == id { return }
            hover = id
            requestActions(id)
            if overControls != id { overControls = nil }
        } else {
            guard hover == id else { return }
            hover = nil
            overControls = nil
        }
        requestPeek(style != .list && profile.showsPeek && overControls == nil ? hover:nil)
    }

    func clearPointer() {
        hover = nil
        overControls = nil
        requestPeek(nil)
    }
    var name = ""
    var icon: NSImage?
    var profile = Profile()
    var options = Options()
    var layout = PickerLayout(profile:Profile(),count:1,available:CGSize(width:400,height:300))
    var edge: Edge?
    var anchor: UnitPoint {
        switch edge {
        case .left: return .leading
        case .right: return .trailing
        case .bottom: return .bottom
        case nil: return .center
        }
    }
    var style: Presentation { layout.style }
    var columns: Int { layout.columns }
    var size: CGSize { layout.size }
    var visibility: (WindowID,Bool)->Void = { _,_ in }
    var click: (WindowID)->Void = { _ in }
    var close: (WindowID)->Void = { _ in }
    var advance: (Int)->Void = { _ in }
    var position: Int { cards.firstIndex { $0.id == selected } ?? 0 }

    func peekHint(_ item:Card) -> String? {
        guard thumbnailOnly == item.id,item.image != nil,item.enabled,style != .list,!fileDrag else { return nil }
        return tr("Только миниатюра","Thumbnail only")
    }

    func announcement(_ item:Card) -> String {
        let n = (cards.firstIndex { $0.id == item.id } ?? 0)+1
        let current = item.current ? tr("Текущее окно","Current window"):""
        let pin = pinned.contains(item.id) ? tr("Закреплено","Pinned"):""
        let order = tr("\(n) из \(cards.count)","\(n) of \(cards.count)")
        let note = style == .list ? "" : item.previewNote
        return [name,item.title,item.status,note,peekHint(item) ?? "",current,pin,order].filter { !$0.isEmpty }.joined(separator:", ")
    }
}

struct Palette {
    let dark: Bool
    let accent: Accent
    static func color(_ rgb: UInt32) -> Color {
        Color(.sRGB,red:Double(rgb>>16)/255,green:Double((rgb>>8)&255)/255,blue:Double(rgb&255)/255)
    }
    var tint: Color { Self.color(dark ? accent.pair.0 : accent.pair.1) }
    var text: Color { Self.color(dark ? 0xF9F6F2 : 0x201E29) }
    var muted: Color { Self.color(dark ? 0xB6B7C6 : 0x585666) }
    var base: Color { Self.color(dark ? 0x15161D : 0xF9F8F5) }
    var panel: Color { Self.color(dark ? 0x272730 : 0xFFFEFC) }
    var ink: Color { dark ? .black : .white }
}

struct PickerBody: View {
    @ObservedObject var model: PickerState
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceTransparency) var opaque
    @Environment(\.accessibilityReduceMotion) var still
    @Environment(\.accessibilityVoiceOverEnabled) var voiceOver
    @Environment(\.displayScale) var displayScale
    @Environment(\.colorSchemeContrast) var contrast
    @ViewState var entered = false
    var p: Palette { Palette(dark:scheme == .dark,accent:model.options.accent) }
    var moves: Bool { model.options.motion && !still && !model.fileDrag }
    var strong: Bool { contrast == .increased }
    var showArrows: Bool {
        model.cards.count > 1 && (model.cards.count > model.layout.capacity || model.style == .fan)
    }

    var body: some View {
        Group {
            if let bar = model.applications { applicationPicker(bar) }
            else { windowPicker }
        }
        .padding(12)
        .frame(width:model.size.width,height:model.size.height)
        .foregroundStyle(p.text)
        .background { surface }
        .clipShape(RoundedRectangle(cornerRadius:18,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:18,style:.continuous).strokeBorder(p.text.opacity(strong ? 0.62:0.13)))
        .scaleEffect(entered || !moves ? 1:0.94,anchor:model.anchor)
        .onAppear { withAnimation(moves ? .easeOut(duration:0.14):nil) { entered = true } }
    }

    var windowPicker: some View {
        VStack(spacing:8) {
            if model.fileDrag { dragHeader }
            else if model.windowFilter != nil { filterHeader }
            else { windowHeader }
            Group {
                if model.windowFilter != nil { filteredContent }
                else if model.style == .fan { fan }
                else if model.style == .stack { stack }
                else { content }
            }
            .frame(width:max(1,model.size.width-24),height:max(1,model.size.height-60))
        }
    }

    private var windowHeader: some View {
        HStack(spacing:8) {
            if let icon = model.icon {
                Image(nsImage:icon).resizable().frame(width:24,height:24)
            }
            Text(model.name).font(.system(size:14,weight:.semibold)).lineLimit(1)
            Spacer(minLength:6)
            windowFilterButton
            if showArrows { arrow(-1) }
            Text("\(model.selected == nil ? 0:model.position+1) / \(model.cards.count)")
                .font(.system(size:12,weight:.medium).monospacedDigit()).foregroundStyle(strong ? p.text:p.muted)
                .fixedSize()
            if showArrows { arrow(1) }
        }.padding(.horizontal,6).frame(height:28)
    }

    private var dragHeader: some View {
        HStack(spacing:6) {
            if showArrows { arrow(-1).background(DragMarker(target:.step(-1))) }
            if let icon = model.icon, model.size.width >= 254 {
                Image(nsImage:icon).resizable().frame(width:24,height:24)
            }
            VStack(alignment:.leading,spacing:0) {
                Text(model.name).font(.system(size:12.5,weight:.semibold))
                Text(tr("Держите до открытия окна","Hold until the window opens"))
                    .font(.system(size:11,weight:.medium)).foregroundStyle(p.muted)
                    .minimumScaleFactor(0.75)
            }
            .lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
            if showArrows { arrow(1).background(DragMarker(target:.step(1))) }
        }.frame(height:28)
    }

    var content: some View {
        ScrollViewReader { reader in
            ScrollView(model.layout.vertical ? .vertical : .horizontal,showsIndicators:false) {
                if model.style == .list {
                    LazyVStack(spacing:4) {
                        ForEach(model.cards) { item in listRow(item).id(item.id) }
                    }
                } else if model.style == .grid {
                    LazyVGrid(columns:Array(repeating:GridItem(.fixed(model.layout.tile.width),spacing:8),
                        count:model.columns),spacing:8) { tiles }
                } else if model.layout.vertical {
                    LazyVStack(spacing:8) { tiles }
                } else {
                    LazyHStack(spacing:8) { tiles }
                }
            }
            .onChange(of:model.selected,initial:true) {
                if let id = model.selected { reader.scrollTo(id,anchor:.center) }
            }
        }
    }

    var tiles: some View {
        ForEach(model.cards) { item in tile(item).id(item.id) }
    }

    func showsControls(_ item:Card) -> Bool {
        !model.fileDrag && item.enabled && (model.hover == item.id || voiceOver) && item.controlCount > 0 &&
            (model.style != .stack || model.selected == item.id)
    }

    func tile(_ item:Card) -> some View {
        let picked = model.highlighted == item.id
        let hover = model.hover == item.id
        let shape = RoundedRectangle(cornerRadius:12,style:.continuous)
        return Button {
            model.click(item.id)
        } label: {
            VStack(spacing:6) {
                ZStack {
                    RoundedRectangle(cornerRadius:8).fill(p.text.opacity(0.055))
                    if let image = item.image {
                        // Keep a first-visit strip raster at native resolution.
                        // Vector examples in Settings are resolution-independent.
                        let limit = image.representations.first is NSBitmapImageRep ?
                            CGSize(width:image.size.width/max(1,displayScale),height:image.size.height/max(1,displayScale)) :
                            model.layout.tile
                        Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius:6,style:.continuous))
                            .frame(maxWidth:limit.width,maxHeight:limit.height)
                    } else {
                        VStack(spacing:6) {
                            if let icon = item.appIcon ?? model.icon {
                                Image(nsImage:icon).resizable().frame(width:36,height:36).opacity(item.loading ? 0.4:0.8)
                            } else { Image(systemName:"macwindow").font(.title2) }
                            if !item.previewNote.isEmpty {
                                Text(item.previewNote).font(.system(size:11,weight:.medium)).lineLimit(1)
                            }
                        }.foregroundStyle(p.muted)
                    }
                }
                .overlay(alignment:.bottomTrailing) {
                    if item.image != nil, item.rememberedAt != nil {
                        Text(item.previewNote).font(.system(size:10.5,weight:.medium))
                            .monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.75)
                            .padding(.horizontal,7).padding(.vertical,4)
                            .background(.black.opacity(0.76),in:Capsule()).padding(5)
                            .allowsHitTesting(false)
                    }
                }
                HStack(spacing:6) {
                    if let icon = item.appIcon {
                        Image(nsImage:icon).resizable().frame(width:24,height:24).accessibilityHidden(true)
                    }
                    if item.current {
                        Image(systemName:"checkmark.circle.fill").foregroundStyle(p.tint).accessibilityHidden(true)
                    }
                    if model.pinned.contains(item.id) {
                        Image(systemName:"pin.fill").foregroundStyle(p.tint).accessibilityHidden(true)
                    }
                    VStack(alignment:.leading,spacing:2) {
                        Text(item.title).font(.system(size:12.5,weight:.medium))
                            .lineLimit(1).truncationMode(.middle)
                        if let hint = model.peekHint(item) {
                            HStack(spacing:4) {
                                Image(systemName:"minus.magnifyingglass")
                                Text(hint).lineLimit(1).minimumScaleFactor(0.85)
                            }.font(.system(size:10.5,weight:.medium)).foregroundStyle(p.muted)
                        } else if !item.status.isEmpty {
                            Text(item.status).font(.system(size:10.5)).foregroundStyle(p.muted).lineLimit(1)
                        }
                    }
                    Spacer(minLength:0)
                    if picked {
                        Image(systemName:model.fileDrag ? "arrow.up.forward.app":"arrow.turn.down.left").font(.system(size:11,weight:.semibold))
                            .foregroundStyle(p.tint).accessibilityHidden(true)
                    }
                }.padding(.horizontal,3).frame(height:30)
            }
            .padding(8)
            .frame(width:model.layout.tile.width,height:model.layout.tile.height)
            .background((picked ? p.tint:p.text).opacity(picked ? 0.045 : hover ? 0.06 : 0))
            .background(p.panel)
            .clipShape(shape)
            .overlay(shape.strokeBorder(picked ? p.tint : p.text.opacity(hover || strong ? 0.5:0.1),lineWidth:picked ? (strong ? 3:2):1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!item.enabled)
        .opacity(item.enabled ? 1:0.50)
        .accessibilityRemoveTraits(picked ? []:.isSelected)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityLabel(model.announcement(item))
        .help(model.profile.showsPeek ? "" : item.title + (item.status.isEmpty ? "" : " · " + item.status))
        .overlay(alignment:.topLeading) {
            if showsControls(item) { windowControls(item).padding(5) }
        }
        .background { if model.fileDrag && item.enabled { DragMarker(target:.card(item.id)) } }
        .onHover { model.point(at:item.id,inside:$0) }
        .onDisappear { model.point(at:item.id,inside:false) }
        .modifier(CardVisibility(id:item.id,changed:model.visibility))
    }

    func listRow(_ item:Card) -> some View {
        let picked = model.highlighted == item.id
        let controls = showsControls(item)
        return Button {
            model.click(item.id)
        } label: {
            HStack(spacing:8) {
                if controls {
                    Color.clear.frame(width:CGFloat(item.controlCount*27)-4,height:19)
                } else if let icon = item.appIcon {
                    Image(nsImage:icon).resizable().frame(width:21,height:21).accessibilityHidden(true)
                    if model.pinned.contains(item.id) || item.current {
                        Image(systemName:model.pinned.contains(item.id) ? "pin.fill":"checkmark.circle.fill")
                            .foregroundStyle(p.tint).accessibilityHidden(true)
                    }
                } else {
                    let pinned = model.pinned.contains(item.id)
                    Image(systemName:pinned ? "pin.fill" : item.current ? "checkmark.circle.fill":"macwindow")
                        .foregroundStyle(pinned || item.current || picked ? p.tint : p.muted)
                        .frame(width:19).accessibilityHidden(true)
                }
                if (controls || item.appIcon != nil) && !item.status.isEmpty {
                    VStack(alignment:.leading,spacing:0) {
                        Text(item.title).font(.system(size:12.5,weight:picked ? .semibold : .regular))
                            .lineLimit(1).truncationMode(.middle)
                        Text(item.status).font(.system(size:10.5)).foregroundStyle(p.muted).lineLimit(1)
                    }
                    Spacer(minLength:0)
                } else {
                    Text(item.title).font(.system(size:13,weight:picked ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength:0)
                    if !item.status.isEmpty { Text(item.status).font(.system(size:11)).foregroundStyle(p.muted).lineLimit(1) }
                }
            }
            .padding(.horizontal,10)
            .frame(height:CGFloat(32+model.profile.size*7))
            .background((picked ? p.tint : p.text).opacity(picked ? 0.13 : model.hover == item.id ? 0.08 : 0))
            .clipShape(RoundedRectangle(cornerRadius:10,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(picked ? p.tint : .clear,lineWidth:1.5))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .disabled(!item.enabled)
        .opacity(item.enabled ? 1 : 0.5)
        .accessibilityRemoveTraits(picked ? []:.isSelected)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityLabel(model.announcement(item))
        .help(item.title + (item.status.isEmpty ? "" : " · " + item.status))
        .overlay(alignment:.leading) {
            if controls { windowControls(item).padding(.leading,6) }
        }
        .background { if model.fileDrag && item.enabled { DragMarker(target:.card(item.id)) } }
        .onHover { model.point(at:item.id,inside:$0) }
        .onDisappear { model.point(at:item.id,inside:false) }
    }
}

private struct CardVisibility: ViewModifier {
    let id: WindowID
    let changed: (WindowID,Bool)->Void
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onAppear { changed(id,true) }
                .onScrollVisibilityChange(threshold:0.01) { changed(id,$0) }
                .onDisappear { changed(id,false) }
        } else {
            content.onAppear { changed(id,true) }.onDisappear { changed(id,false) }
        }
    }
}

private final class PickerHost: NSHostingView<PickerBody> {
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
}

// NSView supplies the current clipped geometry even as a lazy stack scrolls.
// The markers never register for drops or request the contents of the drag.
private struct DragMarker: NSViewRepresentable {
    enum Target { case card(WindowID), step(Int) }
    let target: Target

    final class Region: NSView {
        var target: Target?
        override func hitTest(_ point:NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            (window as? PassivePanel)?.dragRegions.add(self)
        }
    }

    func makeNSView(context:Context) -> Region { Region() }
    func updateNSView(_ view:Region,context:Context) { view.target = target }
}

final class PassivePanel: NSPanel {
    override var canBecomeKey: Bool { picker?.windowFilter != nil }
    override var canBecomeMain: Bool { false }
    weak var picker: PickerState?
    fileprivate lazy var dragRegions = NSHashTable<DragMarker.Region>.weakObjects()
    private var movement: CGFloat = 0
    private var lastStep = -1.0
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, let picker,
            picker.style == .fan || picker.style == .stack ||
            (picker.style == .strip && !picker.layout.vertical && abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)) {
            if event.momentumPhase != [] { return }
            if event.phase == .began { movement = 0 }
            let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
            movement -= abs(dy) > abs(dx) ? dy:dx
            if abs(movement) >= (event.hasPreciseScrollingDeltas ? 32:0.2) && event.timestamp-lastStep > 0.11 {
                picker.advance(movement > 0 ? 1:-1)
                movement = 0
                lastStep = event.timestamp
            }
            return
        }
        super.sendEvent(event)
    }
}

final class PickerPanel {
    let model = PickerState()
    let panel: PassivePanel
    let thumbnails = Thumbnails()
    let peek = WindowPeek()
    var shown: Bool { panel.isVisible }
    private var announcement: DispatchWorkItem?

    init() {
        panel = PassivePanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isFloatingPanel = true
        panel.acceptsMouseMovedEvents = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.canJoinAllApplications,.ignoresCycle,.transient]
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.sharingType = .none
        panel.picker = model
        model.requestPeek = { [weak self] id in
            guard let self else { return }
            self.peek.schedule(id,in:self)
        }
        thumbnails.onUnavailable = { [weak self] id in
            self?.peek.invalidate(id)
        }
        thumbnails.onReady = { [weak self] id in
            guard let self else { return }
            if self.model.hover == id { self.model.requestActions(id) }
            self.peek.imageReady(id,in:self)
        }
    }

    private func dragHit(at point:CGPoint) -> DragMarker.Target? {
        guard model.fileDrag, shown, panel.frame.contains(point) else { return nil }
        let location = panel.convertPoint(fromScreen:point)
        for region in panel.dragRegions.allObjects where region.window === panel && !region.isHiddenOrHasHiddenAncestor {
            let local = region.convert(location,from:nil)
            guard region.visibleRect.contains(local), let target = region.target else { continue }
            switch target {
            case .card(let id):
                let viewport = CGRect(x:12,y:12,width:model.size.width-24,height:model.size.height-60)
                guard viewport.contains(location), model.cards.contains(where:{ $0.id == id && $0.enabled }) else { continue }
                let radius:CGFloat = model.style == .list ? 10:12
                if RoundedRectangle(cornerRadius:radius,style:.continuous).path(in:region.bounds).contains(local) { return target }
            case .step:
                if Circle().path(in:region.bounds).contains(local) { return target }
            }
        }
        return nil
    }

    func dragCard(at point:CGPoint) -> WindowID? {
        guard case .card(let id) = dragHit(at:point) else { return nil }
        return id
    }

    func dragStep(at point:CGPoint) -> Int? {
        guard case .step(let delta) = dragHit(at:point) else { return nil }
        return delta
    }

    private func profile(_ options:Options,for candidates:[Candidate],anchor:Anchor?,grouped:Bool) -> Profile {
        var profile:Profile
        if grouped {
            // A titles-only first member must not suppress images for the
            // rest. Keep the compact scrolling grid for large mixed groups.
            profile = (anchor == nil ? options.keyboard:options.dock).resolved(for:min(16,candidates.count))
            if !profile.enabled || !candidates.contains(where:{ options.privacy(for:$0.app.bundleIdentifier ?? "") == .normal }) {
                profile.style = .list
            }
        } else {
            profile = options.profile(anchor == nil ? .keyboard:.dock,
                for:candidates.first?.app.bundleIdentifier ?? "",count:candidates.count)
        }
        // A file must be able to reach each destination without overlapping tiles.
        if model.fileDrag && (profile.style == .fan || profile.style == .stack) { profile.style = .grid }
        return profile
    }

    // Build the model and start only the first visible requests. No panel or
    // accessibility announcement is published during the Dock hover delay.
    func prepare(_ candidates:[Candidate], selection:WindowID?, options:Options, anchor:Anchor?,groupName:String? = nil) {
        guard let app = candidates.first?.app,
             let screen = anchor?.display ?? candidates.first(where:\.selected)?.bounds.flatMap(Displays.display(for:)) ?? Displays.pointer else { return }
        let group = groupName ?? anchor?.group?.name
        let profile = profile(options,for:candidates,anchor:anchor,grouped:group != nil)
        model.options = options
        model.name = group ?? app.localizedName ?? "StageLeft"
        model.icon = group == nil ? app.icon:NSImage(systemSymbolName:"square.grid.2x2.fill",accessibilityDescription:nil)
        model.profile = profile
        model.edge = anchor?.edge
        let area = PickerLayout.area(in:screen.visibleFrame,icon:anchor?.icon,edge:anchor?.edge)
        guard area.width > 90, area.height > 96 else { return }
        let images = profile.style != .list && CGPreflightScreenCaptureAccess()
        model.layout = PickerLayout(profile:profile,count:candidates.count,available:area.size,
            edge:anchor?.edge,images:images)
        populate(candidates,selection:selection,grouped:group != nil)
    }

    func populate(_ candidates:[Candidate],selection:WindowID?,grouped:Bool = false) {
        model.selected = selection
        struct TitleKey:Hashable { let app:String;let title:String }
        func key(_ row:Candidate) -> TitleKey {
            TitleKey(app:grouped ? row.app.bundleIdentifier ?? "":"",title:row.title)
        }
        let counts = Dictionary(grouping:candidates,by:key).mapValues(\.count)
        var used = [TitleKey:Int](),numbers = [String:Int](),icons = [String:NSImage]()
        model.cards = candidates.map { entry in
            let label = key(entry)
            let privacy = model.options.privacy(for:entry.app.bundleIdentifier ?? "")
            let name = entry.app.localizedName ?? model.name
            used[label,default:0] += 1
            numbers[label.app,default:0] += 1
            if grouped,icons[label.app] == nil { icons[label.app] = entry.app.icon ?? Brand.icon }
            let title = privacy == .private ? "\(name)  ·  \(numbers[label.app]!)" :
                counts[label,default:1] > 1 ? "\(entry.title)  ·  \(used[label]!)" : entry.title
            let status = privacy == .private ? "" : grouped ?
                [name,entry.status].filter { !$0.isEmpty }.joined(separator:" · "):entry.status
            return Card(id:entry.id,title:title,status:status,current:entry.selected,enabled:entry.selectable,
                canClose:entry.closeButton != nil,actions:entry.actions,
                loading:entry.selectable && model.style != .list && privacy == .normal,
                appIcon:icons[label.app],previewHidden:privacy != .normal)
        }
        thumbnails.begin(candidates,model:model)
    }

    func present(_ candidates:[Candidate], selection:WindowID?, options:Options, anchor:Anchor?,groupName:String? = nil) {
        guard let screen = anchor?.display ?? candidates.first(where:\.selected)?.bounds.flatMap(Displays.display(for:)) ?? Displays.pointer else { return }
        let area = PickerLayout.area(in:screen.visibleFrame,icon:anchor?.icon,edge:anchor?.edge)
        guard area.width > 90, area.height > 96 else { return }
        let group = groupName ?? anchor?.group?.name
        let profile = profile(options,for:candidates,anchor:anchor,grouped:group != nil)
        let images = profile.style != .list && CGPreflightScreenCaptureAccess()
        let layout = PickerLayout(profile:profile,count:candidates.count,available:area.size,
            edge:anchor?.edge,images:images)
        if model.cards.isEmpty || model.cards.map(\.id) != candidates.map(\.id) ||
            model.edge != anchor?.edge || model.layout != layout || (group != nil && model.name != group) {
            prepare(candidates,selection:selection,options:options,anchor:anchor,groupName:group)
        }
        guard !model.cards.isEmpty else { return }
        let size = model.size
        var rect = CGRect(x:area.midX-size.width/2,y:area.midY-size.height/2,width:size.width,height:size.height)
        if let anchor {
            let item = anchor.icon
            switch anchor.edge {
            case .left: rect.origin.x = item.maxX + 10; rect.origin.y = item.midY - size.height/2
            case .right: rect.origin.x = item.minX - size.width - 10; rect.origin.y = item.midY - size.height/2
            case .bottom: rect.origin.x = item.midX - size.width/2; rect.origin.y = item.maxY + 10
            }
        }
        rect.origin.x = min(max(area.minX,rect.minX),area.maxX-size.width).rounded()
        rect.origin.y = min(max(area.minY,rect.minY),area.maxY-size.height).rounded()
        show(rect)
    }

    // Let the first capture requests leave the main queue before doing
    // layout. Keep the panel ordered out until the reveal and access checks.
    func prepareApplicationView() {
        let revision = thumbnails.revision
        DispatchQueue.main.asyncAfter(deadline:.now()+0.020) { [weak self] in
            guard let self,!self.shown,self.thumbnails.revision == revision,
                  self.model.applications != nil else { return }
            self.prepareContent()
            self.panel.setContentSize(self.model.size)
            self.panel.contentView?.layoutSubtreeIfNeeded()
        }
    }

    private func prepareContent() {
        guard !(panel.contentView is PickerHost) else { return }
        let theme = model.options.theme
        panel.appearance = theme == .system ? nil : NSAppearance(named:theme == .dark ? .darkAqua:.aqua)
        let host = PickerHost(rootView:PickerBody(model:model))
        host.sizingOptions = []
        panel.contentView = host
    }

    func show(_ rect:CGRect) {
        prepareContent()
        panel.setFrame(rect,display:true)
        panel.orderFrontRegardless()
        announce()
    }

    func announce() {
        announcement?.cancel()
        guard shown, NSWorkspace.shared.isVoiceOverEnabled else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.shown else { return }
            let description:String
            if let id = self.model.selected, let item = self.model.cards.first(where:{ $0.id == id }) {
                description = self.model.announcement(item)
            } else if let apps = self.model.applications {
                let hint = !apps.inWindows && !self.model.cards.isEmpty ?
                    tr(". Стрелка вниз для выбора окна.",". Press Down to choose a window.") : ""
                description = apps.announcement + hint
            } else { return }
            NSAccessibility.post(element:self.panel,notification:.announcementRequested,
                userInfo:[.announcement:description,.priority:NSAccessibilityPriorityLevel.high.rawValue])
        }
        announcement = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.09,execute:work)
    }

    func hide() {
        peek.hide()
        model.windowFilter = nil
        if model.fileDrag {
            model.fileDrag = false
            model.dragTarget = nil
            panel.dragRegions.removeAllObjects()
        }
        model.clearPointer()
        announcement?.cancel()
        announcement = nil
        thumbnails.clear()
        panel.orderOut(nil)
        panel.contentView = nil
        model.cards = []
        model.selected = nil
        model.applications = nil
        model.icon = nil
        model.name = ""
    }
}
