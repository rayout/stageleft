import AppKit

// Everything below uses AX coordinates (global origin at the top left).
struct AppDockFitArea {
    let display:CGRect
    let visible:CGRect
    let dock:CGRect
    let edge:Edge

    static func titleContains(_ point:CGPoint,in frame:CGRect) -> Bool {
        frame.contains(point) && point.y-frame.minY <= 56 &&
            point.x-frame.minX > 74 && frame.maxX-point.x > 5
    }

    func available(strip:CGRect?) -> CGRect {
        var left = visible.minX, right = visible.maxX, bottom = visible.maxY
        if dock.intersects(visible) {
            switch edge {
            case .left: left = max(left,dock.maxX+4)
            case .right: right = min(right,dock.minX-4)
            case .bottom: bottom = min(bottom,dock.minY-4)
            }
        }
        // The Stage Manager list can be empty, hidden, or on another display.
        // Overlapping reservations on one edge occupy the same space.
        if let strip,strip.width > 24,strip.width < display.width*0.3,strip.height > 24,
           display.contains(CGPoint(x:strip.midX,y:strip.midY)) {
            if abs(strip.minX-display.minX) <= 48 { left = max(left,strip.maxX+4) }
            else if abs(strip.maxX-display.maxX) <= 48 { right = min(right,strip.minX-4) }
        }
        return CGRect(x:ceil(left),y:visible.minY,width:floor(right)-ceil(left),height:floor(bottom)-visible.minY)
    }

    func destination(from before:CGRect,native:CGRect,strip:CGRect?,restore:CGRect? = nil) -> CGRect? {
        // Only a native expansion to desktop height qualifies. Leave text
        // selection, ordinary resize, minimization and native restore alone.
        guard !WindowImageRef.sameFrame(before,native),
              native.width > before.width+1 || native.height > before.height+1,
              abs(native.minY-visible.minY) <= 24,abs(native.maxY-visible.maxY) <= 24,
              native.minX >= display.minX-2,native.maxX <= display.maxX+2,
              native.width >= visible.width*0.7 else { return nil }
        if let restore,visible.insetBy(dx:-2,dy:-2).contains(restore) { return restore }
        let target = native.intersection(available(strip:strip))
        guard target.width >= 320,target.height >= 200,!WindowImageRef.sameFrame(target,native) else { return nil }
        return target
    }

    func recentWindows() -> CGRect? {
        let id = "com.apple.WindowManager"
        guard let settings = UserDefaults.standard.persistentDomain(forName:id),
              settings["GloballyEnabled"] as? Bool == true,settings["AutoHide"] as? Bool != true,
              Access.allowed(id),let manager = NSRunningApplication.runningApplications(withBundleIdentifier:id).first
        else { return nil }
        let root = Access.element(manager.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.07)
        for group in root.children where group.role == kAXGroupRole && WindowImageRef.sameFrame(group.rect,display) {
            guard let list = group.children.first(where:{ $0.role == kAXListRole }),!list.children.isEmpty else { continue }
            return list.rect
        }
        return nil
    }
}

// Observe the existing click stream, never swallow a click or resize a
// background app. Only the two clicks of the same gesture share an AX target.
final class AppDockWindowFit {
    private final class Click {
        let app:NSRunningApplication
        let point:CGPoint
        let area:AppDockFitArea
        // Accessed only by the serial fit queue.
        var initial:(window:AXUIElement,frame:CGRect)?
        var strip:CGRect?
        init(_ app:NSRunningApplication,_ point:CGPoint,_ area:AppDockFitArea) {
            self.app = app
            self.point = point
            self.area = area
        }
    }

    private let queue = DispatchQueue(label:"local.stageleft.appdock.fit",qos:.userInitiated)
    private var click:Click?
    private var read:DispatchWorkItem?
    private var write:DispatchWorkItem?
    // Some applications forget their restore frame after an AX resize.
    private var restored = [(window:AXUIElement,adjusted:CGRect,original:CGRect)]()

    func cancel(for owner:NSRunningApplication? = nil) {
        if let owner,owner != click?.app { return }
        read?.cancel()
        write?.cancel()
        read = nil
        write = nil
        click = nil
    }

    func reset() {
        cancel()
        queue.async { [weak self] in self?.restored.removeAll() }
    }

    func begin(_ app:NSRunningApplication,point:CGPoint,area:AppDockFitArea) {
        let first = Click(app,point,area)
        click = first
        weak var job:DispatchWorkItem?
        let task = DispatchWorkItem {
            guard let job,!job.isCancelled,let id = app.bundleIdentifier,Access.allowed(id),
                  let window = Access.element(app.processIdentifier).focused else { return }
            AXUIElementSetMessagingTimeout(window,0.08)
            guard !job.isCancelled,window.role == kAXWindowRole,window.subrole == kAXStandardWindowSubrole,
                  window.read("AXFullScreen",as:Bool.self) == false,!window.minimized,
                  let frame = window.rect,AppDockFitArea.titleContains(point,in:frame),
                  area.display.contains(CGPoint(x:frame.midX,y:frame.midY)) else { return }
            first.initial = (window,frame)
            if !job.isCancelled { first.strip = area.recentWindows() }
        }
        job = task
        read = task
        queue.async(execute:task)
    }

    func finish(_ point:CGPoint,owner:NSRunningApplication) {
        guard let first = click,write == nil,first.app == owner,
              abs(first.point.x-point.x) < 8,abs(first.point.y-point.y) < 8 else { cancel();return }
        let drags = CGEventSource.counterForEventType(.combinedSessionState,eventType:.leftMouseDragged)
        let deadline = ProcessInfo.processInfo.systemUptime+0.65
        weak var job:DispatchWorkItem?
        let task = DispatchWorkItem { [weak self] in
            guard let self,let job,let (window,before) = first.initial,let id = first.app.bundleIdentifier else { return }
            func current() -> Bool {
                !job.isCancelled && ProcessInfo.processInfo.systemUptime < deadline &&
                first.app.isActive && !first.app.isTerminated && !CGEventSource.buttonState(.combinedSessionState,button:.left) &&
                CGEventSource.counterForEventType(.combinedSessionState,eventType:.leftMouseDragged) == drags
            }
            // A native zoom may briefly stop answering AX. Stay within the
            // same deadline and require two stable frames from this window.
            var last:CGRect?
            for _ in 0..<7 {
                guard current() else { return }
                guard let frame = window.rect else {
                    last = nil
                    Thread.sleep(forTimeInterval:0.03)
                    continue
                }
                if WindowImageRef.sameFrame(frame,last),!WindowImageRef.sameFrame(frame,before) {
                    let prior = self.restored.first { window.matches($0.window) && WindowImageRef.sameFrame(before,$0.adjusted) }
                    guard let target = first.area.destination(from:before,native:frame,strip:first.strip,restore:prior?.original),
                          current(),Access.allowed(id),!window.minimized,window.read("AXFullScreen",as:Bool.self) == false,
                          window.matches(Access.element(first.app.processIdentifier).focused),
                          WindowImageRef.sameFrame(frame,window.rect),current() else { return }
                    guard Self.apply(target,to:window,from:frame,allowed:current) else { return }
                    self.restored.removeAll { window.matches($0.window) }
                    if prior == nil {
                        self.restored.append((window,target,before))
                        if self.restored.count > 32 { self.restored.removeFirst() }
                    }
                    return
                }
                last = frame
                Thread.sleep(forTimeInterval:0.045)
            }
        }
        job = task
        write = task
        queue.asyncAfter(deadline:.now()+0.18,execute:task)
    }

    private static func apply(_ target:CGRect,to window:AXUIElement,from frame:CGRect,allowed:()->Bool) -> Bool {
        var writable = DarwinBoolean(false)
        for key in [kAXSizeAttribute,kAXPositionAttribute] {
            guard AXUIElementIsAttributeSettable(window,key as CFString,&writable) == .success,writable.boolValue else { return false }
        }
        var size = target.size,point = target.origin
        guard let value = AXValueCreate(.cgSize,&size),let position = AXValueCreate(.cgPoint,&point),allowed(),
              AXUIElementSetAttributeValue(window,kAXSizeAttribute as CFString,value) == .success else { return false }
        if target.origin == frame.origin { return true }
        guard allowed() else { return false }
        return AXUIElementSetAttributeValue(window,kAXPositionAttribute as CFString,position) == .success
    }
}
