import AppKit

// No window server, AX or Screen Recording required. Exercise the same
// mixture as PreviewBench using only software-rendered pixels.
@main struct SnapshotTests {
    static func keyboardPeek() {
        let state = PickerState()
        let a = WindowID(pid:10,token:1), b = WindowID(pid:10,token:2)
        state.cards = [Card(id:a,title:"A",status:"",current:true),Card(id:b,title:"B",status:"",current:false)]
        state.hover = a
        state.selected = b
        func check(_ expected:WindowID?) {
            precondition(PeekInput.keyboard.target(in:state) == expected)
        }
        check(b)
        precondition(PeekInput.pointer.target(in:state) == a)
        state.edge = .bottom
        check(nil)
        state.edge = nil
        state.profile.peek = false
        check(nil)
        state.profile.peek = true
        state.fileDrag = true
        check(nil)
        precondition(PeekInput.pointer.target(in:state) == nil)
        state.fileDrag = false
        state.cards[1].enabled = false
        check(nil)
        state.cards[1].enabled = true
        state.windowFilter = WindowFilter(state.cards,selected:b)
        check(nil)
        state.windowFilter = nil
        state.applications = ApplicationBar(order:["app"],selected:"app",width:800,inWindows:false,status:.ready) {
            .init(id:$0,name:"Test",icon:nil)
        }
        check(nil)
        state.applications?.inWindows = true
        check(b)
        state.applications?.status = .loading
        check(nil)
        state.applications?.status = .ready
        state.options.setPrivacy(.titlesOnly,for:"app")
        check(nil)
        state.options.setPrivacy(.private,for:"app")
        check(nil)
        state.options.setPrivacy(.normal,for:"app")
        state.layout = PickerLayout(profile:Profile(style:.list),count:2,available:CGSize(width:800,height:450))
        check(nil)
        print("Keyboard peek input, app rail, drag and privacy PASS")
    }

    static func auditOrder() {
        var audit = PreviewAudit()
        func next() -> [CGWindowID] { audit.next { $0 } }
        precondition(next().isEmpty)
        for id:CGWindowID in 1...8 { audit.insert(id) }
        precondition(next() == [1,2,3,4,5])
        audit.remove(3)
        audit.remove(6)
        precondition(next() == [7,8,1,2,4])
        audit.remove(8)
        precondition(next() == [5,7,1,2,4])
        for id:CGWindowID in 1...8 { audit.remove(id) }
        precondition(next().isEmpty)

        precondition(PreviewWindow.auditIDs([]) == nil)
        precondition(PreviewWindow.auditIDs([0]) == nil)
        let ids:[CGWindowID] = [1,42,CGWindowID.max]
        let request = PreviewWindow.auditIDs(ids)!
        precondition(CFArrayGetCount(request) == ids.count)
        for (index,id) in ids.enumerated() {
            precondition(UInt(bitPattern:CFArrayGetValueAtIndex(request,index)) == UInt(id))
        }
        func row(_ id:CGWindowID,_ sharing:Int = 1) -> [String:Any] {
            [kCGWindowNumber as String:id,kCGWindowOwnerPID as String:pid_t(23),
             kCGWindowSharingState as String:sharing,kCGWindowLayer as String:0,
             kCGWindowBounds as String:CGRect(x:0,y:0,width:900,height:600).dictionaryRepresentation]
        }
        let rows = [row(3,0),row(2),row(4,2)]
        precondition(PreviewWindow.retainable(rows,id:2,pid:23,minimized:false))
        precondition(PreviewWindow.retainable(rows,id:4,pid:23,minimized:false))
        precondition(!PreviewWindow.retainable(rows,id:2,pid:24,minimized:true))
        precondition(!PreviewWindow.retainable(rows,id:3,pid:23,minimized:true))
        precondition(!PreviewWindow.retainable(rows,id:7,pid:23,minimized:false))
        precondition(PreviewWindow.retainable(rows,id:7,pid:23,minimized:true))
        precondition(!PreviewWindow.retainable(rows+[row(2)],id:2,pid:23,minimized:false))
        print("Audit IDs, missing rows, sharing and ownership PASS")
    }

    // Measure only the selection of entries for the next permission sweep.
    // Excludes IPC and capture. Match the old sorted lookup and verify order.
    static func compareAudit(count:Int) {
        let entries = Dictionary(uniqueKeysWithValues:(1...count).map { (CGWindowID($0),$0) })
        let repeats = 5000
        var audit = PreviewAudit()
        for id in entries.keys.sorted() { audit.insert(id) }
        var index = 0
        func measure(_ batch:()->[Int]) -> (Int,Double) {
            var sum = 0
            let start = clock()
            for _ in 0..<repeats { sum += batch().reduce(0,+) }
            return (sum,Double(clock()-start)*1e6/Double(CLOCKS_PER_SEC)/Double(repeats))
        }
        let before = measure {
            let ids = entries.keys.sorted()
            let batch = (0..<min(5,ids.count)).compactMap { entries[ids[(index+$0)%ids.count]] }
            index = (index+batch.count)%ids.count
            return batch
        }
        let after = measure { audit.next { entries[$0] } }
        precondition(before.0 == after.0)
        print("Audit \(count) windows, CPU µs/batch over \(repeats) batches",String(format:"%.3f → %.3f",before.1,after.1))
    }

    static func image(_ seed:Int,width:Int = 1024,height:Int = 640,blank:Bool = false) -> CGImage {
        let context = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:4*width,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue |
                CGBitmapInfo.byteOrder32Little.rawValue)!
        if !blank {
            let bytes = context.data!.assumingMemoryBound(to:UInt32.self)
            var value = UInt32(seed+11)
            for i in 0..<(width*height) {
                value = value &* 1664525 &+ 1013904223
                let x = i%width, y = i/width
                let tone = x < width/4 ? value >> 8 : UInt32((y/17 + x/310 + seed) % 40) &* 0x020303
                bytes[i] = 0xff000000 | tone
            }
        }
        return context.makeImage()!
    }

    // Run in a separate process to keep other tests out of the footprint.
    // Retain the same 12 cards throughout two rounds of large previews.
    @MainActor static func peekTiming() async {
        func usage() -> (cpu:Double,memory:Double) {
            var info = rusage_info_v4()
            let result = withUnsafeMutablePointer(to:&info) { p in
                p.withMemoryRebound(to:rusage_info_t?.self,capacity:1) { proc_pid_rusage(getpid(),RUSAGE_INFO_V4,$0) }
            }
            var r = rusage()
            precondition(result == 0 && getrusage(RUSAGE_SELF,&r) == 0)
            let cpu = Double(r.ru_utime.tv_sec+r.ru_stime.tv_sec)*1000 + Double(r.ru_utime.tv_usec+r.ru_stime.tv_usec)/1000
            return (cpu,Double(info.ri_phys_footprint)/1048576)
        }
        var frames = [PreviewPixels](),budget = PreviewBudget()
        for i in 0..<20 {
            frames.append(PreviewPixels(image(i,width:1800,height:1125)))
            for id in budget.record(CGWindowID(i)) { frames[Int(id)].compact() }
            await Task.yield()
        }
        let deadline = ProcessInfo.processInfo.systemUptime+4
        while frames.prefix(16).contains(where:{ $0.byteCount >= 1800*1125*4 }) {
            precondition(ProcessInfo.processInfo.systemUptime < deadline,"Compression failed")
            try? await Task.sleep(nanoseconds:1_000_000)
        }
        var cards = [NSImage]()
        for frame in frames.prefix(12) {
            guard let cg = await frame.read() else { fatalError("Missing card") }
            cards.append(NSImage(cgImage:cg,size:.zero))
        }
        let opened = usage()
        for i in 0..<24 {
            guard let cg = await frames[i%12].read(),cg.width == 1800 else { fatalError("Missing large preview") }
        }
        let end = usage()
        withExtendedLifetime((cards,frames)) {
            print(String(format:"12 cards %.2f MiB, 24 peeks %.2f MiB, peek CPU %.2f ms",
                         opened.memory,end.memory,end.cpu-opened.cpu))
        }
    }

    @MainActor static func main() async {
        if CommandLine.arguments.contains("--peek-timing") { await peekTiming();return }
        keyboardPeek()
        auditOrder()
        if CommandLine.arguments.contains("--timing") {
            compareAudit(count:12)
            compareAudit(count:96)
        }
        let original = CGSize(width:1280,height:800)
        let full = image(2,width:1800,height:1125)
        precondition(PreviewWindow.canReplace(full,original:original,previous:1800))
        precondition(!PreviewWindow.canReplace(image(2),original:original,previous:1800))
        precondition(!PreviewWindow.canReplace(image(2,width:1800,height:1125,blank:true),original:original,previous:1800))
        precondition(!PreviewWindow.canReplace(image(2,width:192,height:120),original:original,previous:1024))
        precondition(!PreviewWindow.canReplace(image(2,width:1024,height:990),original:original,previous:1024))
        precondition(!PreviewWindow.canReplace(image(2,width:480,height:300),
            original:CGSize(width:480,height:300),previous:1024))

        var budget = PreviewBudget()
        var storage = [CGWindowID:PreviewPixels]()
        var raw = 0
        let ids = (1...12).map(CGWindowID.init)
        func compact(_ targets:[CGWindowID]) {
            for id in targets { storage[id]!.compact(constrained:budget.capacity < 4) }
        }
        func settled() async -> Int {
            let deadline = ProcessInfo.processInfo.systemUptime + 4
            while storage.contains(where:{ id,pixels in
                !budget.recent.contains(id) && pixels.byteCount >= 1024*640*4
            }) {
                precondition(ProcessInfo.processInfo.systemUptime < deadline,"Compression failed")
                try? await Task.sleep(nanoseconds:5_000_000)
            }
            return storage.values.reduce(0) { $0 + $1.byteCount }
        }
        for id in ids {
            let pixels = PreviewPixels(image(Int(id)-1))
            raw += pixels.byteCount
            storage[id] = pixels
            compact(budget.record(id))
        }
        precondition(budget.recent == Array(ids.suffix(4)))
        let normal = await settled()
        guard let visible = await storage[10]?.read() else { fatalError("Missing hot frame") }
        compact(budget.adjust(.warning))
        precondition(budget.recent == [12])
        let warning = await settled()
        let packed = await storage[10]?.read()
        precondition(visible === packed,"A visible frame was decoded again while compacting")
        compact(budget.adjust(.critical))
        precondition(budget.recent.isEmpty && budget.adjust(.critical).isEmpty)
        let critical = await settled()
        print("12 frames, bytes. Raw",raw,"normal",normal,"warning",warning,"critical",critical)
        precondition(critical < warning && warning < normal && normal < raw)
        // A visible card and the large preview should share a single decode.
        // Only the compressed pixels should remain when both are released.
        weak var released:CGImage?
        do {
            guard let card = await storage[1]?.read(),let peek = await storage[1]?.read() else {
                fatalError("Missing compressed frame")
            }
            precondition(card === peek)
            released = card
        }
        precondition(released == nil)
        for id in ids {
            let expected = image(Int(id)-1)
            guard let actual = await storage[id]?.read(),
                  let a = expected.dataProvider?.data, let b = actual.dataProvider?.data,
                  CFEqual(a,b),expected.bitmapInfo == actual.bitmapInfo,
                  expected.bytesPerRow == actual.bytesPerRow,expected.colorSpace == actual.colorSpace
            else { fatalError("Changed frame \(id)") }
        }
        precondition(budget.adjust(.normal).isEmpty)
        for id in ids.suffix(4) { precondition(budget.record(id).isEmpty) }
        precondition(budget.record(9).isEmpty && budget.recent == [10,11,12,9])
        budget.forget(11)
        precondition(budget.recent == [10,12,9])
        print("Snapshot quality, memory pressure and lossless restore PASS")
    }
}
