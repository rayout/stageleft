import SwiftUI

extension PickerBody {
    @ViewBuilder var surface: some View {
        if opaque || strong {
            p.base
        } else if #available(macOS 26, *), model.options.glass {
            Color.clear.glassEffect(.regular.tint(p.base.opacity(model.options.opacity*0.72)),
                in:RoundedRectangle(cornerRadius:18,style:.continuous))
        } else {
            p.base.opacity(model.options.opacity).background(.ultraThinMaterial)
        }
    }

    func arrow(_ delta:Int) -> some View {
        Button { model.advance(delta) } label: {
            Image(systemName:delta > 0 ? "chevron.right":"chevron.left")
                .font(.system(size:11,weight:.bold)).frame(width:24,height:24)
                .background(p.text.opacity(0.09),in:Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(delta > 0 ? tr("Следующее окно","Next window"):tr("Предыдущее окно","Previous window"))
    }

    // The controls are siblings of the window button. One hover region
    // keeps Peek suspended while passing between the controls.
    func windowControls(_ item:Card) -> some View {
        HStack(spacing:0) {
            if item.canClose {
                windowControl(item,"xmark",tr("Закрыть окно","Close window"),
                    tint:Palette.color(0xFF645E),ink:Palette.color(0x4C0E0A)) { model.close(item.id) }
            }
            if item.actions.canMinimize {
                let restore = item.actions.minimized
                windowControl(item,restore ? "arrow.up":"minus",
                    restore ? tr("Вернуть окно","Restore window"):tr("Свернуть окно","Minimize window"),
                    tint:Palette.color(0xFFBD44),ink:Palette.color(0x513200)) { model.act(item.id,.minimize) }
            }
            if item.actions.canZoom {
                windowControl(item,"arrow.up.left.and.arrow.down.right",tr("Изменить размер окна","Zoom window"),
                    tint:Palette.color(0x39CB59),ink:Palette.color(0x0B3913)) { model.act(item.id,.zoom) }
            }
            if item.actions.canPin {
                let pinned = model.pinned.contains(item.id)
                windowControl(item,pinned ? "pin.fill":"pin",
                    pinned ? tr("Открепить окно","Unpin window"):tr("Закрепить окно в начале","Pin window first"),
                    tint:pinned ? p.tint:p.panel,ink:pinned ? p.ink:p.text) { model.act(item.id,.pin) }
            }
        }
        .contentShape(Rectangle())
        .onHover { model.point(at:item.id,inside:$0,close:true) }
        .onDisappear { model.point(at:item.id,inside:false,close:true) }
    }

    private func windowControl(_ item:Card,_ symbol:String,_ title:String,
                               tint:Color,ink:Color,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol)
                .font(.system(size:10,weight:.bold))
                .foregroundStyle(ink)
                .frame(width:19,height:19)
                .background(tint,in:Circle())
                .overlay(Circle().strokeBorder(.black.opacity(strong ? 0.6:0.18)))
                .shadow(color:.black.opacity(0.26),radius:2,y:1)
                .frame(width:27,height:27)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title + tr(" «\(item.title)»"," “\(item.title)”"))
        .help(title)
    }

    var fan: some View {
        let layout = model.layout
        let indices = layout.visibleRange(selected:model.position,count:model.cards.count)
        let half = CGFloat(max(0,indices.count-1))/2
        let sign: CGFloat = model.edge == .right ? -1:1
        let spread: CGFloat = entered || !moves ? 1:0.15
        return ZStack {
            ForEach(Array(model.cards[indices])) { item in
                let i = model.cards.firstIndex { $0.id == item.id } ?? 0
                let distance = CGFloat(i-indices.lowerBound)-half
                let offset = half > 0 ? distance/half : 0
                let selected = item.id == model.selected
                let curve = moves ? 11*offset*offset - (selected ? 8:4) : 0
                let rotation = Double(offset * (layout.vertical ? sign : 1)) * 4
                tile(item)
                    .rotationEffect(.degrees(!moves || selected ? 0 : rotation))
                    .offset(x:layout.vertical ? -sign*curve : distance*(layout.tile.width+8)*spread,
                            y:layout.vertical ? distance*(layout.tile.height+8)*spread : curve)
                    .zIndex(selected ? 1:0)
            }
        }.animation(moves ? .easeOut(duration:0.14):nil,value:model.selected)
    }

    var stack: some View {
        let total = model.cards.count
        let position = model.position
        let neighbors = total > 2 ? [-1,1,0] : total == 2 ? [1,0] : total == 1 ? [0] : []
        return ZStack {
            ForEach(neighbors,id:\.self) { delta in
                let item = model.cards[(position+delta+total)%max(1,total)]
                tile(item)
                    .scaleEffect(delta == 0 ? 1:0.97)
                    .offset(x:CGFloat(delta)*25,y:delta == 0 ? 9:-12)
                    .shadow(color:.black.opacity(0.14),radius:5,y:2)
                    .id(item.id)
            }
        }.animation(moves ? .easeOut(duration:0.12):nil,value:model.selected)
    }
}
