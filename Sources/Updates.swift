import Combine
import Foundation

// Only open the official release page, never an arbitrary URL supplied by a response.
struct Release: Equatable, Sendable {
    let tag: String
    let version: String
    private let numbers: [Int]

    init?(_ tag: String) {
        guard tag.utf8.count <= 30 else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), parts.allSatisfy({ part in
            (1...9).contains(part.utf8.count) && (part.count == 1 || part.first != "0") &&
                part.utf8.allSatisfy { (48...57).contains($0) }
        }) else { return nil }
        self.tag = tag
        self.version = version
        numbers = parts.compactMap { Int($0) } + Array(repeating: 0, count: 3 - parts.count)
    }

    var page: URL { URL(string: "https://github.com/rayout/stageleft/releases/tag/" + tag)! }
    var notesURL: URL { URL(string:"https://raw.githubusercontent.com/rayout/stageleft/" + tag + "/App/WhatsNew.json")! }

    func isNewer(than installed: String) -> Bool {
        guard let local = Release(installed) else { return false }
        return local.numbers.lexicographicallyPrecedes(numbers)
    }
}

// The tag pins both translations to the exact release. No language, user
// preferences or window data have to be sent to a translation service.
struct ReleaseNotes:Codable,Equatable,Sendable {
    struct Copy:Codable,Equatable,Sendable {
        let summary:String
        let items:[String]

        var valid:Bool {
            func plain(_ text:String,limit:Int) -> Bool {
                !text.isEmpty && text.count <= limit &&
                    text == text.trimmingCharacters(in:.whitespacesAndNewlines) &&
                    text.rangeOfCharacter(from:.controlCharacters.union(.newlines)) == nil
            }
            return plain(summary,limit:46) && (1...3).contains(items.count) &&
                Set(items).count == items.count && items.allSatisfy { plain($0,limit:135) }
        }
    }

    static let maxBytes = 8192
    let version:String
    let ru:Copy
    let en:Copy

    var localized:Copy { InterfaceLanguage.current == .ru ? ru:en }

    static func decode(_ data:Data,for release:Release) -> Self? {
        guard data.count <= maxBytes,let notes = try? JSONDecoder().decode(Self.self,from:data),
              notes.version == release.version,notes.ru.valid,notes.en.valid,
              notes.ru.items.count == notes.en.items.count else { return nil }
        return notes
    }
}

enum GitHubReleases {
    static let endpoint = URL(string: "https://github.com/rayout/stageleft/releases/latest")!

    // GitHub points /latest to the stable release. Read the response header
    // only, without following a redirect or downloading the release page.
    static func release(from response: URLResponse) throws -> Release {
        guard let http = response as? HTTPURLResponse, http.url == endpoint,
              [302, 307].contains(http.statusCode),
              let location = http.value(forHTTPHeaderField: "Location"),
              let tag = location.split(separator: "/").last,
              let release = Release(String(tag)), release.page.absoluteString == location
        else { throw URLError(.badServerResponse) }
        return release
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static func session(timeout:TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = timeout
        return URLSession(configuration:config)
    }

    static func latest() async throws -> Release {
        let session = session(timeout:15)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: endpoint, timeoutInterval: 10)
        request.setValue("StageLeft", forHTTPHeaderField: "User-Agent")
        request.httpMethod = "HEAD"
        let (_, response) = try await session.data(for: request, delegate: NoRedirects())
        return try release(from: response)
    }

    static func notes(for release:Release) async throws -> Data {
        let session = session(timeout:4)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url:release.notesURL,timeoutInterval:4)
        request.setValue("StageLeft",forHTTPHeaderField:"User-Agent")
        let (bytes,response) = try await session.bytes(for:request,delegate:NoRedirects())
        guard let http = response as? HTTPURLResponse,http.statusCode == 200,
              http.url == release.notesURL,http.expectedContentLength <= ReleaseNotes.maxBytes
        else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < ReleaseNotes.maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    enum Status { case idle, checking, current, available, failed }

    let installed: String
    @Published private(set) var status: Status = .idle
    @Published private(set) var available: Release?
    @Published private(set) var notes: ReleaseNotes?
    @Published private(set) var lastChecked: Date?
    @Published private(set) var unread = false {
        didSet { badgeChanged?() }
    }
    @Published private(set) var automatic: Bool
    var badgeChanged: (() -> Void)?

    private let defaults: UserDefaults
    private let fetch: () async throws -> Release
    private let fetchNotes: (Release) async throws -> Data
    static let notesKey = "releaseNotes.1"
    private var timer: Task<Void, Never>?
    private var request: Task<Void, Never>?

    init(defaults: UserDefaults,
         installed: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
         fetchNotes: @escaping (Release) async throws -> Data = GitHubReleases.notes,
         fetch: @escaping () async throws -> Release = GitHubReleases.latest) {
        self.defaults = defaults
        self.installed = installed
        self.fetch = fetch
        self.fetchNotes = fetchNotes
        automatic = defaults.bool(forKey: "automaticUpdateChecks")
        lastChecked = defaults.object(forKey: "releaseCheckedAt") as? Date
        if let tag = defaults.string(forKey: "releaseTag"), let release = Release(tag) {
            apply(release)
        }
    }

    deinit {
        timer?.cancel()
        request?.cancel()
    }

    // Only the app starts scheduling. Loading settings or rendering a preview is inert.
    func start() {
        guard timer == nil else { return }
        schedule()
    }

    private func apply(_ release: Release) {
        available = release.isNewer(than: installed) ? release : nil
        notes = available.flatMap { version in
            defaults.data(forKey:Self.notesKey).flatMap { ReleaseNotes.decode($0,for:version) }
        }
        status = available == nil ? .current : .available
        unread = available != nil && defaults.string(forKey: "releaseSeen") != release.version
    }

    func markSeen() {
        guard let available, unread else { return }
        defaults.set(available.version, forKey: "releaseSeen")
        unread = false
    }

    func setAutomatic(_ enabled: Bool) {
        guard automatic != enabled else { return }
        automatic = enabled
        defaults.set(enabled, forKey: "automaticUpdateChecks")
        if enabled {
            schedule()
        } else {
            timer?.cancel()
            timer = nil
            request?.cancel()
            request = nil
            if status == .checking { status = available == nil ? .idle : .available }
        }
    }

    // Persist attempts, including failed ones, so relaunching offline cannot trigger a request loop.
    static func delay(since attempt: Date?, now: Date) -> TimeInterval {
        guard let attempt, attempt <= now else { return 0 }
        return max(0, 86_400 - now.timeIntervalSince(attempt))
    }

    private func schedule() {
        guard automatic, request == nil else { return }
        let delay = Self.delay(since: defaults.object(forKey: "releaseAttempt") as? Date, now: Date())
        if delay == 0 { checkNow(); return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(60))
            if !Task.isCancelled { self?.checkNow() }
        }
    }

    func checkNow() {
        guard request == nil else { return }
        timer?.cancel()
        timer = nil
        defaults.set(Date(), forKey: "releaseAttempt")
        status = .checking
        request = Task { [weak self,fetch,fetchNotes,installed,notes] in
            do {
                try Task.checkCancellation()
                let release = try await fetch()
                try Task.checkCancellation()
                var summary:ReleaseNotes?
                if release.isNewer(than:installed) {
                    if notes?.version == release.version { summary = notes }
                    else if let data = try? await fetchNotes(release) {
                        summary = ReleaseNotes.decode(data,for:release)
                    }
                }
                guard let self, !Task.isCancelled else { return }
                // A missing translation never hides the update or reuses
                // the highlights of a different version.
                if let summary,let data = try? JSONEncoder().encode(summary) {
                    defaults.set(data,forKey:Self.notesKey)
                } else { defaults.removeObject(forKey:Self.notesKey) }
                let date = Date()
                defaults.set(release.tag, forKey: "releaseTag")
                defaults.set(date, forKey: "releaseCheckedAt")
                lastChecked = date
                apply(release)
            } catch {
                guard !Task.isCancelled else { return }
                self?.status = .failed
            }
            self?.request = nil
            self?.schedule()
        }
    }
}
