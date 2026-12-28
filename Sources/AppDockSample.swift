import SwiftUI
import AppKit

// The sample uses the same AppKit controls, but only changes sample state.
// It cannot launch apps, change the user's pins or enumerate real windows.
private struct DockSampleStrip:NSViewRepresentable {
    let layout:AppDockLayout
    let options:Options
    @Binding var caption:String
    static let apps = ["com.apple.finder","com.apple.Safari","com.apple.mail","com.apple.Notes","com.apple.Preview"]
    static let samples:[String:AppDockIcon] = {
        var result = [String:AppDockIcon]()
        for (i,id) in apps.enumerated() {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) {
                result[id] = AppDockIcon(name:FileManager.default.displayName(atPath:url.path),
                    image:NSWorkspace.shared.icon(forFile:url.path),running:i != 2,active:i == 1,count:[2,3,0,1,1][i])
            }
        }
        return result
    }()

    func makeNSView(context:Context) -> AppDockStrip {
        let strip = AppDockStrip(layout:layout,style:options,icons:Self.samples,sample:true)
        strip.hover = { [weak strip] item in
            caption = item.flatMap { strip?.tiles[$0]?.icon.name } ?? ""
        }
        strip.activate = { [weak strip] item,_ in
            guard let strip,let id = item.identifier else { return }
            for (key,tile) in strip.tiles where key.identifier != nil {
                var icon = tile.icon
                icon.active = key.identifier == id
                if icon.active {
                    icon.running = true
                    icon.count = max(1,icon.count ?? 0)
                }
                tile.update(icon)
            }
        }
        return strip
    }
    func updateNSView(_ view:AppDockStrip,context:Context) {}
}

struct AppDockSample:View {
    let config:AppDockOptions
    let options:Options
    let palette:Palette
    let placement:Bool
    @ViewState private var caption = ""
    private var vertical:Bool { placement && config.edge != .bottom }

    private var signature:String {
        [config.surface.rawValue,config.indicator.rawValue,config.zoom.rawValue,config.launcher.rawValue,
         options.accent.rawValue,options.theme.rawValue,String(options.motion),String(options.opacity),
         String(config.size),String(config.showFolders),String(palette.dark),config.alignment.rawValue,
         config.edge.rawValue].joined(separator:"/")
    }

    private func sample(_ size:CGSize) -> some View {
        var settings = config
        settings.groups = []
        settings.folders = []
        settings.savedOrder = nil
        if !vertical { settings.edge = .bottom }
        let scale:CGFloat = vertical ? 0.63:1
        let area = CGRect(x:0,y:0,width:size.width/scale,height:size.height/scale)
        if vertical { settings.size = min(settings.size,36) }
        let capacity = Int(((vertical ? area.height:area.width)-64)/CGFloat(settings.size+8))-(settings.showFolders ? 3:1)
        let ids = Array(DockSampleStrip.apps.prefix(max(2,capacity)))
        settings.pinned = Array(ids.prefix(min(3,ids.count-1)))
        let layout = AppDockLayout(settings,ids:ids,active:ids[1],
            area:area,launcherName:AppDockLaunchers.installed().name(settings.launcher))
        let shift = max(0,(size.width-layout.frame.width)/2-12)
        let x = settings.alignment == .start ? -shift:(settings.alignment == .end ? shift:0)
        let cx = vertical ? layout.frame.midX*scale:size.width/2+x
        let cy = vertical ? size.height-layout.frame.midY*scale:size.height/2+9-(CGFloat(config.gap)-8)*0.27
        return DockSampleStrip(layout:layout,options:options,caption:$caption)
            .id(signature+"-"+String(Int(size.width)))
            .frame(width:layout.frame.width,height:layout.frame.height)
            .scaleEffect(scale)
            .position(x:cx,y:cy)
            .shadow(color:.black.opacity(0.28),radius:9,y:5)
            .accessibilityHidden(true)
    }

    var body:some View {
        GeometryReader { proxy in
            ZStack(alignment:.topLeading) {
                DockLandscape(dark:palette.dark)
                sample(proxy.size)
                HStack(spacing:6) {
                    Image(systemName:caption.isEmpty ? "cursorarrow.motionlines":"cursorarrow.click")
                    Text(caption.isEmpty ? tr("Попробуйте на значках","Try the icons here"):caption)
                        .lineLimit(1).truncationMode(.middle)
                }
                .font(.system(size:11,weight:.medium))
                .foregroundStyle(.white.opacity(0.94))
                .padding(.leading,vertical && config.edge == .left ? 72:15).padding(.top,10)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .frame(height:vertical ? 216:142)
        .clipShape(RoundedRectangle(cornerRadius:16,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:16,style:.continuous)
            .strokeBorder(.white.opacity(palette.dark ? 0.11:0.22)))
        .onChange(of:signature) { caption = "" }
    }
}

private struct DockLandscape:View {
    let dark:Bool
    var body:some View {
        Canvas { context,size in
            let w = size.width,h = size.height
            let sky = dark ? [0x232747,0x64618D,0xE28785]:[0x305C80,0x6EABBE,0xFBD694]
            let skyColors = sky.map { Palette.color(UInt32($0)) }
            context.fill(Path(CGRect(origin:.zero,size:size)),with:.linearGradient(Gradient(colors:skyColors),
                startPoint:.zero,endPoint:CGPoint(x:w*0.8,y:h*0.74)))
            let sun = CGPoint(x:w*0.805,y:h*0.41)
            context.fill(Path(CGRect(origin:.zero,size:size)),with:.radialGradient(
                Gradient(colors:[Palette.color(0xFFD19E).opacity(0.75),.clear]),center:sun,startRadius:14,endRadius:h*0.9))
            context.fill(Path(ellipseIn:CGRect(x:sun.x-27,y:sun.y-27,width:54,height:54)),
                         with:.color(Palette.color(dark ? 0xFFE0B5:0xFFF9E6)))
            func ridge(_ points:[(CGFloat,CGFloat)],_ color:UInt32) {
                var path = Path()
                path.move(to:CGPoint(x:0,y:h))
                for (x,y) in points { path.addLine(to:CGPoint(x:x*w,y:y*h)) }
                path.addLine(to:CGPoint(x:w,y:h))
                path.closeSubpath()
                context.fill(path,with:.color(Palette.color(color)))
            }
            ridge([(0,0.43),(0.14,0.24),(0.32,0.59),(0.47,0.27),(0.49,0.30),(0.53,0.24),
                   (0.62,0.45),(0.71,0.34),(0.82,0.56),(1,0.30)],dark ? 0x65557E:0x8B9FAD)
            ridge([(0,0.64),(0.21,0.39),(0.4,0.62),(0.58,0.41),(0.73,0.67),(0.93,0.35),
                   (1,0.39)],dark ? 0x443F68:0x477A91)
            ridge([(0,0.34),(0.14,0.58),(0.3,0.70),(0.43,0.65),(0.68,0.85),(0.79,0.69),
                   (0.89,0.61),(1,0.43)],dark ? 0x29284B:0x295469)
        }
    }
}
