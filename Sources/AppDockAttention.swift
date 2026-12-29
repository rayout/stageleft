import AppKit
import Combine

// Listen for the same attention requests as the system Dock. The notification
// is only a wake-up signal. Resolve current state by PID, never by display name
// or by reading notification contents, window titles or unread counts.
final class AppDockAttention:ObservableObject {
    @Published private(set) var since = [String:TimeInterval]()
    var changed:()->Void = {}
    private let queue = DispatchQueue(label:"local.stageleft.appdock.attention",qos:.utility)
    private var owners = [pid_t:NSRunningApplication]()
    private var requesting = Set<pid_t>()
    private var listener:Process?
    private var retry:DispatchWorkItem?
    private var pending:DispatchWorkItem?
    private var revision = 0

    func track(_ apps:[NSRunningApplication]) {
        guard !apps.isEmpty else { stop();return }
        let next = Dictionary(grouping:apps,by:\.processIdentifier).compactMapValues(\.first)
        let changed = owners != next
        if changed { requesting = requesting.filter { owners[$0] == next[$0] } }
        owners = next
        publish()
        if listener == nil,retry == nil { listen() }
        else if changed { refresh() }
    }

    deinit { disconnect() }

    private func disconnect() {
        revision &+= 1
        retry?.cancel()
        retry = nil
        pending?.cancel()
        pending = nil
        if let listener {
            self.listener = nil
            (listener.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
            if listener.isRunning { listener.terminate() }
        }
    }

    func stop() {
        disconnect()
        owners.removeAll()
        requesting.removeAll()
        if !since.isEmpty { since = [:] }
    }

    private static func command(_ arguments:[String],output:Pipe) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/lsappinfo")
        process.arguments = ["-currentSession","-nonames"] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        return process
    }

    private func listen() {
        let pipe = Pipe()
        // Bound the lifetime of a listener orphaned by a force quit. Starting
        // a new listener also reads any requests already in progress.
        let process = Self.command(["listen","+wantsAttentionChanged","--","wait","-duration","300"],output:pipe)
        let start = ProcessInfo.processInfo.systemUptime
        pipe.fileHandleForReading.readabilityHandler = { [weak self,weak process] handle in
            guard !handle.availableData.isEmpty else { handle.readabilityHandler = nil;return }
            DispatchQueue.main.async {
                guard let self,let process,self.listener === process else { return }
                self.refresh()
            }
        }
        process.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async {
                guard let self,self.listener === ended else { return }
                self.listener = nil
                self.reconnect(after:ProcessInfo.processInfo.systemUptime-start > 10 ? 0.1:15)
            }
        }
        listener = process
        do {
            try process.run()
            refresh()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            listener = nil
            reconnect(after:15)
        }
    }

    private func reconnect(after delay:TimeInterval) {
        let work = DispatchWorkItem { [weak self] in
            guard let self,!self.owners.isEmpty else { return }
            self.retry = nil
            self.listen()
        }
        retry = work
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }

    private func refresh(retrying:Bool = false) {
        pending?.cancel()
        revision &+= 1
        let stamp = revision,pids = Set(owners.keys)
        let work = DispatchWorkItem { [weak self] in
            let result = Self.snapshot(pids)
            DispatchQueue.main.async {
                guard let self,stamp == self.revision else { return }
                self.pending = nil
                guard let result else {
                    if !retrying { self.refresh(retrying:true) }
                    return
                }
                self.requesting = result
                self.publish()
            }
        }
        pending = work
        queue.asyncAfter(deadline:.now()+(retrying ? 0.4:0.035),execute:work)
    }

    private func publish() {
        let now = ProcessInfo.processInfo.systemUptime
        var next = [String:TimeInterval]()
        requesting = requesting.filter { pid in
            guard let app = owners[pid],!app.isTerminated,!app.isActive,let id = app.bundleIdentifier else { return false }
            next[id] = since[id] ?? now
            return true
        }
        guard next != since else { return }
        since = next
        changed()
    }

    static func snapshot(_ pids:Set<pid_t>) -> Set<pid_t>? {
        guard !pids.isEmpty else { return [] }
        let pipe = Pipe()
        let fields = pids.flatMap { ["info","-only","pid","-only","LSWantsAttention",String($0),"--"] }
        let process = command(["-all"] + fields,output:pipe)
        do { try process.run() } catch { return nil }
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+2) { [weak process] in
            if let process,process.isRunning { process.terminate() }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return requestingPIDs(String(decoding:data,as:UTF8.self)).intersection(pids)
    }

    static func requestingPIDs(_ output:String) -> Set<pid_t> {
        var result = Set<pid_t>()
        for record in output.components(separatedBy:"---") {
            guard record.range(of:#""LSWantsAttention"\s*=\s*(true|1)\b"#,options:.regularExpression) != nil,
                  let range = record.range(of:#""pid"\s*=\s*\d+"#,options:.regularExpression),
                  let pid = pid_t(record[range].drop(while:{ !$0.isNumber })),pid > 0 else { continue }
            result.insert(pid)
        }
        return result
    }
}
