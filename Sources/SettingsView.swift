import AppKit
import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var prefs: Preferences
    @ObservedObject var updates: UpdateChecker
    @Environment(\.colorScheme) var scheme
    @Environment(\.colorSchemeContrast) var contrast
    @ViewState var reset = false
    @ViewState var sampleSource = Invocation.dock
    @ViewState var dockTimings = false
    @ViewState var groupSelection = Set<String>()
    @ViewState var namingGroup:UUID?
    @ViewState var groupName = ""
    @FocusState var groupField:UUID?
    var p: Palette { Palette(dark:prefs.value.theme == .system ? scheme == .dark : prefs.value.theme == .dark,accent:prefs.value.accent) }
    var muted: Color { contrast == .increased ? p.text : p.muted }
    var border: Color { p.text.opacity(contrast == .increased ? 0.4:0.09) }

    init(model:SettingsModel,prefs:Preferences) {
        self.model = model
        self.prefs = prefs
        self.updates = model.updates
    }

    var body: some View {
        Group {
            if prefs.value.onboarded {
                HStack(spacing:0) {
                    sidebar
                    Rectangle().fill(border).frame(width:1)
                    page
                }
            } else { welcome }
        }
        .id(InterfaceLanguage.current)
        .environment(\.locale,InterfaceLanguage.locale)
        .background(p.base)
        .foregroundStyle(p.text)
        .font(.system(size:13))
        .tint(p.tint)
        .environment(\.colorScheme,prefs.value.theme == .system ? scheme : prefs.value.theme == .dark ? .dark:.light)
        .onChange(of:model.page) {
            model.stopRecording()
            model.acknowledgeUpdateIfVisible()
        }
        .onChange(of:updates.unread) { model.acknowledgeUpdateIfVisible() }
        .alert(tr("Сбросить настройки StageLeft?","Reset StageLeft settings?"),isPresented:$reset) {
            Button(tr("Отмена","Cancel"),role:.cancel) {}
            Button(tr("Сбросить","Reset"),role:.destructive) {
                model.page = .general
                model.dockSection = .general
                groupSelection = []
                namingGroup = nil
                updates.setAutomatic(false)
                prefs.language = .system
                prefs.appDock = AppDockOptions()
                prefs.value = Options()
            }
        } message: {
            Text(tr("Язык снова будет как в macOS. Настройки панели, закрепления, исключения, правила приватности и сочетание сбросятся. Разрешения macOS и запуск при входе сохранятся.",
                "StageLeft will use the macOS language again. The Dock, pinned apps, exclusions, privacy rules and shortcut will be reset. macOS permissions and login settings will be kept."))
        }
    }

    var brand: some View {
        HStack(spacing:10) {
            Image(nsImage:Brand.icon).resizable().frame(width:43,height:43)
            VStack(alignment:.leading,spacing:4) {
                Text("StageLeft").font(.system(size:20,weight:.bold,design:.rounded))
                Text(updates.installed.isEmpty ? "Preview":updates.installed + "  ·  Preview")
                    .font(.system(size:11,weight:.medium)).foregroundStyle(muted)
            }
        }
    }

    var sidebar: some View {
        VStack(alignment:.leading,spacing:4) {
            brand.padding(.leading,4).padding(.bottom,21)
            ForEach(SectionID.allCases) { section in
                let selected = section == model.page
                Button { model.page = section } label: {
                    HStack(spacing:11) {
                        Image(systemName:section.symbol).frame(width:19)
                        Text(section.title).fontWeight(selected ? .semibold:.regular)
                        Spacer(minLength:0)
                        if section == .updates && updates.unread {
                            Circle().fill(p.tint).frame(width:7,height:7).accessibilityHidden(true)
                        }
                    }
                    .foregroundStyle(selected ? p.tint:p.text)
                    .padding(.horizontal,12)
                    .frame(height:37)
                    .background(selected ? p.tint.opacity(0.13):.clear,in:RoundedRectangle(cornerRadius:10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected:[])
                .accessibilityValue(section == .updates && updates.unread ? tr("Доступна новая версия","Update available"):"")
            }
            Spacer(minLength:30)
            HStack(spacing:8) {
                Circle().fill(statusColor).frame(width:7,height:7)
                Text(statusTitle).font(.system(size:12,weight:.medium)).lineLimit(2)
                Spacer(minLength:2)
                Button { model.togglePause() } label: {
                    Image(systemName:model.paused ? "play.fill":"pause.fill")
                        .font(.system(size:10,weight:.bold)).frame(width:25,height:25)
                        .background(p.text.opacity(0.07),in:Circle())
                }
                .buttonStyle(.plain).help(model.paused ? tr("Возобновить","Resume"):tr("Приостановить","Pause"))
            }.padding(.horizontal,10)
        }
        .padding(.horizontal,13).padding(.top,46).padding(.bottom,18)
        .frame(width:202)
        .background(p.panel.opacity(0.68))
    }

    var ready: Bool {
        let state = model.access.availability(for:prefs.value)
        return state == .ready || (state == .disabled && prefs.appDock.enabled)
    }
    var statusTitle: String {
        if model.paused { return tr("На паузе","Paused") }
        switch model.access.availability(for:prefs.value) {
        case .disabled: return prefs.appDock.enabled ? tr("Панель включена","App Dock enabled"):tr("Выключено","Off")
        case .needsAccess: return tr("Нужен доступ","Check permissions")
        case .partial: return tr("Работает частично","Partly available")
        case .ready: return prefs.value.requestsImages && !model.access.images ? tr("Без миниатюр","Titles only"):tr("Работает","Running")
        }
    }
    var statusColor: Color { model.paused ? muted : ready ? p.tint:.orange }

    @ViewBuilder var page: some View {
        if model.page == .appDock && model.dockSection == .apps {
            ScrollViewReader { reader in
                pageContent.onChange(of:model.requestedGroup,initial:true) {
                    guard let key = model.requestedGroup else { return }
                    model.requestedGroup = nil
                    guard let group = prefs.appDock.groups.first(where:{ $0.id == key }) else { return }
                    namingGroup = key
                    groupName = group.name
                    // The field only exists once the new group has been laid out.
                    DispatchQueue.main.async {
                        guard namingGroup == key,model.page == .appDock,model.dockSection == .apps else { return }
                        reader.scrollTo(key,anchor:.center)
                        groupField = key
                    }
                }
            }
        } else { pageContent }
    }

    private var pageContent: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                HStack(alignment:.center) {
                    Text(model.page.title).font(.system(size:25,weight:.bold))
                    Spacer()
                    if model.page == .appDock {
                        HStack(spacing:9) {
                            Text(prefs.appDock.enabled ? tr("Включена","Enabled"):tr("Выключена","Disabled"))
                                .font(.system(size:12,weight:.medium)).foregroundStyle(muted)
                            toggle($prefs.appDock.enabled,name:tr("Панель StageLeft","StageLeft Dock"))
                        }
                    }
                    if model.page == .appearance {
                        Picker("",selection:$sampleSource) {
                            ForEach(Invocation.allCases,id:\.self) { Text($0.title).tag($0) }
                        }.labelsHidden().pickerStyle(.segmented).frame(width:210)
                    }
                }
                if !model.message.isEmpty {
                    Label(model.message,systemImage:"exclamationmark.triangle")
                        .font(.system(size:12,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                        .padding(10).frame(maxWidth:.infinity,alignment:.leading)
                        .background(.orange.opacity(0.12),in:RoundedRectangle(cornerRadius:9))
                }
                switch model.page {
                case .general: general
                case .appDock: appDockPage
                case .dock: profile(.dock,$prefs.value.dock)
                case .keyboard: profile(.keyboard,$prefs.value.keyboard)
                case .appearance: appearance
                case .exclusions: exclusions
                case .updates: updatesPage
                }
            }
            .padding(.horizontal,28)
            .padding(.top,41)
            .padding(.bottom,26)
        }.id(model.page == .appDock ? "appDock-"+model.dockSection.rawValue:model.page.rawValue)
    }

    @ViewBuilder func block<Content:View>(_ title:String = "", @ViewBuilder content:()->Content) -> some View {
        VStack(alignment:.leading,spacing:8) {
            if !title.isEmpty { Text(title).font(.system(size:13,weight:.semibold)).padding(.leading,2) }
            VStack(alignment:.leading,spacing:0) { content() }
                .padding(.horizontal,15)
                .background(p.panel,in:RoundedRectangle(cornerRadius:13,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:13,style:.continuous).strokeBorder(border))
        }
    }

    func row<Content:View>(_ title:String,_ detail:String = "",symbol:String? = nil,
                          @ViewBuilder content:()->Content) -> some View {
        HStack(spacing:12) {
            if let symbol { Image(systemName:symbol).font(.system(size:15)).foregroundStyle(p.tint).frame(width:20) }
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.system(size:13,weight:.medium))
                if !detail.isEmpty {
                    Text(detail).font(.system(size:12)).foregroundStyle(muted)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }.layoutPriority(1)
            Spacer(minLength:4)
            content().fixedSize()
        }.padding(.vertical,12).frame(minHeight:49)
    }

    func toggle(_ enabled:Binding<Bool>,name:String) -> some View {
        Toggle(name,isOn:enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
            .accessibilityLabel(name)
    }

    func rule() -> some View { Rectangle().fill(border).frame(height:1) }

    @ViewBuilder var general: some View {
        block {
            let language = tr("Язык","Language")
            row(language,symbol:"globe") {
                Picker(language,selection:$prefs.language) {
                    ForEach(InterfaceLanguage.allCases,id:\.self) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .labelsHidden().pickerStyle(.menu).frame(width:184,alignment:.trailing)
            }
            rule()
            row(tr("Запускать при входе","Open at login"),
                tr("Значок StageLeft появится в строке меню.","StageLeft appears in the menu bar."),symbol:"power") {
                if model.login == .requiresApproval {
                    Button(tr("Разрешить в macOS","Open Login Items")) { SMAppService.openSystemSettingsLoginItems() }
                } else {
                    toggle(Binding(get:{ model.login == .enabled },set:model.setLogin),name:tr("Запуск при входе","Launch at login"))
                }
            }
        }
        permissions
        if prefs.value.requestsImages && (PreviewCapture.supported || prefs.value.rememberPreviews == true || prefs.value.preloadAtLaunch == true) {
            block {
                row(tr("Подготовить при запуске","Preload at launch"),
                    tr("При включении этой настройки и запуске StageLeft делает по одному снимку каждого доступного окна.",
                       "Take one snapshot of each available window when you enable this setting and when StageLeft starts."),
                    symbol:"rectangle.stack") {
                    toggle(Binding(get:{ prefs.value.preloadAtLaunch == true },set:{ prefs.value.preloadAtLaunch = $0 }),
                        name:tr("Подготовить при запуске","Preload at launch"))
                }
                rule()
                row(tr("Запоминать миниатюры","Remember previews"),
                    tr("Один снимок при переходе в окно, даже когда панель выбора закрыта.",
                       "Take one snapshot when you switch to a window, even with the picker closed."),
                    symbol:"clock") {
                    toggle(Binding(get:{ prefs.value.rememberPreviews == true },set:{ prefs.value.rememberPreviews = $0 }),
                        name:tr("Запоминать миниатюры","Remember previews"))
                }
                if prefs.value.rememberPreviews == true {
                    rule()
                    let refresh = tr("Обновлять при уходе из окна","Refresh when leaving a window")
                    row(refresh,tr("При смене окна StageLeft попробует сделать ещё один снимок предыдущего окна. Если это невозможно, останется прежняя миниатюра.",
                                   "When you switch windows, StageLeft tries to take one more snapshot of the previous window. If unavailable, it keeps the earlier preview."),
                        symbol:"arrow.triangle.2.circlepath") {
                        toggle(Binding(get:{ prefs.value.refreshOnLeave == true },set:{ prefs.value.refreshOnLeave = $0 }),
                            name:refresh)
                    }
                }
                rule()
                Text(tr("StageLeft пропускает исключённые приложения и приложения с правилами приватности. Снимки хранятся только в памяти до закрытия окна, паузы, блокировки Mac или отзыва доступа.",
                        "StageLeft skips excluded apps and apps with privacy rules. Snapshots stay in memory only, until you close the window, pause StageLeft, lock your Mac or revoke access."))
                    .font(.system(size:12)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                    .padding(.vertical,12)
            }
        }
        block {
            row(tr("Значок в строке меню","Menu bar icon"),
                model.menuIssue == .menuHidden ?
                    tr("Значок скрыт. Проверьте раздел «Строка меню» в настройках macOS.",
                       "The icon is hidden. Check Menu Bar in System Settings.") :
                    tr("Если значок пропал, создайте его заново. Повторный запуск StageLeft из Finder открывает настройки.",
                       "Recreate a missing icon. Open StageLeft again from Finder to reach Settings."),
                symbol:"menubar.rectangle") {
                Button(tr("Вернуть значок","Restore Icon")) { model.restoreMenu() }
            }
            rule()
            row(tr("Диагностика","Diagnostics"),
                tr("Только на этом Mac. Без снимков, имён окон и путей к файлам. Отправки нет.",
                   "On this Mac only. No screenshots, window titles or paths. Nothing is sent."),
                symbol:"waveform.path.ecg") {
                HStack(spacing:6) {
                    copyDiagnosticsButton
                    Button { Diagnostics.current?.showInFinder() } label: { Image(systemName:"folder") }
                        .help(tr("Показать журнал в Finder","Show log in Finder"))
                        .accessibilityLabel(tr("Показать журнал в Finder","Show log in Finder"))
                }
            }
            rule()
            row(tr("Вернуть начальные настройки","Restore default settings"),
                tr("Сбросятся панель, закрепления, переключение окон, исключения и правила приватности.",
                   "Resets the StageLeft Dock, pins, window switching, exclusions and privacy rules.")) {
                Button(tr("Сбросить…","Reset…")) { reset = true }
            }
        }
    }

    var copyDiagnosticsButton:some View {
        Button(model.copiedDiagnostics ? tr("Скопировано","Copied"):tr("Скопировать","Copy")) {
            model.copyDiagnostics()
        }.accessibilityLabel(tr("Скопировать диагностику","Copy diagnostics"))
    }
}
