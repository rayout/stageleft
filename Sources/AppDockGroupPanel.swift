import AppKit
import SwiftUI

struct AppDockMember:Identifiable {
    let id:String
    let name:String
    let image:NSImage
    let available:Bool
    let running:Bool
    let active:Bool
}

struct AppDockGroupGrid:View {
    let icon:AppDockIcon
    let palette:Palette
    let choose:(String)->Void
    let manage:()->Void
    @ViewState private var hovered:String?
    private var columns:Int {
        if (5...6).contains(icon.members.count) { return 3 }
        return min(4,max(2,icon.members.count))
    }
    private var rows:Int { (icon.members.count+columns-1)/columns }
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
                    ForEach(icon.members) { member in
                        Button { choose(member.id) } label: {
                            VStack(spacing:3) {
                                Image(nsImage:member.image).resizable().interpolation(.high).frame(width:52,height:52)
                                Text(member.name).font(.system(size:11,weight:.medium))
                                    .lineLimit(1).truncationMode(.middle)
                                Capsule().fill(member.active ? palette.tint:palette.muted)
                                    .frame(width:member.active ? 13:4,height:4).opacity(member.running ? 1:0)
                            }
                            .frame(width:81,height:86).padding(.horizontal,4)
                            .background(hovered == member.id ? palette.tint.opacity(0.13):.clear,
                                        in:RoundedRectangle(cornerRadius:13,style:.continuous))
                            .opacity(member.available ? 1:0.45).contentShape(Rectangle())
                        }
                        .onHover { inside in
                            if inside { hovered = member.id }
                            else if hovered == member.id { hovered = nil }
                        }
                        .disabled(!member.available)
                        .accessibilityLabel(member.name)
                        .accessibilityValue(!member.available ? tr("Недоступно","Unavailable"):
                            (member.running ? tr("Запущено","Running"):""))
                        .help(member.available ? member.name:tr("Приложение недоступно","App unavailable"))
                    }
                }
            }.frame(height:CGFloat(min(rows,4)*90))
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.text).frame(width:CGFloat(columns*92+4)).padding(12)
        .background(palette.base)
    }
}

// One transient popover for a single screen. No global click monitors, no
// file enumeration. Dismiss before asking macOS to bring an app forward.
final class AppDockGroupPanel:NSObject,NSPopoverDelegate {
    private let popover = NSPopover()
    private weak var host:AppDockHost?
    private(set) var current:UUID?
    var isShown:Bool { current != nil }
    func show(_ key:UUID,on host:AppDockHost) {
        let previous = current
        close()
        guard previous != key,let dock = host.dock,let icon = dock.groupIcons[key],
              let tile = host.strip.tiles[.group(key)],host.window.isVisible else { return }
        self.host = host
        current = key
        popover.behavior = .transient
        popover.animates = host.strip.motion
        popover.delegate = self
        let palette = Palette(dark:host.strip.dark,accent:host.strip.style.accent)
        let content = AppDockGroupGrid(icon:icon,palette:palette,choose:{ [weak self,weak dock] id in
            guard let self,self.current == key,let dock,dock.enabled,
                  dock.groupIcons[key]?.members.contains(where:{ $0.id == id && $0.available }) == true else { return }
            self.close()
            dock.launch(id)
        },manage:{ [weak self,weak dock] in
            self?.close()
            dock?.editGroups(key)
        })
        let controller = NSHostingController(rootView:content)
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        popover.appearance = host.window.effectiveAppearance
        let edge:NSRectEdge = host.layout.edge == .bottom ? .maxY:(host.layout.edge == .left ? .maxX:.minX)
        popover.show(relativeTo:tile.bounds,of:tile,preferredEdge:edge)
        if !popover.isShown { finish() }
    }

    private func finish() {
        current = nil
        let parent = host
        host = nil
        parent?.dock?.resume()
    }
    func close() {
        if popover.isShown { popover.close() }
        if current != nil { finish() }
    }
    func popoverDidClose(_ notification:Notification) { if !popover.isShown { finish() } }
}
