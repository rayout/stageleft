import AppKit

@main
struct MakeIcon {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else { exit(2) }
        let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        for size in [16,32,128,256,512] {
            for scale in [1,2] {
                let pixels = size*scale
                guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,
                    bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
                    bytesPerRow:0,bitsPerPixel:0), let graphics = NSGraphicsContext(bitmapImageRep:bitmap) else { exit(3) }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = graphics
                let ratio = CGFloat(pixels)/1024
                graphics.cgContext.scaleBy(x:ratio,y:ratio)
                Brand.drawIcon(shadows:pixels >= 512)
                NSGraphicsContext.restoreGraphicsState()
                let suffix = scale == 1 ? "":"@2x"
                let name = "icon_\(size)x\(size)\(suffix).png"
                guard let data = bitmap.representation(using:.png,properties:[:]) else { exit(4) }
                try data.write(to:folder.appendingPathComponent(name))
            }
        }
    }
}
