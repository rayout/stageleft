import SwiftUI
import AppKit

// The preferences preview uses exactly the same picker view as a live session.
enum Demo {
    static let art = (0..<3).map(illustration)

    static func fill(_ model:PickerState, options:Options, source:Invocation, count:Int = 3,
                     area:CGSize = CGSize(width:1120,height:840), edge:Edge? = nil) {
        let profile = source == .dock ? options.dock : options.keyboard
        let titles = [tr("Проекты","Projects"),tr("Горы","Mountains"),tr("Заметки","Notes")]
        let previous = model.position
        model.name = "Finder"
        model.icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.finder").map {
            NSWorkspace.shared.icon(forFile:$0.path)
        }
        model.profile = profile.resolved(for:count)
        model.options = options
        model.edge = edge ?? (source == .dock ? .bottom:nil)
        model.layout = PickerLayout(profile:profile,count:count,available:area,edge:model.edge)
        let active = model.cards.isEmpty ? 1:previous
        model.hover = nil
        model.cards = (0..<count).map { i in
            let label = titles[i%3] + (i < 3 ? "" : " \(i+1)")
            return Card(id:WindowID(pid:0,token:UInt64(i+1)),title:label,
                        status:i == 2 ? tr("Свёрнуто","Minimized"):"",current:i == 0,canClose:true,image:art[i%3])
        }
        model.selected = model.cards[min(active,count-1)].id
        model.advance = { [weak model] delta in
            guard let model, !model.cards.isEmpty else { return }
            let n = model.cards.count
            model.selected = model.cards[(model.position+delta+n)%n].id
        }
        model.click = { [weak model] id in model?.selected = id }
        model.close = { [weak model] id in
            guard let model, let index = model.cards.firstIndex(where:{ $0.id == id }) else { return }
            model.hover = nil
            model.cards.remove(at:index)
            if model.selected == id { model.selected = model.cards.first?.id }
            model.profile = profile.resolved(for:model.cards.count)
            model.layout = PickerLayout(profile:profile,count:model.cards.count,available:area,edge:model.edge)
        }
    }

    private static func illustration(_ type:Int) -> NSImage {
        NSImage(size:NSSize(width:480,height:290),flipped:false) { rect in
            func box(_ color:UInt32,_ x:Int,_ y:Int,_ w:Int,_ h:Int,_ radius:Int = 0) {
                Brand.color(color).setFill()
                NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:CGFloat(radius),yRadius:CGFloat(radius)).fill()
            }
            func mountain(_ color:UInt32,_ points:[(Int,Int)]) {
                let path = NSBezierPath()
                path.move(to:.zero)
                for point in points { path.line(to:CGPoint(x:point.0,y:point.1)) }
                path.line(to:CGPoint(x:480,y:0))
                path.close()
                Brand.color(color).setFill()
                path.fill()
            }
            if type == 1 {
                NSGradient(colors:[Brand.color(0xFFA46F),Brand.color(0xDB8FB1),Brand.color(0x665281)])?.draw(in:rect, angle:90)
                Brand.color(0xFFEAC3).setFill()
                NSBezierPath(ovalIn:CGRect(x:289,y:107,width:120,height:120)).fill()
                mountain(0xA85875,[(0,110),(75,174),(138,121),(167,145),(244,106),(288,128),(393,86),(480,172)])
                mountain(0x493450,[(0,160),(63,134),(165,68),(203,92),(262,68),(346,104),(399,86),(480,137)])
                mountain(0x211F38,[(0,62),(68,95),(208,35),(329,60),(480,38)])
                return true
            }
            let light = type == 0
            let accent:UInt32 = light ? 0x54B3F9:0xFFCD60
            box(light ? 0xFAFAFE:0x292831,0,0,480,290)
            box(light ? 0xDDE2EE:0x363542,0,0,124,290)
            for i in 0..<6 {
                if i == 1 { box(light ? 0xBBC7E5:0x545365,9,180,106,28,8) }
                box(accent,17,220-i*32,13,12,4)
                box(light ? 0x8B94AD:0x9693A5,37,223-i*32,i%3 == 2 ? 40:63,6,3)
            }
            for (i,color) in [0xFF6560,0xF9BA4C,0x64C865].enumerated() {
                box(UInt32(color),15+i*19,258,12,12,6)
            }
            if light {
                for i in 0..<6 {
                    let x = 151+(i%3)*104, y = 159-(i/3)*116
                    box(0x72C8FF,x,y+34,34,22,6)
                    box(0x81CFFF,x,y,70,49,6)
                    box(0x51A8F5,x,y,70,39,6)
                    box(0xA8AFC4,x+8,y-18,54,7,3)
                }
            } else {
                box(accent,155,234,138,20,5)
                for (i,width) in [243,272,151,0,165,227,201,138].enumerated() where width > 0 {
                    if i >= 4 { box(accent,154,197-i*22,10,10,5) }
                    box(i > 1 ? 0x898798:0xD4D3D7,i < 3 ? 154:178,198-i*22,width,8,4)
                }
            }
            return true
        }
    }
}

struct LiveExample: View {
    let source: Invocation
    let options: Options
    @StateObject private var model = PickerState()
    @ViewState private var cycle = 0
    @ViewState private var shown = true
    @ViewState private var sampleCount = 3
    var profile: Profile { source == .dock ? options.dock:options.keyboard }

    private func fill() {
        Demo.fill(model,options:options,source:source,count:profile.style == .auto ? sampleCount:3)
    }

    var body: some View {
        VStack(spacing:8) {
            GeometryReader { bounds in
                let factor = min((bounds.size.width-28)/max(1,model.size.width),
                    (bounds.size.height-20)/max(1,model.size.height),0.63+CGFloat(model.profile.size)*0.12)
                ZStack {
                    LinearGradient(colors:[Palette.color(0x4C4168),Palette.color(0xB18499),Palette.color(0xF0AD78)],
                        startPoint:.topLeading,endPoint:.bottomTrailing)
                    Canvas { context,size in
                        let w = size.width, h = size.height
                        for layer in 0...2 {
                            var path = Path()
                            let t = CGFloat(layer)*0.16
                            path.move(to:CGPoint(x:0,y:h*(0.37+t)))
                            path.addCurve(to:CGPoint(x:w,y:h*(0.12+t)),control1:CGPoint(x:w*0.50,y:h*(1.55-t)),
                                control2:CGPoint(x:w*0.68,y:h*(0.18+t)))
                            path.addLine(to:CGPoint(x:w,y:h))
                            path.addLine(to:CGPoint(x:0,y:h))
                            path.closeSubpath()
                            context.fill(path,with:.color(Palette.color([0x66527E,0x493C65,0x272740][layer]).opacity(0.82)))
                        }
                    }
                    if shown, !model.cards.isEmpty {
                        PickerBody(model:model)
                            .id(cycle)
                            .shadow(color:.black.opacity(0.22),radius:12,y:6)
                            .scaleEffect(max(0.01,factor))
                            .frame(width:bounds.size.width,height:bounds.size.height)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius:15,style:.continuous))
            }
            .frame(height:202)
            HStack {
                Text(tr("Пример на вымышленных окнах","Preview with sample windows"))
                    .font(.system(size:11)).foregroundStyle(.primary.opacity(0.78))
                if profile.style == .auto {
                    let label = tr("Окон в примере","Sample window count")
                    Picker(label,selection:$sampleCount) {
                        ForEach([3,6,12,17],id:\.self) { Text(String($0)).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).controlSize(.small).frame(width:148)
                        .accessibilityLabel(label)
                }
                Spacer()
                Button {
                    cycle += 1
                    let token = cycle
                    shown = false
                    fill()
                    DispatchQueue.main.asyncAfter(deadline:.now()+profile.delay/1000) {
                        if token == cycle { shown = true }
                    }
                } label: { Label(tr("Повторить","Replay"),systemImage:"arrow.clockwise") }
                .buttonStyle(.plain)
                .font(.system(size:12,weight:.medium))
            }.padding(.horizontal,2)
        }
        .onChange(of:options,initial:true) { fill() }
        .onChange(of:source) { fill() }
        .onChange(of:sampleCount) { fill() }
    }
}
