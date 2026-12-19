import AppKit
import ApplicationServices
import ServiceManagement
import SwiftUI

/// What Stash needs from macOS, re-read every second while the setup window is open so each row
/// flips as soon as the user flips the switch in System Settings.
/// Whether Stash may read what other apps put on the clipboard. macOS 26 added a privacy switch
/// for this; on older systems there is nothing to allow.
enum ClipboardAccess: Equatable {
    case notAsked, alwaysAllow, ask, alwaysDeny

    static var isGated: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    static var current: ClipboardAccess {
        guard #available(macOS 26.0, *) else { return .alwaysAllow }
        switch NSPasteboard.general.accessBehavior {
        case .alwaysAllow: return .alwaysAllow
        case .ask: return .ask
        case .alwaysDeny: return .alwaysDeny
        default: return .notAsked
        }
    }
}

final class Permissions: ObservableObject {
    /// Whether macOS lets Stash press ⌘V for the person.
    static var isTrusted: Bool {
        #if STASH_TEST
        if pretendsTrusted { return true }
        #endif
        return AXIsProcessTrusted()
    }
    #if STASH_TEST
    static var pretendsTrusted = false
    #endif

    @Published private(set) var canPaste = Permissions.isTrusted
    @Published private(set) var clipboard = ClipboardAccess.current
    @Published private(set) var login = SMAppService.mainApp.status
    @Published private(set) var maccyRunning = false
    @Published var shortcutWorked = false
    @Published private(set) var maccyImport: ImportState = Permissions.importDone ? .done(nil) : .notStarted
    /// Runs the import (in a child process) and returns the item count, or nil if access was refused.
    var runImport: (() -> Int?)?
    var onImported: (() -> Void)?
    /// Called once when Accessibility access arrives while a setup window is open.
    var onPasteGranted: (() -> Void)?

    enum ImportState: Equatable { case notStarted, running, done(Int?), blocked }

    /// Written once a full import (every format) has finished for this history.
    static var importMarker: URL { Store.directory.appendingPathComponent(".maccy-imported-v2") }
    static var importDone: Bool { FileManager.default.fileExists(atPath: importMarker.path) }
    static var maccyInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: maccyID) != nil }
    /// Set once Stash has read the clipboard on purpose; until then `.default` means "not asked yet".
    @Published private(set) var probedClipboard = false
    /// When Allow was last clicked for pasting; if access still isn't there a few seconds later the
    /// row offers to try again.
    @Published private(set) var pasteRequestedAt: Date?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    static let maccyID = "org.p0deje.Maccy"

    var clipboardAllowed: Bool {
        clipboard == .alwaysAllow || (clipboard == .notAsked && probedClipboard)
    }

    /// Re-checks every second, the moment macOS announces an accessibility change, and whenever the
    /// user comes back to Stash from System Settings.
    func startWatching() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        guard observers.isEmpty else { return }
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            // The trust value lags the notification slightly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.refresh() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh() })
    }

    func stopWatching() {
        timer?.invalidate()
        timer = nil
        observers.forEach {
            DistributedNotificationCenter.default().removeObserver($0)
            NotificationCenter.default.removeObserver($0)
        }
        observers = []
    }

    /// True once Allow was clicked a while ago and access still hasn't arrived.
    @Published private(set) var pasteLooksStuck = false

    func refresh() {
        let couldPaste = canPaste
        canPaste = Self.isTrusted
        if canPaste && !couldPaste { onPasteGranted?() }
        // Long enough to drag Stash into the list and type a password.
        let stuck = !canPaste && pasteRequestedAt.map { Date().timeIntervalSince($0) > 25 } == true
        if stuck != pasteLooksStuck { pasteLooksStuck = stuck }
        clipboard = ClipboardAccess.current
        login = SMAppService.mainApp.status
        let telemetry = Telemetry.shared
        if canPaste { telemetry.reach("paste_granted") }
        if stuck { telemetry.reach("paste_stuck") }
        if clipboardAllowed { telemetry.reach("clipboard_granted") }
        if login == .enabled { telemetry.reach("login_on") }
        maccyRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.maccyID).isEmpty
        if canPaste { UserDefaults.standard.set(true, forKey: "accessibilityGranted") }
    }

    func allowPasting() {
        // macOS ties the Accessibility switch to one exact build. An entry left by another build or
        // another copy of Stash shows as on but does nothing, so clear any entry first. The guide then
        // opens the list and holds the copy that's running, to drag in. If that didn't work, the
        // system alert adds the entry instead, and only its switch is left to turn on.
        Telemetry.shared.reach("paste_allow_clicked")
        let retrying = pasteLooksStuck
        Self.resetAccessibility()
        pasteRequestedAt = Date()
        pasteLooksStuck = false
        if retrying {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        AccessGuide.shared.show()
    }

    /// Reading the clipboard on purpose brings up macOS's paste-privacy alert now, while the user is
    /// looking at this window, rather than in the middle of their work.
    func allowClipboard() {
        if clipboard == .ask || clipboard == .alwaysDeny {
            Self.openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard")
            return
        }
        _ = NSPasteboard.general.string(forType: .string)
        probedClipboard = true
        refresh()
    }

    func setOpenAtLogin(_ on: Bool) {
        if on {
            try? SMAppService.mainApp.register()
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } else {
            try? SMAppService.mainApp.unregister()
        }
        refresh()
    }

    func importMaccy() {
        guard maccyImport != .running, let runImport else { return }
        // After a "Don't Allow", macOS won't ask again until the answer is cleared.
        if maccyImport == .blocked { Self.resetAppDataAccess() }
        maccyImport = .running
        DispatchQueue.global(qos: .userInitiated).async {
            let count = runImport()
            DispatchQueue.main.async {
                if let count {
                    FileManager.default.createFile(atPath: Self.importMarker.path, contents: nil)
                    self.maccyImport = .done(count)
                    Telemetry.shared.reach("maccy_imported")
                    self.onImported?()
                } else {
                    self.maccyImport = .blocked
                    Telemetry.shared.reach("maccy_blocked")
                }
            }
        }
    }

    private static func resetAppDataAccess() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", "SystemPolicyAppData", Bundle.main.bundleIdentifier ?? "dev.kalki.stash"]
        try? process.run()
        process.waitUntilExit()
    }

    func quitMaccy() {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.maccyID).forEach { $0.terminate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.refresh() }
    }

    static func resetAccessibility() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? "dev.kalki.stash"]
        try? process.run()
        process.waitUntilExit()
        UserDefaults.standard.set(false, forKey: "accessibilityGranted")
    }

    private static func openSettings(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}

/// The settings window. First launch has its own, WelcomeView.
struct OnboardingView: View {
    @ObservedObject var permissions: Permissions
    @ObservedObject var shortcut: ShortcutSetting
    @ObservedObject var updater: Updater
    @ObservedObject var screenshots: Screenshots
    @ObservedObject var telemetry = Telemetry.shared
    @State private var email = UserDefaults.standard.string(forKey: "subscribedEmail") ?? ""
    @State private var subscribed: Bool? = UserDefaults.standard.string(forKey: "subscribedEmail") != nil ? true : nil
    @State private var feedbackSent: Bool?
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Chrome.sectionSpacing) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                Text(verbatim: "Settings")
                    .font(.system(size: 20, weight: .semibold))
            }
            .padding(.top, 18)

            ChromeSection(title: "Permissions") { ChromeCard {
                PasteAccessRow(permissions: permissions)
                ChromeRowDivider(inset: 50)
                if ClipboardAccess.isGated {
                    ClipboardAccessRow(permissions: permissions)
                    ChromeRowDivider(inset: 50)
                }
                ChromeRow(title: "Open at login",
                          detail: permissions.login == .requiresApproval
                              ? "Turn Stash on in Login Items to finish."
                              : "Starts with your Mac so no copy is missed.") {
                    IconTile(symbol: "power", hue: 4)
                } control: {
                    if permissions.login == .requiresApproval {
                        ChromeTextButton(symbol: "arrow.up.forward.app", title: "Approve", help: "Open Login Items") {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                    } else {
                        SettingsSwitch(isOn: Binding(get: { permissions.login == .enabled },
                                                     set: { permissions.setOpenAtLogin($0) }))
                    }
                }
                if Permissions.maccyInstalled {
                    ChromeRowDivider(inset: 50)
                    MaccyImportRow(permissions: permissions)
                }
            } }

            ChromeSection(title: "Shortcut") { ChromeCard {
                ChromeRow(title: "Open Stash", detail: shortcutDetail) {
                    IconTile(symbol: "keyboard.fill", hue: 1)
                } control: {
                    ShortcutRecorder(setting: shortcut)
                }
                // Maccy holds its shortcut while it runs; once ours has fired, there's no clash.
                if permissions.maccyRunning && !permissions.shortcutWorked {
                    ChromeRowDivider(inset: 50)
                    MaccyRunningRow(permissions: permissions, shortcut: shortcut)
                }
                ChromeRowDivider(inset: 50)
                ChromeRow(title: "Try it", detail: "Press \(shortcut.current.display) to open your history.") {
                    IconTile(symbol: "command", hue: 3)
                } control: {
                    if permissions.shortcutWorked { Granted(label: "Works") } else {
                        Text(verbatim: shortcut.current.display)
                            .font(.system(size: 12.5, weight: .medium).monospaced())
                            .foregroundStyle(Chrome.secondaryText)
                            .padding(.trailing, 6)
                    }
                }
            } }

            ChromeSection(title: "Screenshots") { ChromeCard {
                ChromeRow(title: "Copy new screenshots", detail: screenshotDetail) {
                    IconTile(symbol: "camera.viewfinder", hue: 2)
                } control: {
                    HStack(spacing: 8) {
                        if screenshots.isEnabled && screenshots.blocked {
                            ChromeTextButton(symbol: "lock.open.fill", title: "Open Settings",
                                             help: "Allow Stash in Files & Folders") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                            }
                        }
                        SettingsSwitch(isOn: $screenshots.isEnabled)
                    }
                }
            } }

            ChromeSection(title: "Updates") { ChromeCard {
                ChromeRow(title: "Check for updates", detail: "Once a day, with anonymous usage counts.") {
                    IconTile(symbol: "arrow.triangle.2.circlepath", hue: 6)
                } control: {
                    SettingsSwitch(isOn: $updater.checksAutomatically)
                }
                ChromeRowDivider(inset: 50)
                ChromeRow(title: updateTitle, detail: updateDetail) {
                    IconTile(symbol: "shippingbox.fill", hue: 7)
                } control: {
                    updateControl
                }
            } }

            ChromeSection(title: "Stay in Touch") { ChromeCard {
                ChromeRow(title: "News and new apps", detail: subscribeDetail) {
                    IconTile(symbol: "envelope.fill", hue: 5)
                } control: {
                    if subscribed == true { Granted(label: "Subscribed") } else {
                        ChromeTextButton(symbol: "paperplane", title: "Subscribe", help: "Get an email when there's news",
                                         isEnabled: emailLooksValid, action: subscribe)
                    }
                }
                // The field gets its own line under the text, lined up with the title.
                if subscribed != true {
                    TextField("you@example.com", text: $email)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { if emailLooksValid { subscribe() } }
                        .padding(.leading, 50)
                        .padding(.trailing, Chrome.rowControlTrailingPadding + 2)
                        .padding(.bottom, 12)
                }
                ChromeRowDivider(inset: 50)
                ChromeRow(title: "Send feedback", detail: feedbackDetail) {
                    IconTile(symbol: "bubble.left.fill", hue: 3)
                } control: {
                    ChromeTextButton(symbol: "square.and.pencil", title: "Write", help: "Tell the developer what you think") {
                        writeFeedback()
                    }
                }
            } }

            HStack {
                ChromeTextButton(symbol: "cup.and.saucer.fill", title: "Buy me a Coffee", help: "Support Stash on Ko-fi") {
                    NSWorkspace.shared.open(URL(string: "https://ko-fi.com/kalkikgp")!)
                }
                Spacer()
                ChromeTextButton(symbol: "checkmark", title: "Done", help: "Close Settings", action: done)
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 30)
        .padding(.bottom, 22)
        .frame(width: 520)
        .animation(Chrome.panelSlide, value: permissions.maccyRunning)
        .animation(Chrome.panelSlide, value: shortcut.problem)
    }
}

extension OnboardingView {
    var screenshotDetail: String {
        guard let folder = screenshots.folder else { return "Your screenshots already go to the clipboard." }
        let name = folder.path == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path
            ? "the Desktop" : folder.lastPathComponent
        if !screenshots.isEnabled { return "Off. Screenshots are only saved to \(name)." }
        if screenshots.blocked { return "Stash can't open \(name). Turn it on for Stash in Files & Folders." }
        return "Puts each screenshot saved to \(name) on the clipboard, so it's in your history."
    }

    var subscribeDetail: String {
        switch subscribed {
        case true?: "You'll hear about Stash updates and new apps from its developer."
        case false?: "Couldn't subscribe. Try again in a bit."
        case nil: "A rare email when Stash updates or a new app from its developer comes out."
        }
    }

    var emailLooksValid: Bool {
        let parts = email.trimmingCharacters(in: .whitespaces).split(separator: "@")
        return parts.count == 2 && parts[1].contains(".") && !parts[1].hasSuffix(".")
    }

    func subscribe() {
        telemetry.subscribe(email: email.trimmingCharacters(in: .whitespaces).lowercased()) { ok in subscribed = ok }
    }

    var feedbackDetail: String {
        switch feedbackSent {
        case true?: "Sent. Thank you."
        case false?: "Couldn't send. Try again in a bit."
        case nil: "Bugs, ideas, anything. Goes straight to the developer."
        }
    }

    func writeFeedback() {
        guard let text = Telemetry.textAlert(title: "Feedback", message: "What's working, what isn't, what you'd like.",
                                             text: "", editable: true, button: "Send", cancel: "Cancel"),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        telemetry.sendFeedback(text, email: subscribed == true ? email : nil) { ok in feedbackSent = ok }
    }

    var updateTitle: String {
        if let release = updater.available { return "Stash \(release.version) is out" }
        return "Stash \(updater.current)"
    }

    var updateDetail: String {
        switch updater.phase {
        case .checking: return "Checking…"
        case .downloading: return "Downloading…"
        case .installing: return "Installing. Stash reopens by itself."
        case .restarting: return "Reopening Stash…"
        case .failed(let message): return message
        case .idle:
            if updater.available != nil { return "You're on \(updater.current). Updating keeps your history." }
            return updater.upToDate ? "This is the newest version." : "The version you're running."
        }
    }

    @ViewBuilder
    var updateControl: some View {
        if updater.available != nil {
            UpdateButton(updater: updater, title: "Update")
        } else {
            ChromeTextButton(symbol: "arrow.clockwise", title: "Check Now", help: "Check for a new version",
                             isEnabled: updater.phase != .checking) {
                updater.checkNow()
            }
        }
    }

    var shortcutDetail: String {
        if let problem = shortcut.problem { return problem }
        return shortcut.isRecording ? "Press the new shortcut. Esc cancels." : "Opens your history from any app."
    }
}

// MARK: - Rows the welcome window and Settings share

struct PasteAccessRow: View {
    @ObservedObject var permissions: Permissions

    var body: some View {
        ChromeRow(title: "Paste into apps",
                  detail: permissions.pasteLooksStuck
                      ? "Still off. Click Try Again, then turn Stash on in the list."
                      : "Lets ⌥↩ paste the item into the app you're in.") {
            IconTile(symbol: "arrow.down.doc.fill", hue: 5)
        } control: {
            if permissions.canPaste { Granted() } else {
                ChromeTextButton(symbol: permissions.pasteLooksStuck ? "arrow.clockwise" : "lock.open.fill",
                                 title: permissions.pasteLooksStuck ? "Try Again" : "Allow",
                                 help: "Open the list in System Settings") {
                    permissions.allowPasting()
                }
            }
        }
    }
}

struct ClipboardAccessRow: View {
    @ObservedObject var permissions: Permissions

    var body: some View {
        ChromeRow(title: "Read the clipboard", detail: "Saves each copy as you make it.") {
            IconTile(symbol: "doc.on.clipboard.fill", hue: 0)
        } control: {
            if permissions.clipboardAllowed { Granted() } else {
                ChromeTextButton(symbol: "lock.open.fill",
                                 title: permissions.clipboard == .notAsked ? "Allow" : "Open Settings",
                                 help: "Allow Stash to read what you copy") {
                    permissions.allowClipboard()
                }
            }
        }
    }
}

struct MaccyImportRow: View {
    @ObservedObject var permissions: Permissions

    var body: some View {
        ChromeRow(title: "Bring over your Maccy history", detail: importDetail) {
            IconTile(symbol: "tray.and.arrow.down.fill", hue: 2)
        } control: {
            switch permissions.maccyImport {
            case .notStarted:
                ChromeTextButton(symbol: "tray.and.arrow.down", title: "Import", help: "Copy Maccy's history into Stash") {
                    permissions.importMaccy()
                }
            case .running:
                ProgressView().controlSize(.small).padding(.trailing, 10)
            case .done:
                Granted(label: "Imported")
            case .blocked:
                ChromeTextButton(symbol: "arrow.clockwise", title: "Try Again", help: "Ask macOS again") {
                    permissions.importMaccy()
                }
            }
        }
    }

    private var importDetail: String {
        switch permissions.maccyImport {
        case .notStarted: "Copies it into Stash. Maccy's own data isn't changed."
        case .running: "Importing. If macOS asks to access data from other apps, choose Allow."
        case .done(let count?): count == 1 ? "1 item brought over." : "\(count) items brought over."
        case .done(nil): "Your Maccy history is in Stash."
        case .blocked: "macOS didn't allow access. Click Try Again, then choose Allow."
        }
    }
}

/// Maccy holds its shortcut while it runs.
struct MaccyRunningRow: View {
    @ObservedObject var permissions: Permissions
    @ObservedObject var shortcut: ShortcutSetting

    var body: some View {
        ChromeRow(title: "Maccy is running",
                  detail: "If it also uses \(shortcut.current.display), it keeps it. Quit Maccy or record another shortcut.") {
            IconTile(symbol: "exclamationmark.triangle.fill", hue: 1)
        } control: {
            ChromeTextButton(symbol: "xmark", title: "Quit Maccy", help: "Quit Maccy") { permissions.quitMaccy() }
        }
    }
}

struct Granted: View {
    var label = "Allowed"

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Chrome.success)
            Text(verbatim: label).foregroundStyle(Chrome.secondaryText)
        }
        .font(.system(size: 12.5, weight: .medium))
        .padding(.trailing, 6)
    }
}
