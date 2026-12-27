import SwiftUI

extension SettingsView {
    private var lastUpdateCheck:String {
        guard let date = updates.lastChecked else {
            return tr("Проверок ещё не было.","No checks yet.")
        }
        let time = date.formatted(Date.FormatStyle(date:.abbreviated,time:.shortened,locale:InterfaceLanguage.locale))
        return tr("Последняя проверка ","Last checked ") + time
    }

    private func whatsNew(_ release:Release) -> some View {
        let notes = updates.notes?.localized
        let title = notes == nil ? tr("Доступна версия \(release.version)","Version \(release.version) available") :
            tr("Что нового в \(release.version)","What’s new in \(release.version)")
        return VStack(alignment:.leading,spacing:12) {
            HStack(spacing:9) {
                Image(systemName:notes == nil ? "arrow.up.circle.fill":"sparkles")
                    .font(.system(size:16,weight:.semibold)).foregroundStyle(p.tint).accessibilityHidden(true)
                Text(title).font(.system(size:16,weight:.semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength:4)
                Link(destination:release.page) {
                    HStack(spacing:5) {
                        Text(tr("На GitHub","View on GitHub"))
                        Image(systemName:"arrow.up.right").font(.system(size:11,weight:.bold)).accessibilityHidden(true)
                    }
                    .font(.system(size:12,weight:.semibold)).foregroundStyle(p.ink)
                    .padding(.horizontal,11).padding(.vertical,6)
                    .background(p.tint,in:RoundedRectangle(cornerRadius:8,style:.continuous))
                }
                .buttonStyle(.plain)
                .help(tr("Открыть выпуск на GitHub и выбрать DMG или ZIP","Open the release on GitHub to choose DMG or ZIP"))
                .accessibilityLabel(tr("Открыть StageLeft \(release.version) на GitHub","View StageLeft \(release.version) on GitHub"))
            }
            if let notes {
                VStack(alignment:.leading,spacing:8) {
                    ForEach(notes.items,id:\.self) { change in
                        HStack(alignment:.top,spacing:10) {
                            Circle().fill(p.tint).frame(width:5,height:5).padding(.top,6).accessibilityHidden(true)
                            Text(verbatim:change).lineSpacing(1.5).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                }.padding(.leading,5)
            } else {
                Text(tr("Описание пока недоступно. Подробности и файлы выпуска есть на GitHub.",
                        "Release notes are unavailable. See GitHub for details and downloads."))
                    .foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            }
        }
        .padding(16).frame(maxWidth:.infinity,alignment:.leading)
        .background(LinearGradient(colors:[p.tint.opacity(0.13),.clear],startPoint:.topLeading,endPoint:.bottomTrailing),
                    in:RoundedRectangle(cornerRadius:15,style:.continuous))
        .background(p.panel,in:RoundedRectangle(cornerRadius:15,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:15,style:.continuous)
            .strokeBorder(contrast == .increased ? p.text : p.tint.opacity(p.dark ? 0.35:0.28)))
    }

    @ViewBuilder var updatesPage:some View {
        if let release = updates.available { whatsNew(release) }
        block {
            row("StageLeft " + updates.installed,lastUpdateCheck,symbol:"shippingbox") {
                Button(action:updates.checkNow) {
                    if updates.status == .checking {
                        HStack(spacing:6) {
                            ProgressView().controlSize(.small)
                            Text(tr("Проверяем…","Checking…"))
                        }
                    } else {
                        Text(tr("Проверить сейчас","Check now"))
                    }
                }.disabled(updates.status == .checking)
            }
            if updates.status == .current || updates.status == .failed {
                rule()
                let failed = updates.status == .failed
                Label(failed ? tr("Не удалось проверить обновления. Попробуйте позже.",
                                  "Couldn’t check for updates. Try again later."):
                               tr("У вас последняя версия.","You’re up to date."),
                      systemImage:failed ? "exclamationmark.triangle":"checkmark.circle")
                    .foregroundStyle(failed ? p.text:p.tint)
                    .fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,13)
            }
        }
        block {
            let label = tr("Проверять автоматически","Check automatically")
            row(label,tr("Раз в сутки, пока StageLeft запущена. О новой версии сообщит точка у значка в строке меню.",
                         "Once a day while StageLeft is running. A dot on the menu bar icon signals a new version."),
                symbol:"clock.arrow.circlepath") {
                toggle(Binding(get:{ updates.automatic },set:updates.setAutomatic),name:label)
            }
        }
        Text(tr("StageLeft запрашивает у GitHub номер версии и описание обновления. GitHub видит IP-адрес. Снимки и названия окон и приложений остаются на Mac. Установка вручную.",
                "StageLeft asks GitHub for the latest version and release notes. GitHub sees your IP address. Previews, window titles and app names stay on your Mac. You install updates manually."))
            .font(.system(size:12)).foregroundStyle(muted).lineSpacing(2)
            .fixedSize(horizontal:false,vertical:true).padding(.horizontal,3)
    }
}
