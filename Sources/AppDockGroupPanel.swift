import AppKit
import SwiftUI

struct AppDockMember:Identifiable,Equatable {
    let id:String
    let name:String
    let image:NSImage
    let available:Bool
    let running:Bool
    let active:Bool

    static func == (lhs:Self,rhs:Self) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.image === rhs.image &&
        lhs.available == rhs.available && lhs.running == rhs.running && lhs.active == rhs.active
    }
}

struct AppDockGroupGrid:View {
    let icon:AppDockIcon
    let palette:Palette
    @ObservedObject var attention = AppDockAttention()
    let choose:(String)->Void
    let manage:()->Void
    var move:((AppDockMember,Int?,Bool)->Bool)?
    @ViewState private var hovered:String?
    @ViewState private var sorted:[AppDockMember]?
    @ViewState private var moving:String?
    @ViewState private var destination:String?
    @ViewState private var keys:UInt32 = 0
    private var members:[AppDockMember] { sorted ?? icon.members }
    private var keyCount:UInt32 { CGEventSource.counterForEventType(.combinedSessionState,eventType:.keyDown) }
    private var columns:Int {
        if (5...6).contains(icon.members.count) { return 3 }
        return min(4,max(2,icon.members.count))
    }
    private var rows:Int { (icon.members.count+columns-1)/columns }

    private func destinationIndex(_ point:CGPoint) -> Int? {
        guard point.x >= 0,point.y >= 0,point.x < CGFloat(columns*92),point.y < CGFloat(rows*90) else { return nil }
        let index = Int(point.y/90)*columns+Int(point.x/92)
        return members.indices.contains(index) ? index:nil
    }

    private func gesture(_ member:AppDockMember) -> some Gesture {
        DragGesture(minimumDistance:6,coordinateSpace:.named("groupGrid"))
            .onChanged { value in
                guard let move else { return }
                if moving == nil { moving = member.id;keys = keyCount }
                guard keys == keyCount else { destination = nil;return }
                let i = destinationIndex(value.location)
                destination = i.map { members[$0].id }
                _ = move(member,i,false)
            }
            .onEnded { value in
                defer { moving = nil;destination = nil }
                guard moving == member.id,let move else { return }
                let i = keys == keyCount ? destinationIndex(value.location):nil
                guard move(member,i,true),let i,let old = members.firstIndex(where:{ $0.id == member.id }) else { return }
                var next = members
                next.remove(at:old)
                next.insert(member,at:i)
                sorted = next
            }
            .exclusively(before:TapGesture().onEnded { if member.available { choose(member.id) } })
    }
    var body:some View {
        VStack(spacing:8) {
            HStack(spacing:6) {
                Text(icon.name).font(.system(size:14,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:2)
                Button(action:manage) {
                    Image(systemName:"slider.horizontal.3")
                        .foregroundStyle(palette.muted).frame(width:24,height:24).contentShape(Rectangle())
                }.help(tr("Изменить группу","Edit group"))
                    .accessibilityLabel(tr("Изменить группу","Edit group"))
            }.padding(.horizontal,7)
            ScrollView {
                LazyVGrid(columns:Array(repeating:GridItem(.fixed(89),spacing:3),count:columns),spacing:4) {
                    ForEach(members) { member in
                        Group {
                            VStack(spacing:3) {
                                Image(nsImage:member.image).resizable().interpolation(.high).frame(width:52,height:52)
                                    .overlay(alignment:.topTrailing) {
                                        if attention.since[member.id] != nil {
                                            Image(systemName:"exclamationmark.circle.fill")
                                                .font(.system(size:17,weight:.bold))
                                                .symbolRenderingMode(.palette).foregroundStyle(.white,Color(nsColor:Brand.color(0xDA3D23)))
                                                .background(.white,in:Circle())
                                        }
                                    }
                                Text(member.name).font(.system(size:11,weight:.medium))
                                    .lineLimit(1).truncationMode(.middle)
                                Capsule().fill(member.active ? palette.tint:palette.muted)
                                    .frame(width:member.active ? 13:4,height:4).opacity(member.running ? 1:0)
                            }
                            .frame(width:81,height:86).padding(.horizontal,4)
                            .background(hovered == member.id ? palette.tint.opacity(0.13):.clear,
                                        in:RoundedRectangle(cornerRadius:13,style:.continuous))
                            .overlay {
                                if destination == member.id,member.id != moving {
                                    RoundedRectangle(cornerRadius:13).stroke(palette.tint,lineWidth:2)
                                }
                            }
                            .opacity(moving == member.id ? 0.26:(member.available ? 1:0.45)).contentShape(Rectangle())
                        }
                        .gesture(gesture(member))
                        .onHover { inside in
                            if inside { hovered = member.id }
                            else if hovered == member.id { hovered = nil }
                        }
                        .focusable(member.available)
                        .onKeyPress(.return) { if member.available { choose(member.id) };return .handled }
                        .accessibilityElement(children:.ignore).accessibilityAddTraits(.isButton)
                        .accessibilityAction { if member.available { choose(member.id) } }
                        .accessibilityLabel(member.name)
                        .accessibilityValue(attention.since[member.id] != nil ? tr("Требует внимания","Needs attention"):
                            !member.available ? tr("Недоступно","Unavailable"):
                            (member.running ? tr("Запущено","Running"):""))
                        .help(member.available ? member.name:tr("Приложение недоступно","App unavailable"))
                    }
                }.coordinateSpace(name:"groupGrid")
            }.frame(height:CGFloat(min(rows,4)*90))
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.text).frame(width:CGFloat(columns*92+4)).padding(12)
        .background(palette.base)
    }
}

// Groups and directories share one transient popover per display.
final class AppDockGroupPanel:NSObject,NSPopoverDelegate {
    private let popover = NSPopover()
    private weak var host:AppDockHost?
    private(set) var current:UUID?
    private(set) var directory:AppDockDirectory?
    private(set) var reordering = false
    private var dragKeys:UInt32?
    private var keyCount:UInt32 { CGEventSource.counterForEventType(.combinedSessionState,eventType:.keyDown) }
    var isShown:Bool { current != nil || directory != nil }
    func show(_ folder:AppDockFolder,on host:AppDockHost) {
        let previous = directory?.folder.id
        close()
        guard previous != folder.id,let tile = host.strip.tiles[.folder(folder.id)],host.window.isVisible else { return }
        let directory = AppDockDirectory(folder)
        self.directory = directory
        let palette = Palette(dark:host.strip.dark,accent:host.strip.style.accent)
        let content = AppDockFolderGrid(directory:directory,palette:palette) { [weak self,weak directory] url in
            guard let self,let directory,self.directory === directory,let dock = self.host?.dock,dock.enabled,
                  url == folder.url || directory.page?.files.contains(url) == true else { return }
            self.close()
            if !NSWorkspace.shared.open(url) {
                dock.engine?.notice(AppNotice("Не удалось открыть объект","Could not open item"))
            }
        }
        present(content,from:tile,on:host)
        if isShown { directory.load() }
    }
    func show(_ key:UUID,on host:AppDockHost) {
        let previous = current
        close()
        guard previous != key,let dock = host.dock,let icon = dock.groupIcons[key],
              let tile = host.strip.tiles[.group(key)],host.window.isVisible else { return }
        current = key
        let palette = Palette(dark:host.strip.dark,accent:host.strip.style.accent)
        let content = AppDockGroupGrid(icon:icon,palette:palette,attention:dock.attention,choose:{ [weak self,weak dock] id in
            guard let self,self.current == key,let dock,dock.enabled,
                  dock.groupIcons[key]?.members.contains(where:{ $0.id == id && $0.available }) == true else { return }
            self.close()
            dock.launch(id)
        },manage:{ [weak self,weak dock] in
            self?.close()
            dock?.editGroups(key)
        },move:{ [weak self] member,index,finished in
            self?.move(member,to:index,finished:finished,at:NSEvent.mouseLocation) ?? false
        })
        present(content,from:tile,on:host)
    }

    @discardableResult func move(_ member:AppDockMember,to index:Int?,finished:Bool,at point:CGPoint) -> Bool {
        guard let host,let key = current,let dock = host.dock,dock.enabled,let prefs = dock.engine?.prefs,
              let group = prefs.appDock.group(for:member.id),group.id == key else { return false }
        let slot = host.layout.slot(at:point)
        if !finished {
            if dragKeys == nil { dragKeys = keyCount }
            guard dragKeys == keyCount else { return false }
            host.strip.suggest(slot:slot)
            host.drag.show(on:host,at:point,title:slot == nil ? nil:tr("Вынести на панель","Move to Dock"),
                           side:52,image:{ member.image })
            return false
        }
        let valid = dragKeys == keyCount && host.drag.active
        dragKeys = nil
        host.drag.end(on:host)
        guard valid else { return false }
        if let slot {
            var options = prefs.appDock
            options.detach(member.id)
            var next = slot.before
            if next == .group(key),group.apps.count == 2 {
                next = group.apps.first(where:{ $0 != member.id }).map(AppDockItem.app)
            }
            options.place([.app(member.id)],before:next)
            dock.inlineAfter[.app(member.id)] = slot.inFavorites ? nil:slot.afterRunning
            close()
            prefs.appDock = options
            return false
        }
        guard let index,group.apps.indices.contains(index),
              popover.contentViewController?.view.window?.frame.contains(point) == true else { return false }
        reordering = true
        dock.moveMember(member.id,in:group,to:index)
        reordering = false
        return true
    }

    private func present<Content:View>(_ content:Content,from tile:AppDockTile,on host:AppDockHost) {
        self.host = host
        popover.behavior = .transient
        popover.animates = host.strip.motion
        popover.delegate = self
        let controller = NSHostingController(rootView:content)
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        popover.appearance = host.window.effectiveAppearance
        let edge:NSRectEdge = host.layout.edge == .bottom ? .maxY:(host.layout.edge == .left ? .maxX:.minX)
        popover.show(relativeTo:tile.bounds,of:tile,preferredEdge:edge)
        if !popover.isShown { finish() }
    }

    private func finish() {
        if dragKeys != nil,let host { host.drag.end(on:host) }
        dragKeys = nil
        current = nil
        directory = nil
        popover.contentViewController = nil
        let parent = host
        host = nil
        parent?.dock?.resume()
    }
    func close() {
        if popover.isShown { popover.close() }
        if isShown { finish() }
    }
    func popoverDidClose(_ notification:Notification) { if !popover.isShown { finish() } }
}
