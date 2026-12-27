import SwiftUI
import AppKit

struct ApplicationBar {
    struct Item: Identifiable {
        let id: String
        let name: String
        let icon: NSImage?
    }
    enum Status { case loading, ready, blocked }

    let items: [Item]
    let selected: Item
    let index: Int
    let total: Int
    var inWindows: Bool
    var status: Status

    init?(order:[String], selected:String, width:CGFloat, inWindows:Bool, status:Status,
          item:(String)->Item?) {
        guard let position = order.firstIndex(of:selected) else { return nil }
        let count = min(order.count,max(1,Int((width-92)/72)))
        let start = min(max(0,position-count/2),order.count-count)
        let visible = order[start..<(start+count)].compactMap(item)
        guard let current = visible.first(where:{ $0.id == selected }) else { return nil }
        items = visible
        self.selected = current
        index = position
        total = order.count
        self.inWindows = inWindows
        self.status = status
    }

    var announcement: String {
        let position = tr("\(index+1) из \(total)","\(index+1) of \(total)")
        return selected.name + ", " + position
    }
}

extension PickerBody {
    func applicationPicker(_ bar:ApplicationBar) -> some View {
        VStack(spacing:8) {
            HStack(spacing:6) {
                if bar.total > bar.items.count { appArrow(-1) }
                ForEach(bar.items) { item in appButton(item,bar:bar) }
                if bar.total > bar.items.count { appArrow(1) }
            }
            .frame(height:72).disabled(model.windowFilter != nil)
            if model.windowFilter != nil { filterHeader }
            else { applicationHeader(bar) }
            Group {
                if model.windowFilter != nil { filteredContent }
                else if model.cards.isEmpty { appPlaceholder(bar) }
                else if model.style == .list || model.style == .grid { content.id(bar.selected.id) }
                else {
                    let range = model.layout.visibleRange(selected:model.position,count:model.cards.count)
                    HStack(spacing:8) {
                        ForEach(Array(model.cards[range])) { item in tile(item) }
                    }
                }
            }
            .frame(width:model.size.width-24,height:model.size.height-PickerLayout.applicationHeader)
            if model.windowFilter == nil { applicationHints(bar) }
            else {
                HStack(spacing:16) {
                    appHint("↑ ↓",tr("Выбор","Select"))
                    appHint("↩",tr("Открыть","Open"))
                    appHint("esc",tr("Отмена","Cancel"))
                }.frame(height:24)
            }
        }
    }

    private func applicationHeader(_ bar:ApplicationBar) -> some View {
        HStack(spacing:8) {
            Text(bar.selected.name).font(.system(size:15,weight:.semibold)).lineLimit(1)
            if !model.cards.isEmpty && !bar.inWindows {
                Text("\(model.cards.count)").font(.system(size:11,weight:.semibold).monospacedDigit())
                    .padding(.horizontal,7).padding(.vertical,2)
                    .background(p.text.opacity(0.09),in:Capsule())
                    .accessibilityLabel(tr("Окон \(model.cards.count)","Windows \(model.cards.count)"))
            }
            Rectangle().fill(p.text.opacity(strong ? 0.44:0.11)).frame(height:1).layoutPriority(-1)
            windowFilterButton
            if showArrows { arrow(-1) }
            if bar.inWindows && model.selected != nil {
                Text(model.size.width < 460 ? "\(model.position+1) / \(model.cards.count)" :
                    tr("Окно \(model.position+1) из \(model.cards.count)",
                       "Window \(model.position+1) of \(model.cards.count)"))
                    .fixedSize().foregroundStyle(p.tint)
            } else {
                Text(model.size.width < 460 ? "\(bar.index+1) / \(bar.total)" :
                    tr("Приложение \(bar.index+1) из \(bar.total)","App \(bar.index+1) of \(bar.total)"))
                    .fixedSize().foregroundStyle(strong ? p.text:p.muted)
            }
            if showArrows { arrow(1) }
        }
        .font(.system(size:12,weight:.medium).monospacedDigit())
        .padding(.horizontal,6).frame(height:28)
    }

    private func applicationHints(_ bar:ApplicationBar) -> some View {
        HStack(spacing:14) {
            let available = !model.cards.isEmpty || bar.status == .loading
            if bar.inWindows {
                appHint("↑",tr("Приложения","Apps"))
                if available && model.size.width >= 556 { appHint("← →",tr("Выбрать окно","Select window")) }
            } else if !available {
                appHint("← →",tr("Приложения","Apps"))
            } else {
                appHint("\u{60}",tr("Окна","Windows"))
                if model.size.width >= 500 { appHint("⇧ Tab",tr("Назад","Back")) }
            }
            Spacer(minLength:0)
            if model.size.width >= 404 || (!available && bar.inWindows) { appHint("esc",tr("Отмена","Cancel")) }
            if available || !bar.inWindows {
                if model.size.width >= 620 {
                    HStack(spacing:5) {
                        Text(tr("Отпустите","Release")).foregroundStyle(strong ? p.text:p.muted)
                        appHint(model.options.applicationShortcut.symbol,tr("для перехода","to switch"))
                    }.font(.system(size:12)).fixedSize()
                } else { appHint("↩",tr("Открыть","Open")) }
            }
        }
        .padding(.horizontal,6).frame(height:24)
    }

    private func appButton(_ item:ApplicationBar.Item,bar:ApplicationBar) -> some View {
        let picked = item.id == bar.selected.id
        let shape = RoundedRectangle(cornerRadius:16,style:.continuous)
        return Button {
            model.selectApp(item.id)
        } label: {
            Group {
                if let icon = item.icon {
                    Image(nsImage:icon).resizable().interpolation(.high).scaledToFit()
                } else { Image(systemName:"app").font(.largeTitle) }
            }
            .frame(width:54,height:54)
            .frame(width:66,height:66)
            .background(p.tint.opacity(picked ? 0.12:0),in:shape)
            .overlay(shape.strokeBorder(picked ? p.tint.opacity(bar.inWindows ? 0.34:1):.clear,
                                        lineWidth:strong ? 3:2))
            .contentShape(shape)
            .animation(moves ? .easeOut(duration:0.09) : nil,value:picked)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(picked ? .isSelected:[])
        .help(item.name)
    }

    private func appArrow(_ delta:Int) -> some View {
        Button { model.stepApp(delta) } label: {
            Image(systemName:delta > 0 ? "chevron.right":"chevron.left")
                .font(.system(size:13,weight:.semibold)).frame(width:28,height:42).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(p.muted)
        .accessibilityLabel(delta > 0 ? tr("Следующее приложение","Next app"):tr("Предыдущее приложение","Previous app"))
    }

    private func appHint(_ key:String,_ title:String) -> some View {
        HStack(spacing:5) {
            Text(key).font(.system(size:12,weight:.medium)).foregroundStyle(p.text)
                .padding(.horizontal,6).frame(height:20)
                .background(p.text.opacity(0.09),in:RoundedRectangle(cornerRadius:5))
            Text(title).font(.system(size:12)).foregroundStyle(strong ? p.text:p.muted)
        }.lineLimit(1).fixedSize()
    }

    @ViewBuilder private func appPlaceholder(_ bar:ApplicationBar) -> some View {
        if bar.status == .loading {
            RoundedRectangle(cornerRadius:12,style:.continuous).fill(p.text.opacity(0.035))
                .frame(width:model.layout.tile.width)
                .overlay(Image(systemName:"macwindow").font(.system(size:28)).foregroundStyle(p.muted.opacity(0.55)))
                .accessibilityLabel(tr("Получение окон","Loading windows"))
        } else {
            VStack(spacing:6) {
                Image(systemName:bar.status == .blocked ? "lock":"macwindow")
                    .font(.system(size:19))
                Text(bar.status == .blocked ? tr("Нет доступа к окнам","Window access unavailable") :
                     tr("Нет доступных окон","No windows available")).font(.system(size:13,weight:.medium))
            }.foregroundStyle(strong ? p.text:p.muted)
        }
    }
}

extension PickerPanel {
    // Keep the app rail in place while the number of windows changes.
    private func fitApplicationPanel(in area:CGRect) {
        guard shown, panel.frame.size != model.size else { return }
        let size = model.size
        let y = min(area.maxY-size.height,max(area.minY,panel.frame.maxY-size.height))
        panel.setFrame(CGRect(x:(area.midX-size.width/2).rounded(),y:y.rounded(),
                              width:size.width,height:size.height),display:true)
    }

    func resolveApplicationLayout(count:Int) {
        guard let app = model.applications?.selected.id,
              let screen = shown ? panel.screen:Displays.pointer else { return }
        let profile = model.options.profile(.keyboard,for:app)
        guard profile.style == .auto else { return }
        let area = PickerLayout.area(in:screen.visibleFrame,icon:nil,edge:nil)
        model.profile = profile.resolved(for:count)
        model.layout = PickerLayout(applications:profile,available:area.size,
                                    images:model.style != .list,count:count)
        fitApplicationPanel(in:area)
    }

    func showApplications(_ selection:ApplicationSelection,apps:[String:NSRunningApplication],options:Options,
                          preparing:Bool = false) -> Bool {
        guard let screen = panel.isVisible ? panel.screen:Displays.pointer else { return false }
        let area = PickerLayout.area(in:screen.visibleFrame,icon:nil,edge:nil)
        guard area.width >= 300, area.height >= 228 else { return false }
        let profile = options.profile(.keyboard,for:selection.app)
        let previous = model.applications
        let changed = previous?.selected.id != selection.app
        if !shown || changed {
            // While the first images are in flight there is nothing to expose.
            // Keep the prepared layout. Every delivery still rechecks access.
            let emptyPreparation = !changed && model.cards.allSatisfy { $0.image == nil }
            let images = profile.style != .list && (emptyPreparation || CGPreflightScreenCaptureAccess())
            let count = changed ? nil:selection.windows?.order.count
            let layout = PickerLayout(applications:profile,available:area.size,images:images,count:count)
            if preparing && layout.style == .list { return false }
            // A prepared rail has not been shown yet. Recheck both grants on
            // reveal. Never briefly expose frames after access was revoked.
            if !changed && ((!images && model.style != .list) || !Access.allowed(selection.app)) { return false }
            model.options = options
            model.profile = profile.resolved(for:count ?? 0)
            model.edge = nil
            model.layout = layout
        }
        let bar = ApplicationBar(order:selection.order,selected:selection.app,width:model.size.width,
            inWindows:selection.inWindows,status:changed ? .loading : previous?.status ?? .loading) { id in
            guard let app = apps[id], !app.isTerminated else { return nil }
            if let item = previous?.items.first(where:{ $0.id == id }) { return item }
            return .init(id:id,name:app.localizedName ?? id,icon:app.icon)
        }
        guard let bar else { return false }
        if changed {
            model.windowFilter = nil
            model.clearPointer()
            thumbnails.clear()
            model.visibility = { _,_ in }
            model.selected = nil
            model.cards = []
            model.icon = bar.selected.icon
            model.name = bar.selected.name
        }
        model.applications = bar
        if preparing { return true }
        if shown { fitApplicationPanel(in:area);announce() }
        else {
            let size = model.size
            show(CGRect(x:(area.midX-size.width/2).rounded(),y:(area.midY-size.height/2).rounded(),
                        width:size.width,height:size.height))
        }
        return shown
    }
}
