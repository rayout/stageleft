import AppKit

// Three fictional documents. They only exist in the demo assets, never in the
// user's Preview app. Coordinates are expressed in the 960 × 600 document.
enum Posters {
    static let names = isRussian ? ["Амальфи", "Киото", "Лофотены"] : ["Amalfi", "Kyoto", "Lofoten"]

    static func window(_ index:Int) -> CGImage {
        let c = canvas(1920,1200)
        c.scaleBy(x:2,y:2)
        c.addPath(shape(CGRect(x:0,y:0,width:960,height:600),18))
        c.clip()
        let b = CGRect(x:0,y:0,width:960,height:600)
        var rng:UInt32 = UInt32(798+index)
        func rand() -> CGFloat {
            rng = rng &* 1664525 &+ 1013904223
            return CGFloat(rng>>8)/16777216.0
        }
        func box(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ col:Int,_ alpha:Double = 1,_ r:Double = 0) {
            c.setFillColor(ink(col,alpha))
            c.addPath(shape(CGRect(x:x,y:y,width:w,height:h),r))
            c.fillPath()
        }
        func moon(_ x:Double,_ y:Double,_ r:Double,_ color:Int,_ a:Double = 1) {
            c.setFillColor(ink(color,a))
            c.fillEllipse(in:square(x,y,r*2))
        }
        func poly(_ col:Int,_ coords:[Double],a:Double = 1) {
            c.setFillColor(ink(col,a))
            c.addLines(between:stride(from:0,to:coords.count,by:2).map{point(coords[$0],coords[$0+1])})
            c.closePath()
            c.fillPath()
        }
        func band(_ y:Double,_ h:Double,_ start:Int,_ end:Int) {
            c.layer {
                c.clip(to:CGRect(x:0,y:y,width:960,height:h))
                c.drawLinearGradient(gradient([ink(start),ink(end)]),start:point(0,y),end:point(0,y+h),options:[])
            }
        }
        func ripples(_ y:Double,_ col:Int,_ center:Double) {
            for _ in 0..<310 {
                let t = rand()
                let x = rand()*1020-30
                let l = (0.25+t)*rand()*120
                let a = 0.18 + (abs(center-x-l/2)<25+t*90 ? 0.55:0.02)
                box(x,y+t*(600-y),l,rand()*1.8+0.35,col,rand()*a)
            }
        }
        func gull(_ x:Double,_ y:Double,_ s:Double,_ col:Int) {
            c.layer {
                c.translateBy(x:x,y:y)
                c.scaleBy(x:s,y:s)
                c.setLineWidth(2.4)
                c.setStrokeColor(ink(col))
                c.move(to:point(-15,-4))
                c.addQuadCurve(to:point(0,0),control:point(-9,-7))
                c.addQuadCurve(to:point(14,-7),control:point(3,-9))
                c.strokePath()
            }
        }
        func ridge(_ y:Double,_ h:Double,_ accent:Int,_ jitter:Double) {
            var xy:[Double] = [0,600]
            var noise = 0.0
            let offset = rand()*6.2
            for i in 0...192 {
                let x = Double(i)*5
                noise = 0.84*noise + (rand()-0.5)*jitter
                let w = sin(x*0.009+offset) + 0.36*sin(x*0.027+2*offset) + 0.10*sin(x*0.071)
                xy.append(contentsOf:[x,y+h*w+noise])
            }
            poly(accent,xy+[960,600])
        }
        switch index {
        case 0:
            band(0,420,0x138699,0xFFEEC0)
            moon(704,208,88,0xFFF2C0)
            poly(0x71A79D,[0,272,124,297,330,170,515,232,564,285,706,310,795,340,0,391])
            poly(0x277482,[0,219,140,228,309,207,424,328,617,342,673,370,0,399])
            band(365,235,0x11B6B4,0x054957)
            ripples(365,0xFFE694,697)
            poly(0x113D42,[0,141,108,205,190,251,320,312,383,355,500,396,546,448,504,497,280,524,112,572,0,580])
            poly(0x366045,[0,232,93,278,135,407,300,379,446,417,520,454,252,558,0,579])
            for _ in 0..<72 {
                let x = rand()*445
                moon(x,149+0.58*x+rand()*133,rand()*36,rand()>0.5 ? 0x174C43:0x507039)
            }
            for i in 0..<44 {
                let x = rand()*435
                let top = 108+0.57*x
                let y = top + rand()*103
                let hh = min(30+rand()*65,458-y), ww = 30+rand()*54
                let shade = [0xE99343,0xFFE1AB,0xE9A16C,0xFFF4D1,0xD35232][i%5]
                box(x,y,ww,hh,shade)
                box(x,y,ww*0.19,hh,0x672F2C,0.46)
                poly(0x9E3C32,[x-4,y,x+12,y-11,x+ww-7,y-11,x+ww+3,y])
                box(x+ww*0.30,y+8,6,13,0x164249)
                box(x+ww*0.69,y+8,6,13,0x164249)
                box(x+ww*0.3,y+29,6,10,0x164249)
            }
            box(217,215,44,154,0xFFEBBB)
            box(217,215,13,154,0xE68B4C)
            box(210,213,56,8,0xAA4131)
            moon(239,208,21,0xEFC047)
            box(235,240,12,22,0x3D453E,1,6)
            box(237,173,3,18,0x61403F)
            poly(0x022F32,[0,372,45,406,97,441,149,446,217,486,308,470,349,486,473,459,522,467,470,501,337,526,251,549,160,601,0,601])
            for (x,y) in [(288.0,378.0),(318,403),(273,392),(132,338),(399,475),(103,282)] {
                c.setFillColor(ink(0x0E423A))
                c.fillEllipse(in:CGRect(x:x,y:y-100,width:18,height:122))
                box(x+7,y-42,5,84,0x0E423A)
            }
            for _ in 0..<60 {
                let x = rand()*304
                moon(x,424+0.31*x+rand()*118,rand()*42,rand() > 0.6 ? 0x125540:0x043C37)
            }
            for (x,y,s) in [(725.0,467.0,1.0),(852,413,0.55)] {
                poly(0xFFF4CF,[x,y-135*s,x,y,x-54*s,y-1])
                poly(0xF79031,[x+7*s,y-101*s,x+9*s,y,x+40*s,y])
                poly(0xFEF1C3,[x-60*s,y+6,x+60*s,y+6,x+42*s,y+17*s,x-42*s,y+18*s])
                box(x-56*s,y+21*s,103*s,4,0x052D38,0.7)
            }
            gull(572,153,1.35,0x143B42)
            gull(604,136,0.78,0x143B42)
        case 1:
            band(0,495,0xE65847,0xFFCF96)
            moon(634,262,146,0xFFE2A4)
            ridge(307,49,0xE58260,11)
            ridge(370,46,0xB34C48,10)
            ridge(409,37,0x703446,8)
            band(433,167,0xE46D4B,0x903947)
            ripples(433,0xFFF4B0,623)
            poly(0x241F34,[0,359,210,397,377,439,460,457,310,465,206,496,0,548])
            // Temple roof silhouettes with raised eaves.
            box(237,104,4,310,0x351F30)
            for i in 0..<5 {
                let w = 88+Double(i)*13, x = 239.0, y = 172+Double(i)*48
                box(x-w*0.49,y,w*0.98,60,0x48212D)
                for j in -2...2 { box(x+Double(j)*w*0.185-4,y+37,8,10,0xFF9858) }
                poly(0x23182B,[x-w,y+17,x-w*0.81,y+22,x-w*0.6,y+20,x-17,y,x+17,y,
                    x+w*0.6,y+20,x+w*0.81,y+22,x+w,y+17,x+w*0.91,y+33,x+15,y+41,x-14,y+41,x-w*0.91,y+33])
                box(x-13,y-6,26,8,0x271A2A)
            }
            for i in 0..<7 { box(228+Double(i),163-Double(i)*7,22-Double(i)*2,3,0x281C2C) }
            for i in 0..<9 {
                let x = 515+rand()*269, y = 139+rand()*105
                gull(x,y,Double(i%3)*0.32+0.4,0x612734)
            }
            let dark = 0x171C2C
            poly(dark,[0,470,130,456,270,553,391,601,0,601])
            poly(dark,[960,342,869,420,824,492,772,529,708,543,571,601,960,601])
            for (x,y,h) in [(874.0,520.0,226.0),(920,433,256),(807,565,163),(64,502,188),(123,539,126)] {
                box(x-3,y-h,6,h,dark)
                for i in 1...8 {
                    let k = Double(i)/8
                    poly(dark,[x,y-h+h*(k-0.18),x-h*0.24*k,y-h+h*k,x+h*0.24*k,y-h+h*k])
                }
            }
        default:
            band(0,440,0x191346,0x9D8FDF)
            for _ in 0..<170 { moon(rand()*960,55+rand()*278,rand()*1.3,0xF2FFF8,rand()) }
            c.layer {
                c.move(to:point(-18,137))
                c.addCurve(to:point(987,46),control1:point(317,410),control2:point(670,24))
                c.addLine(to:point(984,331))
                c.addCurve(to:point(-14,318),control1:point(693,-49),control2:point(277,507))
                c.closePath()
                c.clip()
                c.drawLinearGradient(gradient([ink(0x5CFFE1,0),ink(0x8CF8D6,0.89),ink(0x83EFF9,0)]),
                    start:point(329,68),end:point(416,291),options:[])
            }
            moon(688,158,51,0xE9F9F1)
            ridge(373,46,0x574F98,14)
            poly(0x343760,[0,242,80,274,157,191,192,199,283,342,405,389,506,411,607,367,696,354,762,254,807,326,918,211,978,270,975,448,0,445])
            poly(0xC0C1EF,[64,289,157,191,192,199,258,297,183,236,190,274,148,220,123,271,124,238])
            poly(0xB9B8EB,[694,354,762,254,807,326,758,294,725,345,735,305])
            poly(0x8B8EC7,[784,360,918,211,978,270,917,243,883,307,888,274])
            band(404,196,0x6681AE,0x132A52)
            ripples(404,0xB3E3EE,681)
            poly(0x15213C,[0,316,74,334,206,387,300,410,535,430,200,459,0,475])
            poly(0x0B1935,[960,340,864,402,741,458,670,506,960,530])
            for (x,y) in [(222.0,402.0),(292,418),(380,430)] {
                box(x-29,y-34,58,39,0xB34654)
                poly(0xE9D1DD,[x-37,y-34,x,y-66,x+39,y-34])
                poly(0x222944,[x-37,y-34,x,y-66,x-10,y-34])
                box(x-16,y-20,8,13,0xFFCD75)
                box(x+5,y-20,8,13,0xFFCC6D)
                box(x-15,y+35,5,28,0xFFCB69,0.4)
            }
            ridge(586,34,0x0D1531,13)
        }
        let bytes = c.data!.assumingMemoryBound(to:UInt8.self)
        for i in stride(from:102*1920*4,to:1200*1920*4,by:4) where bytes[i+3] == 255 {
            let d = Int(rand()*13)-6
            for j in 0...2 { bytes[i+j] = UInt8(clamping:Int(bytes[i+j])+d) }
        }
        box(0,0,960,52,0xF8F7F9)
        box(0,51,960,1,0,0.18)
        for (i,col) in [0xFF5F57,0xFEBB2E,0x28C840].enumerated() { moon(25+23*Double(i),26,6.6,col) }
        c.words(names[index]+".png",128,33,18,.title,0x28272D,align:0,tracking:-0.02)
        for (i,name) in ["sidebar.left","magnifyingglass.minus","magnifyingglass.plus","square.and.arrow.up","pencil.tip.crop.circle","magnifyingglass"].enumerated() {
            if let icon = NSImage(systemSymbolName:name,accessibilityDescription:nil)?
                .withSymbolConfiguration(.init(pointSize:22,weight:.medium)),
               let art = icon.cgImage(forProposedRect:nil,context:nil,hints:nil) {
                let x:Double = i == 0 ? 98:708+43*Double(i)
                let s = 23.0/Double(max(art.width,art.height))
                let w = Double(art.width)*s, h = Double(art.height)*s
                c.photo(art,CGRect(x:x-w/2,y:26-h/2,width:w,height:h),alpha:0.64)
            }
        }
        c.setStrokeColor(ink(white,0.42))
        c.setLineWidth(2)
        c.addPath(shape(b,18))
        c.strokePath()
        return c.makeImage()!
    }
}
