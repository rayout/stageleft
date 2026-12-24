import SwiftUI

extension SettingsView {
    var welcome: some View {
        VStack(spacing:0) {
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    brand
                    VStack(alignment:.leading,spacing:6) {
                        Text(tr("Как выбирать окна?","How do you want to switch windows?"))
                            .font(.system(size:26,weight:.bold))
                        Text(tr("Выберите один или оба способа. Изменить их можно в строке меню.",
                            "Choose one or both. Change them any time from the menu bar."))
                            .foregroundStyle(muted)
                    }
                    HStack(alignment:.top,spacing:14) {
                        option(.dock,$prefs.value.dock.enabled,"cursorarrow.rays",
                               tr("Наведите на значок в системном Dock и выберите нужное окно.",
                                  "Hover over an icon in the macOS Dock and click the window you want."))
                        option(.keyboard,$prefs.value.keyboard.enabled,"keyboard",
                               tr("⌘ + \u{60} вернёт к предыдущему окну. Удерживайте ⌘ для выбора. StageLeft возьмёт это сочетание на себя.",
                                  "⌘ + \u{60} returns to the previous window. Hold ⌘ to choose. StageLeft will handle this shortcut."))
                    }
                    permissions
                }.padding(.horizontal,44).padding(.top,40).padding(.bottom,20)
            }
            rule()
            HStack(spacing:12) {
                Image(systemName:"lock.shield").foregroundStyle(muted)
                Text(tr("По умолчанию снимки хранятся в памяти, пока открыта панель.",
                    "By default, previews stay in memory only while the picker is open."))
                    .font(.system(size:12)).foregroundStyle(muted)
                Spacer()
                if !missing.isEmpty {
                    Button(tr("Позже","Later")) { finishSetup() }
                        .buttonStyle(.plain).foregroundStyle(muted)
                }
                Button {
                    if missing.isEmpty { finishSetup() } else { configureWindows() }
                } label: {
                    Text(startLabel)
                        .font(.system(size:13,weight:.semibold)).foregroundStyle(p.ink)
                        .padding(.horizontal,21).frame(height:34).background(p.tint,in:Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!prefs.value.dock.enabled && !prefs.value.keyboard.enabled)
            }.padding(.vertical,17).padding(.horizontal,44)
        }
    }

    private var startLabel: String {
        if retryOnly { return tr("Проверить снова","Check again") }
        if !missing.isEmpty { return tr("Настроить доступ…","Set up access…") }
        if previewRequested && !model.access.images { return tr("Начать без превью","Start without previews") }
        return tr("Готово","Done")
    }

    private func finishSetup() {
        prefs.value.onboarded = true
        if ready { model.window?.close() }
    }

    private func configureWindows() {
        if retryOnly { model.refresh(retry:true) }
        else if model.access.control { model.openPrivacy() }
        else { model.askControl() }
    }

    private func option(_ source:Invocation,_ enabled:Binding<Bool>,_ symbol:String,_ description:String) -> some View {
        let on = enabled.wrappedValue
        let box = RoundedRectangle(cornerRadius:15,style:.continuous)
        return VStack(alignment:.leading,spacing:11) {
            HStack {
                Image(systemName:symbol).font(.system(size:18)).foregroundStyle(on ? p.tint:muted)
                    .frame(width:24)
                Text(source.title).font(.system(size:15,weight:.semibold))
                Spacer()
                toggle(enabled,name:source.title)
            }
            Text(description).font(.system(size:13)).lineSpacing(2).foregroundStyle(muted)
                .frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
        }
        .padding(17).frame(maxWidth:.infinity,minHeight:132,alignment:.topLeading)
        .background(p.panel,in:box)
        .overlay(box.strokeBorder(on ? p.tint:border,lineWidth:on ? 1.5:1))
    }

    var permissions: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(tr("Разрешения macOS","macOS permissions")).font(.system(size:13,weight:.semibold))
                Spacer()
                Button { model.refresh(retry:true) } label: {
                    Label(tr("Проверить снова","Check again"),systemImage:"arrow.clockwise")
                        .foregroundStyle(p.tint)
                }.buttonStyle(.plain).font(.system(size:12,weight:.medium))
            }
            block {
                if prefs.value.keyboard.enabled || prefs.value.dock.enabled {
                    row(tr("Управление окнами","Window control"),controlDescription,symbol:"macwindow.on.rectangle") {
                        if missing.isEmpty { allowed }
                        else if prefs.value.onboarded && !retryOnly {
                            Button(tr("Настроить…","Set up…")) { configureWindows() }
                        }
                        if !model.access.full {
                            Menu {
                                if AccessState.limitedAccess {
                                    if model.access.control && !missing.isEmpty && !retryOnly {
                                        Button(tr("Повторить запрос","Request again")) { model.askControl() }
                                    }
                                    Button(tr("Выбрать приложения…","Choose apps…")) { model.chooseApplication(false) }
                                }
                                Button(tr("Настройки macOS","System Settings")) { model.openPrivacy() }
                            } label: { Image(systemName:"ellipsis.circle") }
                            .accessibilityLabel(tr("Другие действия с доступом","More access options"))
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                    }
                    if AccessState.limitedAccess && missing.contains("com.apple.dock") && model.access.dock == .missing {
                        Button(tr("Показать системный Dock в Finder","Show the macOS Dock in Finder")) { model.revealDock() }
                            .font(.system(size:12,weight:.medium)).buttonStyle(.plain)
                            .foregroundStyle(p.tint).padding(.leading,32).padding(.bottom,12)
                            .help(tr("Перетащите выделенный Dock из Finder в окно выбора приложений.",
                                "Drag the selected Dock from Finder into the app picker."))
                    }
                }
                if previewRequested && (prefs.value.onboarded || model.access.hasWindowTarget) {
                    rule()
                    row(tr("Миниатюры","Thumbnails"),
                        tr("Запись экрана нужна для снимков окон. Без неё доступны заголовки.",
                            "Screen Recording allows window snapshots. Without it, you get a list of titles."),symbol:"photo.on.rectangle") {
                        if model.access.images { allowed }
                        else {
                            Button(tr("Включить превью","Enable previews")) { model.askImages() }
                            Menu {
                                Button(tr("Использовать список","Use list")) {
                                    var options = prefs.value
                                    if options.dock.enabled { options.dock.style = .list }
                                    if options.keyboard.enabled { options.keyboard.style = .list }
                                    prefs.value = options
                                }
                                Button(tr("Настройки записи экрана","Screen Recording settings")) { model.openPrivacy(images:true) }
                            } label: { Image(systemName:"ellipsis.circle") }
                            .accessibilityLabel(tr("Другие действия с миниатюрами","More preview options"))
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                    }
                }
                if prefs.value.keyboard.enabled && prefs.value.onboarded && !model.paused {
                    rule()
                    row(tr("Сочетание","Shortcut"),prefs.value.shortcut.display,symbol:"command") {
                        if !model.access.hasWindowTarget { Text(tr("Нужен доступ к окнам","Needs window access")).foregroundStyle(muted) }
                        else if model.access.keyboard { allowed }
                        else { Text(tr("Недоступно","Unavailable")).foregroundStyle(muted) }
                    }
                }
            }
        }
    }

    var previewRequested: Bool {
        let v = prefs.value
        return (v.dock.enabled && v.dock.style != .list) || (v.keyboard.enabled && v.keyboard.style != .list)
    }

    private var allowed: some View {
        Label(tr("Разрешено","Allowed"),systemImage:"checkmark.circle.fill").foregroundStyle(p.tint)
            .font(.system(size:12,weight:.semibold))
    }

    private var missing: [String] { model.access.missingTargets(for:prefs.value) }
    private var retryOnly: Bool {
        !missing.isEmpty && missing.allSatisfy { model.access.readiness($0) == .unavailable }
    }

    private func targetNames(_ ids:[String]) -> String {
        ids.map { $0 == "com.apple.dock" ? "Dock":"Finder" }.joined(separator:tr(" и "," and "))
    }

    private var controlDescription: String {
        if retryOnly {
            let names = targetNames(missing)
            return tr("Нет ответа от \(names). Нажмите «Проверить снова».",
                      "No response from \(names). Click Check again.")
        }
        if model.access.full && missing.isEmpty { return tr("Разрешён доступ ко всем приложениям.","All applications are allowed.") }
        let denied = missing.filter { model.access.readiness($0) == .refused }
        if !denied.isEmpty {
            let names = targetNames(denied)
            return tr("Запрос к \(names) отклонён. Проверьте доступ StageLeft в macOS и нажмите «Проверить снова».",
                      "Access to \(names) was denied. Review StageLeft in System Settings and click Check again.")
        }
        if AccessState.limitedAccess {
            if missing.isEmpty { return tr("Можно переключать окна выбранных приложений.",
                "You can switch windows in the apps you allowed.") }
            let target = targetNames(missing.filter { model.access.readiness($0) != .unavailable })
            if model.access.control {
                return tr("Нажмите ⓘ рядом со StageLeft. Для фоновой работы выберите «В любое время» у \(target).",
                    "Click ⓘ next to StageLeft and choose Anytime for \(target) to allow background access.")
            }
            return tr("Нужен доступ к \(target). В разделе «Обход защиты системы и приложений» нажмите + и выберите StageLeft.",
                "Allow \(target). In System & App Protection Override, click + and select StageLeft.")
        }
        return tr("Включите StageLeft в разделе «Универсальный доступ», чтобы выбирать окна.",
            "Allow StageLeft in Accessibility so it can focus windows.")
    }
}
