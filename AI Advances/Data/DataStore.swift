#if os(macOS)
import AppKit
#endif
import Foundation
import Observation

/// Loads the three public sources (bundled snapshot first, then the local cache),
/// and refreshes them from the web on launch and every few hours.
@MainActor
@Observable
final class DataStore {
    struct Source: Identifiable, Hashable {
        var id: String { file }
        let name: String
        let file: String
        let url: URL
        let credit: String
        let page: URL
    }

    struct SourceStatus: Hashable {
        var updated: Date?
        var fromSnapshot: Bool
        var error: String?
    }

    nonisolated static let sources: [Source] = [
        Source(name: "Epoch AI benchmarks", file: "benchmark_data.zip",
               url: URL(string: "https://epoch.ai/data/benchmark_data.zip")!,
               credit: "Epoch AI, ‘Capabilities & benchmarking’ (CC BY 4.0)",
               page: URL(string: "https://epoch.ai/benchmarks")!),
        Source(name: "Epoch AI notable models", file: "notable_ai_models.csv",
               url: URL(string: "https://epoch.ai/data/notable_ai_models.csv")!,
               credit: "Epoch AI, ‘Data on AI Models’ (CC BY 4.0)",
               page: URL(string: "https://epoch.ai/data/ai-models")!),
        Source(name: "OpenRouter model list", file: "openrouter_models.json",
               url: URL(string: "https://openrouter.ai/api/v1/models")!,
               credit: "OpenRouter public models API",
               page: URL(string: "https://openrouter.ai/models")!),
    ]


    private(set) var data = Dataset.empty
    private(set) var profiles: [ModelProfile] = []
    private(set) var status: [String: SourceStatus] = [:]
    private(set) var forecasts: [Forecast] = []
    /// Forecasts recomputed from the data available at the start of each past month.
    private(set) var reconstructedLog: [ForecastLogEntry] = []
    /// Forecasts saved on each day the app refreshed.
    private(set) var liveLog: [ForecastLogEntry] = []
    private(set) var labs: [LabSummary] = []
    /// How past forecasts did on milestones reached since.
    private(set) var trackRecord: TrackRecord?
    /// Feed items that appeared since you last opened Latest Advances.
    private(set) var newFeedIDs: Set<String> = []
    static let seenFeedKey = "seenFeedIDs"

    /// Set when GitHub has a newer release than this copy of the app.
    private(set) var update: (version: String, page: URL)?

    nonisolated static let latestReleaseAPI = URL(string: "https://api.github.com/repos/amalmehta/ai-advances/releases/latest")!

    /// Written daily by Claude in the website build; nil until first downloaded.
    private(set) var claudeOutlook: ClaudeOutlook?

    nonisolated static let outlookURL = URL(string: "https://amalmehta.github.io/ai-advances/data/outlook.json")!
    nonisolated static var outlookCacheURL: URL { cacheDir.appendingPathComponent("Claude Outlook.json") }
    private(set) var isLoading = true
    private(set) var isRefreshing = false
    private(set) var lastRefresh: Date? {
        didSet { UserDefaults.standard.set(lastRefresh, forKey: "lastRefresh") }
    }
    var loadError: String?

    private var timer: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var started = false
    /// Set once the first load and morning check at launch are done.
    private var launched = false

    #if os(iOS)
    nonisolated static let userAgent = "AI Advances (iPhone app)"
    #else
    nonisolated static let userAgent = "AI Advances (Mac app)"
    #endif

    /// "Updated 2 hours ago", for the toolbar.
    var statusText: String {
        if isRefreshing { return "Updating…" }
        guard let last = lastRefresh else { return "Using bundled snapshot" }
        return "Updated " + last.formatted(.relative(presentation: .named))
    }

    /// When the app comes back to the screen (iPhone): catch up on a missed morning. Ignored
    /// until `start()` has finished its own check at launch.
    func becameActive() async {
        guard launched else { return }
        await refreshIfMorningPassed()
    }

    /// Refreshes once a 7:00 AM has passed since the last refresh.
    func refreshIfMorningPassed() async {
        if MorningSchedule.needsRefresh(lastRefresh: lastRefresh, now: Date()) { await refresh() }
    }

    init() {
        lastRefresh = UserDefaults.standard.object(forKey: "lastRefresh") as? Date
    }

    var latestDataDate: Date? {
        [data.results.map(\.releaseDate).max(), data.listed.map(\.created).max()].compactMap { $0 }.max()
    }

    nonisolated static var cacheDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("AI Advances/Data", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func start() async {
        guard !started else { return }
        started = true
        await reload()
        await checkForUpdate()
        await refreshIfMorningPassed()
        launched = true
        // Refresh at 7:00 AM each day while the app is open...
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                let wait = MorningSchedule.nextMorning(after: Date()).timeIntervalSinceNow
                try? await Task.sleep(for: .seconds(max(60, wait)))
                await self?.refreshIfMorningPassed()
            }
        }
        #if os(macOS)
        // ...and on waking, in case the Mac was asleep at 7. (On the iPhone the app calls
        // becameActive() when it comes back to the screen, and iOS runs a background refresh.)
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refreshIfMorningPassed() }
            }
        }
        #endif
    }

    /// Picks the cached copy of each source when present, else the bundled snapshot.
    private func fileURL(for source: Source) -> (URL, Bool) {
        let cached = Self.cacheDir.appendingPathComponent(source.file)
        if FileManager.default.fileExists(atPath: cached.path) { return (cached, false) }
        let seed = Bundle.main.url(forResource: (source.file as NSString).deletingPathExtension,
                                   withExtension: (source.file as NSString).pathExtension)!
        return (seed, true)
    }

    func reload() async {
        isLoading = true
        defer { isLoading = false }
        var files: [String: URL] = [:]
        for s in Self.sources {
            let (url, seed) = fileURL(for: s)
            files[s.file] = url
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            status[s.file] = SourceStatus(updated: seed ? nil : modified, fromSnapshot: seed, error: status[s.file]?.error)
        }
        do {
            let loaded = try await Task.detached(priority: .userInitiated) { try Self.parseAll(files) }.value
            data = loaded
            profiles = Analysis.profiles(loaded)
            updateNewFeed() // before any page can show the feed
            loadError = nil
        } catch {
            loadError = error.localizedDescription
            return
        }
        await recomputeOutlook()
        claudeOutlook = (try? Data(contentsOf: Self.outlookCacheURL)).flatMap { try? JSONDecoder().decode(ClaudeOutlook.self, from: $0) }
    }

    /// Compares the current feed with what was there when you last looked. On first run nothing
    /// counts as new, so you aren't greeted by the whole feed.
    private func updateNewFeed() {
        let ids = Feed.items(data, now: Date()).map(\.id)
        guard let seen = UserDefaults.standard.stringArray(forKey: Self.seenFeedKey) else {
            UserDefaults.standard.set(ids, forKey: Self.seenFeedKey)
            return
        }
        newFeedIDs = Set(ids).subtracting(seen)
    }

    /// Called when Latest Advances is shown.
    func markFeedSeen() {
        guard !data.results.isEmpty else { return }
        UserDefaults.standard.set(Feed.items(data, now: Date()).map(\.id), forKey: Self.seenFeedKey)
        newFeedIDs = []
    }

    /// Forecasts, their history and the lab summaries; all derived from `data`, so rerun after every load.
    private func recomputeOutlook() async {
        let data = self.data, profiles = self.profiles, now = Date()
        let result = await Task.detached(priority: .utility) { () -> ([Forecast], [ForecastLogEntry], [ForecastLogEntry], [LabSummary], TrackRecord) in
            let current = Forecasts.all(data, profiles: profiles, asOf: now)
            let past = Forecasts.reconstructed(data, now: now)
            let log = ForecastLog.record(current, on: now, to: DataStore.forecastLogURL)
            let notes = (try? DataStore.bundled([LabNote].self, "Labs")) ?? []
            return (current, past, log, Labs.summaries(data, notes: notes, now: now),
                    TrackRecord.score(history: past + log, current: current))
        }.value
        (forecasts, reconstructedLog, liveLog, labs) = (result.0, result.1, result.2, result.3)
        trackRecord = result.4
    }

    /// Asks GitHub for the latest release. Quiet on any failure; it's only a convenience.
    func checkForUpdate() async {
        #if os(iOS)
        return // GitHub releases are Mac downloads; the App Store updates the iPhone app.
        #else
        struct Release: Decodable { let tag_name: String; let html_url: URL; let draft: Bool?; let prerelease: Bool? }
        var req = URLRequest(url: Self.latestReleaseAPI, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let release = try? JSONDecoder().decode(Release.self, from: data),
              release.draft != true, release.prerelease != true else { return }
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        update = AppVersion.isNewer(release.tag_name, than: current)
            ? (String(release.tag_name.drop { $0 == "v" }), release.html_url) : nil
        #endif
    }

    /// Optional extra: a missing or malformed file just leaves the last good copy in place.
    private func downloadClaudeOutlook() async {
        guard let (data, response) = try? await URLSession.shared.data(from: Self.outlookURL),
              (response as? HTTPURLResponse)?.statusCode == 200,
              (try? JSONDecoder().decode(ClaudeOutlook.self, from: data)) != nil else { return }
        try? data.write(to: Self.outlookCacheURL, options: .atomic)
    }

    nonisolated static func parseAll(_ files: [String: URL]) throws -> Dataset {
        try Loader.parseAll(files, resources: Loader.Resources(
            capabilityAreas: Bundle.main.url(forResource: "CapabilityAreas", withExtension: "json")!,
            advances: Bundle.main.url(forResource: "Advances", withExtension: "json")!))
    }

    nonisolated static func bundled<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json") else { throw ParseError.missing("\(name).json") }
        return try Loader.decode(T.self, from: url)
    }

    nonisolated static var forecastLogURL: URL {
        cacheDir.deletingLastPathComponent().appendingPathComponent("Forecast Log.json")
    }

    /// Downloads every source, checks it parses, then swaps it into the cache.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        var anySuccess = false
        for s in Self.sources {
            do {
                var req = URLRequest(url: s.url, timeoutInterval: 60)
                req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
                let (tmp, response) = try await URLSession.shared.download(for: req)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
                }
                try await Task.detached { try Loader.validate(file: s.file, at: tmp) }.value
                let dest = Self.cacheDir.appendingPathComponent(s.file)
                _ = try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                status[s.file]?.error = nil
                anySuccess = true
            } catch {
                status[s.file, default: SourceStatus(fromSnapshot: true)].error = error.localizedDescription
            }
        }
        await downloadClaudeOutlook()
        await checkForUpdate()
        if anySuccess { lastRefresh = Date() }
        await reload()
    }
}
