import AppKit
import ImageIO

// Finder supplies the two real, draggable icons. Draw only the instructions and backdrop.
@main
struct Installer {
    enum Failure:Error { case invalidImage }

    static func ink(_ rgb:Int,alpha:CGFloat = 1) -> CGColor {
        CGColor(srgbRed:CGFloat(rgb>>16)/255,green:CGFloat((rgb>>8)&255)/255,
                blue:CGFloat(rgb&255)/255,alpha:alpha)
    }

    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let version = CommandLine.arguments[2]
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        for scale in [1, 2] {
            let context = CGContext(data: nil, width: 640 * scale, height: 380 * scale, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            let gradient = CGGradient(colorsSpace: space, colors: [ink(0x282229), ink(0x15161F), ink(0x202236)] as CFArray,
                                      locations: [0, 0.53, 1])!
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 380), end: CGPoint(x: 640, y: 0), options: [])
            context.saveGState()
            context.translateBy(x: 550, y: -130)
            context.rotate(by: 0.36)
            for radius in [176, 191, 224] {
                context.setStrokeColor(ink(0xC2B3FF, alpha: 0.19))
                context.setLineWidth(0.65)
                context.strokeEllipse(in: CGRect(x: -520, y: -radius, width: 1040, height: 2 * radius))
            }
            context.restoreGState()
            for n in 0..<62 {
                let x = (n * 289 + 19) % 637, y = (n * n * 117 + 13) % 378
                context.setFillColor(ink(0xFFEBCC, alpha: n % 6 == 0 ? 0.50 : 0.19))
                context.fillEllipse(in: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1.5, height: 1.5))
            }
            func label(_ text: String, _ y: CGFloat, _ font: NSFont, _ color: Int) {
                let string = NSAttributedString(string: text, attributes: [
                    .foregroundColor: NSColor(cgColor: ink(color))!, .font: font])
                string.draw(at: CGPoint(x: (640 - string.size().width) / 2, y: y))
            }
            label("Install StageLeft", 303, .systemFont(ofSize: 26, weight: .semibold), 0xFBF9F6)
            label("Drag StageLeft to the Applications folder.", 276, .systemFont(ofSize: 15), 0xC3C2CE)
            for x in [160, 480] {
                context.setStrokeColor(ink(0xFFFFFF, alpha: 0.12))
                context.setLineWidth(1)
                context.strokeEllipse(in: CGRect(x: x - 65, y: 125, width: 130, height: 130))
            }
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setStrokeColor(ink(0xC9F745))
            context.setLineWidth(3.5)
            context.move(to: CGPoint(x: 283, y: 190))
            context.addLine(to: CGPoint(x: 362, y: 190))
            context.move(to: CGPoint(x: 348, y: 204))
            context.addLine(to: CGPoint(x: 362, y: 190))
            context.addLine(to: CGPoint(x: 348, y: 176))
            context.strokePath()
            label("StageLeft \(version)    ·    Apple silicon & Intel", 29, .systemFont(ofSize: 12, weight: .medium), 0xB8B8C6)
            NSGraphicsContext.current = nil
            let url = directory.appendingPathComponent(scale == 1 ? "install.png" : "install@2x.png")
            let output = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(output, context.makeImage()!, nil)
            guard CGImageDestinationFinalize(output) else { throw Failure.invalidImage }
        }
    }
}
