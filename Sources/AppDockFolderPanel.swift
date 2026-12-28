import AppKit
import SwiftUI

struct AppDockFolderPage {
    var files:[URL]
    var more:Bool
    static let limit = 24

    // No directory reads during login, layout or hover. Ask only for
    // siblings of the chosen directory, stopping after the first page.
    static func read(_ url:URL) -> Self? {
        guard AppDockTile.isFolder(url) else { return nil }
        var failed = false
        guard let iterator = FileManager.default.enumerator(at:url,includingPropertiesForKeys:[],
            options:[.skipsSubdirectoryDescendants,.skipsHiddenFiles,.skipsPackageDescendants],
            errorHandler:{ _,_ in failed = true;return false }) else { return nil }
        var files = [URL]()
        while let child = iterator.nextObject() as? URL {
            files.append(child)
            if files.count > limit { break }
        }
        guard !failed else { return nil }
        let visible = files.prefix(limit).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return Self(files:visible,more:files.count > limit)
    }
}

final class AppDockDirectory:ObservableObject {
    let folder:AppDockFolder
    @Published private(set) var page:AppDockFolderPage?
    @Published private(set) var unavailable = false
    private(set) var icons = [URL:NSImage]()
    init(_ folder:AppDockFolder) { self.folder = folder }
    func load() {
        let url = folder.url
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result = AppDockFolderPage.read(url)
            var icons = [URL:NSImage]()
            for url in result?.files ?? [] {
                guard self != nil else { return }
                icons[url] = NSWorkspace.shared.icon(forFile:url.path)
            }
            let images = icons
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let result {
                    self.icons = images
                    self.page = result
                } else {
                    self.unavailable = true
                    Diagnostics.current?.record(.folderMissing)
                }
            }
        }
    }
}

struct AppDockFolderGrid:View {
    @ObservedObject var directory:AppDockDirectory
    let palette:Palette
    let choose:(URL)->Void
    @ViewState private var hovered:URL?
    var body:some View {
        VStack(spacing:10) {
            HStack(spacing:8) {
                Image(systemName:"folder.fill").foregroundStyle(palette.tint)
                Text(directory.folder.name).font(.system(size:14,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:2)
                Button(directory.page?.more == true ? tr("Все в Finder","Show all in Finder"):tr("В Finder","Open in Finder")) {
                    choose(directory.folder.url)
                }.foregroundStyle(palette.tint).fontWeight(.medium)
            }.padding(.horizontal,6)
            if let page = directory.page,!page.files.isEmpty {
                ScrollView {
                    LazyVGrid(columns:Array(repeating:GridItem(.fixed(89),spacing:3),count:4),spacing:4) {
                        ForEach(page.files,id:\.self) { url in
                            Button { choose(url) } label: {
                                VStack(spacing:4) {
                                    Image(nsImage:directory.icons[url] ?? Brand.icon)
                                        .resizable().interpolation(.high).frame(width:42,height:42)
                                    Text(url.lastPathComponent).font(.system(size:11,weight:.medium))
                                        .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
                                }.padding(.horizontal,4).frame(width:89,height:86)
                                    .background(hovered == url ? palette.tint.opacity(0.13):.clear,
                                                in:RoundedRectangle(cornerRadius:13,style:.continuous))
                                    .contentShape(Rectangle())
                            }.help(url.lastPathComponent)
                            .onHover { inside in
                                if inside { hovered = url }
                                else if hovered == url { hovered = nil }
                            }
                        }
                    }
                }.frame(height:CGFloat(min(4,(page.files.count+3)/4)*90))
            } else if directory.unavailable || directory.page != nil {
                Text(directory.unavailable ? tr("Папка недоступна","Folder unavailable"):tr("Папка пуста","Folder is empty"))
                    .foregroundStyle(palette.muted).frame(height:72)
            } else { ProgressView().controlSize(.small).frame(height:72) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.text).frame(width:372).padding(12)
        .background(palette.base)
    }
}
