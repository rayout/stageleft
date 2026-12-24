import AppKit

enum Displays {
    static func flip(_ rect: CGRect) -> CGRect {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(x:rect.minX,y:top-rect.maxY,width:rect.width,height:rect.height)
    }
    static func display(for bounds: CGRect) -> NSScreen? {
        let box = flip(bounds)
        return NSScreen.screens.max { a,b in
            let aa = a.frame.intersection(box), bb = b.frame.intersection(box)
            return aa.width * aa.height < bb.width * bb.height
        }
    }
    static var pointer: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    }
}
