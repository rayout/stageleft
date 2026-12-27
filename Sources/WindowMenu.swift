import AppKit

// The Window menu can retain items from another Space when AXWindows does not.
// Use the app's window-selection items only, never unrelated commands with similar names.
enum WindowMenu {
    // AppKit can turn a nonbreaking space in a window title into an ordinary
    // space in the Window menu. Preserve the source title and all real duplicates.
    static func titleKey(_ title:String) -> String {
        title.replacingOccurrences(of:"\u{00a0}",with:" ")
    }

    // Some browsers number the entire Window menu and the corresponding
    // server surfaces, but not AXWindow titles. Preserve real document
    // numbers. Only a complete sequence and a unique pair can add a prefix.
    static func numberedTitles(menu:[String],windows:[String]) -> [String] {
        guard menu.count > 1,!windows.isEmpty else { return windows }
        var prefixes = [String:String]()
        for (index,title) in menu.enumerated() {
            let prefix = "\(index+1): "
            guard title.hasPrefix(prefix) else { return windows }
            let key = titleKey(String(title.dropFirst(prefix.count)))
            prefixes[key] = prefixes[key] == nil ? prefix:""
        }
        let originals = Set(menu.map(titleKey))
        let counts = Dictionary(grouping:windows,by:titleKey)
        return windows.map { title in
            let key = titleKey(title)
            guard !key.isEmpty,!originals.contains(key),counts[key]?.count == 1,
                  let prefix = prefixes[key],!prefix.isEmpty,counts[prefix+key] == nil else { return title }
            return prefix+title
        }
    }

    static func pairedTitles(menu:[String],windows:[String]) -> [String] {
        let groups = Dictionary(grouping:windows,by:titleKey)
        let counts = Dictionary(grouping:menu,by:titleKey)
        return menu.map { name in
            let key = titleKey(name)
            guard counts[key]?.count == 1, let rows = groups[key], rows.count == 1 else { return name }
            return rows[0]
        }
    }

    // Electron may report just the app name to AX while AppKit's Window menu
    // and the window server both use the document name. A similar string or
    // a single menu row by itself is not evidence that two windows are one.
    static func resolvedTitle(_ title:String,menu:[String],server:String?,marked:[String]) -> String {
        let names = menu.map(titleKey)
        if names.contains(titleKey(title)) { return title }
        if let server, !server.isEmpty {
            return names.contains(titleKey(server)) ? server:title
        }
        if marked.count == 1,let name = marked.first,!name.isEmpty,
           names.filter({ $0 == titleKey(name) }).count == 1 { return name }
        return title
    }

    static func items(of app: AXUIElement,requireTitle:Bool = true,cancelled:()->Bool = { false }) -> [AXUIElement] {
        guard !cancelled(),let bar = app.child(kAXMenuBarAttribute) else { return [] }
        let names = ["Окно", "Window", "Fenster", "Fenêtre", "窗口", "ウインドウ", "Ventana"]
        let menu = bar.children.last(where: { !cancelled() && names.contains($0.name) })
        guard !cancelled() else { return [] }
        let list = menu?.children.first?.children ?? []
        return list.filter {
            !cancelled() && $0.role == kAXMenuItemRole &&
            $0.read(kAXIdentifierAttribute, as: String.self) == "makeKeyAndOrderFront:" &&
            $0.read(kAXEnabledAttribute, as: Bool.self) != false && (!requireTitle || !$0.name.isEmpty)
        }
    }

    static func uniqueIndex(_ title:String, in names:[String]) -> Int? {
        guard !title.isEmpty else { return nil }
        let key = titleKey(title)
        let matches = names.indices.filter { titleKey(names[$0]) == key }
        return matches.count == 1 ? matches.first : nil
    }

    static func unique(_ title:String, in app:AXUIElement) -> AXUIElement? {
        let rows = items(of:app)
        return uniqueIndex(title,in:rows.map(\.name)).map { rows[$0] }
    }
}
