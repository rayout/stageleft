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
                updates.setAutomatic(false)
                prefs.language = .system
                prefs.value = Options()
            }
        } message: {
            Text(tr("Язык снова будет как в macOS. Исключения и сочетание сбросятся, автоматическая проверка обновлений выключится. Разрешения macOS и запуск при входе сохранятся.",
                "StageLeft will use the macOS language again. Exclusions and the shortcut will be reset. Automatic update checks will stop. macOS permissions and login settings will be kept."))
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
        model.access.availability(for:prefs.value) == .ready
    }
    var statusTitle: String {
        if model.paused { return tr("На паузе","Paused") }
        switch model.access.availability(for:prefs.value) {
        case .disabled: return tr("Выключено","Off")
        case .needsAccess: return tr("Нужен доступ","Check permissions")
        case .partial: return tr("Работает частично","Partly available")
        case .ready: return prefs.value.requestsImages && !model.access.images ? tr("Без миниатюр","Titles only"):tr("Работает","Running")
        }
    }
    var statusColor: Color { model.paused ? muted : ready ? p.tint:.orange }

    var page: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                HStack(alignment:.center) {
                    Text(model.page.title).font(.system(size:25,weight:.bold))
                    Spacer()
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
        }.id(model.page)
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
                    tr("Один снимок каждого доступного окна при включении и запуске StageLeft. Приложения из исключений пропускаются. Кадры хранятся только в памяти до закрытия окна, паузы, блокировки или отзыва доступа.",
                       "Take one snapshot of each available window when enabled and when StageLeft starts. Excluded apps are skipped. Snapshots stay in memory until the window closes, you pause, lock your Mac or revoke access."),
                    symbol:"rectangle.stack") {
                    toggle(Binding(get:{ prefs.value.preloadAtLaunch == true },set:{ prefs.value.preloadAtLaunch = $0 }),
                        name:tr("Подготовить при запуске","Preload at launch"))
                }
                rule()
                row(tr("Запоминать миниатюры","Remember previews"),
                    tr("Один снимок при переходе в окно любой программы, кроме исключений, даже с закрытой панелью. Только в памяти до закрытия окна, паузы, блокировки или отзыва доступа.",
                       "Take one snapshot when you switch to a window, even with the picker closed. Excluded apps are skipped. Snapshots stay in memory until you close the window, pause, lock your Mac or revoke access."),
                    symbol:"clock") {
                    toggle(Binding(get:{ prefs.value.rememberPreviews == true },set:{ prefs.value.rememberPreviews = $0 }),
                        name:tr("Запоминать миниатюры","Remember previews"))
                }
            }
        }
        block {
            row(tr("Вернуть начальные настройки","Restore default settings"),
                tr("Будут сброшены оба способа выбора и исключения.","Resets both ways to switch and all exclusions.")) {
                Button(tr("Сбросить…","Reset…")) { reset = true }
            }
        }
    }
}
