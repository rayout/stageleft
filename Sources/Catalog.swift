import AppKit

struct WindowID: Hashable {
    let pid: pid_t
    let token: UInt64
}

struct Candidate: Identifiable {
    let id: WindowID
    let app: NSRunningApplication
    let window: AXUIElement?
    let closeButton: AXUIElement?
    let captureID: CGWindowID?
    let menu: AXUIElement?
    let title: String
    let rawTitle: String
    let bounds: CGRect?
    let minimized: Bool
    let fullScreen: Bool
    let selected: Bool
    let isOtherSpace: Bool
    let selectable: Bool
    var actions = WindowActions()

    var status: String {
        if !selectable { return tr("Цель не определена","Window unavailable") }
        if minimized { return tr("Свёрнуто","Minimized") }
        if app.isHidden { return tr("Скрыто","Hidden") }
        if fullScreen { return tr("На весь экран","Full screen") }
        if isOtherSpace { return tr("Другой рабочий стол","Other desktop") }
        if let bounds, let display = Displays.display(for:bounds), NSScreen.screens.count > 1 {
            return display.localizedName
        }
        return ""
    }

    var handle: WindowTarget? { window.map { WindowTarget(owner:app,element:$0) } }

    // All reads and activations run on the serial AX queue.
    func activate(ifCurrent current:()->Bool) -> Bool {
        guard selectable, !app.isTerminated else { return false }
        // A closed window must never fall back to a newly created namesake.
        if let handle, !handle.isValid { return false }
        let ax = Access.element(app.processIdentifier)
        if !isOtherSpace, !(fullScreen && menu != nil), let target = handle {
            return target.requestFocus(ifCurrent:current)
        }
        guard let menu, let item = WindowMenu.unique(rawTitle,in:ax),
            item.matches(menu) || (handle?.isValid == true && window?.name == rawTitle) else { return false }
        guard current() else { return false }
        if app.isHidden { app.unhide() }
        if !app.isActive && current() { app.activate(options: []) }
        guard current() else { return false }
        let result = item.perform(kAXPressAction)
        // A space transition can outlast the AX timeout. Verify focus in either
        // case. Never repeat a menu press after a timeout.
        return result == .success || result == .cannotComplete
    }

    // Bind a menu-only choice to a real window as soon as it appears. AppKit
    // can rebuild the entire menu on arrival. In that case the title alone
    // cannot authorize raising a different window.
    func resolveTarget() -> WindowTarget? {
        if let handle { return handle }
        guard !app.isTerminated, let menu else { return nil }
        let ax = Access.element(app.processIdentifier)
        let focused = ax.focused
        let top = focused?.role == kAXSheetRole ? focused?.child(kAXParentAttribute):focused
        var windows = ax.windows
        if let top, !windows.contains(where:{ top.matches($0) }) { windows.append(top) }
        let items = WindowMenu.items(of:ax)
        let names = items.map(\.name)
        let titles = WindowMenu.numberedTitles(menu:names,windows:windows.map(\.name))
        guard let index = WindowMenu.uniqueIndex(rawTitle,in:titles),
              let menuIndex = WindowMenu.uniqueIndex(rawTitle,in:names) else { return nil }
        let item = items[menuIndex]
        let target = WindowTarget(owner:app,element:windows[index])
        guard target.isValid else { return nil }
        if !item.matches(menu) {
            guard target.element.matches(top), app.isActive, !target.element.minimized,
                  item.read(kAXMenuItemMarkCharAttribute,as:String.self) == "✓" else { return nil }
        }
        return target
    }

    var focused: Bool { resolveTarget()?.hasFocus == true }
}

struct WindowImageRef: Equatable {
    let id: CGWindowID
    let title: String
    let bounds: CGRect

    static func sameFrame(_ lhs:CGRect?,_ rhs:CGRect?) -> Bool {
        guard let lhs,let rhs,lhs.width > 4,lhs.height > 4,rhs.width > 4,rhs.height > 4 else { return false }
        return abs(lhs.minX-rhs.minX) <= 1 && abs(lhs.minY-rhs.minY) <= 1 &&
               abs(lhs.width-rhs.width) <= 1 && abs(lhs.height-rhs.height) <= 1
    }

    // Both AX and ScreenCaptureKit may omit a window's title. Geometry can
    // disambiguate equal titles, but never override two conflicting names.
    static func match(title:String,bounds:CGRect?,unique:Bool,rows:[Self]) -> Self? {
        let key = WindowMenu.titleKey(title)
        let same = rows.filter { !key.isEmpty && WindowMenu.titleKey($0.title) == key }
        if unique && same.count == 1 { return same[0] }
        if !same.isEmpty {
            let aligned = same.filter { sameFrame(bounds,$0.bounds) }
            return aligned.count == 1 ? aligned.first:nil
        }
        let aligned = rows.filter { sameFrame(bounds,$0.bounds) }
        guard aligned.count == 1,let row = aligned.first,title.isEmpty || row.title.isEmpty else { return nil }
        return row
    }
}

struct Snapshot {
    let windows: [Candidate]
    let current: WindowID?
}

final class Catalog {
    // A control-less, non-modal utility overlay can present itself as AXDialog
    // even when it is not a switchable window. An unconfirmed dialog listed in
    // the Window menu remains reachable through the separate menu pass.
    static func independentDialog(focused:Bool,main:Bool,modal:Bool,controls:Bool) -> Bool {
        focused || main || modal || controls
    }

    // All mutable state belongs to this queue. Never wait for another process on the input thread.
    let queue = DispatchQueue(label:"local.stageleft.windows",qos:.userInitiated)
    private var known = [pid_t:[Candidate]]()
    private var missingSince = [WindowID:TimeInterval]()
    private var pressed: (candidate:Candidate,time:TimeInterval)?
    private var order = Recency<WindowID>()
    private var serial: UInt64 = 0

    func clear() {
        queue.async { self.known.removeAll(); self.missingSince.removeAll();self.order = Recency();self.pressed = nil }
    }

    // On a cold start in full screen only a menu item identifies the target.
    // Link it to a real window once AppKit marks it and it actually gets focus.
    func noteActivation(_ choice:Candidate) {
        pressed = choice.window == nil ? (choice,ProcessInfo.processInfo.systemUptime):nil
    }

    // A focus notification can resolve a cold Window-menu selection before the
    // next timer tick. Keep that identity even if a neighbour becomes key.
    func target(for choice:Candidate) -> WindowTarget? {
        if let target = choice.handle { return target }
        let recorded = known[choice.id.pid]?.first { $0.id == choice.id && $0.app == choice.app }
        return recorded?.handle ?? choice.resolveTarget()
    }

    func forget(_ pid: pid_t) {
        queue.async {
            self.remove(pid)
        }
    }

    func discardExcluded(by options:Options) {
        queue.async {
            let blocked = self.known.compactMap { pid,windows -> pid_t? in
                guard let bundle = windows.first?.app.bundleIdentifier else { return pid }
                return options.allows(.keyboard,bundle) || options.allows(.dock,bundle) ? nil:pid
            }
            for pid in blocked { self.remove(pid) }
        }
    }

    private func remove(_ pid:pid_t) {
        known[pid] = nil
        if pressed?.candidate.id.pid == pid { pressed = nil }
        missingSince = missingSince.filter { $0.key.pid != pid }
        order.removeAll { $0.pid == pid }
    }

    @discardableResult
    func record(_ app: NSRunningApplication, rescan:Bool = false,cancelled:()->Bool = { false }) -> Bool {
        guard !cancelled(),let bundle = app.bundleIdentifier, Access.allowed(bundle), !app.isTerminated else { return false }
        let ax = Access.element(app.processIdentifier)
        if !rescan, let focused = ax.focused, !focused.minimized,
            let found = known[app.processIdentifier]?.first(where: { focused.matches($0.window) }),!cancelled() {
            order.focus(found.id)
            return true
        }
        return scan(app,cancelled:cancelled).windows.contains(where:\.selectable)
    }

    func scan(_ app:NSRunningApplication, forPicker style:Presentation? = nil,
              cancelled:()->Bool = { false }) -> Snapshot {
        let empty = Snapshot(windows:[],current:nil)
        guard !cancelled(), let bundle = app.bundleIdentifier, Access.allowed(bundle) else { return empty }
        let owners = NSRunningApplication.runningApplications(withBundleIdentifier:bundle)
            .filter { !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath() == app.bundleURL?.resolvingSymlinksInPath() }
            .sorted { $0.processIdentifier < $1.processIdentifier }
        var result = [Candidate]()
        for owner in owners {
            guard !cancelled() else { return empty }
            let pid = owner.processIdentifier
            let ax = Access.element(pid)
            let focused = ax.focused
            let current = focused?.role == kAXSheetRole ? focused?.child(kAXParentAttribute):focused
            let now = ProcessInfo.processInfo.systemUptime
            if let pressed, now-pressed.time > 3 { self.pressed = nil }
            let previous = (known[pid] ?? []).filter { candidate in
                if let since = missingSince[candidate.id], now-since > 6 {
                    missingSince[candidate.id] = nil
                    return false
                }
                return !candidate.app.isTerminated && candidate.app == owner
            }
            var records = [Candidate]()
            guard !cancelled() else { return empty }
            var menu = WindowMenu.items(of:ax,cancelled:cancelled)
            guard !cancelled() else { return empty }
            if menu.isEmpty, previous.contains(where:{ $0.menu != nil }) {
                // During a full-screen transition AppKit can momentarily expose
                // neither the Window menu nor the windows from the previous Space.
                Thread.sleep(forTimeInterval:0.035)
                guard !cancelled() else { return empty }
                menu = WindowMenu.items(of:ax,cancelled:cancelled)
            }
            guard !cancelled() else { return empty }
            var names = [String]()
            for item in menu {
                guard !cancelled() else { return empty }
                names.append(item.name)
            }
            guard !cancelled() else { return empty }
            let menuKeys = Set(names.map(WindowMenu.titleKey))
            var windows = ax.windows
            if let current, !windows.contains(where: { current.matches($0) }) { windows.append(current) }
            var visible = [(AXUIElement,String,CGRect?)]()
            for item in windows {
                guard !cancelled() else { return empty }
                guard item.role == kAXWindowRole else { continue }
                let sub = item.subrole
                let name = item.name
                let rect = item.rect
                guard sub == kAXStandardWindowSubrole || sub == kAXDialogSubrole ||
                    (sub == kAXUnknownSubrole && !name.isEmpty && (rect?.width ?? 0) > 80) else { continue }
                guard !visible.contains(where:{ item.matches($0.0) }) else { continue }
                if sub == kAXDialogSubrole {
                    let controls = [kAXCloseButtonAttribute,kAXMinimizeButtonAttribute,kAXZoomButtonAttribute]
                        .contains { item.child($0) != nil }
                    guard Self.independentDialog(focused:item.matches(current),
                        main:item.read(kAXMainAttribute) ?? false,modal:item.read(kAXModalAttribute) ?? false,
                        controls:controls) else { continue }
                }
                visible.append((item,name,rect))
            }

            let numbered = WindowMenu.numberedTitles(menu:names,windows:visible.map { $0.1 })
            for i in visible.indices { visible[i].1 = numbered[i] }
            let originals = Set(visible.map { WindowMenu.titleKey($0.1) })
            if !menuKeys.isSubset(of:originals) || menu.count > originals.count {
                for i in visible.indices where !menuKeys.contains(WindowMenu.titleKey(visible[i].1)) {
                    guard !cancelled() else { return empty }
                    let (item,name,_) = visible[i]
                    let server:String? = nil
                    var marked = [String]()
                    if server == nil, item.matches(current), item.read(kAXMainAttribute,as:Bool.self) == true,
                       name.isEmpty || name == owner.localizedName {
                        marked = menu.indices.compactMap { index in
                            guard !originals.contains(WindowMenu.titleKey(names[index])),
                                  menu[index].read(kAXMenuItemMarkCharAttribute,as:String.self) == "✓" else { return nil }
                            return names[index]
                        }
                    }
                    visible[i].1 = WindowMenu.resolvedTitle(name,menu:names,server:server,marked:marked)
                }
            }
            let menuTitles = WindowMenu.pairedTitles(menu:names,windows:visible.map { $0.1 })
            func add(_ element: AXUIElement?, _ item: AXUIElement?, _ title: String, _ rect: CGRect?, _ unique: Bool) {
                guard element != nil || item != nil else { return }
                var old = previous.first { row in
                    if records.contains(where:{ $0.id == row.id }) { return false }
                    if let element, row.window != nil { return element.matches(row.window) }
                    guard unique, item != nil, row.rawTitle == title else { return false }
                    if item?.matches(row.menu) == true && (row.window == nil || row.handle?.isValid == true) { return true }
                    // Entering another Space can rebuild every item of the Window
                    // menu while the document's original AX window stays valid.
                    return element == nil && row.handle?.isValid == true && row.window?.name == title &&
                        previous.filter({ $0.rawTitle == title }).count == 1
                }
                if unique, let recent = pressed?.candidate, recent.app == owner,
                    WindowMenu.titleKey(recent.rawTitle) == WindowMenu.titleKey(title),
                    WindowMenu.uniqueIndex(title,in:names) != nil,
                    WindowMenu.uniqueIndex(title,in:visible.map { $0.1 }) != nil,
                    let element, element.matches(current),owner.isActive,
                    element.read(kAXMainAttribute,as:Bool.self) == true,
                    item?.read(kAXMenuItemMarkCharAttribute,as:String.self) == "✓",
                    !records.contains(where:{ $0.id == recent.id }) {
                    old = recent
                    pressed = nil
                }
                serial &+= 1
                let id = old?.id ?? WindowID(pid:pid,token:serial)
                let label = title.isEmpty ? (owner.localizedName ?? tr("Без названия","Untitled")) : title
                let minimized = element?.minimized ?? false
                let chosen = element?.matches(current) == true && owner.isActive && !owner.isHidden && !minimized
                // A previously known handle retained for menu matching is not
                // authority to close a window that AX no longer enumerates.
                let button = style != nil ? element.flatMap { WindowTarget(owner:owner,element:$0).closeButton } : nil
                let captureID:CGWindowID? = nil
                let info = Candidate(id:id,app:owner,window:element ?? old?.window,closeButton:button,
                    captureID:captureID,menu:item,title:label,rawTitle:title,
                    bounds:rect,minimized:minimized,
                    fullScreen:element?.read("AXFullScreen") ?? false,selected:chosen,isOtherSpace:element == nil,
                    selectable:element != nil || (item != nil && unique))
                records.append(info)
            }

            for (window,title,bounds) in visible {
                guard !cancelled() else { return empty }
                let entries = menu.indices.filter { menuTitles[$0] == title }
                let only = entries.count <= 1 && visible.filter { $0.1 == title }.count == 1
                add(window,only ? entries.first.map { menu[$0] } : nil,title,bounds,only)
            }
            var counts = Dictionary(grouping:visible,by:{ $0.1 }).mapValues(\.count)
            for (item,title) in zip(menu,menuTitles) {
                guard !cancelled() else { return empty }
                if counts[title,default:0] > 0 { counts[title,default:0] -= 1;continue }
                add(nil,item,title,nil,menuTitles.filter { $0 == title }.count == 1)
            }
            // A missing AX row is not a request to activate its old window. Keep
            // live handles only for identity across a disappearing/rebuilt menu.
            guard !cancelled() else { return empty }
            let ids = Set(records.map(\.id))
            for id in ids { missingSince[id] = nil }
            let absent = previous.filter { record in
                guard !ids.contains(record.id),record.window != nil else { return false }
                if missingSince[record.id] == nil { missingSince[record.id] = now }
                return true
            }
            known[pid] = records + absent
            result += records
        }
        let current = result.first(where:\.selected)?.id
        if let current { order.focus(current) }
        let byID = Dictionary(uniqueKeysWithValues:result.map { ($0.id,$0) })
        let list = order.sorted(result.map(\.id),active:current).compactMap { byID[$0] }
        return Snapshot(windows:list,current:current)
    }
}
