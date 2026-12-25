import AppKit

enum Brand {
    static func color(_ rgb:UInt32) -> NSColor {
        NSColor(srgbRed:CGFloat(rgb>>16)/255,green:CGFloat((rgb>>8)&255)/255,
                blue:CGFloat(rgb&255)/255,alpha:1)
    }

    // Shared vector artwork for the app bundle, preferences and status item.
    static func drawIcon(shadows:Bool = true) {
        let shell = NSBezierPath(roundedRect:CGRect(x:49,y:49,width:926,height:926),xRadius:211,yRadius:211)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = CGSize(width:0,height:-16)
        shadow.shadowBlurRadius = 28
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        if shadows { shadow.set() }
        color(0x15161D).setFill()
        shell.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting:color(0x464854),ending:color(0x101018))?.draw(in:shell,angle:-62)
        shell.lineWidth = 5
        NSColor.white.withAlphaComponent(0.16).setStroke()
        shell.stroke()
        func window(_ x:CGFloat,_ y:CGFloat,_ light:UInt32,_ dark:UInt32) {
            NSGraphicsContext.saveGraphicsState()
            let frame = CGRect(x:x,y:y,width:510,height:398)
            let path = NSBezierPath(roundedRect:frame,xRadius:58,yRadius:58)
            NSGraphicsContext.saveGraphicsState()
            shadow.shadowOffset = CGSize(width:-6,height:-16)
            shadow.shadowColor = .black.withAlphaComponent(0.42)
            if shadows { shadow.set() }
            color(dark).setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(starting:color(light),ending:color(dark))?.draw(in:path,angle:-54)
            path.lineWidth = 5
            NSColor.white.withAlphaComponent(0.24).setStroke()
            path.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
        window(348,428,0xF5F4F7,0xA7ADC2)
        window(258,320,0x8990A6,0x4C5166)
        window(168,212,0xE2FF79,0xAFEA23)
        let field = CGRect(x:197,y:241,width:452,height:272)
        let face = NSBezierPath(roundedRect:field,xRadius:32,yRadius:32)
        NSGradient(starting:color(0x3B4148),ending:color(0x1B1C25))?.draw(in:face,angle:-64)
        color(0x272730).setFill()
        for i in 0..<3 {
            NSBezierPath(ovalIn:CGRect(x:210+i*42,y:548,width:23,height:23)).fill()
        }
        color(0xC9F745).setStroke()
        let arrow = NSBezierPath()
        arrow.move(to:CGPoint(x:507,y:377))
        arrow.line(to:CGPoint(x:342,y:377))
        arrow.move(to:CGPoint(x:412,y:448))
        arrow.line(to:CGPoint(x:342,y:377))
        arrow.line(to:CGPoint(x:412,y:306))
        arrow.lineWidth = 33
        arrow.lineJoinStyle = .round
        arrow.lineCapStyle = .round
        arrow.stroke()
    }

    static let icon = NSImage(size:NSSize(width:1024,height:1024),flipped:false) { _ in
        drawIcon(shadows:false)
        return true
    }

    static func menuIcon(paused:Bool,unread:Bool = false) -> NSImage {
        let image = NSImage(size:CGSize(width:22,height:18),flipped:false) { _ in
            NSColor.black.setStroke()
            for i in [2,1,0] {
                let box = NSBezierPath(roundedRect:CGRect(x:1.75+CGFloat(i)*2.5,y:1.5+CGFloat(i)*2.5,
                    width:14,height:10.25),xRadius:2,yRadius:2)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation = .clear
                box.fill()
                NSGraphicsContext.restoreGraphicsState()
                box.lineWidth = 1.4
                box.stroke()
            }
            NSColor.black.setFill()
            if paused {
                for n in [6.0,10.0] { NSRect(x:n,y:4,width:1.8,height:5.25).fill() }
            } else {
                let line = NSBezierPath()
                line.move(to:CGPoint(x:11.5,y:6.5)); line.line(to:CGPoint(x:6,y:6.5))
                line.move(to:CGPoint(x:8.5,y:9)); line.line(to:CGPoint(x:6,y:6.5)); line.line(to:CGPoint(x:8.5,y:4))
                line.lineCapStyle = .round
                line.lineJoinStyle = .round
                line.lineWidth = 1.4
                line.stroke()
            }
            if unread {
                let dot = CGRect(x:16,y:12,width:5.5,height:5.5)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn:dot.insetBy(dx:-1.5,dy:-1.5)).fill()
                NSGraphicsContext.restoreGraphicsState()
                NSBezierPath(ovalIn:dot).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
