import AppKit
import SwiftUI

extension SettingsView {
    @ViewBuilder var dockFavorites:some View {
        let bar = prefs.appDock
        let single = bar.individualPins
        let chosen = single.filter { groupSelection.contains($0) }
        block {
            HStack(spacing:10) {
                Button { model.chooseApplication(.pin) } label: {
                    Label(tr("Добавить…","Add…"),systemImage:"plus")
                }
                Button(tr("Добавить из Dock macOS","Add from macOS Dock")) {
                    var updated = prefs.appDock
                    for id in AppDockOptions.systemPins { updated.pin(id) }
                    prefs.appDock = updated
                }
                Spacer(minLength:0)
                if !single.isEmpty {
                    Button(tr("В группу","Group")) {
                        guard chosen.count >= 2 else { return }
                        var updated = prefs.appDock
                        updated.makeGroup(chosen)
                        prefs.appDock = updated
                        groupSelection = []
                        model.requestedGroup = updated.group(for:chosen[0])?.id
                    }.disabled(chosen.count < 2)
                }
            }.padding(.vertical,12)
            if !single.isEmpty {
                rule()
                Text(tr("Отметьте несколько приложений и нажмите «В группу».",
                        "Select two or more apps and click Group."))
                    .font(.system(size:12)).foregroundStyle(muted)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,10)
                ForEach(single,id:\.self) { id in
                    rule()
                    favoriteRow(id,in:nil,items:single)
                }
            } else if bar.groups.isEmpty && bar.folders.isEmpty {
                rule()
                VStack(spacing:8) {
                    Image(systemName:"square.grid.2x2").font(.system(size:27,weight:.medium))
                        .foregroundStyle(p.tint).padding(.bottom,5)
                    Text(tr("Закрепите любимые приложения","Pin your go-to apps"))
                        .font(.system(size:14,weight:.semibold))
                    Text(tr("Перетащите приложение или папку из Finder между значками панели. Для группы зажмите ⌥ и перетащите один значок на другой.",
                            "Drop an app or folder from Finder between Dock icons. To create a group, hold ⌥ and drag one icon onto another."))
                        .font(.system(size:12)).foregroundStyle(muted)
                        .multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                        .frame(maxWidth:355)
                }.frame(maxWidth:.infinity).padding(.vertical,28)
            }
        }
        .onChange(of:single) { groupSelection.formIntersection(single) }
        block {
            row(tr("Папки","Folders"),
                tr("Щелчок открывает сетку файлов. ⌘ и щелчок открывают папку в Finder.",
                   "Click for a grid of files. Command-click to open the folder in Finder."),symbol:"folder") {
                Button(tr("Добавить папку…","Add Folder…")) { model.chooseDockFolders() }
            }
            ForEach(bar.folders) { folder in
                rule()
                HStack(spacing:8) {
                    Image(systemName:"folder.fill").foregroundStyle(p.tint)
                    Text(folder.name).lineLimit(1).truncationMode(.middle).help(folder.url.path)
                    Spacer()
                    Button(tr("Открепить","Unpin")) { prefs.appDock.removeFolder(folder.id) }
                }.padding(.vertical,9)
            }
        }
        if !bar.groups.isEmpty {
            ForEach(bar.groups) { group in
                block {
                    groupHeading(group).id(group.id)
                    ForEach(group.apps,id:\.self) { id in
                        rule()
                        favoriteRow(id,in:group,items:group.apps)
                    }
                }
            }
            Text(tr("Группа объединяет значки для запуска. У приложений с открытыми окнами есть отдельный значок для превью. При разгруппировке все приложения остаются закреплены.",
                    "Groups collect launch shortcuts. Open windows get a separate app icon for previews. Ungrouping keeps every app pinned."))
                .font(.system(size:12)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
        }
        if !bar.hidden.isEmpty {
            block(tr("Убраны с панели","Hidden from Dock")) {
                ForEach(bar.hidden,id:\.self) { id in
                    HStack {
                        applicationName(id)
                        Spacer()
                        Button(tr("Вернуть","Show")) { prefs.appDock.hidden.removeAll { $0 == id } }
                    }.padding(.vertical,9)
                }
            }
        }
    }

    private func groupTitle(_ group:AppDockGroup) -> String {
        if !group.name.isEmpty { return group.name }
        let pairs = group.apps.prefix(2).map { id in
            (id,NSWorkspace.shared.urlForApplication(withBundleIdentifier:id)?.deletingPathExtension().lastPathComponent ?? id)
        }
        return group.title(names:Dictionary(uniqueKeysWithValues:pairs))
    }

    private func groupHeading(_ group:AppDockGroup) -> some View {
        HStack(spacing:8) {
            Image(systemName:"square.grid.2x2.fill").foregroundStyle(p.tint)
            if namingGroup == group.id {
                TextField(tr("Название группы","Group name"),text:$groupName)
                    .focused($groupField,equals:group.id)
                    .onSubmit { finishNaming(group.id) }
                    .onExitCommand { namingGroup = nil }
                Button(tr("Готово","Done")) { finishNaming(group.id) }
            } else {
                Text(groupTitle(group)).font(.system(size:13,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                Button {
                    model.requestedGroup = group.id
                } label: {
                    Image(systemName:"pencil").frame(width:22,height:20)
                }.buttonStyle(.plain).foregroundStyle(muted)
                    .accessibilityLabel(tr("Переименовать группу","Rename group"))
                Spacer(minLength:4)
                let groups = prefs.appDock.groups
                if groups.count > 1,let index = groups.firstIndex(where:{ $0.id == group.id }) {
                    sortButtons(title:groupTitle(group),index:index,total:groups.count) { i in
                        guard prefs.appDock.groups == groups else { return }
                        var next = prefs.appDock
                        let first = AppDockItem.group(groups[index].id),second = AppDockItem.group(groups[i].id)
                        let order = next.favoriteOrder.map { $0 == first ? second:($0 == second ? first:$0) }
                        next.groups.swapAt(index,i)
                        next.saveOrder(order)
                        prefs.appDock = next
                    }
                }
                Button(tr("Разгруппировать","Ungroup")) { prefs.appDock.dissolve(group.id) }
            }
        }.padding(.vertical,11)
    }

    private func finishNaming(_ id:UUID) {
        if let index = prefs.appDock.groups.firstIndex(where:{ $0.id == id }) {
            prefs.appDock.groups[index].name = AppDockGroup.clean(groupName)
        }
        namingGroup = nil
    }

    private func favoriteRow(_ id:String,in group:AppDockGroup?,items:[String]) -> some View {
        HStack(spacing:9) {
            if group == nil {
                Toggle(isOn:Binding(get:{ groupSelection.contains(id) },set:{ include in
                    if include { groupSelection.insert(id) } else { groupSelection.remove(id) }
                })) { Text(tr("Выбрать для группы","Select for grouping")+" · "+id) }
                    .toggleStyle(.checkbox).labelsHidden()
            }
            applicationName(id)
            Spacer(minLength:4)
            if items.count > 1,let index = items.firstIndex(of:id) {
                sortButtons(title:id,index:index,total:items.count) { i in
                    var bar = prefs.appDock
                    if let group,let k = bar.groups.firstIndex(where:{ $0.id == group.id }) {
                        guard bar.groups[k].apps == items else { return }
                        bar.groups[k].apps.swapAt(index,i)
                    } else if group == nil { bar.moveIndividual(id,to:i) }
                    prefs.appDock = bar
                }
            }
            if !prefs.appDock.groups.isEmpty {
                Menu {
                    if group != nil {
                        Button(tr("Вынести на панель","Move out of group")) { prefs.appDock.detach(id) }
                    }
                    ForEach(prefs.appDock.groups.filter { $0.id != group?.id }) { target in
                        Button(tr("В группу «\(groupTitle(target))»","Move to “\(groupTitle(target))”")) {
                            prefs.appDock.add(id,to:target.id)
                        }
                    }
                    Divider()
                    Button(tr("Открепить","Unpin")) { prefs.appDock.unpin(id) }
                } label: { Image(systemName:"ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(tr("Действия","Actions")+" · "+id)
            } else {
                Button(tr("Открепить","Unpin")) { prefs.appDock.unpin(id) }
            }
        }.padding(.vertical,8)
    }

    private func sortButtons(title:String,index:Int,total:Int,move:@escaping (Int)->Void) -> some View {
        HStack(spacing:6) {
            Button { move(index-1) } label: { Image(systemName:"chevron.up") }
                .disabled(index == 0).accessibilityLabel(tr("Выше","Move up")+" · "+title)
            Button { move(index+1) } label: { Image(systemName:"chevron.down") }
                .disabled(index >= total-1).accessibilityLabel(tr("Ниже","Move down")+" · "+title)
        }.controlSize(.small)
    }
}
