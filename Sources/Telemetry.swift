import AppKit

/// Anonymous usage, so the developer can see how Stash is used and where setup loses people.
///
/// Everything Stash sends goes to https://stash.paperknife.app (a Cloudflare Worker, source in
/// site/worker.js) through `post` below and Updater.check. See PRIVACY.md for every field.
///
/// Sent: a random install ID (UUIDv4 made on first launch, not derived from the Mac), the Stash,
/// macOS and CPU versions, brew-or-DMG, the install day, per-day counts of panel opens / copies /
/// pastes / searches / pins / deletes / clears / captures / quits, history size by kind, which
/// permissions and settings are on, and the first time each setup step happened.
///
/// Never sent: clipboard contents of any kind, previews, search text, app names or bundle IDs,
/// file names or paths, the user's name, account, serial number, hardware ID or IP-derived data
/// beyond the country Cloudflare adds. Email and feedback text only when typed into Settings.
///
/// Settings → Updates → Check for updates turns all of this off; when off nothing is kept or sent.
final class Telemetry: ObservableObject {
    static let shared = Telemetry()

    enum Counter: String, CaseIterable {
        case panelOpens, copies, pastes, pastesBlocked, searches, pins, deletes, clears, captures, quits
    }

    @Published var sharesUsage: Bool {
        didSet {
            if !sharesUsage {
                defaults.removeObject(forKey: Self.countsKey)
                defaults.removeObject(forKey: Self.pendingKey)
            }
        }
    }

    /// What the Mac looks like right now (history size, which permissions are on), sent with the counts.
    var snapshot: (() -> [String: Int])?

    private let defaults = UserDefaults.standard
    private let base = Updater.server.appendingPathComponent("api")
    private var reached: Set<String>
    private var flushScheduled = false
    private static let countsKey = "usageCounts", pendingKey = "pendingEvents", reachedKey = "reachedSteps"

    private init() {
        // One switch for both: Settings → Updates → Check for updates.
        sharesUsage = defaults.object(forKey: "checksForUpdates") as? Bool ?? true
        #if STASH_TEST
        // Test builds share the app's preferences; keep them from marking steps as done.
        sharesUsage = false
        #endif
        reached = Set(defaults.stringArray(forKey: Self.reachedKey) ?? [])
    }

    /// A random ID made on first use. It identifies this install of Stash, nothing else.
    var installID: String {
        if let id = defaults.string(forKey: "installID") { return id }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: "installID")
        return id
    }

    func count(_ counter: Counter) {
        guard sharesUsage else { return }
        var counts = defaults.dictionary(forKey: Self.countsKey) as? [String: Int] ?? [:]
        counts[counter.rawValue, default: 0] += 1
        defaults.set(counts, forKey: Self.countsKey)
    }

    /// Records the first time a step happens (setup steps, first copy, first paste...). Later
    /// repeats are ignored, so this can be called freely.
    func reach(_ step: String, detail: String? = nil) {
        guard sharesUsage, !reached.contains(step) else { return }
        reached.insert(step)
        defaults.set(Array(reached), forKey: Self.reachedKey)
        var pending = defaults.array(forKey: Self.pendingKey) as? [[String: String]] ?? []
        var event = ["step": step, "at": ISO8601DateFormatter().string(from: Date())]
        if let detail { event["detail"] = detail }
        pending.append(event)
        defaults.set(pending, forKey: Self.pendingKey)
        scheduleFlush()
    }

    /// Steps arrive in bursts during setup; send them together a moment later.
    private func scheduleFlush() {
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.flushScheduled = false
            self?.flushSteps()
        }
    }

    func flushSteps() {
        guard sharesUsage, let pending = defaults.array(forKey: Self.pendingKey) as? [[String: String]], !pending.isEmpty else { return }
        post("steps", body: device().merging(["steps": pending]) { a, _ in a }) { [weak self] ok in
            guard ok, let self else { return }
            // Keep anything recorded while this was in flight.
            let now = self.defaults.array(forKey: Self.pendingKey) as? [[String: String]] ?? []
            self.defaults.set(Array(now.dropFirst(pending.count)), forKey: Self.pendingKey)
        }
    }

    /// Called after the daily update check: sends the day's counts and the snapshot, then starts over.
    func sendDaily() {
        flushSteps()
        guard sharesUsage else { return }
        let counts = defaults.dictionary(forKey: Self.countsKey) as? [String: Int] ?? [:]
        var body = device()
        body["counts"] = counts
        body["snapshot"] = snapshot?() ?? [:]
        post("usage", body: body) { [weak self] ok in
            guard ok, let self else { return }
            var now = self.defaults.dictionary(forKey: Self.countsKey) as? [String: Int] ?? [:]
            for (key, sent) in counts { now[key] = max(0, (now[key] ?? 0) - sent) }
            self.defaults.set(now.filter { $0.value > 0 }, forKey: Self.countsKey)
        }
    }

    /// Typed by the user in Settings. Sent whether or not usage sharing is on; the install ID only when it is.
    func subscribe(email: String, done: @escaping (Bool) -> Void) {
        var body = device(withID: sharesUsage)
        body["email"] = email
        post("subscribe", body: body) { [weak self] ok in
            if ok { self?.defaults.set(email, forKey: "subscribedEmail") }
            done(ok)
        }
    }

    func sendFeedback(_ text: String, email: String?, done: @escaping (Bool) -> Void) {
        var body = device(withID: sharesUsage)
        body["text"] = text
        if let email, !email.isEmpty { body["email"] = email }
        post("feedback", body: body, done: done)
    }


    /// An alert with a scrolling text area; returns the text when the first button is pressed.
    @discardableResult
    static func textAlert(title: String, message: String, text: String, editable: Bool, button: String,
                          cancel: String? = nil) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        if let cancel { alert.addButton(withTitle: cancel) }
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: editable ? 140 : 300))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let view = NSTextView(frame: scroll.bounds)
        view.isEditable = editable
        view.isRichText = false
        view.font = editable ? .systemFont(ofSize: 13) : .monospacedSystemFont(ofSize: 11, weight: .regular)
        view.string = text
        view.autoresizingMask = [.width]
        view.textContainerInset = NSSize(width: 4, height: 6)
        scroll.documentView = view
        alert.accessoryView = scroll
        alert.window.initialFirstResponder = view
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn ? view.string : nil
    }

    // MARK: Plumbing

    private func device(withID: Bool = true) -> [String: Any] {
        var info: [String: Any] = [
            "v": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            "os": Updater.osVersion, "arch": Updater.arch, "via": Updater.installedVia,
            "since": defaults.string(forKey: "installedOn") ?? "",
        ]
        if withID { info["id"] = installID }
        return info
    }

    private func post(_ path: String, body: [String: Any], done: @escaping (Bool) -> Void) {
        #if STASH_TEST
        // Test builds never reach the real server.
        done(false)
        return
        #else
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return done(false) }
        // The last report, exactly as sent: `defaults read dev.kalki.stash lastReport`.
        if let pretty = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
            defaults.set("POST \(base.appendingPathComponent(path).absoluteString)\n\n" + String(decoding: pretty, as: UTF8.self),
                         forKey: "lastReport")
        }
        var request = URLRequest(url: base.appendingPathComponent(path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Stash/\(body["v"] ?? "")", forHTTPHeaderField: "User-Agent")
        request.httpBody = data
        Updater.session.dataTask(with: request) { _, response, error in
            let ok = error == nil && (response as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { done(ok) }
        }.resume()
        #endif
    }
}
