import AppKit
import SwiftUI

// Renders isolated sample data. No target apps, event tap, ScreenCaptureKit or saved user windows.
@main
struct Render {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let args = CommandLine.arguments
        guard args.count > 1 else { print("Pass an output folder");exit(2) }
        let folder = URL(fileURLWithPath:args[1],isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite = "local.stageleft.render.\(getpid())"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:defaults)
        let settings = SettingsModel(prefs,updates:UpdateChecker(defaults:defaults,installed:"0.2.5"))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:870,height:736),
            styleMask:[.borderless],backing:.buffered,defer:false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.setFrameOrigin(CGPoint(x:-8600,y:-8000))
        var number = 0

        func save<V:View>(_ root:V,_ width:CGFloat,_ height:CGFloat,_ name:String) throws {
            let frame = CGRect(x:0,y:0,width:width,height:height)
            let host = NSHostingView(rootView:root)
            host.sizingOptions = []
            window.setContentSize(frame.size)
            host.frame = frame
            window.contentView = host
            window.orderBack(nil)
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.23))
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in:frame) else { exit(3) }
            host.cacheDisplay(in:frame,to:bitmap)
            guard let png = bitmap.representation(using:.png,properties:[:]) else { exit(4) }
            try png.write(to:folder.appendingPathComponent(name+".png"))
            number += 1
            window.orderOut(nil)
            window.contentView = nil
        }

        for theme in [Appearance.dark,Appearance.light] {
            let dark = theme == .dark
            window.appearance = NSAppearance(named:dark ? .darkAqua:.aqua)
            var options = Options()
            options.theme = theme
            prefs.value = options
            let prefix = theme.rawValue+"-"
            if args.contains("--language") {
                options.onboarded = true
                options.keyboard.enabled = true
                options.applicationShortcut = .option
                prefs.value = options
                settings.access = .init(control:true,dock:.allowed,full:true,images:true,keyboard:true)
                for choice in InterfaceLanguage.allCases {
                    prefs.language = choice
                    try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"language-"+choice.rawValue)
                }
                prefs.language = .system
                continue
            }
            if args.contains("--access") {
                options.onboarded = true
                prefs.value = options
                settings.access = .init()
                try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-collapsed")
                settings.showingAccessHelp = true
                try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-recovery")
                settings.access = .init(control:true,finder:.allowed,dock:.allowed,full:true)
                settings.showingAccessHelp = true
                try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-images")
                settings.access.images = true
                try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-ok")
                continue
            }
            try save(SettingsView(model:settings,prefs:prefs),870,736,prefix+"welcome")
            var titles = options
            titles.setPreviews(false)
            titles.dock.enabled = false
            titles.keyboard.enabled = true
            prefs.value = titles
            try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"welcome-titles")
            settings.access = .init(control:true,finder:.allowed,dock:.allowed)
            prefs.value = options
            try save(SettingsView(model:settings,prefs:prefs),870,736,prefix+"welcome-previews")
            options.keyboard.enabled = true
            options.applicationShortcut = .option
            options.onboarded = true
            prefs.value = options
            settings.page = .general
            settings.access = .init(control:true,keyboard:true)
            try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-ask")
            settings.access.finder = .allowed
            try save(SettingsView(model:settings,prefs:prefs),870,736,prefix+"access-partial")
            settings.access.dock = .refused
            try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-refused")
            settings.access.dock = .unavailable
            try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-unavailable")
            settings.access = .init(control:true,finder:.allowed,dock:.allowed,full:false,images:true,keyboard:true)
            options.dock.style = .fan
            options.excluded["com.apple.finder"] = [.keyboard]
            prefs.value = options
            for page in SectionID.allCases {
                settings.page = page
                try save(SettingsView(model:settings,prefs:prefs),870,736,prefix+page.rawValue)
            }
            defaults.set("v0.2.6",forKey:"releaseTag")
            defaults.set(Date(timeIntervalSince1970:1798106400),forKey:"releaseCheckedAt")
            let sample = SettingsModel(prefs,updates:UpdateChecker(defaults:defaults,installed:"0.2.5"))
            sample.access = settings.access
            sample.page = .updates
            try save(SettingsView(model:sample,prefs:prefs),790,555,prefix+"updates-available")
            defaults.removeObject(forKey:"releaseTag")
            defaults.removeObject(forKey:"releaseCheckedAt")
            options.applicationShortcut = .command
            prefs.value = options
            settings.page = .keyboard
            try save(SettingsView(model:settings,prefs:prefs),870,736,prefix+"keyboard-command")
            options.applicationShortcut = .option
            prefs.value = options
            settings.access = .init()
            let apps = ["com.apple.Safari","com.apple.Terminal","com.apple.mail","com.apple.finder",
                        "com.apple.Notes","com.apple.iCal","com.apple.Preview","com.apple.Maps"]
            let names = ["Safari","Terminal","Mail","Finder","Notes","Calendar","Preview","Maps"]
            for mode in ["apps","windows","list","small","many","empty","blocked","command"] {
                options.applicationShortcut = mode == "command" ? .command:.option
                let picker = PickerState()
                let area = CGSize(width:mode == "small" ? 350:1024,height:mode == "small" ? 320:700)
                options.keyboard.style = mode == "list" ? .list:.strip
                let quantity = mode == "many" ? 14 : mode == "small" ? 1:3
                Demo.fill(picker,options:options,source:.keyboard,count:quantity,area:area)
                picker.layout = PickerLayout(applications:options.keyboard,available:area,images:true)
                let windows = ["windows","list","many"].contains(mode)
                picker.selected = windows ? picker.cards[mode == "many" ? 9:1].id:nil
                if mode == "empty" || mode == "blocked" { picker.cards = [] }
                picker.applications = ApplicationBar(order:apps,selected:"com.apple.finder",width:picker.size.width,
                    inWindows:windows,status:mode == "blocked" ? .blocked:.ready) { bundle in
                    let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle).map {
                        NSWorkspace.shared.icon(forFile:$0.path)
                    }
                    return .init(id:bundle,name:names[apps.firstIndex(of:bundle)!],icon:icon)
                }
                guard picker.applications?.selected.name == "Finder" else { exit(8) }
                try save(PickerBody(model:picker),picker.size.width,picker.size.height,prefix+"switch-"+mode)
            }
            for style in Presentation.allCases {
                options.dock.style = style
                options.keyboard.style = style
                let picker = PickerState()
                Demo.fill(picker,options:options,source:dark ? .keyboard:.dock,count:5,area:CGSize(width:1024,height:810),edge:dark ? nil:.left)
                picker.hover = picker.selected
                if style == .strip {
                    picker.cards[0].rememberedAt = Date()
                    picker.cards[2].image = nil
                }
                try save(PickerBody(model:picker),picker.size.width,picker.size.height,prefix+"picker-"+style.rawValue)
                guard let id = picker.selected else { exit(5) }
                picker.close(id)
                guard picker.cards.count == 4, !picker.cards.contains(where:{ $0.id == id }),
                      picker.hover == nil, picker.selected != id else { exit(6) }
                Demo.fill(picker,options:options,source:.dock)
                guard picker.cards.count == 3, picker.cards.allSatisfy({ $0.id.pid == 0 }) else { exit(7) }
            }
        }
        print("Rendered",number,SectionID.keyboard.title)
        window.close()
    }
}
