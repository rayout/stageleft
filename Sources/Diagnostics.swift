import AppKit

// The file and the clipboard are generated from the same closed vocabulary.
// Never accept exception text, process names, paths, titles, IDs or screenshots.
final class Diagnostics {
    enum Event:String {
        case start, interrupted, menuCreated, menuReady, menuMissing, menuRetry, ready, quit
        case menuHidden, menuOutside, menuRestored, startupSlow, reopened, settingsShown, appKit, startingTools
        case engineReady, checkingAccess, startingUpdates
        case accessAllowed, accessLimited, accessMissing, captureAllowed, captureMissing, titlesOnly
        case missedMotion, missedRelease, noAccess, emptyWindows, previewFailed, imageFailed, countCorrected
        case windowActivationFailed, keyboardStopped, dockFailed, folderMissing, shortcutBusy
        case keyboardTimeout, keyboardResumed

        var message:String {
            switch self {
            case .start: return tr("Запуск StageLeft","StageLeft started")
            case .interrupted: return tr("Прошлый запуск без отметки о выходе","No exit recorded for the previous session")
            case .menuCreated: return tr("Кнопка меню создана","Created menu bar item")
            case .appKit: return tr("AppKit запущен","AppKit started")
            case .startingTools: return tr("Запуск панели и переключателя","Starting Dock and switcher")
            case .engineReady: return tr("Панель и переключатель настроены","Dock and switcher configured")
            case .checkingAccess: return tr("Проверка разрешений","Checking permissions")
            case .startingUpdates: return tr("Настройка проверки обновлений","Configuring update checks")
            case .menuReady: return tr("AppKit разместил значок в границах экрана","AppKit placed the icon within screen bounds")
            case .menuHidden: return tr("Значок скрыт в строке меню","Menu bar item hidden")
            case .menuOutside: return tr("AppKit не указал место значка на экране","No on-screen position reported by AppKit")
            case .menuRestored: return tr("Запрошено восстановление значка","Requested menu icon restoration")
            case .startupSlow: return tr("Запуск не завершился за 5 секунд","Startup took longer than 5 seconds")
            case .reopened: return tr("Повторное открытие StageLeft","StageLeft reopened")
            case .settingsShown: return tr("Открыто окно StageLeft","StageLeft window opened")
            case .menuMissing: return tr("Значок строки меню недоступен","Menu bar icon unavailable")
            case .menuRetry: return tr("Повторное создание кнопки меню","Recreating menu bar item")
            case .ready: return tr("Инициализация завершена","Startup complete")
            case .quit: return tr("Выход из StageLeft","StageLeft quit")
            case .accessAllowed: return tr("Управление окнами разрешено","Window control allowed")
            case .accessLimited: return tr("Доступ к отдельным приложениям","Per-app window access")
            case .accessMissing: return tr("Нет доступа к окнам","No window access")
            case .captureAllowed: return tr("Снимки разрешены","Screen capture allowed")
            case .captureMissing: return tr("Нет доступа к снимкам","No screen capture access")
            case .titlesOnly: return tr("Снимки выключены","Screen capture off")
            case .missedMotion: return tr("Наведение восстановлено после пропуска движения","Recovered missed pointer motion")
            case .missedRelease: return tr("Сброшено потерянное отпускание кнопки","Recovered missed button release")
            case .countCorrected: return tr("Исправлен устаревший счётчик окон","Corrected stale window count")
            case .noAccess: return tr("Нет доступа к окнам при наведении","Window access denied on hover")
            case .emptyWindows: return tr("Нет доступных окон при наведении","No available windows on hover")
            case .previewFailed: return tr("Не удалось показать панель окон","Window picker did not appear")
            case .imageFailed: return tr("Миниатюра недоступна","Thumbnail unavailable")
            case .windowActivationFailed: return tr("Не удалось вывести окно вперёд","Could not bring window forward")
            case .keyboardStopped: return tr("Система отключила обработку клавиш","Keyboard filter disabled by macOS")
            case .keyboardTimeout: return tr("macOS приостановила обработку клавиш из-за задержки","Keyboard filter timed out")
            case .keyboardResumed: return tr("Обработка клавиш восстановлена","Keyboard filter resumed")
            case .dockFailed: return tr("Не удалось применить настройки Dock","Could not apply Dock settings")
            case .folderMissing: return tr("Папка недоступна","Folder unavailable")
            case .shortcutBusy: return tr("Сочетание для запуска занято","Launch shortcut is unavailable")
            }
        }
    }

    private struct Entry {
        let date:Date
        let event:Event
    }
    private let queue = DispatchQueue(label:"StageLeft.diagnostics",qos:.utility)
    private let format = ISO8601DateFormatter()
    private var entries = [Entry]()
    private var recent = [Event:Date]()
    private var access:Event?
    private var capture:Event?
    private var menu:Event?
    private let header:String
    private let file:URL
    private var saved = false
    private var started = false
    private static let limit = 120
    private static let lifetime:TimeInterval = 7*24*60*60
    private(set) static var current:Diagnostics?

    // Explicit startup keeps test fixtures and preview renderers off the user's disk.
    static func start() {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/StageLeft",isDirectory:true)
        let name = "StageLeft.log"
        current = Diagnostics(file:directory.appendingPathComponent(name))
        current?.watchStartup()
    }

    private func watchStartup() {
        queue.asyncAfter(deadline:.now()+5) { [weak self] in
            guard let self,!self.started else { return }
            self.append(.startupSlow,at:Date())
        }
    }

    init(file:URL,now:Date = Date()) {
        self.file = file
        let info = Bundle.main
        let version = Release(info.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")?.version ?? "0"
        let build = Int(info.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "") ?? 0
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        header = "StageLeft \(version) (\(build)) · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) · \(arch)"
        format.timeZone = .current
        // Discard anything except recognized event codes and valid timestamps,
        // even if somebody has edited or replaced the log between launches.
        if let values = try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
           values.isRegularFile == true,values.isSymbolicLink != true,(values.fileSize ?? Int.max) <= 64*1024,
           let text = try? String(contentsOf:file,encoding:.utf8) {
            entries = text.split(separator:"\n").suffix(Self.limit).compactMap { line in
                let parts = line.split(separator:" ",maxSplits:2)
                guard parts.count >= 2,let code = Event(rawValue:String(parts[1])),
                      let date = format.date(from:String(parts[0])),date <= now,
                      now.timeIntervalSince(date) < Self.lifetime else { return nil }
                return Entry(date:date,event:code)
            }
        }
        if let last = entries.last,last.event != .quit { entries.append(Entry(date:now,event:.interrupted)) }
        append(.start,at:now)
    }

    func record(_ event:Event,at date:Date = Date()) {
        queue.async { self.append(event,at:date) }
    }

    // Only run on the writer queue, or during construction before publication.
    private func append(_ event:Event,at now:Date) {
        switch event {
        case .accessAllowed,.accessLimited,.accessMissing:
            guard access != event else { return }
            access = event
        case .captureAllowed,.captureMissing,.titlesOnly:
            guard capture != event else { return }
            capture = event
        case .menuReady,.menuMissing,.menuOutside,.menuHidden:
            guard menu != event else { return }
            menu = event
        case .ready,.quit: started = true
        default:
            if let last = recent[event],now.timeIntervalSince(last) < 60 { return }
        }
        recent[event] = now
        entries.append(Entry(date:now,event:event))
        entries.removeAll { now.timeIntervalSince($0.date) >= Self.lifetime }
        if entries.count > Self.limit { entries.removeFirst(entries.count-Self.limit) }
        do {
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,
                                                    attributes:[.posixPermissions:0o700])
            try Data(text().utf8).write(to:file,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
            saved = true
        } catch { saved = false }
    }

    private func text() -> String {
        ([header] + entries.map { "\(format.string(from:$0.date)) \($0.event.rawValue) · \($0.event.message)" })
            .joined(separator:"\n")+"\n"
    }

    func report() -> String { queue.sync { text() } }
    func finish() { queue.sync { append(.quit,at:Date()) } }

    @discardableResult func copy(to board:NSPasteboard = .general) -> Bool {
        let copy = report()
        board.clearContents()
        return board.setString(copy,forType:.string)
    }

    func showInFinder() {
        guard queue.sync(execute:{ saved }),FileManager.default.fileExists(atPath:file.path) else {
            NSSound.beep()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }
}
