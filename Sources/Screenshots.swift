import AppKit
import CoreServices
import UniformTypeIdentifiers

/// Puts each new screenshot macOS saves to a folder on the clipboard, the way screenshot apps do,
/// so it lands in the history and pastes straight away. Follows the folder chosen in ⌘⇧5 → Options
/// as it changes, and does nothing when screenshots already go to the clipboard.
final class Screenshots: ObservableObject {
    static let enabledKey = "copiesScreenshots"

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            update()
        }
    }
    /// Where macOS saves screenshots right now; nil when they go to the clipboard, Preview, Mail or Messages.
    @Published private(set) var folder: URL?
    /// macOS refused Stash access to that folder (Files & Folders in Privacy & Security).
    @Published private(set) var blocked = false

    /// Puts the file on the clipboard and in the history. True when that's done (or the clipboard
    /// already held this picture); false when the file isn't a complete picture yet.
    var copy: ((URL) -> Bool)?

    #if STASH_TEST
    /// Test builds: watch this folder instead of reading the screenshot setting.
    static var testFolder: URL?
    #endif

    private var stream: FSEventStreamRef?
    private var streamTarget: StreamTarget?
    private final class StreamTarget {
        weak var owner: Screenshots?
        let folder: URL
        let startedAt = Date()
        init(owner: Screenshots, folder: URL) { self.owner = owner; self.folder = folder }
    }
    private var watched: URL?
    private var timer: Timer?
    /// Files already copied (or found on the clipboard already), so later events for them are ignored.
    private var handled: Set<String> = []
    private let queue = DispatchQueue(label: "stash.screenshots", qos: .utility)

    init() {
        UserDefaults.standard.register(defaults: [Self.enabledKey: true])
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    func start() {
        update()
        // The setting has no change notification; reading it is a quick call to cfprefsd.
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.update() }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: The screenshot setting

    private static let domain = "com.apple.screencapture" as CFString

    static func currentFolder() -> URL? {
        CFPreferencesAppSynchronize(domain)
        // ⌘⇧5 → Options → Save to writes the -screenshot keys (recordings get their own); older macOS
        // and `defaults write` guides use the plain ones.
        func value(_ key: String) -> String? {
            (CFPreferencesCopyAppValue("\(key)-screenshot" as CFString, domain) ?? CFPreferencesCopyAppValue(key as CFString, domain)) as? String
        }
        return folder(target: value("target"), location: value("location"))
    }

    /// `target` is the Save to choice: "file" (or unset) saves to `location`, or to the Desktop when
    /// that's unset or the folder is gone. Other targets (clipboard, preview, mail, messages) save no
    /// file. `location-last` is only the menu's recent folder, not where screenshots go.
    static func folder(target: String?, location: String?) -> URL? {
        guard target == nil || target == "file" else { return nil }
        let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        guard let location, !location.isEmpty else { return desktop }
        let url = URL(fileURLWithPath: (location as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
        // stat works inside protected folders without access; only "doesn't exist" means use the Desktop.
        var info = stat()
        return stat(url.path, &info) != 0 && errno == ENOENT ? desktop : url
    }

    func update() {
        var current = Self.currentFolder()
        #if STASH_TEST
        if let test = Self.testFolder { current = test }
        #endif
        if current != folder { folder = current }
        let target = isEnabled ? current : nil
        guard target != watched else { return }
        stopStream()
        blocked = false
        if let target { startStream(target) }
    }

    // MARK: Watching the folder

    private func startStream(_ folder: URL) {
        watched = folder
        // The callback is a C function; this carries the watcher and the folder that stream is for.
        let target = StreamTarget(owner: self, folder: folder)
        streamTarget = target
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(target).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let target = Unmanaged<StreamTarget>.fromOpaque(info).takeUnretainedValue()
            guard let me = target.owner else { return }
            let folder = target.folder, startedAt = target.startedAt
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            for i in 0..<min(count, list.count) {
                let flag = Int(flags[i])
                // macOS writes the file elsewhere and moves it in (a rename); other apps create it in place
                // and keep writing (modified), and the screenshot tag may come after the data (xattr).
                let wanted = kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed
                    | kFSEventStreamEventFlagItemModified | kFSEventStreamEventFlagItemXattrMod
                guard flag & kFSEventStreamEventFlagItemIsFile != 0, flag & wanted != 0 else { continue }
                me.consider(list[i], in: folder, since: startedAt)
            }
        }
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        guard let stream = FSEventStreamCreate(nil, callback, &context, [folder.path] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1,
                                               FSEventStreamCreateFlags(flags)) else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func stopStream() {
        guard let stream else { watched = nil; return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        watched = nil
        // Callbacks already queued still read it; they run before this block on the same queue.
        let target = streamTarget
        streamTarget = nil
        queue.async { _ = target }
    }

    /// Runs on `queue`. Copies the file if it's a new screenshot saved straight into the folder.
    private func consider(_ path: String, in folder: URL, since startedAt: Date) {
        let url = URL(fileURLWithPath: path)
        guard url.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path,
              !handled.contains(path),
              UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true,
              FileManager.default.fileExists(atPath: path) else { return }
        switch Self.isScreenshot(path) {
        case nil:
            DispatchQueue.main.async { self.blocked = true }
            return
        case false?:
            // Not tagged (yet): an app may add the tag after writing, which brings another event.
            return
        case true?:
            break
        }
        // Only screenshots taken while watching: not old ones moved or copied into the folder.
        let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
        guard created >= startedAt else { return }
        DispatchQueue.main.async { self.blocked = false }
        // A file still being written doesn't read as a picture yet. Each further write brings another
        // event and another try, so it's copied once it's complete, however long that takes.
        if copy?(url) == true { handled.insert(path) }
    }

    /// macOS (and most screenshot apps) tag the file with kMDItemIsScreenCapture, in any language and
    /// whatever the file is named. Nil when macOS denies access to the folder.
    static func isScreenshot(_ path: String) -> Bool? {
        let name = "com.apple.metadata:kMDItemIsScreenCapture"
        let size = getxattr(path, name, nil, 0, 0, 0)
        if size < 0 { return errno == EPERM || errno == EACCES ? nil : false }
        var bytes = [UInt8](repeating: 0, count: size)
        guard getxattr(path, name, &bytes, size, 0, 0) == size,
              let value = try? PropertyListSerialization.propertyList(from: Data(bytes), format: nil) else { return false }
        return (value as? Bool) ?? ((value as? NSNumber)?.boolValue ?? false)
    }
}
