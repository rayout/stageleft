import AppKit
import SwiftUI
import ImageIO

// Renders the shipping SwiftUI views with isolated, synthetic data. The capture
// target is this process's own offscreen view, never the user's desktop.
@main
struct Shots {
    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        try FileManager.default.createDirectory(at:file(""),withIntermediateDirectories:true)
        func png(_ image:CGImage,_ name:String) {
            let dest = CGImageDestinationCreateWithURL(file(prefix+name+".png") as CFURL,"public.png" as CFString,1,nil)!
            CGImageDestinationAddImage(dest,image,nil)
            precondition(CGImageDestinationFinalize(dest))
        }
        let art = (0...2).map(Posters.window)
        for i in art.indices { png(art[i],"doc-\(i)") }
        let builtin = ["com.apple.finder","com.apple.Safari","com.apple.Notes","com.apple.Preview",
                       "com.apple.mail","com.apple.Maps","com.apple.systempreferences"]
        let icons = builtin.map { bundle -> NSImage in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle),
                  url.path.hasPrefix("/System/") || url.path.hasPrefix("/Applications/") else { fatalError(bundle) }
            let image = NSWorkspace.shared.icon(forFile:url.path)
            image.size = NSSize(width:256,height:256)
            return image
        }
        let dock = canvas(1664,268)
        dock.scaleBy(x:2,y:2)
        dock.setFillColor(ink(0x282736,0.82))
        dock.addPath(shape(CGRect(x:1,y:1,width:830,height:132),36))
        dock.fillPath()
        dock.setStrokeColor(ink(white,0.32))
        dock.setLineWidth(1)
        dock.addPath(shape(CGRect(x:1,y:1,width:830,height:132),36))
        dock.strokePath()
        for (i,img) in icons.enumerated() {
            let x = 416.0+Double(i-3)*114
            if let icon = img.cgImage(forProposedRect:nil,context:nil,hints:nil) {
                dock.photo(icon,square(x,62,110))
            }
            if [0,2,3].contains(i) {
                dock.setFillColor(ink(white,0.8))
                dock.fillEllipse(in:square(x,122,5))
            }
        }
        png(dock.makeImage()!,"dock")
        let hostWindow = NSWindow(contentRect:.zero,styleMask:.borderless,backing:.buffered,defer:false)
        hostWindow.isReleasedWhenClosed = false
        hostWindow.isOpaque = false
        hostWindow.ignoresMouseEvents = true
        hostWindow.backgroundColor = .clear
        hostWindow.setFrameOrigin(point(-8000,-7000))
        func snapshot<V:View>(_ view:V,size:CGSize,name:String,light:Bool = false) {
            let rect = CGRect(origin:.zero,size:size)
            let host = NSHostingView(rootView:view)
            hostWindow.appearance = NSAppearance(named:light ? .aqua:.darkAqua)
            hostWindow.setContentSize(size)
            host.sizingOptions = []
            host.frame = rect
            hostWindow.contentView = host
            hostWindow.orderBack(nil)
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.31))
            host.layoutSubtreeIfNeeded()
            let raster = host.bitmapImageRepForCachingDisplay(in:rect)!
            host.cacheDisplay(in:rect,to:raster)
            png(raster.cgImage!,name)
            hostWindow.orderOut(nil)
            hostWindow.contentView = nil
        }
        let windows = art.map { NSImage(cgImage:$0,size:NSSize(width:960,height:600)) }
        func shot(_ name:String,_ style:Presentation,_ picked:Int,_ active:Int,
                  hover:Int? = nil,mini:Bool = false,keys:Bool = false,light:Bool = false,count:Int = 3) {
            var options = Options()
            options.theme = light ? .light:.dark
            let profile = Profile(style:style,size:2)
            options.dock = profile
            options.keyboard = profile
            options.opacity = 0.99
            let model = PickerState()
            Demo.fill(model,options:options,source:keys ? .keyboard:.dock,count:count,
                      area:CGSize(width:1360,height:940))
            model.name = isRussian ? "Просмотр":"Preview"
            model.icon = icons[3]
            for i in 0..<count {
                model.cards[i] = Card(id:model.cards[i].id,title:Posters.names[i]+".png",
                    status:mini && i == count-1 ? tr("Свёрнуто","Minimized"):"",current:i == active,
                    canClose:true,image:windows[i])
            }
            model.selected = model.cards[picked].id
            if let hover { model.hover = model.cards[hover].id }
            snapshot(PickerBody(model:model),size:model.size,name:name,light:light)
        }
        shot("strip",.strip,0,0)
        for i in 0...2 {
            shot("hover-\(i)",.strip,0,0,hover:i)
            shot("key-\(i)",.strip,i,1,mini:true,keys:true)
        }
        shot("two",.strip,0,0,count:2)
        shot("mini",.strip,2,1,mini:true,keys:true)
        shot("fan",.fan,1,0)
        shot("grid",.grid,1,0,light:true)
        shot("stack",.stack,1,0)
        shot("list",.list,1,0,mini:true)
        let display = CGRect(x:0,y:0,width:1440,height:900)
        let picker = CGRect(x:256,y:130,width:928,height:288)
        for i in 0...2 {
            let rect = PeekLayout.image(in:display,avoiding:picker,size:windows[i].size,saved:false)!
            let peek = PeekView(image:windows[i],frame:rect,screen:display,title:Posters.names[i]+".png",note:"")
            snapshot(peek,size:display.size,name:"peek-\(i)")
        }
        hostWindow.close()
        print("Demo frames ready",prefix)
    }
}
