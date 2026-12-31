import AppKit
import SwiftUI

@main
enum StageLeft {
    @MainActor static func main() {
        Diagnostics.start()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let prefs = Preferences()
    private lazy var settings = SettingsModel(prefs)
    private var status: NSStatusItem!
    private var started = false
    private var shuttingDown = false
    private var window: NSWindow?
    private var lastPause: Bool?
    private var lastUnread: Bool?
    private var banner: PassivePanel?
    private var dismissBanner: DispatchWorkItem?
    private var windowCommands: Any?
    private var localeObserver: NSObjectProtocol?
    private weak var visibleMenu: NSMenu?
    private var termination: DispatchSourceSignal?

    private func installMainMenu() {
        let main = NSMenu()
        let submenu = NSMenu(title:"StageLeft")
        submenu.addItem(withTitle:tr("Закрыть окно","Close Window"),action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        submenu.addItem(.separator())
        submenu.addItem(withTitle:tr("Завершить StageLeft","Quit StageLeft"),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let appMenu = NSMenuItem()
        appMenu.submenu = submenu
        main.addItem(appMenu)
        NSApp.mainMenu = main
    }

    private func installStatus() {
        if let status { NSStatusBar.system.removeStatusItem(status) }
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        // Make the application discoverable before starting AX observers,
        // refreshing thumbnails or applying the system Dock settings.
        status.button?.image = Brand.menuIcon(paused:false)
        status.button?.setAccessibilityLabel("StageLeft")
        status.button?.toolTip = "StageLeft"
        lastPause = nil
        lastUnread = nil
        let menu = NSMenu(title:"StageLeft")
        menu.delegate = self
        status.menu = menu
        Diagnostics.current?.record(.menuCreated)
    }

    func applicationDidFinishLaunching(_ notification:Notification) {
        Diagnostics.current?.record(.appKit)
        installStatus()
        installMainMenu()
        settings.restoreMenu = { [weak self] in
            guard let self else { return }
            Diagnostics.current?.record(.menuRestored)
            self.installStatus()
            self.status.isVisible = true
            self.updateStatusIcon()
            self.scheduleMenuCheck()
        }
        prefs.languageChanged = { [weak self] in
            guard let self else { return }
            self.installMainMenu()
            self.settings.engine.appDock.refresh()
            self.dismissBanner?.cancel()
            self.banner?.orderOut(nil)
            self.banner = nil
            self.updateStatusIcon()
            self.visibleMenu?.update()
        }
        localeObserver = NotificationCenter.default.addObserver(forName:NSLocale.currentLocaleDidChangeNotification,
            object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.prefs.refreshSystemLanguage() }
        }
        windowCommands = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            // Some layouts deliver Cyrillic characters to an accessory app.
            // Handle only our own settings window, never another app's commands.
            guard let self, let window = self.window, window.isKeyWindow, window.attachedSheet == nil,
                !self.settings.recording, event.modifierFlags.intersection([.command,.shift,.option,.control]) == .command
            else { return event }
            if event.keyCode == 12 { self.quit();return nil }
            if event.keyCode == 13 { window.performClose(nil);return nil }
            return event
        }
        settings.onStatus = { [weak self] in
            guard let self else { return }
            self.updateStatus()
            self.visibleMenu?.update()
        }
        settings.engine.appDock.openSettings = { [weak self] in
            self?.settings.dockSection = .general
            self?.settings.page = .appDock
            self?.showSettings()
        }
        settings.engine.appDock.editGroups = { [weak self] key in
            self?.settings.requestedGroup = key
            self?.settings.dockSection = .apps
            self?.settings.page = .appDock
            self?.showSettings()
        }
        settings.updates.badgeChanged = { [weak self] in
            self?.updateStatusIcon()
            self?.visibleMenu?.update()
        }
        // A normal SIGTERM during an update must run the same cleanup
        // as Quit. AppKit and preferences cannot run in a signal handler.
        signal(SIGTERM,SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal:SIGTERM,queue:.main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        termination = source
        let support = Bundle.main.object(forInfoDictionaryKey:"StageLeftShowDiagnostics") as? Bool == true
        if !prefs.value.onboarded || support {
            showSettings()
        }
        scheduleMenuCheck()
        // Let AppKit display the status item and any requested window before
        // querying login services, other applications or the system Dock.
        DispatchQueue.main.asyncAfter(deadline:.now()+(support ? 0.4:0.04)) { [weak self] in
            guard let self,!self.shuttingDown else { return }
            Diagnostics.current?.record(.startingTools)
            self.settings.connectSystemDock(SystemDock(defaults:self.prefs.defaults))
            self.settings.start()
            self.started = true
            self.updateStatusIcon()
            Diagnostics.current?.record(.startingUpdates)
            self.settings.updates.start()
            Diagnostics.current?.record(.ready)
        }
    }

    private func scheduleMenuCheck() {
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { [weak self] in
            self?.checkStatus()
        }
    }

    private func checkStatus() {
        // A system menu bar rebuild may discard the button. Recreate only
        // a missing control, respecting macOS visibility and item placement.
        guard !shuttingDown,status != nil else { return }
        if status.button == nil && status.isVisible {
            Diagnostics.current?.record(.menuRetry)
            installStatus()
        }
        updateStatusIcon()
        let state:Diagnostics.Event
        if !status.isVisible { state = .menuHidden }
        else if let button = status.button,button.image != nil {
            // isVisible alone is also true for an obscured status item.
            if let window = button.window,!button.bounds.isEmpty,
               NSScreen.screens.contains(where:{ $0.frame.intersects(window.convertToScreen(button.convert(button.bounds,to:nil))) }) {
                state = .menuReady
            } else { state = .menuOutside }
        } else { state = .menuMissing }
        let issue = state == .menuReady ? nil:state
        if settings.menuIssue != issue { settings.menuIssue = issue }
        Diagnostics.current?.record(state)
    }

    private func updateStatusIcon() {
        guard let button = status.button else { return }
        let unread = settings.updates.unread
        if button.image == nil || lastPause != settings.paused || lastUnread != unread {
            button.image = Brand.menuIcon(paused:settings.paused,unread:unread)
            lastPause = settings.paused
            lastUnread = unread
        }
        let title = unread ? tr("StageLeft, доступно обновление","StageLeft, update available"):"StageLeft"
        button.setAccessibilityLabel(title)
        let summary = unread ? settings.updates.notes?.localized.summary:nil
        button.toolTip = settings.message.isEmpty ? [title,summary].compactMap { $0 }.joined(separator:"\n"):settings.message
    }

    private func updateStatus() {
        updateStatusIcon()
        let message = settings.message
        if let window {
            let theme = prefs.value.theme
            window.appearance = theme == .system ? nil:NSAppearance(named:theme == .dark ? .darkAqua:.aqua)
        }
        if !message.isEmpty && window?.isVisible != true && prefs.value.onboarded && !settings.paused {
            displayNotice(message)
        }
    }

    private func displayNotice(_ message:String) {
        guard let screen = Displays.pointer else { return }
        dismissBanner?.cancel()
        banner?.orderOut(nil)
        let frame = CGRect(x:screen.visibleFrame.midX-205,y:screen.visibleFrame.maxY-82,width:410,height:56)
        let view = Label(message,systemImage:"exclamationmark.triangle")
            .font(.system(size:13,weight:.medium)).padding(12)
            .frame(width:410,height:56).background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))
        let panel = PassivePanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle,.canJoinAllApplications]
        panel.contentView = NSHostingView(rootView:view)
        panel.orderFrontRegardless()
        self.banner = panel
        let dismiss = DispatchWorkItem { [weak self] in self?.banner?.orderOut(nil); self?.banner = nil }
        dismissBanner = dismiss
        DispatchQueue.main.asyncAfter(deadline:.now()+3,execute:dismiss)
    }

    func menuWillOpen(_ menu:NSMenu) {
        visibleMenu = menu
        settings.engine.keyboard.recoverTimeout()
        settings.refresh()
    }

    func menuDidClose(_ menu:NSMenu) { visibleMenu = nil }

    func menuNeedsUpdate(_ menu:NSMenu) {
        menu.removeAllItems()
        func item(_ title:String,_ action:Selector? = nil,key:String = "") {
            let i = NSMenuItem(title:title,action:action,keyEquivalent:key)
            i.target = self
            menu.addItem(i)
        }
        let access = settings.access
        item("StageLeft")
        if !settings.message.isEmpty { item(settings.message) }
        if !prefs.value.onboarded { item(tr("Настройка не завершена","Finish setup")) }
        else if !settings.paused {
            let v = prefs.value
            if !v.dock.enabled && !v.keyboard.enabled {
                item(prefs.appDock.enabled ? tr("Панель включена","App Dock enabled"):tr("Выключено","Off"))
            }
            else if !access.hasWindowTarget { item(tr("Нужен доступ к окнам","Window access needed")) }
            else {
                if settings.engine.replacesSystemDock {
                    item(tr("Панель StageLeft включена","StageLeft Dock enabled"))
                } else if v.dock.enabled {
                    switch access.dock {
                    case .allowed: item(tr("Dock включён","Dock enabled"))
                    case .unavailable: item(tr("Dock не отвечает","Dock is not responding"))
                    default: item(tr("Нет доступа к Dock","Dock access needed"))
                    }
                }
                if v.keyboard.enabled && Keyboard.protectedInput {
                    item(tr("Сочетания приостановлены","Shortcuts paused"))
                    let reason = tr("В macOS активен защищённый ввод","Secure Input is active in macOS")
                    if #available(macOS 14.4,*) { menu.items.last?.subtitle = reason }
                    else { item(reason) }
                    menu.items.last?.toolTip = tr("Завершите ввод пароля или закройте приложение, которое удерживает защищённый ввод.",
                                                 "Finish entering your password or quit the app holding Secure Input.")
                } else if v.keyboard.enabled {
                    item(access.keyboard ? tr("Сочетание ","Shortcut ") + v.shortcut.display:
                        tr("Сочетание недоступно","Shortcut unavailable"))
                    if v.switchesApps && settings.engine.keyboard.switchesApps {
                        item(tr("Приложения  ","Applications  ") + v.applicationShortcut.title)
                    }
                }
                if !access.images && v.requestsImages {
                    item(tr("Без миниатюр","No thumbnails"))
                }
            }
        }
        menu.addItem(.separator())
        if let latest = settings.updates.available, prefs.value.onboarded {
            item(tr("Доступна StageLeft \(latest.version)…","StageLeft \(latest.version) available…"),#selector(showUpdates))
            if let row = menu.items.last,let notes = settings.updates.notes?.localized {
                row.image = NSImage(systemSymbolName:"sparkles",accessibilityDescription:nil)
                if #available(macOS 14.4,*) { row.subtitle = notes.summary }
                else { item(notes.summary,#selector(showUpdates)) }
                row.toolTip = notes.items.map { "• " + $0 }.joined(separator:"\n")
                row.setAccessibilityHelp(notes.summary)
            }
        }
        item(tr("Настройки…","Settings…"),#selector(showSettings),key:",")
        let diagnostics = NSMenu()
        diagnostics.addItem(withTitle:tr("Скопировать диагностику","Copy Diagnostics"),
                            action:#selector(copyDiagnostics),keyEquivalent:"").target = self
        diagnostics.addItem(withTitle:tr("Показать журнал в Finder","Show Log in Finder"),
                            action:#selector(revealDiagnostics),keyEquivalent:"").target = self
        menu.addItem(withTitle:tr("Диагностика","Diagnostics"),action:nil,keyEquivalent:"").submenu = diagnostics
        if prefs.value.onboarded {
            item(tr("Панель StageLeft","StageLeft Dock"),#selector(toggleAppDock))
            menu.items.last?.state = prefs.appDock.enabled ? .on:.off
            item(settings.paused ? tr("Возобновить","Resume"):tr("Приостановить","Pause"),#selector(pause))
        }
        menu.addItem(.separator())
        item(tr("Завершить StageLeft","Quit StageLeft"),#selector(quit),key:"q")
    }

    @objc private func copyDiagnostics() { settings.copyDiagnostics() }
    @objc private func revealDiagnostics() { Diagnostics.current?.showInFinder() }
    @objc private func pause() { settings.togglePause() }
    @objc private func toggleAppDock() { prefs.appDock.enabled.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func showUpdates() {
        settings.page = .updates
        showSettings()
    }

    @objc private func showSettings() {
        if window == nil {
            let area = (Displays.pointer ?? NSScreen.main)?.visibleFrame.size ?? CGSize(width:900,height:780)
            let rect = CGRect(x:0,y:0,width:min(870,area.width-22),height:min(736,area.height-22))
            let window = NSWindow(contentRect:rect,styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],
                backing:.buffered,defer:false)
            window.title = "StageLeft"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.toolbarStyle = .unifiedCompact
            window.isReleasedWhenClosed = false
            window.collectionBehavior.insert(.moveToActiveSpace)
            window.minSize = CGSize(width:min(rect.width,790),height:min(rect.height,555))
            window.isMovableByWindowBackground = true
            window.delegate = self
            let host = NSHostingView(rootView:SettingsView(model:settings,prefs:prefs).ignoresSafeArea())
            host.sizingOptions = []
            window.contentView = host
            window.center()
            settings.window = window
            self.window = window
        }
        if NSApp.isHidden { NSApp.unhide(nil) }
        NSApp.activate()
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        if window?.isKeyWindow != true { window?.orderFrontRegardless() }
        if window?.isVisible == true { Diagnostics.current?.record(.settingsShown) }
        if started {
            DispatchQueue.main.async { [weak self] in
                guard let self,!self.shuttingDown,self.window?.isVisible == true else { return }
                self.settings.refresh(retry:true)
            }
        }
    }

    func applicationDidBecomeActive(_ notification:Notification) {
        if started,window?.isVisible == true { settings.refresh(retry:true) }
    }
    func applicationDidChangeScreenParameters(_ notification:Notification) {
        if status != nil { checkStatus() }
    }
    func windowDidBecomeKey(_ notification:Notification) {
        settings.acknowledgeUpdateIfVisible()
    }
    func applicationDidResignActive(_ notification:Notification) {
        settings.stopRecording()
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        Diagnostics.current?.record(.reopened)
        checkStatus()
        if settings.menuIssue != nil { settings.page = .general }
        showSettings()
        return false
    }
    func windowWillClose(_ notification:Notification) { settings.stopRecording() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification:Notification) {
        shuttingDown = true
        if let windowCommands { NSEvent.removeMonitor(windowCommands) }
        if let localeObserver { NotificationCenter.default.removeObserver(localeObserver) }
        settings.stopRecording()
        settings.engine.stop()
        termination?.cancel()
        signal(SIGTERM,SIG_DFL)
        if let status { NSStatusBar.system.removeStatusItem(status) }
        Diagnostics.current?.finish()
    }
}
