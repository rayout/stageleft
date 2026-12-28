import SwiftUI

extension SettingsView {
    var welcome: some View {
        VStack(spacing:0) {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    HStack {
                        brand
                        Spacer()
                        Menu {
                            Button(tr("Вернуть значок в строку меню","Restore menu bar icon")) { model.restoreMenu() }
                            Button(tr("Скопировать диагностику","Copy diagnostics")) { model.copyDiagnostics() }
                            Button(tr("Показать журнал в Finder","Show log in Finder")) { Diagnostics.current?.showInFinder() }
                        } label: {
                            Label(model.copiedDiagnostics ? tr("Скопировано","Copied"):tr("Диагностика","Diagnostics"),
                                  systemImage:"waveform.path.ecg")
                        }.menuStyle(.borderlessButton).fixedSize()
                    }
                    VStack(alignment:.leading,spacing:6) {
                        Text(tr("Как выбирать окна?","How do you want to switch windows?"))
                            .font(.system(size:26,weight:.bold))
                        Text(tr("Выберите один или оба способа. Изменить их можно в строке меню.",
                            "Choose one or both. Change them any time from the menu bar."))
                            .foregroundStyle(muted)
                    }
                    HStack(alignment:.top,spacing:14) {
                        option(.dock,$prefs.value.dock.enabled,"cursorarrow.rays",
                               tr("Наведите на значок и выберите окно. Доступ к Dock нужен, чтобы узнать, на какой значок вы навели указатель.",
                                  "Hover over an icon to pick a window. Dock access tells StageLeft which app is under the pointer."))
                        option(.keyboard,$prefs.value.keyboard.enabled,"keyboard",
                               tr("StageLeft перехватывает ⌘ + \u{60} для возврата к прошлому окну. Удерживайте ⌘ для выбора. Вводимый текст не сохраняется.",
                                  "StageLeft handles ⌘ + \u{60} to go back one window. Hold ⌘ to choose. Typed text is never saved."))
                    }
                    if prefs.value.dock.enabled || prefs.value.keyboard.enabled {
                        previewChoice
                        permissions
                    } else {
                        Label(tr("Включите Dock или клавиатуру. Пока доступ не нужен.",
                                 "Choose Dock or Keyboard to continue. No permissions needed yet."),
                              systemImage:"info.circle").foregroundStyle(muted)
                    }
                }.padding(.horizontal,44).padding(.top,40).padding(.bottom,20)
            }
            rule()
            HStack(spacing:12) {
                Image(systemName:"lock.shield").foregroundStyle(muted)
                Text(tr("К разрешениям можно вернуться в настройках StageLeft, в разделе «Основные».",
                        "You can change permissions later in StageLeft Settings under General."))
                    .font(.system(size:12)).foregroundStyle(muted)
                Spacer()
                if !missing.isEmpty {
                    Button(tr("Позже","Later")) { finishSetup(later:true) }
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
        if prefs.value.requestsImages && !model.access.images { return tr("Начать без превью","Start without previews") }
        return tr("Готово","Done")
    }

    private func finishSetup(later:Bool = false) {
        model.page = .general
        prefs.value.onboarded = true
        if later || ready { model.window?.close() }
    }

    private func configureWindows() {
        if retryOnly { model.refresh(retry:true) }
        else if model.access.control && (!AccessState.limitedAccess || missing.contains(where:{ model.access.readiness($0) == .refused })) { model.openPrivacy() }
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

    private var previewChoice: some View {
        let images = Binding(get:{ prefs.value.requestsImages },set:{ prefs.value.setPreviews($0) })
        return block {
            row(tr("Вид панели","Window picker"),images.wrappedValue ?
                tr("Для снимков нужна «Запись экрана». Звук не записывается. Снимки остаются в памяти до закрытия панели.",
                   "Previews need Screen Recording. No audio is recorded. Images stay in memory until the picker closes.") :
                tr("Показывать названия окон без снимков. Доступ к записи экрана не нужен.",
                   "Pick windows by title without taking screenshots. Screen Recording is not needed."),
                symbol:images.wrappedValue ? "photo.on.rectangle":"list.bullet") {
                Picker(tr("Вид панели","Window picker"),selection:images) {
                    Text(tr("Миниатюры","Previews")).tag(true)
                    Text(tr("Только названия","Titles only")).tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width:256)
            }
        }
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
                    }
                    if AccessState.limitedAccess && !model.access.full {
                        HStack(spacing:16) {
                            Button(tr("Выбрать приложения…","Choose apps…")) { model.chooseApplication(.access) }
                            if model.access.control && missing.contains("com.apple.dock") && model.access.dock == .missing {
                                Button(tr("Найти Dock в Finder","Show Dock in Finder")) { model.revealDock() }
                                    .help(tr("Перетащите выделенный Dock из Finder в окно выбора приложений.",
                                             "Drag the selected Dock from Finder into the app picker."))
                            }
                            if model.access.control || prefs.value.onboarded {
                                Button(tr("Настройки macOS","System Settings")) { model.openPrivacy() }
                            }
                        }
                        .buttonStyle(.plain).foregroundStyle(p.tint).font(.system(size:12,weight:.medium))
                        .padding(.leading,32).padding(.bottom,12)
                    }
                    if prefs.value.requestsImages && (prefs.value.onboarded || model.access.hasWindowTarget) {
                        rule()
                        row(tr("Запись экрана","Screen Recording"),
                            tr("Только для миниатюр окон, без звука. Без доступа можно выбирать окна по названию.",
                               "Only for window previews, without audio. You can still pick windows by title."),symbol:"photo.on.rectangle") {
                            if model.access.images { allowed }
                            else {
                                Button(tr("Включить превью","Enable previews")) { model.askImages() }
                                Menu {
                                    Button(tr("Только названия","Titles only")) { prefs.value.setPreviews(false) }
                                    Button(tr("Настройки записи экрана","Screen Recording settings")) { model.openPrivacy(images:true) }
                                } label: { Image(systemName:"ellipsis.circle") }
                                .accessibilityLabel(tr("Другие действия с миниатюрами","More preview options"))
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            }
                        }
                    } else if prefs.value.onboarded && !prefs.value.requestsImages {
                        rule()
                        row(tr("Только названия","Titles only"),
                            tr("Снимки выключены. Вид панели можно изменить в разделе Dock или «Клавиатура».",
                               "No screenshots are taken. Change the picker layout in Dock or Keyboard."),
                            symbol:"list.bullet") {
                            Button(tr("Вид панели…","Picker layout…")) {
                                model.page = prefs.value.dock.enabled ? .dock:.keyboard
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
                    let help = model.access.recovery(for:prefs.value)
                    if help.windows || help.images {
                        rule()
                        accessHelp(windows:help.windows,images:help.images)
                    }
                } else {
                    row(tr("Доступ не нужен","No access needed"),
                        tr("Включите Dock или клавиатуру, чтобы настроить доступ.","Enable Dock or Keyboard to set up access."),
                        symbol:"lock.shield") { EmptyView() }
                }
            }
        }
    }

    private func accessHelp(windows:Bool,images:Bool) -> some View {
        DisclosureGroup(isExpanded:$model.showingAccessHelp) {
            VStack(alignment:.leading,spacing:10) {
                Text(tr("После обновления StageLeft доступ иногда остаётся у старой версии. Если он уже включён, удалите только StageLeft из нужного списка кнопкой «−». Нажмите «+», добавьте текущую копию из «Программ» и перезапустите StageLeft.",
                        "After an update, macOS may still list the old version. If access is already on, use “−” to remove only StageLeft from the affected list. Use “+” to add the current copy from Applications, then reopen StageLeft."))
                    .foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:16) { recoveryLinks(windows:windows,images:images) }.fixedSize()
                    VStack(alignment:.leading,spacing:8) { recoveryLinks(windows:windows,images:images) }
                }
                .buttonStyle(.plain).foregroundStyle(p.tint).fontWeight(.medium)
            }
            .padding(.top,6).frame(maxWidth:.infinity,alignment:.leading)
        } label: {
            Text(tr("Доступ уже включён?","Already allowed access?"))
                .foregroundStyle(p.tint).fontWeight(.medium)
        }
        .font(.system(size:12)).padding(.vertical,12)
        .onDisappear { model.showingAccessHelp = false }
    }

    @ViewBuilder private func recoveryLinks(windows:Bool,images:Bool) -> some View {
        if windows { Button(tr("Управление окнами","Window control")) { model.openPrivacy() } }
        if images { Button(tr("Запись экрана","Screen Recording")) { model.openPrivacy(images:true) } }
        Button(tr("Показать StageLeft в Finder","Show StageLeft in Finder")) { model.revealStageLeft() }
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
        if model.access.full && missing.isEmpty {
            return tr("StageLeft может читать названия, переключать, сворачивать, разворачивать и закрывать окна всех приложений.",
                      "StageLeft can read window titles and switch, minimize, zoom or close windows in any app.")
        }
        let denied = missing.filter { model.access.readiness($0) == .refused }
        if !denied.isEmpty {
            let names = targetNames(denied)
            return tr("Запрос к \(names) отклонён. Проверьте доступ StageLeft в macOS и нажмите «Проверить снова».",
                      "Access to \(names) was denied. Review StageLeft in System Settings and click Check again.")
        }
        if AccessState.limitedAccess {
            if missing.isEmpty {
                return tr("StageLeft может читать названия, переключать, сворачивать, разворачивать и закрывать окна разрешённых приложений.",
                          "StageLeft can read window titles and switch, minimize, zoom or close windows in the apps you allowed.")
            }
            let target = targetNames(missing.filter { model.access.readiness($0) != .unavailable })
            if model.access.control {
                return tr("Нажмите ⓘ рядом со StageLeft. Для фоновой работы выберите «В любое время» у \(target).",
                    "Click ⓘ next to StageLeft and choose Anytime for \(target) to allow background access.")
            }
            return tr("Для чтения названий, переключения, сворачивания, разворачивания и закрытия окон разрешите доступ к \(target). Вместо Finder можно выбрать свои приложения.",
                "Allow access to \(target) to read titles and switch, minimize, zoom or close windows. You can choose other apps instead of Finder.")
        }
        return tr("«Универсальный доступ» позволяет читать названия, переключать, сворачивать, разворачивать и закрывать окна. Включите StageLeft в настройках macOS.",
            "Enable StageLeft in Accessibility to read titles and switch, minimize, zoom or close windows.")
    }
}
