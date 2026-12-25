import AppKit
import SwiftUI

// Use the property wrapper on command-line SDKs that lack the SwiftUI State macro.
typealias ViewState<Value> = SwiftUI.State<Value>

enum Edge { case bottom, left, right }
struct Anchor {
    let edge: Edge
    let icon: CGRect
    let display: NSScreen
}

struct Card: Identifiable {
    let id: WindowID
    let title: String
    let status: String
    let current: Bool
    var enabled = true
    var canClose = false
    // Keep the original pixels together with the live card. AppKit's cached
    // Retina representation can be twice as wide as the actual capture.
    var image: NSImage? { didSet { liveFrame = nil } }
    var liveFrame: CGImage?
    var loading = false
    var rememberedAt: Date?
    var previewNote: String {
        guard enabled else { return "" }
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
    private var overClose: WindowID?
    var requestPeek: (WindowID?)->Void = { _ in }

    func point(at id:WindowID,inside:Bool,close:Bool = false) {
        if close {
            if inside { overClose = id }
            else if overClose == id { overClose = nil } else { return }
        } else if inside {
            if hover == id { return }
            hover = id
            if overClose != id { overClose = nil }
        } else {
            guard hover == id else { return }
            hover = nil
            overClose = nil
        }
        requestPeek(style != .list && profile.showsPeek && overClose == nil ? hover:nil)
    }

    func clearPointer() {
        hover = nil
        overClose = nil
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

    func announcement(_ item:Card) -> String {
        let n = (cards.firstIndex { $0.id == item.id } ?? 0)+1
        let current = item.current ? tr("Текущее окно","Current window"):""
        let order = tr("\(n) из \(cards.count)","\(n) of \(cards.count)")
        let note = style == .list ? "" : item.previewNote
        return [name,item.title,item.status,note,current,order].filter { !$0.isEmpty }.joined(separator:", ")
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
    var moves: Bool { model.options.motion && !still }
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
            HStack(spacing:8) {
                if let icon = model.icon {
                    Image(nsImage:icon).resizable().frame(width:24,height:24)
                }
                Text(model.name).font(.system(size:14,weight:.semibold)).lineLimit(1)
                Spacer(minLength:6)
                if showArrows { arrow(-1) }
                Text("\(model.selected == nil ? 0:model.position+1) / \(model.cards.count)")
                    .font(.system(size:12,weight:.medium).monospacedDigit()).foregroundStyle(strong ? p.text:p.muted)
                    .fixedSize()
                if showArrows { arrow(1) }
            }.padding(.horizontal,6).frame(height:28)
            Group {
                if model.style == .fan { fan }
                else if model.style == .stack { stack }
                else { content }
            }
            .frame(width:max(1,model.size.width-24),height:max(1,model.size.height-60))
        }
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

    func showsClose(_ item:Card) -> Bool {
        item.canClose && item.enabled && (model.hover == item.id || voiceOver) &&
            (model.style != .stack || model.selected == item.id)
    }

    // Keep the two buttons as siblings. A close press must never select a card.
    func closeButton(_ item:Card) -> some View {
        Button {
            model.close(item.id)
        } label: {
            Image(systemName:"xmark")
                .font(.system(size:10,weight:.bold))
                .foregroundStyle(Palette.color(0x4C0E0A))
                .frame(width:19,height:19)
                .background(Palette.color(0xFF645E),in:Circle())
                .overlay(Circle().strokeBorder(.black.opacity(strong ? 0.6:0.18)))
                .shadow(color:.black.opacity(0.26),radius:2,y:1)
                .frame(width:27,height:27)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("Закрыть окно «\(item.title)»","Close window “\(item.title)”"))
        .onHover { model.point(at:item.id,inside:$0,close:true) }
        .help(tr("Закрыть окно","Close window"))
    }

    func tile(_ item:Card) -> some View {
        let picked = model.selected == item.id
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
                            if let icon = model.icon {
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
                    if item.current {
                        Image(systemName:"checkmark.circle.fill").foregroundStyle(p.tint).accessibilityHidden(true)
                    }
                    VStack(alignment:.leading,spacing:2) {
                        Text(item.title).font(.system(size:12.5,weight:.medium))
                            .lineLimit(1).truncationMode(.middle)
                        if !item.status.isEmpty {
                            Text(item.status).font(.system(size:10.5)).foregroundStyle(p.muted).lineLimit(1)
                        }
                    }
                    Spacer(minLength:0)
                    if picked {
                        Image(systemName:"arrow.turn.down.left").font(.system(size:11,weight:.semibold))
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
            if showsClose(item) { closeButton(item).padding(5) }
        }
        .onHover { model.point(at:item.id,inside:$0) }
        .onDisappear { model.point(at:item.id,inside:false) }
        .modifier(CardVisibility(id:item.id,changed:model.visibility))
    }

    func listRow(_ item:Card) -> some View {
        let picked = model.selected == item.id
        return Button {
            model.click(item.id)
        } label: {
            HStack(spacing:8) {
                Image(systemName:item.current ? "checkmark.circle.fill":"macwindow")
                    .foregroundStyle(item.current || picked ? p.tint : p.muted)
                    .frame(width:19)
                    .opacity(showsClose(item) ? 0:1)
                    .accessibilityHidden(true)
                Text(item.title).font(.system(size:13,weight:picked ? .semibold : .regular))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength:0)
                if !item.status.isEmpty { Text(item.status).font(.system(size:11)).foregroundStyle(p.muted).lineLimit(1) }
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
            if showsClose(item) { closeButton(item).padding(.leading,6) }
        }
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

final class PassivePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    weak var picker: PickerState?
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
            guard let self, self.model.hover == id else { return }
            self.peek.invalidate(id)
        }
        thumbnails.onReady = { [weak self] id in
            guard let self else { return }
            self.peek.imageReady(id,in:self)
        }
    }

    // Build the model and start only the first visible requests. No panel or
    // accessibility announcement is published during the Dock hover delay.
    func prepare(_ candidates:[Candidate], selection:WindowID?, options:Options, anchor:Anchor?) {
        guard let app = candidates.first?.app,
             let screen = anchor?.display ?? candidates.first(where:\.selected)?.bounds.flatMap(Displays.display(for:)) ?? Displays.pointer else { return }
        let profile = anchor == nil ? options.keyboard : options.dock
        model.options = options
        model.name = app.localizedName ?? "StageLeft"
        model.icon = app.icon
        model.profile = profile
        model.edge = anchor?.edge
        let area = PickerLayout.area(in:screen.visibleFrame,icon:anchor?.icon,edge:anchor?.edge)
        guard area.width > 90, area.height > 96 else { return }
        let images = profile.style != .list && CGPreflightScreenCaptureAccess()
        model.layout = PickerLayout(profile:profile,count:candidates.count,available:area.size,
            edge:anchor?.edge,images:images)
        populate(candidates,selection:selection)
    }

    func populate(_ candidates:[Candidate],selection:WindowID?) {
        model.selected = selection
        let counts = Dictionary(grouping:candidates,by:\.title).mapValues(\.count)
        var used = [String:Int]()
        model.cards = candidates.map { entry in
            used[entry.title,default:0] += 1
            let title = counts[entry.title,default:1] > 1 ? "\(entry.title)  ·  \(used[entry.title]!)" : entry.title
            return Card(id:entry.id,title:title,status:entry.status,current:entry.selected,enabled:entry.selectable,
                canClose:entry.closeButton != nil,
                loading:entry.selectable && model.style != .list)
        }
        thumbnails.begin(candidates,model:model)
    }

    func present(_ candidates:[Candidate], selection:WindowID?, options:Options, anchor:Anchor?) {
        guard let screen = anchor?.display ?? candidates.first(where:\.selected)?.bounds.flatMap(Displays.display(for:)) ?? Displays.pointer else { return }
        let area = PickerLayout.area(in:screen.visibleFrame,icon:anchor?.icon,edge:anchor?.edge)
        guard area.width > 90, area.height > 96 else { return }
        let profile = anchor == nil ? options.keyboard : options.dock
        let images = profile.style != .list && CGPreflightScreenCaptureAccess()
        let layout = PickerLayout(profile:profile,count:candidates.count,available:area.size,
            edge:anchor?.edge,images:images)
        if model.cards.isEmpty || model.cards.map(\.id) != candidates.map(\.id) ||
            model.edge != anchor?.edge || model.layout != layout {
            prepare(candidates,selection:selection,options:options,anchor:anchor)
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

    func show(_ rect:CGRect) {
        let theme = model.options.theme
        panel.appearance = theme == .system ? nil : NSAppearance(named:theme == .dark ? .darkAqua:.aqua)
        let host = PickerHost(rootView:PickerBody(model:model))
        host.sizingOptions = []
        panel.contentView = host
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
