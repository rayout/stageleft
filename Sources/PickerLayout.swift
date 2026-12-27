import Foundation

// Dimensions are independent of captured images. Leaving space for the actual
// Dock icon matters when the Dock auto-hides and visibleFrame spans the whole screen.
struct PickerLayout: Equatable {
    static let header: CGFloat = 60
    static let margin: CGFloat = 24
    static let gap: CGFloat = 8
    let style: Presentation
    let vertical: Bool
    let columns: Int
    let tile: CGSize
    let size: CGSize
    let capacity: Int

    // Allow high-quality downsampling on Retina. The stack is much wider
    // than a strip at the same size setting. A card has 8pt padding per side.
    var previewPixels: Int {
        min(1280,max(1,Int(ceil((tile.width-16)*4))))
    }

    // Compare the actual fit, including portrait windows. A small Stage
    // Manager surface must not displace a clear, verified snapshot.
    func preferSaved(live:CGSize,saved:CGSize) -> Bool {
        let area = CGSize(width:max(1,tile.width-16),height:max(1,tile.height-52))
        func density(_ size:CGSize) -> CGFloat { max(size.width/area.width,size.height/area.height) }
        return density(live) < 2 && density(saved) > density(live)*1.25
    }

    // Keep the application rail width fixed as the window count changes.
    // The title, rail and hints occupy 172 points including padding.
    static let applicationHeader: CGFloat = 172
    init(applications requested:Profile, available:CGSize, images:Bool, count:Int? = nil) {
        let automatic = requested.style == .auto
        let profile = requested.resolved(for:count ?? 0)
        let level = min(2,max(0,profile.size))
        let width = min(max(1,available.width-Self.margin),CGFloat(192+(automatic ? 2:level)*52)*3+Self.gap*2)
        let height = max(1,available.height-Self.applicationHeader)
        let list = !images || profile.style == .list || width < 176 || height < 130
        if automatic, !list, profile.style == .grid, let count {
            let space = CGSize(width:width+Self.margin,height:height+Self.header)
            let grid = PickerLayout(profile:profile,count:count,available:space)
            style = grid.style
            columns = grid.columns
            vertical = grid.vertical
            tile = grid.tile
            capacity = grid.capacity
            size = CGSize(width:space.width,height:grid.size.height-Self.header+Self.applicationHeader)
            return
        }
        columns = 1
        style = list ? .list:.strip
        vertical = list
        if list {
            tile = CGSize(width:width,height:CGFloat(32+level*7))
            capacity = min(automatic ? 8:4,max(1,Int((height+4)/(tile.height+4))))
            size = CGSize(width:width+Self.margin,
                          height:min(height,(tile.height+4)*CGFloat(capacity)-4)+Self.applicationHeader)
        } else {
            let desired = CGFloat(192+level*52)
            capacity = min(3,max(1,Int((width+Self.gap)/(desired*0.8+Self.gap))))
            let w = min(desired,floor((width+Self.gap)/CGFloat(capacity))-Self.gap)
            tile = CGSize(width:w,height:min(height,round(w*0.60)+50))
            size = CGSize(width:width+Self.margin,height:tile.height+Self.applicationHeader)
        }
    }

    func visibleRange(selected:Int, count:Int) -> Range<Int> {
        let start = min(max(0,selected-capacity/2),max(0,count-capacity))
        return start..<min(count,start+capacity)
    }

    static func area(in frame: CGRect, icon: CGRect?, edge: Edge?) -> CGRect {
        var result = frame.insetBy(dx:12,dy:12)
        guard let icon, let edge else { return result }
        switch edge {
        case .left:
            let x = max(result.minX,icon.maxX+10)
            result = CGRect(x:x,y:result.minY,width:max(0,result.maxX-x),height:result.height)
        case .right:
            result.size.width = max(0,min(icon.minX-10,result.maxX)-result.minX)
        case .bottom:
            let y = max(result.minY,icon.maxY+10)
            result = CGRect(x:result.minX,y:y,width:result.width,height:max(0,result.maxY-y))
        }
        return result
    }

    init(profile requestedProfile:Profile, count:Int, available:CGSize, edge:Edge? = nil, images:Bool = true) {
        let n = max(1,count)
        let profile = requestedProfile.resolved(for:n)
        let level = min(2,max(0,profile.size))
        let maxWidth = max(1,available.width-Self.margin)
        let maxHeight = max(1,available.height-Self.header)
        var requested: Presentation = images && maxWidth >= 176 && maxHeight >= 130 ? profile.style : .list
        let w = min(maxWidth,CGFloat(192+level*52))
        let h = min(maxHeight,round(w*0.60)+50)
        let gap = Self.gap
        let alongSide = edge == .left || edge == .right
        if requested == .fan && (maxWidth < w+46 || maxHeight < h+46 ||
                n > 1 && (alongSide ? maxHeight < 2*h+54 : maxWidth < 2*w+54)) { requested = .list }
        if requested == .stack && (maxWidth < 240 || maxHeight < 160) { requested = .list }
        let content: CGSize
        switch requested {
        case .list:
            style = .list
            columns = 1
            vertical = true
            tile = CGSize(width:min(maxWidth,CGFloat(336+level*58)),height:CGFloat(32+level*7))
            capacity = max(1,Int((maxHeight+4)/(tile.height+4)))
            content = CGSize(width:tile.width,height:min(maxHeight,CGFloat(n)*(tile.height+4)-4))
        case .grid:
            style = .grid
            vertical = true
            tile = CGSize(width:w,height:h)
            let fit = max(1,Int((maxWidth+gap)/(w+gap)))
            columns = min(fit,max(1,Int(ceil(sqrt(Double(n))))))
            let rows = (n+columns-1)/columns
            capacity = columns * max(1,Int((maxHeight+gap)/(h+gap)))
            content = CGSize(width:CGFloat(columns)*(w+gap)-gap,height:min(maxHeight,CGFloat(rows)*(h+gap)-gap))
        case .fan:
            style = .fan
            columns = 1
            vertical = alongSide
            tile = CGSize(width:w,height:h)
            let room = alongSide ? maxHeight : maxWidth
            capacity = min(n,5,max(1,Int((room-46+gap)/((alongSide ? h:w)+gap))))
            let width = alongSide ? w : CGFloat(capacity)*(w+gap)-gap
            let height = alongSide ? CGFloat(capacity)*(h+gap)-gap : h
            content = CGSize(width:width+46,height:height+46)
        case .stack:
            style = .stack
            columns = 1
            vertical = false
            capacity = 1
            let width = min(maxWidth-54,CGFloat(290+level*80))
            let height = min(maxHeight-30,round(width*0.60)+50)
            tile = CGSize(width:width,height:height)
            content = CGSize(width:width+54,height:height+30)
        case .strip, .auto:
            style = .strip
            columns = 1
            vertical = alongSide
            tile = CGSize(width:w,height:h)
            capacity = max(1,Int((alongSide ? maxHeight+gap : maxWidth+gap)/(alongSide ? h+gap : w+gap)))
            content = alongSide
                ? CGSize(width:w,height:min(maxHeight,CGFloat(n)*(h+gap)-gap))
                : CGSize(width:min(maxWidth,CGFloat(n)*(w+gap)-gap),height:h)
        }
        size = CGSize(width:min(available.width,content.width+Self.margin),
                      height:min(available.height,content.height+Self.header))
    }
}
