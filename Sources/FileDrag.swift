import AppKit

// Neither the file URLs nor their contents are needed. A previous drag can
// leave types on the drag pasteboard, so require a new generation for this press.
struct FileDrag {
    enum Hit: Equatable { case card(WindowID), step(Int) }

    private var baseline:Int?
    private var generation:Int?
    private var dwell:(Hit,TimeInterval)?
    private(set) var origin:CGPoint?
    var tracking:Bool { baseline != nil }
    var active:Bool { generation != nil }

    mutating func press(at point:CGPoint,change:Int) {
        self = FileDrag()
        baseline = change
        origin = point
    }

    mutating func inspect(at point:CGPoint,change:Int,hasFiles:()->Bool) {
        guard let baseline, let origin else { return }
        if let generation {
            if change != generation { self = FileDrag() }
            return
        }
        guard change != baseline, hypot(point.x-origin.x,point.y-origin.y) >= 4, hasFiles() else { return }
        generation = change
    }

    func valid(pressed:Int,change:Int) -> Bool {
        pressed == 1 && generation == change
    }

    mutating func hold(_ hit:Hit?,now:TimeInterval) -> Hit? {
        guard active, let hit else { dwell = nil; return nil }
        guard let (previous,start) = dwell, previous == hit else {
            dwell = (hit,now)
            return nil
        }
        guard now-start >= 0.45 else { return nil }
        dwell = (hit,now)
        return hit
    }

    mutating func resetTarget() { dwell = nil }
}
