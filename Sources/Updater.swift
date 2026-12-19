import AppKit
import Foundation

/// Asks stash.paperknife.app once a day whether a newer Stash is out, and installs it in place when
/// the user says so. The request carries the app version, macOS version, CPU, how Stash was
/// installed and the day it was installed: nothing from the history, and no ID.
final class Updater: ObservableObject {
    struct Release: Codable, Equatable {
        let version: String
        let url: String
    }

    enum Phase: Equatable { case idle, checking, downloading, installing, restarting, failed(String) }

    /// The newest release, when it's newer than the running app.
    @Published private(set) var available: Release?
    @Published private(set) var phase: Phase = .idle
    /// 0…1 while the DMG downloads.
    @Published private(set) var progress: Double = 0
    /// Set after a check that found nothing newer, so Settings can say so.
    @Published private(set) var upToDate = false
    @Published var checksAutomatically: Bool {
        didSet {
            defaults.set(checksAutomatically, forKey: "checksForUpdates")
            Telemetry.shared.sharesUsage = checksAutomatically
        }
    }

    let current: String
    private let endpoint: URL
    private let target: URL
    private let defaults = UserDefaults.standard
    private var timer: Timer?

    init(current: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
         endpoint: URL = Updater.server.appendingPathComponent("latest.json"),
         target: URL = Bundle.main.bundleURL) {
        self.current = current
        self.endpoint = endpoint
        self.target = target
        checksAutomatically = defaults.object(forKey: "checksForUpdates") as? Bool ?? true
        // A release seen earlier stays offered after a relaunch without asking again.
        if let data = defaults.data(forKey: "latestRelease"),
           let release = try? JSONDecoder().decode(Release.self, from: data),
           Self.isNewer(release.version, than: current) {
            available = release
        }
    }

    /// `freshInstall` is true when this launch is the first one (setup not done yet); it marks the
    /// install day so the counts can tell new installs from returning ones.
    func start(freshInstall: Bool) {
        if defaults.string(forKey: "installedOn") == nil {
            defaults.set(freshInstall ? Self.today() : "before-1.0.2", forKey: "installedOn")
            defaults.set(freshInstall, forKey: "pendingNewInstall")
        }
        // Hourly ticks, at most one request per UTC day; the first waits until launch settles.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.checkIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            self?.checkIfDue()
        }
    }

    func checkIfDue() {
        guard defaults.string(forKey: "lastCheckDay") != Self.today() else { return }
        guard checksAutomatically else { return }
        Task { @MainActor in await check(manual: false) }
    }

    func checkNow() { Task { @MainActor in await check(manual: true) } }

    @MainActor
    func check(manual: Bool) async {
        guard phase == .idle || phase == .checking || isFailed else { return }
        phase = .checking
        defer { if phase == .checking { phase = .idle } }
        do {
            let release = try await newest(manual: manual)
            if !manual {
                defaults.set(Self.today(), forKey: "lastCheckDay")
                defaults.set(false, forKey: "pendingNewInstall")
                Telemetry.shared.sendDaily()
            }
            offer(release)
        } catch {
            // Offline or the server is down: try again on the next hourly tick.
            if manual { phase = .failed("Couldn't reach the update server.") }
        }
    }

    /// Asks the server which release is out now.
    private func newest(manual: Bool) async throws -> Release {
        let newInstall = defaults.bool(forKey: "pendingNewInstall")
        var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        parts.queryItems = [
            URLQueryItem(name: "v", value: current),
            URLQueryItem(name: "os", value: Self.osVersion),
            URLQueryItem(name: "arch", value: Self.arch),
            URLQueryItem(name: "via", value: Self.installedVia),
            URLQueryItem(name: "since", value: defaults.string(forKey: "installedOn") ?? ""),
            URLQueryItem(name: "kind", value: manual ? "manual" : newInstall ? "new" : "check"),
        ]
        var request = URLRequest(url: parts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Stash/\(current) (macOS \(Self.osVersion); \(Self.arch))", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await Self.session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("The update server didn't answer.") }
        return try JSONDecoder().decode(Release.self, from: data)
    }

    private func offer(_ release: Release) {
        defaults.set(try? JSONEncoder().encode(release), forKey: "latestRelease")
        available = Self.isNewer(release.version, than: current) ? release : nil
        upToDate = available == nil
    }

    private var isFailed: Bool { if case .failed = phase { true } else { false } }

    /// Downloading, installing or restarting: the Update button waits.
    var isBusy: Bool { phase == .downloading || phase == .installing || phase == .restarting }

    /// Downloads to a temporary file, reporting progress as it goes.
    static func download(_ url: URL, progress: @escaping (Double) -> Void) async throws -> URL {
        let delegate = ProgressDownload(onProgress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { continuation in
            delegate.continuation = continuation
            session.downloadTask(with: url).resume()
        }
    }

    // MARK: Installing

    /// Downloads the DMG, checks the app inside it, swaps it in for the running copy and relaunches.
    /// When the app's folder isn't writable, opens the download in the browser instead.
    func install() {
        guard available != nil, !isBusy else { return }
        let target = target
        progress = 0
        phase = .downloading
        Task { @MainActor in
            // The release on offer can be a day old, and only the newest one can be downloaded.
            if let latest = try? await self.newest(manual: true) { self.offer(latest) }
            guard let release = self.available, let url = URL(string: release.url) else {
                self.phase = .idle
                return
            }
            guard FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
                self.phase = .idle
                NSWorkspace.shared.open(url)
                return
            }
            do {
                let file = try await Self.download(url) { fraction in
                    DispatchQueue.main.async { self.progress = max(self.progress, fraction) }
                }
                self.progress = 1
                // Long enough to see the ring close before the next step.
                try await Task.sleep(for: .milliseconds(350))
                self.phase = .installing
                let started = Date()
                let staged = try await Task.detached { try Self.stage(dmg: file, version: release.version, next: target) }.value
                try await Task.detached { try Self.swap(target, with: staged) }.value
                try? FileManager.default.removeItem(at: file)
                try await Task.sleep(for: .seconds(max(0, 0.8 - Date().timeIntervalSince(started))))
                self.phase = .restarting
                try await Task.sleep(for: .milliseconds(900))
                self.relaunch()
            } catch {
                self.phase = .failed((error as? UpdateError)?.message ?? "The update didn't install.")
            }
        }
    }

    /// Mounts the DMG, checks that it holds Stash at the expected version, and copies the app next
    /// to the installed one (same volume, so the swap is a rename).
    static func stage(dmg: URL, version: String, next target: URL) throws -> URL {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("stash-update-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let mount = work.appendingPathComponent("mnt")
        try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
        let app = mount.appendingPathComponent("Stash.app")
        guard let bundle = Bundle(url: app), bundle.bundleIdentifier == "dev.kalki.stash",
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version else {
            throw UpdateError("The download isn't the Stash it should be.")
        }
        let staged = target.deletingLastPathComponent().appendingPathComponent(".Stash-\(version)-update.app")
        try? fm.removeItem(at: staged)
        try run("/usr/bin/ditto", [app.path, staged.path])
        return staged
    }

    static func swap(_ target: URL, with staged: URL) throws {
        do {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: staged)
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw UpdateError("Couldn't replace Stash in \(target.deletingLastPathComponent().lastPathComponent).")
        }
    }

    /// Waits for this process to exit, then opens the new copy.
    private func relaunch() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, target.path]
        try? process.run()
        NSApp.terminate(nil)
    }

    // MARK: Helpers

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError("\((tool as NSString).lastPathComponent) failed: \(out)") }
        return out
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private static func today() -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// stash.paperknife.app; STASH_SERVER points a test copy at a local server instead.
    static let server = URL(string: ProcessInfo.processInfo.environment["STASH_SERVER"] ?? "https://stash.paperknife.app")!

    static var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)"
    }

    static var arch: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }

    /// Homebrew keeps a Caskroom folder for the casks it installed.
    static var installedVia: String {
        let fm = FileManager.default
        let brew = ["/opt/homebrew/Caskroom/stash-clipboard", "/usr/local/Caskroom/stash-clipboard"]
        return brew.contains { fm.fileExists(atPath: $0) } ? "brew" : "dmg"
    }
}

struct UpdateError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// Reports bytes as they arrive and hands back the finished file (moved out of URLSession's
/// temporary spot, which is deleted as soon as the callback returns).
private final class ProgressDownload: NSObject, URLSessionDownloadDelegate {
    let onProgress: (Double) -> Void
    var continuation: CheckedContinuation<URL, Error>?

    init(onProgress: @escaping (Double) -> Void) { self.onProgress = onProgress }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten written: Int64, totalBytesExpectedToWrite expected: Int64) {
        if expected > 0 { onProgress(Double(written) / Double(expected)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
            finish(.failure(UpdateError("The download failed.")))
            return
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Stash-update-\(UUID().uuidString).dmg")
        do {
            try FileManager.default.moveItem(at: location, to: file)
            finish(.success(file))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }

    private func finish(_ result: Result<URL, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}
