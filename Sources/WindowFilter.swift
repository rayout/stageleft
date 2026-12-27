import AppKit
import SwiftUI

// Only the titles already visible in this picker are searchable. Keep the
// selection by identity so closing a result cannot redirect Return to a sibling.
struct WindowFilter {
    private var query = ""
    private(set) var chosen:WindowID?

    init(_ cards:[Card],selected:WindowID?) {
        chosen = selected
        update("",in:cards)
    }

    func results(in cards:[Card]) -> [Card] {
        query.isEmpty ? cards : cards.filter { $0.title.localizedStandardContains(query) }
    }

    func target(in cards:[Card]) -> WindowID? {
        results(in:cards).first { $0.enabled && $0.id == chosen }?.id
    }

    mutating func update(_ text:String,in cards:[Card]) {
        query = text.trimmingCharacters(in:.whitespacesAndNewlines)
        let matches = results(in:cards)
        if !matches.contains(where:{ $0.id == chosen && $0.enabled }) {
            chosen = matches.first(where:\.enabled)?.id
        }
    }

    mutating func step(_ delta:Int,in cards:[Card]) {
        var selection = Selection(results(in:cards).filter(\.enabled).map(\.id),current:chosen)
        selection.step(delta)
        chosen = selection.chosen
    }
}

extension PickerState {
    var canFilterWindows:Bool {
        let requested = edge == nil ? options.keyboard:options.dock
        // The settings example uses PID zero and cannot take keyboard focus.
        return requested.style == .auto && style == .list && !fileDrag &&
            requested.resolved(for:cards.count).style == .list && cards.first?.id.pid != 0
    }

    func startWindowFilter() {
        guard canFilterWindows, windowFilter == nil else { return }
        windowFilter = WindowFilter(cards,selected:selected)
        beginFiltering()
    }
}

extension PickerBody {
    @ViewBuilder var windowFilterButton: some View {
        if model.canFilterWindows {
            Button(action:model.startWindowFilter) {
                Image(systemName:"magnifyingglass").frame(width:24,height:24)
                    .background(p.text.opacity(0.09),in:Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Найти окно в списке","Search this window list"))
            .help(tr("Найти окно в списке","Search this window list"))
        }
    }

    var filterHeader: some View {
        HStack(spacing:8) {
            WindowSearchField(model:model)
            if model.size.width >= 300 {
                Text("\(model.windowFilter?.results(in:model.cards).count ?? 0) / \(model.cards.count)")
                    .font(.system(size:12,weight:.medium).monospacedDigit()).foregroundStyle(p.muted)
            }
            Button(tr("Отмена","Cancel"),action:model.cancelFiltering).buttonStyle(.plain).foregroundStyle(p.tint)
        }.padding(.horizontal,6).frame(height:28)
    }

    @ViewBuilder var filteredContent: some View {
        let matches = model.windowFilter?.results(in:model.cards) ?? []
        if matches.isEmpty {
            Text(tr("Нет подходящих окон","No matching windows")).foregroundStyle(p.muted)
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing:4) {
                        ForEach(matches) { item in listRow(item).id(item.id) }
                    }
                }
                .onChange(of:model.highlighted,initial:true) {
                    if let id = model.highlighted { reader.scrollTo(id,anchor:.center) }
                }
            }
        }
    }
}

// An explicit click gives this field local keyboard focus. Keep the panel
// nonactivating and never read characters in the global shortcut filter.
private struct WindowSearchField: NSViewRepresentable {
    let model: PickerState

    func makeNSView(context:Context) -> Field {
        let field = Field(frame:.zero)
        field.model = model
        field.delegate = field
        field.maximumRecents = 0
        field.searchMenuTemplate = nil
        field.recentsAutosaveName = nil
        field.isAutomaticTextCompletionEnabled = false
        field.placeholderString = tr("Найти окно","Search windows")
        field.setAccessibilityLabel(field.placeholderString)
        return field
    }

    func updateNSView(_ field:Field,context:Context) {}

    static func dismantleNSView(_ field:Field,coordinator:()) {
        field.model = nil
        field.delegate = nil
        field.abortEditing()
        field.stringValue = ""
    }

    final class Field: NSSearchField, NSSearchFieldDelegate {
        weak var model:PickerState?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self,name:NSWindow.didResignKeyNotification,object:nil)
            guard let window = window as? PassivePanel else { return }
            center.addObserver(self,selector:#selector(resigned(_:)),name:NSWindow.didResignKeyNotification,object:window)
            DispatchQueue.main.async { [weak self,weak window] in
                guard let self,let window,self.window === window,window.isVisible,
                      self.model?.windowFilter != nil else { return }
                window.makeKey()
                if !window.isKeyWindow || !window.makeFirstResponder(self) { self.model?.cancelFiltering() }
            }
        }

        @objc private func resigned(_ notification:Notification) {
            guard let model, model.windowFilter != nil else { return }
            model.cancelFiltering()
        }

        func controlTextDidChange(_ notification:Notification) {
            guard let model else { return }
            model.windowFilter?.update(stringValue,in:model.cards)
        }

        func control(_ control:NSControl,textView:NSTextView,doCommandBy command:Selector) -> Bool {
            guard let model,model.windowFilter != nil,!textView.hasMarkedText() else { return false }
            switch command {
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)):
                model.windowFilter?.step(1,in:model.cards)
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)):
                model.windowFilter?.step(-1,in:model.cards)
            case #selector(NSResponder.insertNewline(_:)):
                if let id = model.windowFilter?.target(in:model.cards) { model.click(id) }
            case #selector(NSResponder.cancelOperation(_:)):
                model.cancelFiltering()
            default: return false
            }
            return true
        }
    }
}
