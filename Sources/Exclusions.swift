import SwiftUI

extension SettingsView {
    @ViewBuilder var exclusions: some View {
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
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) {
                            Image(nsImage:NSWorkspace.shared.icon(forFile:url.path)).resizable().frame(width:27,height:27)
                            Text(url.deletingPathExtension().lastPathComponent).lineLimit(1).help(id)
                        } else { Text(id).lineLimit(1).truncationMode(.middle) }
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
        Button { model.chooseApplication(true) } label: {
            Label(tr("Добавить приложение…","Add app…"),systemImage:"plus")
        }
    }

    private func exclusion(_ id:String,_ source:Invocation) -> Binding<Bool> {
        Binding(get:{ prefs.value.excluded[id]?.contains(source) == true },set:{ value in
            var set = prefs.value.excluded[id] ?? []
            if value { set.insert(source) } else { set.remove(source) }
            prefs.value.excluded[id] = set
        })
    }
}
