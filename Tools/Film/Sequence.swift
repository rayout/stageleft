import AppKit

private func loc(_ en: String, _ ru: String) -> String { isRussian ? ru : en }
private let stage = CGRect(x: 0, y: 0, width: 1440, height: 900)
private let layouts = ["strip", "grid", "stack", "list", "fan"]

private extension CGContext {
    func around(_ x: Double, _ y: Double, scale: Double = 1, angle: Double = 0, draw: () -> Void) {
        layer {
            translateBy(x: x, y: y)
            rotate(by: angle)
            scaleBy(x: scale, y: scale)
            draw()
        }
    }

    func tile(_ image: CGImage, _ x: Double, _ y: Double, _ w: Double, shadow: Bool = false) {
        let h = w * Double(image.height) / Double(image.width)
        let rect = CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)
        if shadow {
            layer {
                setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: ink(0, 0.49))
                setFillColor(ink(0))
                addPath(shape(rect.insetBy(dx: 4, dy: 4), w * 0.019))
                fillPath()
            }
        }
        photo(image, rect)
    }

    func rule(_ t: Double, _ a: Double, _ b: Double, _ text: String, _ y: Double, _ size: Double,
              _ face: Face = .title, _ color: Int = white) {
        let enter = out(t, a, a + 0.51)
        let leave = glide(t, b - 0.23, b)
        guard enter > 0 && leave < 1 else { return }
        words(text, 960, y + 38 * (1 - enter) - 24 * leave, size, face, color, alpha: enter * (1 - leave))
    }
}

// A fixed desktop coordinate system lets the site use the same positions as
// the movie. Each shot layers actual picker views over the sample documents.
final class Sequence {
    let logo = load("logo.png")
    let scenes: [String: CGImage]
    let paper: CGImage
    let field: CGImage
    let desktop: CGImage

    init() {
        var names = layouts + ["dock", "mini", "two"]
        for i in 0...2 { names += ["doc-\(i)", "hover-\(i)", "key-\(i)", "peek-\(i)"] }
        let art = Dictionary(uniqueKeysWithValues: names.map { ($0, load(prefix + $0 + ".png")) })
        scenes = art
        field = Self.backdrop()
        let c = canvas(2160, 1350)
        c.scaleBy(x: 1.5, y: 1.5)
        c.drawLinearGradient(gradient([ink(0x563672), ink(0x242958), ink(0x16395A)]),
                             start: .zero, end: point(1440, 900), options: [])
        c.shine(270, 225, 840, 0xED8E88, 0.84)
        c.shine(1100, 150, 730, 0xAD68FC, 0.61)
        for i in 0...2 {
            let k = Double(i)
            c.layer {
                c.move(to: point(0, 344 + k * 160))
                c.addCurve(to: point(1440, 142 + k * 127),
                           control1: point(480 - k * 85, 148 + k * 80),
                           control2: point(565 + k * 240, 1060 - k * 95))
                c.addLine(to: point(1440, 900))
                c.addLine(to: point(0, 900))
                c.closePath()
                c.clip()
                c.drawLinearGradient(gradient([ink([0xFD9870,0x964CAE,0x283785][i]),
                                                 ink([0x8B3DA1,0x373380,0x181A44][i]),
                                                 ink([0x59217E,0x7F47CE,0x4267A1][i])]),
                                     start: point(80, 320 + 150*k), end: point(1430, 190 + 150*k),
                                     options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
        }
        c.shine(1220, 585, 475, 0x78F7D9, 0.37)
        paper = c.makeImage()!
        c.tile(art["doc-1"]!, 991, 375, 765, shadow: true)
        c.tile(art["doc-2"]!, 434, 298, 740, shadow: true)
        c.tile(art["doc-0"]!, 707, 426, 896, shadow: true)
        desktop = c.makeImage()!
    }

    static func backdrop() -> CGImage {
        let c = canvas()
        c.setFillColor(ink(0x101014))
        c.fill(bounds)
        c.shine(140, 740, 1120, 0x794744, 0.26)
        c.shine(1520, 320, 990, 0x584398, 0.30)
        c.shine(910, 630, 640, 0x5D713F, 0.19)
        for i in 0..<90 {
            c.setFillColor(ink(white, i % 4 == 0 ? 0.32 : 0.13))
            c.fillEllipse(in: square(Double((743*i+9)%1920), Double((193*i*i+79)%1080), i % 3 == 0 ? 3 : 1.7))
        }
        return c.makeImage()!
    }

    func orbit(_ c: CGContext, _ t: Double) {
        c.photo(field, bounds)
        c.around(960, 555, angle: -0.22 + 0.06 * sin(t*0.65)) {
            for i in 0...2 {
                let w = 882.0 + 112 * Double(i)
                let h = 317.0 + 46 * Double(i)
                c.setLineWidth(1.2)
                c.setStrokeColor(ink(white, 0.14 - Double(i)*0.03))
                c.strokeEllipse(in: CGRect(x: -w, y: -h, width: 2*w, height: 2*h))
                let theta = [2.67, -0.46, 1.80][i] + 0.13 * sin(0.7*t + Double(i))
                c.star(w*cos(theta), h*sin(theta), 18 + 5*cos(3*t + Double(i)), [lime, amber, white][i], 0.22*t)
            }
        }
    }

    func show(_ c: CGContext, _ name: String, _ x: Double, _ y: Double, _ w: Double,
              _ amount: Double = 1, shadow: Bool = false) {
        guard amount > 0 else { return }
        c.layer(amount) {
            c.tile(scenes[name]!, x, y + 24 * (1-amount), w * (0.945 + 0.055*amount), shadow: shadow)
        }
    }

    func intro(_ c: CGContext, _ t: Double) {
        let close = ease(t, 2.45, 3.14)
        c.layer(out(t, 0, 0.35)*(1-close)) {
            c.tile(logo, 845, 85, 74)
            c.words("StageLeft", 988, 100, 46, .brand)
        }
        let spread = out(t, 0.05, 1.04) * (1-close)
        for (i,d) in [(1,0.0), (2,1.0), (0,-1.0)] {
            let start = 0.047 * Double(i)
            let enter = out(t, start, start + 0.63)
            let y = 436 + abs(d)*49 + sin(1.85*t+d)*9
            c.layer(enter*(1-close)) {
                c.around(960 + d*495*spread, y + 180*(1-enter) + 360*close, scale: 1-0.8*close,
                         angle: d*0.117*spread) {
                    c.tile(scenes["doc-\(i)"]!, 0, 0, 706, shadow: true)
                }
            }
        }
        c.rule(t, 0.28, 2.91, loc("Three windows.", "Три окна."), 862, 98)
        c.rule(t, 0.65, 2.91, loc("Where’s Kyoto?", "Где Киото?"), 970, 96, .italic, lime)
    }

    func dockScene(_ c: CGContext, _ t: Double) {
        let start = out(t, 2.82, 3.52)
        let pull = ease(t, 6.05, 7.24)
        let end = glide(t, 12.30, 12.90)
        let tap = 10.77
        let lift = out(t, tap, tap + 0.44)
        let pick = out(t, 4.56, 4.83) * (1-glide(t,tap,tap+0.12))
        let dim = glide(t, 7.63, 7.75) * (1-glide(t,tap,tap+0.13))
        let x = 720 + 439*(1-ease(t, 3.37, 4.31)) + 14*ease(t, 6.91, 7.65)
        let y = 832 - 273*(1-ease(t, 3.37, 4.31)) - 196*ease(t, 6.91, 7.65)
        let zoom = mix(1.63, 0.987, pull)
        let anchor = mix(899, 959, pull) + 248*(1-start) + 96*end
        c.layer(start * (1-end)) {
            c.around(960, anchor, scale: zoom) {
                c.translateBy(x: -720, y: -833)
                c.layer {
                    c.addPath(shape(stage, 26))
                    c.clip()
                    c.photo(desktop, stage)
                    c.setFillColor(ink(0x0F0D19, 0.76*(1-pull)))
                    c.fill(stage)
                    if lift > 0 {
                        c.tile(scenes["doc-1"]!, mix(991,720,lift), mix(375,394,lift),
                               mix(765,1060,lift), shadow: true)
                    }
                    c.tile(scenes["dock"]!, 720, 833, 683)
                    c.photo(scenes["peek-1"]!, stage, alpha: dim)
                    show(c, y < 756 ? "hover-1" : "strip", 720, 626, 928, pick, shadow: true)
                }
                c.setLineWidth(1.35)
                c.setStrokeColor(ink(white, 0.23))
                c.addPath(shape(stage, 26))
                c.strokePath()
                c.mouse(x, y, t, [tap], start*(1-glide(t, 11.02, 11.46)))
            }
        }
        c.rule(t, 3.0, 6.29, loc("Hover over the Dock icon", "Наведите на значок в Dock"), 142, 83)
        c.rule(t, 4.59, 6.29, loc("There it is.", "Вот оно."), 244, 78, .italic, lime)
        c.rule(t, 7.03, 9.59, loc("Pause on a thumbnail for a closer look",
                                    "Задержите указатель на миниатюре"), 85, 58)
        c.rule(t, 9.57, 12.74, loc("Click to bring Kyoto forward", "Щелчок — и Киото на первом плане"), 85, 61)
    }

    func keyboard(_ c: CGContext, _ t: Double) {
        let down = glide(t, 13.57, 13.68) * (1-glide(t, 17.12, 17.28))
        let first = glide(t, 13.72, 13.82) * (1-glide(t, 14.06, 14.21))
        let second = glide(t, 15.18, 15.27) * (1-glide(t, 15.52, 15.68))
        let restore = out(t, 17.24, 17.78)
        let ev = out(t, 12.61, 13.38) * (1-glide(t, 18.62, 18.98))
        c.rule(t, 12.61, 15.12, loc("Hold ⌘ and tap the key left of 1", "Зажмите ⌘ и нажмите клавишу слева от 1"), 164, 72)
        c.rule(t, 15.10, 17.17, loc("Tap again for the minimized window", "Ещё раз — и выбрано свёрнутое окно"), 164, 80, .italic, lime)
        c.rule(t, 17.18, 18.96, loc("Release to switch", "Отпустите ⌘ для перехода"), 130, 77)
        c.layer(ev * (1-restore)) {
            c.around(960, mix(574, 313, ease(t,13.4,13.97)) + (1-ev)*68,
                     scale: mix(1.73, 1.12, ease(t,13.4,13.97))) {
                c.key("⌘", -135, 0, 110, down)
                c.words("+", 0, 15, 55, .keys)
                c.key("\u{0060}", 28, 0, 107, max(first, second))
            }
        }
        let visible = out(t, 13.93, 14.24) * (1-restore)
        show(c, t < 15.25 ? "key-0" : "mini", 960, 708 + 88*restore, 1600, visible, shadow: true)
        show(c, "doc-2", mix(1476,960,restore), mix(708,596,restore), mix(485,1254,restore),
             ev*min(1,3*restore), shadow: true)
    }

    func closeWindow(_ c: CGContext, _ t: Double) {
        let tap = 20.86
        let arrive = out(t, 18.81, 19.45)
        let leave = glide(t, 21.73, 22.09)
        let move = ease(t, 19.40, 20.34)
        c.rule(t, 18.82, 22.03, loc("Close a window", "Закройте окно"), 195, 91)
        c.rule(t, 18.98, 22.03, loc("right here.", "прямо здесь."), 300, 91, .italic, lime)
        c.around(960, 665 + 75*(1-arrive) - 48*leave, scale: 1.72) {
            let open = arrive * (1-leave) * (1-glide(t, tap+0.08, tap+0.27))
            show(c, "hover-2", 0, 0, 928, open, shadow: true)
            c.mouse(316 - 142*move, 40 - 118*move, t, [tap], open)
        }
    }

    func styleTour(_ c: CGContext, _ t: Double) {
        let labels = isRussian ? ["Лента", "Сетка", "Стопка", "Список", "Веер"]
                               : ["Strip", "Grid", "Stack", "List", "Fan"]
        c.rule(t, 21.91, 28.12, loc("Five ways to see your windows", "Пять видов панели"), 148, 83)
        for i in layouts.indices {
            let start = 22.0 + 1.16 * Double(i)
            let arrive = out(t, start - 0.11, start + 0.31)
            let leave = ease(t, start + 0.89, start + 1.18)
            let amount = arrive*(1-leave)
            if amount <= 0 { continue }
            let w = [1518.0, 786, 830, 1150, 1570][i]
            c.layer(amount) {
                c.around(960 + (1-arrive-leave)*420, 558, scale: 0.92+0.08*amount,
                         angle: 0.033*(1-arrive-leave)) {
                    c.tile(scenes[layouts[i]]!, 0, 0, w, shadow: true)
                }
                c.words(labels[i], 960, 994, 74, .italic, lime)
            }
        }
    }

    func outro(_ c: CGContext, _ t: Double) {
        let a = out(t, 27.77, 28.63)
        c.layer(a) {
            c.around(960, 322 + 167*(1-a), scale: 0.65+a*0.35, angle: -0.3*(1-a)) {
                c.tile(logo, 0, 0, 264)
            }
        }
        c.rule(t, 27.98, 33, "StageLeft", 651, 171, .brand)
        c.rule(t, 28.30, 33, loc("Straight to the right window.", "Сразу в нужное окно."), 772, 78, .italic, lime)
        c.rule(t, 28.87, 33, loc("rayout.github.io/stageleft", "rayout.github.io/stageleft/ru"), 931, 43, .label)
    }

    func render(_ c: CGContext, _ t: Double) {
        orbit(c, t)
        if t < 3.15 { intro(c, t) }
        if t > 2.82 && t < 12.91 { dockScene(c, t) }
        if t > 12.61 && t < 19 { keyboard(c, t) }
        if t > 18.8 && t < 22.12 { closeWindow(c, t) }
        if t > 21.89 && t < 28.14 { styleTour(c, t) }
        if t > 27.77 { outro(c, t) }
    }

    func example(_ key: String) {
        let c = canvas(1800, 1125)
        c.scaleBy(x: 1.25, y: 1.25)
        let styles = ["fan", "grid", "stack", "list", "keys"]
        c.photo(styles.contains(key) ? paper : desktop, stage)
        if key.hasPrefix("front-"), let index = key.last {
            c.tile(scenes["doc-\(index)"]!, 720, 391, 1086, shadow: true)
        }
        c.tile(scenes["dock"]!, 720, 833, 683)
        switch key {
        case "keys":
            c.key("⌘", 574, 154, 119, 1)
            c.words("+", 720, 171, 53, .label)
            c.key("\u{0060}", 750, 154, 111, 1)
            c.tile(scenes["mini"]!, 720, 493, 1252, shadow: true)
        case "grid", "stack", "list", "fan":
            let w: Double = ["fan":1290, "grid":825, "stack":854, "list":1020][key]!
            c.tile(scenes[key]!, 720, 395, w, shadow: true)
        case "previews":
            c.tile(scenes["strip"]!, 720, 626, 928, shadow: true)
        case _ where key.hasPrefix("peek-"):
            c.photo(scenes[key]!, stage)
            c.tile(scenes["hover-\(key.last!)"]!, 720, 626, 928, shadow: true)
        default: break
        }
        save(c.makeImage()!, to: file(prefix + "web-" + key + ".jpg"))
    }

    func proof() {
        for name in ["previews", "keys", "fan", "grid", "list", "stack"] { example(name) }
        for i in 0...2 {
            example("front-\(i)")
            example("peek-\(i)")
        }
        let sheet = canvas(4 * 480, 4 * 270)
        let times = [1.52, 4.12, 5.55, 7.35, 8.67, 10.37, 11.81, 13.41,
                     14.56, 16.37, 18.06, 20.86, 23.69, 24.9, 27.22, 30.0]
        for (i,t) in times.enumerated() {
            let frame = canvas()
            render(frame, t)
            let shot = frame.makeImage()!
            sheet.photo(shot, CGRect(x: (i%4)*480, y: (i/4)*270, width: 480, height: 270))
            if i == 2 { save(shot, to: file(prefix+"cover.jpg")) }
        }
        save(sheet.makeImage()!, to: file(prefix + "proof.jpg"))
        print("Proof ready", prefix)
    }
}
