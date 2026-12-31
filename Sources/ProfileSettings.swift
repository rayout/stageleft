import SwiftUI

extension SettingsView {
    @ViewBuilder func profile(_ source:Invocation, _ profile:Binding<Profile>) -> some View {
        LiveExample(source:source,options:prefs.value)
        block {
            if source == .keyboard {
                row(tr("Переключать окна клавишами","Switch windows with keys"),
                    tr("Включает сочетания StageLeft в разрешённых приложениях.",
                        "Enable StageLeft shortcuts in allowed apps.")) {
                    toggle(profile.enabled,name:source.title)
                }
                rule()
                row(tr("Сочетание","Shortcut"),tr("⇧ меняет направление. Esc отменяет выбор.",
                    "Shift reverses direction. Esc cancels the selection.")) {
                    Button { model.recordShortcut() } label: {
                        Text(model.recording ? tr("Нажмите клавиши…","Press keys…"):prefs.value.shortcut.display)
                            .font(.system(size:13,weight:.medium,design:.monospaced)).frame(minWidth:62)
                    }
                    if prefs.value.shortcut != Shortcut() {
                        Button { prefs.value.shortcut = Shortcut();model.stopRecording() } label: {
                            Image(systemName:"arrow.counterclockwise")
                        }.help(tr("Вернуть ⌘ + \u{60}","Restore ⌘ + \u{60}"))
                    }
                }
                rule()
                let group = tr("Переключать окна всей группы","Switch through group windows")
                let keys = prefs.value.shortcut
                let key = keys.key == 50 && keys.label == Shortcut().label ?
                    tr("клавишу слева от 1","the key to the left of 1"):keys.keyLabel
                let groupHint = prefs.appDock.enabled ?
                    tr("Удерживайте \(keys.modifierSymbols) и нажимайте \(key). Сначала идут окна текущего приложения, затем остальные окна группы.",
                       "Hold \(keys.modifierSymbols) and press \(key) repeatedly. Cycle through this app’s windows first, then the rest of the group.") :
                    tr("Сначала включите панель StageLeft и объедините приложения в группу.",
                       "Enable App Dock and group your apps first.")
                row(group,profile.wrappedValue.enabled ? groupHint :
                    tr("Сначала включите переключение окон клавишами.","Enable keyboard switching first.")) {
                    toggle($prefs.appDock.keyboardGroupWindows,name:group)
                        .disabled(!profile.wrappedValue.enabled || !prefs.appDock.enabled)
                }
                rule()
                let apps = tr("Переключать приложения","Switch apps")
                row(apps,profile.wrappedValue.enabled ? prefs.value.applicationShortcut.hint :
                    tr("Сначала включите переключение окон клавишами.","Enable keyboard switching first.")) {
                    Picker(apps,selection:$prefs.value.applicationShortcut) {
                        ForEach(AppShortcut.allCases,id:\.self) { shortcut in
                            Text(shortcut.title).tag(shortcut)
                        }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width:216)
                    .accessibilityLabel(apps).disabled(!profile.wrappedValue.enabled)
                }
                rule()
                let windows = tr("Только приложения с окнами","Only apps with windows")
                row(windows,tr("Свёрнутые окна и окна на других рабочих столах тоже учитываются.",
                               "Includes minimized windows and windows on other desktops.")) {
                    toggle(Binding(get:{ prefs.value.appsWithWindowsOnly == true },
                                   set:{ prefs.value.appsWithWindowsOnly = $0 }),name:windows)
                        .disabled(!prefs.value.switchesApps)
                }
            } else {
                row(tr("Показывать окна при наведении","Show windows on hover"),
                    tr("На значках системного Dock и панели StageLeft.","On icons in the macOS Dock and the StageLeft Dock.")) {
                    toggle(profile.enabled,name:source.title)
                }
                rule()
                let drag = tr("Перетаскивание файлов","Drag files to windows")
                row(drag,tr("Перетащите файл на значок в Dock. Задержите его над карточкой и отпустите в открывшемся окне.",
                            "Drag a file to a Dock icon. Hold it over a card, then drop it in the window that opens.")) {
                    toggle(Binding(get:{ prefs.value.dragFiles != false },set:{ prefs.value.dragFiles = $0 }),name:drag)
                        .disabled(!profile.wrappedValue.enabled)
                }
            }
        }
        block {
            HStack(spacing:5) {
                ForEach(Presentation.allCases) { mode in
                    let selected = mode == profile.wrappedValue.style
                    Button { profile.wrappedValue.style = mode } label: {
                        VStack(spacing:6) {
                            Image(systemName:mode.symbol).font(.system(size:17,weight:.medium)).frame(height:20)
                            Text(mode.title).font(.system(size:12,weight:selected ? .semibold:.regular))
                        }
                        .frame(maxWidth:.infinity).padding(.vertical,9)
                        .foregroundStyle(selected ? p.tint:muted)
                        .background(selected ? p.tint.opacity(0.10):.clear,in:RoundedRectangle(cornerRadius:10))
                        .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(selected ? p.tint:.clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected:[])
                }
            }.padding(.vertical,10)
            rule()
            if profile.wrappedValue.style == .auto {
                Text(tr("1–3 окна — лента, 4–8 — сетка, 9–16 — компактная сетка, от 17 — список с поиском.",
                        "1–3 windows in a strip, 4–8 in a grid, 9–16 in a compact grid, 17+ in a searchable list."))
                    .font(.system(size:12)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                    .padding(.vertical,12)
            } else {
                row(tr("Размер","Size")) {
                    Picker("",selection:profile.size) {
                        Text(tr("Малый","Small")).tag(0)
                        Text(tr("Средний","Medium")).tag(1)
                        Text(tr("Крупный","Large")).tag(2)
                    }.labelsHidden().pickerStyle(.segmented).frame(width:268)
                }
            }
            rule()
            slider(tr("Задержка показа","Show delay"),profile.delay)
            if source == .dock {
                rule()
                slider(tr("Задержка скрытия","Hide delay"),profile.dismiss)
            }
            if profile.wrappedValue.style != .list {
                rule()
                let peek = tr("Крупный просмотр",source == .keyboard ? "Window peek":"Peek on hover")
                row(peek,source == .keyboard ?
                    tr("Выделите миниатюру клавишами или наведите указатель на 0,4 с. Фокус останется в текущем окне.",
                       "Pause on a thumbnail for 0.4 seconds with the keyboard or pointer. Focus stays in your current window.") :
                    tr("Задержите указатель на миниатюре на 0,4 с. Окно останется на месте, пока вы его не выберете.",
                       "Hover over a thumbnail for 0.4 seconds. The window stays put until you select it.")) {
                    toggle(Binding(get:{ profile.wrappedValue.showsPeek },set:{ profile.peek.wrappedValue = $0 }),
                        name:peek)
                }
            }
        }
        if profile.wrappedValue.enabled && !model.access.images && profile.wrappedValue.style != .list {
            Button { model.page = .general } label: {
                Label(tr("Сейчас виден список. Настроить доступ к миниатюрам…",
                    "List is in use. Set up thumbnail access…"),systemImage:"info.circle")
                .font(.system(size:12,weight:.medium))
                .foregroundStyle(p.tint)
            }.buttonStyle(.plain)
        }
    }

    private func slider(_ label:String,_ value:Binding<Double>,percentage:Bool = false) -> some View {
        let amount = Int((value.wrappedValue * (percentage ? 100:1)).rounded())
        return row(label) {
            HStack(spacing:13) {
                Slider(value:value,in:percentage ? 0.65...1.0:0...1000,step:percentage ? 0.01:10)
                    .controlSize(.small).frame(width:190).accessibilityLabel(label)
                Text(percentage ? "\(amount)%" : "\(amount) " + tr("мс","ms"))
                    .font(.system(size:12,weight:.medium).monospacedDigit())
                    .frame(width:64,alignment:.trailing).foregroundStyle(muted)
            }
        }
    }

    @ViewBuilder var appearance: some View {
        LiveExample(source:sampleSource,options:prefs.value)
        block {
            HStack(spacing:12) {
                ForEach(Appearance.allCases,id:\.self) { theme in
                    themeButton(theme)
                }
            }.padding(.vertical,12)
            rule()
            row(tr("Акцент","Accent")) {
                HStack(spacing:12) {
                    ForEach(Accent.allCases,id:\.self) { color in
                        let selected = color == prefs.value.accent
                        let tint = Palette(dark:p.dark,accent:color)
                        Button { prefs.value.accent = color } label: {
                            Circle().fill(tint.tint).frame(width:23,height:23)
                                .overlay { if selected {
                                    Image(systemName:"checkmark").font(.system(size:11,weight:.bold)).foregroundStyle(tint.ink)
                                }}
                        }.buttonStyle(.plain).help(color.title).accessibilityLabel(color.title)
                        .accessibilityAddTraits(selected ? .isSelected:[])
                    }
                }
            }
            rule()
            slider(tr("Непрозрачность","Opacity"),$prefs.value.opacity,percentage:true)
            if #available(macOS 26, *) {
                rule()
                row("Liquid Glass") { toggle($prefs.value.glass,name:"Liquid Glass") }
            }
            rule()
            row(tr("Анимация","Animation"),
                tr("Настройки доступности macOS имеют приоритет.","macOS accessibility settings take priority.")) {
                toggle($prefs.value.motion,name:tr("Анимация","Animation"))
            }
        }
        Button(tr("Сбросить оформление","Reset appearance")) { prefs.value.resetStyle() }
    }

    private func themeButton(_ theme:Appearance) -> some View {
        let selected = prefs.value.theme == theme
        let label = theme == .system ? tr("Системная","System") : theme == .dark ? tr("Тёмная","Dark"):tr("Светлая","Light")
        return Button { prefs.value.theme = theme } label: {
            VStack(spacing:7) {
                HStack(spacing:0) {
                    forTheme(theme == .dark)
                    if theme == .system { forTheme(true) }
                }
                .frame(height:46)
                .clipShape(RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(selected ? p.tint:border,lineWidth:selected ? 2:1))
                Text(label).font(.system(size:12,weight:selected ? .semibold:.regular)).foregroundStyle(selected ? p.tint:muted)
            }
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
    }

    private func forTheme(_ dark:Bool) -> some View {
        let sample = Palette(dark:dark,accent:p.accent)
        return HStack(spacing:6) {
            RoundedRectangle(cornerRadius:3).fill(sample.tint).frame(width:14)
            VStack(alignment:.leading,spacing:4) {
                Capsule().fill(sample.text.opacity(0.8)).frame(height:4)
                Capsule().fill(sample.text.opacity(0.28)).frame(height:4)
                Capsule().fill(sample.text.opacity(0.28)).frame(height:4).padding(.trailing,10)
            }
        }.padding(9).background(sample.base)
    }
}

extension Accent {
    var title: String {
        switch self {
        case .lime: return tr("Лайм","Lime")
        case .honey: return tr("Мёд","Honey")
        case .lilac: return tr("Сирень","Lilac")
        case .sea: return tr("Мята","Mint")
        case .coral: return tr("Коралл","Coral")
        case .sky: return tr("Небо","Sky")
        case .rose: return tr("Роза","Rose")
        }
    }
}
