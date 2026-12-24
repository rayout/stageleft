import AppKit
import CoreText
import ImageIO

let width = 1920
let height = 1080
let fps = 60
let seconds = 32
let isRussian = CommandLine.arguments.contains("--ru")
let prefix = isRussian ? "ru-" : "en-"
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
let white = 0xFAF8EF
let lime = 0xC9F745
let amber = 0xFFCA8D
let bounds = CGRect(x: 0, y: 0, width: width, height: height)
let tau = 2 * Double.pi
func file(_ name: String) -> URL { URL(fileURLWithPath: "build/film/" + name) }
func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
func square(_ x: Double, _ y: Double, _ w: Double) -> CGRect {
    CGRect(x: x - w / 2, y: y - w / 2, width: w, height: w)
}
func shape(_ frame: CGRect, _ r: Double) -> CGPath {
    CGPath(roundedRect: frame, cornerWidth: r, cornerHeight: r, transform: nil)
}
func clamp(_ x: Double) -> Double { max(0, min(1, x)) }
func mix(_ a: Double, _ b: Double, _ f: Double) -> Double { a + (b - a) * f }
func ease(_ t: Double, _ a: Double, _ b: Double) -> Double {
    let v = clamp((t - a) / (b - a))
    return v * v * v * (10 + v * (6 * v - 15))
}
func glide(_ t: Double, _ a: Double, _ b: Double) -> Double {
    let v = clamp((t - a) / (b - a))
    return v * v * (3 - 2 * v)
}
func out(_ t: Double, _ a: Double, _ b: Double) -> Double {
    let f = 1 - clamp((t - a) / (b - a))
    return 1 - f * f * f * f
}
func ink(_ hex: Int, _ alpha: Double = 1) -> CGColor {
    CGColor(srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255,
            blue: Double(hex & 255) / 255, alpha: clamp(alpha))
}
func gradient(_ colors: [CGColor], _ stops: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: stops)!
}
func canvas(_ w: Int = width, _ h: Int = height) -> CGContext {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: rgb, bitmapInfo: bitmap)!
    c.topDown(h)
    return c
}

// Normalize wide-gamut Mac captures once, before compositing the UI on the sRGB stage.
func load(_ path: String) -> CGImage {
    guard let src = CGImageSourceCreateWithURL(file(path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fatalError("Missing build/film/\(path)") }
    let c = canvas(image.width, image.height)
    c.photo(image, CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return c.makeImage()!
}

func save(_ image: CGImage, to url: URL) {
    let dst = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(dst, image, [kCGImageDestinationLossyCompressionQuality: 0.94] as CFDictionary)
    precondition(CGImageDestinationFinalize(dst))
}

enum Face {
    case title, italic, brand, label, keys
    func font(_ size: Double) -> NSFont {
        switch self {
        case .title: return .systemFont(ofSize: size, weight: .semibold)
        case .italic: return NSFont(name: "Georgia-Italic", size: size)!
        case .brand: return NSFont(name: "Georgia-Bold", size: size)!
        case .label: return .systemFont(ofSize: size, weight: .medium)
        case .keys: return .systemFont(ofSize: size, weight: .regular)
        }
    }
}

extension CGContext {
    func topDown(_ h: Int) {
        translateBy(x: 0, y: CGFloat(h))
        scaleBy(x: 1, y: -1)
        interpolationQuality = .high
        setShouldSmoothFonts(false)
        setShouldAntialias(true)
    }
    func layer(_ opacity: Double = 1, _ draw: () -> Void) {
        if opacity <= 0 { return }
        saveGState()
        if opacity < 1 { setAlpha(opacity) }
        draw()
        restoreGState()
    }
    func photo(_ image: CGImage, _ rect: CGRect, alpha: Double = 1) {
        layer(alpha) {
            translateBy(x: rect.minX, y: rect.maxY)
            scaleBy(x: 1, y: -1)
            draw(image, in: CGRect(origin: .zero, size: rect.size))
        }
    }
    @discardableResult
    func words(_ text: String, _ x: Double, _ baseline: Double, _ size: Double,
               _ face: Face = .title, _ color: Int = white, align: Double = 0.5,
               tracking: Double = -0.035, alpha: Double = 1) -> Double {
        let type = face.font(size)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: type, .kern: size * tracking, .foregroundColor: NSColor(cgColor: ink(color, alpha))!
        ]))
        let length = CTLineGetTypographicBounds(line, nil, nil, nil)
        layer {
            translateBy(x: x - length * align, y: baseline)
            scaleBy(x: 1, y: -1)
            textMatrix = .identity
            textPosition = .zero
            CTLineDraw(line, self)
        }
        return length
    }
    func shine(_ x: Double, _ y: Double, _ r: Double, _ hex: Int, _ alpha: Double) {
        let colors = [ink(hex, alpha), ink(hex, alpha * 0.44), ink(hex, 0)]
        let mid = point(x, y)
        drawRadialGradient(gradient(colors, [0, 0.36, 1]), startCenter: mid, startRadius: 0,
                           endCenter: mid, endRadius: r, options: [])
    }
    func star(_ x: Double, _ y: Double, _ r: Double, _ hex: Int, _ angle: Double = 0) {
        layer {
            translateBy(x: x, y: y)
            rotate(by: angle)
            scaleBy(x: r, y: r)
            move(to: point(0, -1))
            for _ in 0..<4 {
                addCurve(to: point(1, 0), control1: point(0.13, -0.24), control2: point(0.24, -0.13))
                rotate(by: .pi / 2)
            }
            setFillColor(ink(hex))
            fillPath()
        }
    }
    func verticalShade(_ y1: Double, _ y2: Double, _ opacity: Double) {
        let band = gradient([ink(0x0C0D12, opacity), ink(0x0C0D12, 0)])
        drawLinearGradient(band, start: point(0, y1), end: point(0, y2), options: [.drawsBeforeStartLocation])
    }
    func mouse(_ x: Double, _ y: Double, _ t: Double, _ clicks: [Double], _ alpha: Double) {
        guard alpha > 0 else { return }
        var pulse = 0.0
        for time in clicks {
            let f = (t - time) / 0.34
            guard f >= 0, f < 1 else { continue }
            pulse = sin(.pi * min(f * 2.4, 1))
            setStrokeColor(ink(lime, pow(1 - f, 2) * alpha))
            setLineWidth(4.5 - 2 * f)
            strokeEllipse(in: square(x, y, 22 + 118 * (1 - pow(1 - f, 2))))
        }
        layer(alpha) {
            translateBy(x: x, y: y)
            let scale = 1.65 - pulse * 0.38
            scaleBy(x: scale, y: scale)
            setShadow(offset: CGSize(width: 0, height: -3), blur: 6, color: ink(0, 0.62))
            move(to: .zero)
            for p in [point(0, 30), point(7.7, 22.8), point(13.7, 35), point(19.2, 32.5),
                      point(13.4, 20.7), point(24.5, 20.7)] { addLine(to: p) }
            closePath()
            setLineJoin(.round)
            setLineWidth(2.2)
            setStrokeColor(ink(white))
            setFillColor(ink(0x111117))
            drawPath(using: .fillStroke)
        }
    }
    func key(_ name: String, _ x: Double, _ y: Double, _ w: Double, _ press: Double) {
        let box = CGRect(x: x, y: y - 45, width: w, height: 90)
        setFillColor(ink(0x5C5C60))
        addPath(shape(box.offsetBy(dx: 0, dy: 6), 20))
        fillPath()
        let top = shape(box.offsetBy(dx: 0, dy: press * 6), 20)
        layer {
            addPath(top)
            clip()
            let stops = press > 0.4 ? [ink(0xDBFF89), ink(lime)] : [ink(0x36363F), ink(0x1D1D23)]
            drawLinearGradient(gradient(stops), start: point(x, y - 45), end: point(x, y + 50), options: [])
        }
        setStrokeColor(ink(white, 0.33))
        setLineWidth(2)
        addPath(top)
        strokePath()
        let size = name.count > 2 ? 42.0 : 50.0
        words(name, x + w / 2, y + size * 0.36 + 6 * press, size, .label, press > 0.4 ? 0x162008 : white)
    }
}
