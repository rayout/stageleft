import SwiftUI

extension SettingsView {
    @ViewBuilder var exclusions: some View {
        block(tr("Приватность окон","Window privacy")) {
            Text(tr("StageLeft не делает снимки этих приложений. В Dock и при выборе клавишами видны только названия окон или их номера.",
                    "StageLeft never takes snapshots of these apps. The Dock and keyboard pickers show only window titles or numbers."))
                .foregroundStyle(muted).fixedSize(horizontal:false,vertical:true).padding(.vertical,12)
            ForEach(prefs.value.protectedApps,id:\.self) { id in
                rule()
                HStack {
                    applicationName(id)
                    Spacer()
                    let label = tr("Показывать","Show") + " · " + id
                    Picker(label,selection:Binding(get:{ prefs.value.privacy(for:id) },
                                                  set:{ prefs.value.setPrivacy($0,for:id) })) {
                        Text(tr("Только номера","Numbers only")).tag(WindowPrivacy.private)
                        Text(tr("Только названия","Titles only")).tag(WindowPrivacy.titlesOnly)
                        Divider()
                        Text(tr("Убрать ограничение","Remove restriction")).tag(WindowPrivacy.normal)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width:190,alignment:.trailing)
                    .accessibilityLabel(label)
                }.padding(.vertical,10)
            }
            Button { model.chooseApplication(.protect) } label: {
                Label(tr("Скрыть содержимое приложения…","Hide app content…"),systemImage:"eye.slash")
            }.padding(.bottom,12)
        }
        Text(tr("Отметьте, где выключить StageLeft. Если выбраны оба способа, утилита не запрашивает окна и миниатюры этой программы.",
            "Check the features to turn off. When both are checked, StageLeft skips windows and thumbnails for this app."))
            .foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
        block {
            if prefs.value.excluded.isEmpty {
                VStack(spacing:12) {
                    Image(systemName:"app.dashed").font(.system(size:36,weight:.light)).foregroundStyle(muted)
                    Text(tr("Исключений пока нет","No exclusions yet")).fontWeight(.medium)
                }.frame(maxWidth:.infinity).padding(.vertical,46)
            } else {
                HStack {
                    Text(tr("Приложение","Application"))
                    Spacer()
                    Text("Dock").frame(width:60)
                    Text(tr("Клавиатура","Keyboard")).frame(width:95)
                    Color.clear.frame(width:24,height:1)
                }.font(.system(size:12)).foregroundStyle(muted).padding(.vertical,12)
                ForEach(prefs.value.excluded.keys.sorted(),id:\.self) { id in
                    rule()
                    HStack {
                        applicationName(id)
                        Spacer()
                        ForEach(Invocation.allCases,id:\.self) { source in
                            Toggle(source.title,isOn:exclusion(id,source)).labelsHidden().toggleStyle(.checkbox)
                                .frame(width:source == .dock ? 60:95)
                                .accessibilityLabel(source.title+" · "+id)
                        }
                        Button { prefs.value.excluded[id] = nil } label: {
                            Image(systemName:"minus.circle").frame(width:24,height:24).foregroundStyle(muted)
                        }.buttonStyle(.plain).help(tr("Удалить исключение","Remove exclusion"))
                    }.padding(.vertical,10)
                }
            }
        }
        Button { model.chooseApplication(.exclude) } label: {
            Label(tr("Добавить исключение…","Add exclusion…"),systemImage:"plus")
        }
    }

    @ViewBuilder func applicationName(_ id:String) -> some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) {
            Image(nsImage:NSWorkspace.shared.icon(forFile:url.path)).resizable().frame(width:27,height:27)
            Text(url.deletingPathExtension().lastPathComponent).lineLimit(1).help(id)
        } else { Text(id).lineLimit(1).truncationMode(.middle) }
    }

    private func exclusion(_ id:String,_ source:Invocation) -> Binding<Bool> {
        Binding(get:{ prefs.value.excluded[id]?.contains(source) == true },set:{ value in
            var set = prefs.value.excluded[id] ?? []
            if value { set.insert(source) } else { set.remove(source) }
            prefs.value.excluded[id] = set
        })
    }
}
