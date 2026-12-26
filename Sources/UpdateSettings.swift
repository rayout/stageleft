import SwiftUI

extension SettingsView {
    private var lastUpdateCheck:String {
        guard let date = updates.lastChecked else {
            return tr("Проверок ещё не было.","No checks yet.")
        }
        let time = date.formatted(Date.FormatStyle(date:.abbreviated,time:.shortened,locale:InterfaceLanguage.locale))
        return tr("Последняя проверка ","Last checked ") + time
    }

    @ViewBuilder var updatesPage:some View {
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
            if let release = updates.available {
                rule()
                row(tr("Доступна версия \(release.version)","Version \(release.version) is available"),
                    tr("Скачайте DMG или ZIP со страницы выпуска.","Download the DMG or ZIP from the release page."),
                    symbol:"arrow.up.circle.fill") {
                    Link(destination:release.page) {
                        HStack(spacing:5) {
                            Text(tr("Открыть на GitHub","View on GitHub"))
                            Image(systemName:"arrow.up.right").accessibilityHidden(true)
                        }
                    }.buttonStyle(.borderedProminent)
                }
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
        Text(tr("StageLeft запрашивает у GitHub номер последней стабильной версии. GitHub видит IP-адрес. Снимки, названия окон и список приложений остаются на Mac. Загрузка и установка вручную.",
                "StageLeft asks GitHub for the latest stable release. GitHub sees your IP address. Previews, window titles and app names stay on your Mac. You download and install updates yourself."))
            .font(.system(size:12)).foregroundStyle(muted).lineSpacing(2)
            .fixedSize(horizontal:false,vertical:true).padding(.horizontal,3)
    }
}
