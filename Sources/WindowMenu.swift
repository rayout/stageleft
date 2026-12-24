import AppKit

// The Window menu can retain items from another Space when AXWindows does not.
// Use the app's window-selection items only, never unrelated commands with similar names.
enum WindowMenu {
    // AppKit can turn a nonbreaking space in a window title into an ordinary
    // space in the Window menu. Preserve the source title and all real duplicates.
    static func titleKey(_ title:String) -> String {
        title.replacingOccurrences(of:"\u{00a0}",with:" ")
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

    static func items(of app: AXUIElement) -> [AXUIElement] {
        guard let bar = app.child(kAXMenuBarAttribute) else { return [] }
        let menu = bar.children.last(where: { ["Окно", "Window", "Fenster", "Fenêtre", "窗口", "ウインドウ", "Ventana"].contains($0.name) })
        let list = menu?.children.first?.children ?? []
        return list.filter {
            $0.role == kAXMenuItemRole &&
            $0.read(kAXIdentifierAttribute, as: String.self) == "makeKeyAndOrderFront:" &&
            $0.read(kAXEnabledAttribute, as: Bool.self) != false && !$0.name.isEmpty
        }
    }

    static func unique(_ title: String, in app: AXUIElement) -> AXUIElement? {
        let rows = items(of:app)
        let names = pairedTitles(menu:rows.map(\.name),windows:[title])
        let indices = names.indices.filter { names[$0] == title }
        return indices.count == 1 ? rows[indices[0]] : nil
    }
}
