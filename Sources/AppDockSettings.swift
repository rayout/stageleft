import SwiftUI
import AppKit

extension AppDockOptions.Visibility {
    var title:String {
        switch self {
        case .smart: return tr("Умная","Smart")
        case .always: return tr("Всегда","Always")
        case .edge: return tr("У края","At edge")
        }
    }
    var explanation:String {
        switch self {
        case .smart: return tr("Панель скрывается, если перекрывает активное окно. Подведите указатель к краю экрана, чтобы вернуть её.",
                               "The Dock moves out of the way of the active window. Move to the screen edge to bring it back.")
        case .always: return tr("Видна на рабочем столе. В полноэкранном режиме появляется у края экрана.",
                                "Visible on the desktop. In full screen, move to the edge to reveal it.")
        case .edge: return tr("Подведите указатель к краю экрана в месте расположения панели.",
                              "Move the pointer to the screen edge where the Dock sits.")
        }
    }
}

extension AppDockOptions.Click {
    var title:String {
        switch self {
        case .cycle: return tr("Листать окна","Cycle windows")
        case .minimizeOrPreviews: return tr("Свернуть или выбрать","Minimize or preview")
        case .focusOrPreviews: return tr("Открыть или выбрать","Focus or preview")
        }
    }
    var explanation:String {
        switch self {
        case .cycle: return tr("Первый щелчок возвращает к приложению. Следующие листают его окна по кругу.",
                                "Click to return to the app. Click again to cycle through its windows.")
        case .minimizeOrPreviews: return tr("Одно окно можно свернуть и вернуть. Для нескольких откроется выбор.",
                                           "Click a single window to minimize or restore it. For multiple windows, choose one.")
        case .focusOrPreviews: return tr("Одно окно выйдет вперёд. Для нескольких откроется выбор.",
                                        "A single window comes to the front. For multiple windows, choose one.")
        }
    }
}

enum AppDockSection:String,CaseIterable {
    case general, look, actions, apps

    var title:String {
        switch self {
        case .general: return tr("Основное","General")
        case .look: return tr("Вид","Style")
        case .actions: return tr("Действия","Actions")
        case .apps: return tr("Приложения","Apps")
        }
    }

    var symbol:String {
        switch self {
        case .general: return "dock.rectangle"
        case .look: return "paintpalette"
        case .actions: return "cursorarrow.click"
        case .apps: return "square.grid.2x2"
        }
    }
}

extension SettingsView {
    @ViewBuilder var appDockPage:some View {
        HStack(spacing:3) {
            ForEach(AppDockSection.allCases,id:\.self) { part in
                let selected = model.dockSection == part
                Button { model.dockSection = part } label: {
                    HStack(spacing:6) {
                        Image(systemName:part.symbol).font(.system(size:12,weight:.medium))
                        Text(part.title).font(.system(size:12,weight:.semibold)).lineLimit(1)
                    }
                    .frame(maxWidth:.infinity).frame(height:30)
                    .foregroundStyle(selected ? p.tint:muted)
                    .background(selected ? p.tint.opacity(0.13):.clear,in:RoundedRectangle(cornerRadius:8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected:[])
            }
        }
        .padding(4).background(p.panel,in:RoundedRectangle(cornerRadius:11))
        .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(border))
        if model.dockSection != .apps {
            AppDockSample(config:prefs.appDock,options:prefs.value,palette:p,placement:model.dockSection == .general)
        }
        switch model.dockSection {
        case .general: dockPlacement
        case .look: dockAppearance
        case .actions: dockActions
        case .apps: dockFavorites
        }
    }

    @ViewBuilder private var dockPlacement:some View {
        block {
            let system = tr("Скрывать Dock macOS","Hide the macOS Dock")
            row(system,tr("Dock перезапустится. При отключении панели, паузе или выходе вернутся прежние настройки.",
                          "The Dock restarts when this changes. Turn off the panel, pause or quit StageLeft to restore your Dock settings."),symbol:"dock.arrow.down.rectangle") {
                toggle($prefs.appDock.hideSystemDock,name:system)
            }
            rule()
            let edge = tr("Край экрана","Screen edge")
            row(edge,symbol:"display") {
                Picker(edge,selection:$prefs.appDock.edge) {
                    Text(tr("Слева","Left")).tag(Edge.left)
                    Text(tr("Снизу","Bottom")).tag(Edge.bottom)
                    Text(tr("Справа","Right")).tag(Edge.right)
                }.labelsHidden().pickerStyle(.segmented).frame(width:244)
            }
            rule()
            let alignment = tr("Выравнивание","Alignment")
            let horizontal = prefs.appDock.edge == .bottom
            row(alignment,symbol:horizontal ? "align.horizontal.center":"align.vertical.center") {
                Picker(alignment,selection:$prefs.appDock.alignment) {
                    Text(horizontal ? tr("Слева","Left"):tr("Сверху","Top")).tag(AppDockOptions.Alignment.start)
                    Text(tr("По центру","Center")).tag(AppDockOptions.Alignment.middle)
                    Text(horizontal ? tr("Справа","Right"):tr("Снизу","Bottom")).tag(AppDockOptions.Alignment.end)
                }.labelsHidden().pickerStyle(.segmented).frame(width:244)
            }
            rule()
            let mode = tr("Видимость","Visibility")
            row(mode,prefs.appDock.visibility.explanation,symbol:"eye") {
                Picker(mode,selection:$prefs.appDock.visibility) {
                    ForEach(AppDockOptions.Visibility.allCases,id:\.self) { item in
                        Text(item.title).tag(item)
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(width:244)
            }
            rule()
            DisclosureGroup(isExpanded:$dockTimings) {
                dockSlider(tr("Показать через","Show after"),$prefs.appDock.revealDelay,0...800,10,tr("мс","ms"))
                dockSlider(tr("Скрыть через","Hide after"),$prefs.appDock.hideDelay,100...1500,20,tr("мс","ms"))
                HStack {
                    Spacer()
                    Button(tr("По умолчанию","Restore timing")) {
                        var bar = prefs.appDock
                        bar.revealDelay = AppDockOptions().revealDelay
                        bar.hideDelay = AppDockOptions().hideDelay
                        prefs.appDock = bar
                    }.controlSize(.small)
                }
            } label: {
                Text(tr("Задержка появления и скрытия","Show and hide delays")).font(.system(size:12,weight:.medium))
            }.padding(.vertical,12)
        }
        block {
            let windows = tr("Только приложения с окнами","Only apps with windows")
            row(windows,tr("Значок исчезает с закрытием последнего окна. Закреплённые остаются.",
                           "Keep pinned apps. Hide other icons when their last window closes.")) {
                toggle($prefs.appDock.windowsOnly,name:windows)
            }
            rule()
            let all = tr("На всех экранах","Show on all displays")
            row(all) { toggle($prefs.appDock.allDisplays,name:all) }
            rule()
            let tools = tr("Загрузки и Корзина","Downloads and Trash")
            row(tools) { toggle($prefs.appDock.showFolders,name:tools) }
        }
    }

    func dockSlider(_ name:String,_ value:Binding<Int>,_ range:ClosedRange<Double>,_ step:Double,_ unit:String) -> some View {
        row(name) {
            HStack(spacing:8) {
                Slider(value:Binding(get:{ Double(value.wrappedValue) },set:{ value.wrappedValue = Int($0.rounded()) }),
                    in:range,step:step).accessibilityLabel(name).controlSize(.small).frame(width:171)
                Text("\(value.wrappedValue) \(unit)").monospacedDigit().foregroundStyle(muted)
                    .frame(width:65,alignment:.trailing)
            }
        }
    }

    private func dockStyleChoice<Value:Hashable>(_ title:String,_ value:Binding<Value>,
                                      _ choices:[(Value,String,String)]) -> some View {
        HStack(spacing:3) {
            ForEach(choices.indices,id:\.self) { i in
                let choice = choices[i]
                let current = value.wrappedValue == choice.0
                Button { value.wrappedValue = choice.0 } label: {
                    HStack(spacing:5) {
                        Image(systemName:choice.2).font(.system(size:12,weight:.medium))
                        Text(choice.1).font(.system(size:12,weight:current ? .semibold:.medium)).lineLimit(1)
                    }
                    .frame(maxWidth:.infinity).frame(height:26)
                    .foregroundStyle(current ? p.text:muted)
                    .background(current ? p.base:.clear,in:RoundedRectangle(cornerRadius:6))
                    .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(current ? p.tint.opacity(0.52):.clear,lineWidth:1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title+" · "+choice.1)
                .accessibilityAddTraits(current ? .isSelected:[])
            }
        }
        .frame(width:286)
        .padding(3)
        .background(p.text.opacity(0.055),in:RoundedRectangle(cornerRadius:8))
    }

    @ViewBuilder private var dockAppearance:some View {
        block {
            let material = tr("Фон панели","Dock background")
            row(material) {
                dockStyleChoice(material,$prefs.appDock.surface,[
                    (.glass,tr("Стекло","Glass"),"circle.lefthalf.filled"),
                    (.solid,tr("Матовый","Solid"),"square.fill"),
                    (.minimal,tr("Плитки","Tiles"),"square.grid.2x2.fill")])
            }
            rule()
            let indicators = tr("Индикатор окон","Window indicator")
            row(indicators) {
                dockStyleChoice(indicators,$prefs.appDock.indicator,[
                    (.dots,tr("Точки","Dots"),"ellipsis"),
                    (.number,tr("Числа","Count"),"2.circle.fill"),
                    (.line,tr("Черта","Line"),"minus")])
            }
            rule()
            let zoom = tr("При наведении","On hover")
            let quiet = !prefs.value.motion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let detail = quiet ? tr("Анимация отключена в StageLeft или macOS.","Motion is disabled in StageLeft or macOS."):""
            row(zoom,detail) {
                dockStyleChoice(zoom,$prefs.appDock.zoom,[
                    (.off,tr("Выкл.","Off"),"circle.slash"),
                    (.lift,tr("Подъём","Lift"),"arrow.up"),
                    (.wave,tr("Волна","Wave"),"waveform.path")])
                    .disabled(quiet).opacity(quiet ? 0.6:1)
            }
        }
        block {
            dockSlider(tr("Размер значков","Icon size"),$prefs.appDock.size,32...72,2,"pt")
            rule()
            dockSlider(tr("Отступ от края","Edge inset"),$prefs.appDock.gap,0...32,2,"pt")
        }
        HStack {
            Button { model.page = .appearance } label: {
                Label(tr("Тема и акцент","Theme and accent"),systemImage:"paintpalette")
            }.buttonStyle(.plain).foregroundStyle(p.tint)
            Spacer()
            Button(tr("Вернуть исходный вид","Restore default style")) {
                var bar = prefs.appDock
                let base = AppDockOptions()
                bar.surface = base.surface
                bar.indicator = base.indicator
                bar.zoom = base.zoom
                bar.size = base.size
                bar.gap = base.gap
                prefs.appDock = bar
            }.controlSize(.small)
        }
    }

    @ViewBuilder private var dockActions:some View {
        block {
            let grid = tr("Кнопка с сеткой","Grid button")
            let automatic = AppDockLaunchers.installed().name(.automatic)
            row(grid,tr("«Авто» выбирает Apsio, если она установлена. Правый щелчок открывает меню панели.",
                        "Automatic uses Apsio when installed. Right-click for Dock options.")) {
                Picker(grid,selection:$prefs.appDock.launcher) {
                    ForEach(AppDockLauncher.allCases,id:\.self) { mode in
                        Text(mode == .automatic ? mode.title+" · "+automatic:mode.title).tag(mode)
                    }
                }.labelsHidden().frame(width:203)
            }
            rule()
            let click = tr("Щелчок по значку","Icon click")
            row(click,prefs.appDock.click.explanation) {
                Picker(click,selection:$prefs.appDock.click) {
                    ForEach([AppDockOptions.Click.cycle,.minimizeOrPreviews,.focusOrPreviews],id:\.self) { choice in
                        Text(choice.title).tag(choice)
                    }
                }.labelsHidden().frame(width:203)
            }
            rule()
            let middle = tr("Средняя кнопка мыши","Middle click")
            row(middle) {
                Picker(middle,selection:$prefs.appDock.middleClick) {
                    Text(tr("Выбрать окно","Choose window")).tag(AppDockOptions.Middle.choose)
                    Text(tr("Скрыть или вернуть","Hide or show")).tag(AppDockOptions.Middle.hide)
                    Text(tr("Показать в Finder","Show in Finder")).tag(AppDockOptions.Middle.finder)
                    Text(tr("Без действия","Do nothing")).tag(AppDockOptions.Middle.none)
                }.labelsHidden().frame(width:203)
            }
            rule()
            let scroll = tr("Прокрутка по окнам","Scroll through windows")
            row(scroll,tr("Листайте окна над значком колёсиком или двумя пальцами.",
                          "Scroll over an app icon to cycle through windows.")) {
                toggle($prefs.appDock.scrollToCycle,name:scroll)
            }
            rule()
            let numbers = tr("Быстрый запуск","Quick launch")
            row(numbers,tr("Цифры 1–9 открывают приложения по порядку на основной панели. Повторное нажатие листает окна. Группы и папки пропускаются.",
                           "Use 1–9 for apps in primary Dock order. Press again to cycle windows. Groups and folders are skipped."),
                symbol:"keyboard") {
                Picker(numbers,selection:$prefs.appDock.numberKeys) {
                    ForEach(DockNumberKeys.allCases,id:\.self) { mode in
                        Text(mode == .off ? mode.label:mode.label+" 1–9").tag(mode)
                    }
                }.labelsHidden().frame(width:145)
            }
            if !model.unavailableNumbers.isEmpty {
                let keys = model.unavailableNumbers.map { prefs.appDock.numberKeys.label+String($0) }.joined(separator:", ")
                Label(tr("Недоступные сочетания пропущены (\(keys)).","Skipped unavailable shortcuts (\(keys))."),
                      systemImage:"exclamationmark.triangle")
                    .font(.system(size:12)).foregroundStyle(muted).padding(.bottom,10)
            }
        }
        HStack(spacing:15) {
            dockTip("⌥",tr("Выбрать окно","Choose a window"))
            dockTip("⌘",tr("Показать в Finder","Show in Finder"))
            Spacer()
        }
        block {
            HStack {
                Text(tr("Отдельные правила","App overrides")).font(.system(size:13,weight:.semibold))
                Spacer()
                Menu {
                    ForEach([AppDockOptions.Click.cycle,.minimizeOrPreviews,.focusOrPreviews],id:\.self) { choice in
                        Button(choice.title) { model.chooseApplication(.dockClick(choice)) }
                    }
                } label: {
                    Label(tr("Добавить правило","Add rule"),systemImage:"plus")
                }.fixedSize()
            }.padding(.vertical,11)
            if prefs.appDock.clickApps.isEmpty {
                Text(tr("Выберите действие и укажите приложения. Можно также нажать на значок правой кнопкой и выбрать «Щелчок по значку».",
                        "Choose an action and select apps. You can also right-click an app icon and choose Icon Click."))
                    .font(.system(size:12)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,12)
            } else {
                ForEach(prefs.appDock.clickApps,id:\.self) { id in
                    rule()
                    HStack {
                        applicationName(id)
                        Spacer()
                        Picker(tr("Щелчок по значку","Icon click")+" · "+id,
                               selection:Binding(get:{ prefs.appDock.click(for:id) },set:{ prefs.appDock.setClick($0,for:id) })) {
                            ForEach(AppDockOptions.Click.allCases,id:\.self) { choice in
                                Text(choice.title).tag(choice)
                            }
                        }.labelsHidden().frame(width:198)
                        Button { prefs.appDock.setClick(nil,for:id) } label: { Image(systemName:"arrow.uturn.backward") }
                            .help(tr("Вернуть общее правило","Use default action"))
                            .accessibilityLabel(tr("Вернуть общее правило","Use default action")+" · "+id)
                    }.padding(.vertical,9)
                }
            }
        }
        Button { model.page = .dock } label: {
            Label(tr("Настроить превью окон","Window preview settings"),systemImage:"rectangle.on.rectangle")
        }.buttonStyle(.plain).foregroundStyle(p.tint)
    }

    private func dockTip(_ key:String,_ text:String) -> some View {
        HStack(spacing:6) {
            Text(key+tr(" щелчок"," click")).font(.system(size:11,weight:.semibold)).foregroundStyle(p.tint)
                .padding(.horizontal,6).padding(.vertical,3)
                .background(p.tint.opacity(0.12),in:RoundedRectangle(cornerRadius:6))
            Text(text).font(.system(size:12)).foregroundStyle(muted)
        }
    }
}
