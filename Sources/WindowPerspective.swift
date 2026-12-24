import CoreImage
import CoreImage.CIFilterBuiltins

// Stage Manager sometimes returns the projected window in its side strip.
// Only use a convex, nearly rectangular alpha outline. Do not inspect content.
enum WindowPerspective {
    static func projected(_ surface:CGSize,original:CGSize?) -> Bool {
        guard let original else { return false }
        return surface.width > 4 && surface.height > 4 && max(surface.width,surface.height) <= 360 &&
            surface.width < original.width * 0.6 && surface.height < original.height * 0.6
    }

    private struct Edge {
        let slope:CGFloat
        let start:CGFloat

        init?(_ values:[CGFloat]) {
            guard values.count == 5 else { return nil }
            // Samples at 20, 35, 50, 65 and 80 per cent. Reject broken or curved edges.
            let mean = values.reduce(0,+)/5
            let delta = 2*(values[4]-values[0]) + values[3]-values[1]
            slope = delta/1.5
            start = mean - slope/2
            guard abs(slope)<0.4 else { return nil }
            for i in values.indices {
                if abs(values[i]-start-slope*(0.2+0.15*CGFloat(i))) > 0.016 { return nil }
            }
        }

        func crossing(_ horizontal:Edge) -> CGPoint {
            let x = (start+slope*horizontal.start)/(1-slope*horizontal.slope)
            return CGPoint(x:x,y:horizontal.start+horizontal.slope*x)
        }
    }

    // At thumbnail sizes a software context avoids compiling GPU shaders on
    // the first hover. No full-size frame is passed to the correction filter.
    private static let context = CIContext(options:[.cacheIntermediates:false,.useSoftwareRenderer:true])

    static func corrected(_ image:CGImage,original:CGSize,pixels:Int) -> CGImage? {
        let n = 160
        guard original.width > 0,original.height > 0,pixels>0,
              let mask = CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:4*n,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        mask.draw(image,in:CGRect(x:0,y:0,width:n,height:n))
        guard let p = mask.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
        func edge(_ vertical:Bool,_ end:Bool) -> Edge? {
            var samples = [CGFloat]()
            for i in [32,56,80,104,128] {
                let at = (0..<n/3).first { distance in
                    let j = end ? n-1-distance:distance
                    return p[(vertical ? i*n+j : j*n+i)*4+3] >= 128
                }
                guard let at else { return nil }
                samples.append(CGFloat(end ? n-at:at)/CGFloat(n))
            }
            return Edge(samples)
        }
        guard let left=edge(true,false),let right=edge(true,true),
              let top=edge(false,false),let bottom=edge(false,true) else { return nil }
        let corners = [left.crossing(top),right.crossing(top),right.crossing(bottom),left.crossing(bottom)]
        for (i,p) in corners.enumerated() {
            let x = (i == 0 || i == 3) ? p.x:1-p.x
            let y = i<2 ? p.y:1-p.y
            guard (-0.025...0.32).contains(x),(-0.025...0.32).contains(y) else { return nil }
        }
        let points = corners.map { CGPoint(x:$0.x*CGFloat(image.width),y:(1-$0.y)*CGFloat(image.height)) }
        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = CIImage(cgImage:image)
        filter.topLeft = points[0]
        filter.topRight = points[1]
        filter.bottomRight = points[2]
        filter.bottomLeft = points[3]
        guard let flat=filter.outputImage,flat.extent.width>1,flat.extent.height>1 else { return nil }
        // A rectified strip item is still a small raster. Do not let a
        // resample masquerade as an original suitable for a large preview.
        let scale = min(CGFloat(pixels)/max(original.width,original.height),
                        min(flat.extent.width,CGFloat(image.width))/original.width,
                        min(flat.extent.height,CGFloat(image.height))/original.height)
        let size = CGSize(width:max(1,round(original.width*scale)),height:max(1,round(original.height*scale)))
        let normalized = flat.transformed(by:CGAffineTransform(translationX:-flat.extent.minX,y:-flat.extent.minY))
        let result = normalized.transformed(by:CGAffineTransform(scaleX:size.width/flat.extent.width,
                                                               y:size.height/flat.extent.height))
        return context.createCGImage(result,from:CGRect(origin:.zero,size:size))
    }
}
