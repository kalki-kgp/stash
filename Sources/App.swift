import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

@main
struct StashApp {
    static func main() {
        ImageWorker.runIfRequested()
        Capture.readsImages = false
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

/// A borderless panel that takes typing without activating Stash, so the app you were in
/// stays frontmost and ⌘V goes straight to it.
final class GlassPanel: NSPanel {
    var onCancel: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?
    var onMouseMoved: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown where onKey?(event) == true: return
        case .mouseMoved: onMouseMoved?()
        default: break
        }
        super.sendEvent(event)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let store = Store()
    private lazy var history = History(store: store)
    private lazy var watcher = Watcher(store: store) { [weak self] in
        Telemetry.shared.count(.captures)
        Telemetry.shared.reach("first_capture")
        guard let self, self.panel.isVisible else { return }
        self.history.reload()
    }
    private var statusItem: NSStatusItem!
    private var panel: GlassPanel!
    private var panelHost: NSView!
    private var hotKey: HotKey?
    /// True while the close animation runs, so reopening mid-fade isn't undone by its completion.
    private var hiding = false
    private var panelSize: NSSize?
    private let permissions = Permissions()
    private let shortcut = ShortcutSetting()
    private let updater = Updater()
    private let screenshots = Screenshots()
    private var onboardingWindow: NSWindow?
    private var welcomeWindow: NSWindow?
    private var welcome: WelcomeModel?
    private var flight: MenuBarFlight?
    private var setupOpenedAt: Date?
    private static let panelMargin: CGFloat = 24

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "StashStatusItem"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusIcon()

        history.onPick = { [weak self] in self?.hidePanel() }
        history.needsPastePermission = { [weak self] in self?.showSetup() }
        history.openSettings = { [weak self] in self?.showSetup() }
        history.skipCapture = { [weak self] in self?.watcher.skipCurrent() }
        history.holdCapture = { [weak self] held in self?.watcher.isHeld = held }
        buildPanel()
        // Lay the panel out once now, so the first shortcut press doesn't pay for building the view tree.
        history.reload()
        panelHost.layoutSubtreeIfNeeded()
        panelSize = panelHost.fittingSize
        watcher.start()
        screenshots.copy = { [weak self] url in
            guard let self else { return false }
            // The clipboard poll holds off: two displays give two screenshots at once, and the second
            // copy would replace the first before a poll saw it. Each is saved here instead.
            let app: String? = DispatchQueue.main.sync {
                self.watcher.isHeld = true
                return NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            }
            // In a child, like pasting a picture, so the decoded image never sits in Stash's memory.
            let result = ImageWorker.copyImageFile(url.path)
            if case let .copied(_, hash, size) = result {
                self.store.save(NewItem(kind: .file, text: nil, rtf: nil, html: nil, files: [url.absoluteString],
                                        imageHash: hash, imageSize: size, app: app))
            }
            DispatchQueue.main.sync {
                if case let .copied(change, _, _) = result {
                    self.watcher.markOwnCopy(change)
                    self.watcher.didSave()
                }
                self.watcher.isHeld = false
            }
            return result != .unreadable
        }
        screenshots.start()
        DispatchQueue.global(qos: .background).async { Paste.removeOldExports() }
        let hotKey = HotKey { [weak self] in
            Telemetry.shared.reach("shortcut_worked")
            self?.permissions.shortcutWorked = true
            self?.togglePanel(atCursor: true)
        }
        self.hotKey = hotKey
        hotKey.register(shortcut.current)
        shortcut.register = { hotKey.register($0) }
        shortcut.suspend = { hotKey.unregister() }
        shortcut.onChange = { [weak self] in
            Telemetry.shared.reach("shortcut_changed")
            self?.permissions.shortcutWorked = false
        }

        // Also once for histories from before the import moved into setup, so they get the formats
        // (pictures behind screenshot copies) the old import skipped.
        let importPending = Permissions.maccyInstalled && !Permissions.importDone
            && !UserDefaults.standard.bool(forKey: "offeredImportV2")
        let freshInstall = !UserDefaults.standard.bool(forKey: "onboarded")
        // Once for everyone: on first launch, or after the first update that has the welcome.
        let welcomeDue = !UserDefaults.standard.bool(forKey: "sawWelcome")
        var wantsSetup = welcomeDue || importPending
        UserDefaults.standard.set(true, forKey: "offeredImportV2")
        #if STASH_TEST
        wantsSetup = ProcessInfo.processInfo.environment["STASH_ONBOARD"] != nil
        #endif
        if wantsSetup {
            DispatchQueue.main.async { welcomeDue ? self.showWelcome() : self.showSetup() }
        } else {
            checkPasteAccess()
        }

        permissions.onPasteGranted = { [weak self] in self?.returnToSetup() }
        // Importing Maccy's history happens from the setup window, where macOS's prompt for reading
        // another app's data makes sense to the user.
        permissions.runImport = { ImageWorker.importMaccy() }
        permissions.onImported = { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.history.reload()
        }

        #if STASH_TEST
        TestHook.install(app: self, history: history, watcher: watcher, screenshots: screenshots)
        #else
        let telemetry = Telemetry.shared
        telemetry.snapshot = { [weak self] in self?.usageSnapshot() ?? [:] }
        if freshInstall {
            telemetry.reach("installed")
            if Permissions.maccyInstalled { telemetry.reach("maccy_found") }
        }
        updater.start(freshInstall: freshInstall)
        #endif
    }

    private func buildPanel() {
        panel = GlassPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Clicks and scrolls on the see-through parts (gaps between rows, margins) would otherwise
        // reach the window behind.
        panel.ignoresMouseEvents = false
        // The glass draws its own edge and shadow; a window shadow would trace the square bounds.
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.acceptsMouseMovedEvents = true
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.hidePanel() }
        panel.onKey = { [weak self] event in self?.history.handle(event) ?? false }
        panel.onMouseMoved = { [weak self] in self?.history.hoverArmed = true }

        let root = PanelView(history: history, updater: updater)
            .background(WindowGlass())
            .buttonBorderShape(.capsule)
            .padding(Self.panelMargin)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        panelHost = host
    }

    // MARK: Menu bar icon

    /// Click opens the panel; ⌥-click pauses capture, ⌥⇧-click skips the next copy (both Maccy's);
    /// right-click opens the menu.
    @objc private func statusClicked() {
        let event = NSApp.currentEvent
        let flags = event?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []
        if event?.type == .rightMouseUp || flags.contains(.control) {
            showMenu()
        } else if flags.contains(.option) && flags.contains(.shift) {
            watcher.ignoreNext = true
        } else if flags.contains(.option) {
            watcher.isPaused.toggle()
            updateStatusIcon()
        } else {
            togglePanel(atCursor: false)
        }
    }

    private func updateStatusIcon() {
        let name = watcher.isPaused ? "list.clipboard.fill" : "list.clipboard"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Stash")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = watcher.isPaused
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.delegate = self
        if let release = updater.available {
            menu.addItem(withTitle: "Update to Stash \(release.version)", action: #selector(installUpdate), keyEquivalent: "").target = self
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "Open Stash", action: #selector(openFromMenu), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let pause = menu.addItem(withTitle: watcher.isPaused ? "Resume Saving Copies" : "Pause Saving Copies",
                                 action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        let login = menu.addItem(withTitle: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openOnboarding), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Show Welcome…", action: #selector(openWelcome), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit Stash", action: #selector(quitFromMenu), keyEquivalent: "q").target = self
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
    }

    /// The menu is attached only while it's open, so a left click keeps opening the panel.
    func menuDidClose(_ menu: NSMenu) { statusItem.menu = nil }

    @objc private func openOnboarding() { showSetup() }

    @objc private func openWelcome() { showWelcome() }

    @objc private func installUpdate() { updater.install() }

    @objc private func quitFromMenu() {
        Telemetry.shared.count(.quits)
        NSApp.terminate(nil)
    }

    /// The shape of this install right now, for the daily usage counts: sizes and switches only.
    private func usageSnapshot() -> [String: Int] {
        var info = store.summary()
        info["pasteAllowed"] = AXIsProcessTrusted() ? 1 : 0
        info["clipboardAllowed"] = permissions.clipboardAllowed ? 1 : 0
        info["openAtLogin"] = SMAppService.mainApp.status == .enabled ? 1 : 0
        info["customShortcut"] = shortcut.current == .standard ? 0 : 1
        info["paused"] = watcher.isPaused ? 1 : 0
        info["maccyInstalled"] = Permissions.maccyInstalled ? 1 : 0
        info["checksUpdates"] = updater.checksAutomatically ? 1 : 0
        return info
    }

    @objc private func openFromMenu() { DispatchQueue.main.async { self.showPanel(atCursor: false) } }

    @objc private func togglePause() {
        watcher.isPaused.toggle()
        updateStatusIcon()
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Open at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    // MARK: Setup

    /// Opens Settings if pasting used to be allowed and no longer is. macOS can say no for a moment right
    /// after login, so it's asked again before believing it, and the permission itself is left alone:
    /// only Allow clears an old entry.
    private func checkPasteAccess() {
        let lost = { UserDefaults.standard.bool(forKey: "accessibilityGranted") && !Permissions.isTrusted }
        guard lost() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, lost() else { return }
            // Once per loss, not at every launch.
            UserDefaults.standard.set(false, forKey: "accessibilityGranted")
            self.showSetup()
        }
    }

    /// The welcome window until setup has been through once (or while it's open), Settings after that.
    func showSetup() {
        if welcomeWindow != nil || !UserDefaults.standard.bool(forKey: "onboarded") { showWelcome() } else { showOnboarding() }
    }

    func showWelcome() {
        hidePanel()
        onboardingWindow?.close()
        permissions.startWatching()
        let firstTime = !UserDefaults.standard.bool(forKey: "onboarded")
        if firstTime {
            Telemetry.shared.reach("setup_shown")
            if setupOpenedAt == nil { setupOpenedAt = Date() }
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        if let welcomeWindow { return welcomeWindow.makeKeyAndOrderFront(nil) }

        let model = WelcomeModel(opensAtLogin: firstTime || permissions.login == .enabled)
        welcome = model
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Welcome.size),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        WindowChrome.configure(window)
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.title = "Welcome to Stash"
        let root = WelcomeView(model: model, permissions: permissions, shortcut: shortcut) { [weak self] in self?.finishWelcome() }
            .background(WindowGlass())
        window.setFrame(NSRect(origin: .zero, size: Welcome.size), display: false)
        let container = NSView(frame: NSRect(origin: .zero, size: Welcome.size))
        let hosting = WindowHostingView(rootView: AnyView(root))
        hosting.frame = container.bounds
        container.addSubview(hosting)
        window.contentView = container
        window.center()
        welcomeWindow = window
        window.makeKeyAndOrderFront(nil)
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        DispatchQueue.main.async { window.invalidateShadow() }
    }

    /// Saves Open at login, then closes the window, with Stash's icon going up to the menu bar where that shows.
    private func finishWelcome() {
        guard let window = welcomeWindow, let welcome else { return }
        if welcome.opensAtLogin != (permissions.login == .enabled) { permissions.setOpenAtLogin(welcome.opensAtLogin) }
        let from = window.frame
        window.close()
        guard let place = menuBarPlace else { return }
        guard !welcome.reduceMotion, place.screen.frame.contains(CGPoint(x: from.midX, y: from.midY)) else { return showMenuBarNote() }
        flight = MenuBarFlight(from: from, to: place.icon, on: place.screen) { [weak self] in
            self?.flight = nil
            self?.showMenuBarNote()
        }
    }

    /// Where Stash's icon shows in the menu bar, or nil while it doesn't: the menu bar can hide itself,
    /// run out of room, or be another app's.
    private var menuBarPlace: (icon: CGRect, screen: NSScreen)? {
        guard let button = statusItem.button, let window = button.window, window.occlusionState.contains(.visible) else { return nil }
        let icon = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: icon.midX, y: icon.midY)) }),
              screen.frame.maxY - icon.midY < 60 else { return nil }
        return (icon, screen)
    }

    /// Points at Stash in the menu bar for a few seconds.
    private func showMenuBarNote() {
        guard menuBarPlace != nil, let button = statusItem.button, !panel.isVisible else { return }
        let note = NSPopover()
        note.behavior = .transient
        // Sized before it shows: a popover that shrinks to fit afterwards drops away from what it points at.
        let content = NSHostingController(rootView: MenuBarNote(shortcut: shortcut.current.display))
        note.contentViewController = content
        note.contentSize = content.view.fittingSize
        note.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // With several displays the icon moves to whichever menu bar is in use, so the note goes once it does.
        let moved = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: button.window, queue: .main) { _ in note.close() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            note.close()
            NotificationCenter.default.removeObserver(moved)
        }
    }

    /// Back in front once Accessibility is on, since System Settings is still covering the window.
    private func returnToSetup() {
        guard let window = [welcomeWindow, onboardingWindow].compactMap({ $0 }).first(where: \.isVisible) else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // macOS can refuse to switch apps on its own; the window still comes up over System Settings.
        window.orderFrontRegardless()
    }

    func showOnboarding() {
        hidePanel()
        permissions.startWatching()
        if onboardingWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 520),
                                  styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            WindowChrome.configure(window)
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.title = "Stash Settings"
            let root = OnboardingView(permissions: permissions, shortcut: shortcut, updater: updater, screenshots: screenshots) { [weak window] in window?.close() }
                // Rows come and go (Quit Maccy removes one), so the window follows the content's
                // height, keeping its top edge in place.
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { [weak window] height in
                    guard let window, abs(height - window.frame.height) > 0.5 else { return }
                    var frame = window.frame
                    frame.origin.y += frame.height - height
                    frame.size.height = height
                    window.setFrame(frame, display: true, animate: true)
                    window.invalidateShadow()
                }
                .background(WindowGlass())
                .buttonBorderShape(.capsule)
            // Measured with a hosting view that sizes to its content; the window's own one follows the frame.
            let size = NSHostingView(rootView: root).fittingSize
            let hosting = WindowHostingView(rootView: AnyView(root))
            // The content runs under the title bar, so the frame itself is the glass's size. Sizing the
            // content instead adds title bar and toolbar height, which leaves a band of bare window
            // (with its outline and the close button) around the glass.
            window.setFrame(NSRect(origin: .zero, size: size), display: false)
            let container = NSView(frame: NSRect(origin: .zero, size: size))
            hosting.frame = container.bounds
            container.addSubview(hosting)
            window.contentView = container
            window.center()
            onboardingWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        onboardingWindow?.makeKeyAndOrderFront(nil)
        if let window = onboardingWindow {
            // The system places the close button; only minimize and zoom are hidden, since this window
            // does neither.
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
            DispatchQueue.main.async { window.invalidateShadow() }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === onboardingWindow || window === welcomeWindow else { return }
        if window === welcomeWindow {
            welcomeWindow = nil
            UserDefaults.standard.set(true, forKey: "sawWelcome")
        }
        AccessGuide.shared.close()
        if !UserDefaults.standard.bool(forKey: "onboarded") {
            // Which steps were done when the person closed setup, and how long it took them.
            permissions.refresh()
            let secs = Int(Date().timeIntervalSince(setupOpenedAt ?? Date()))
            let flags = ["paste=\(permissions.canPaste ? 1 : 0)", "clipboard=\(permissions.clipboardAllowed ? 1 : 0)",
                         "login=\(permissions.login == .enabled ? 1 : 0)", "shortcut=\(permissions.shortcutWorked ? 1 : 0)",
                         "secs=\(secs)"]
            Telemetry.shared.reach("setup_closed", detail: flags.joined(separator: ","))
        }
        UserDefaults.standard.set(true, forKey: "onboarded")
        permissions.stopWatching()
        shortcut.stopRecording()
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: Panel

    private func togglePanel(atCursor: Bool) {
        panel.isVisible && !hiding ? hidePanel() : showPanel(atCursor: atCursor)
    }

    func showPanel(atCursor: Bool) {
        Telemetry.shared.count(.panelOpens)
        Telemetry.shared.reach("first_open")
        hiding = false
        history.prepare()
        // The panel's size never changes, so it's measured once.
        if panelSize == nil {
            panelHost.layoutSubtreeIfNeeded()
            panelSize = panelHost.fittingSize
        }
        let size = panelSize!
        let m = Self.panelMargin
        let mouse = NSEvent.mouseLocation
        let screen = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame

        var origin: NSPoint
        if !atCursor, let button = statusItem.button, let window = button.window, window.occlusionState.contains(.visible) {
            let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
            origin = NSPoint(x: anchor.midX - size.width / 2, y: anchor.minY - 6 + m - size.height)
        } else {
            // The panel's top-left corner sits at the pointer, like Maccy's popup.
            origin = NSPoint(x: mouse.x - m, y: mouse.y + m - size.height)
        }
        origin.x = min(max(origin.x, screen.minX + 8 - m), screen.maxX - size.width + m - 8)
        origin.y = min(max(origin.y, screen.minY + 8 - m), screen.maxY - size.height + m)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)

        // Shown at once, like a menu: a fade-in reads as lag on something opened from the keyboard.
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)
        focusSearch()
        statusItem.button?.highlight(true)
    }

    /// Puts the cursor in the search field every time the panel opens, not just the first.
    private func focusSearch() {
        func field(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for sub in view.subviews { if let found = field(in: sub) { return found } }
            return nil
        }
        if searchField == nil { searchField = field(in: panelHost) }
        if let searchField { panel.makeFirstResponder(searchField) }
    }
    private weak var searchField: NSTextField?

    func hidePanel() {
        guard panel.isVisible, !hiding else { return }
        hiding = true
        statusItem.button?.highlight(false)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.1
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.hiding else { return }
            self.hiding = false
            self.panel.orderOut(nil)
            self.history.release()
        })
    }

    var isPanelVisible: Bool { panel.isVisible }
    var panelWindow: NSWindow { panel }

    /// Clicking anywhere else takes key focus from the panel, which closes it.
    func windowDidResignKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === panel else { return }
        hidePanel()
    }

    #if STASH_TEST
    /// What ⌘⇧C does, timed: writes how long the panel took to open to the dump.
    func togglePanelForTest() {
        let start = DispatchTime.now().uptimeNanoseconds
        togglePanel(atCursor: true)
        panel.displayIfNeeded()
        lastOpenMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    }
    var lastOpenMs = 0.0
    var permissionsForTest: Permissions { permissions }
    var shortcutForTest: ShortcutSetting { shortcut }
    var onboardingVisibleForTest: Bool { onboardingWindow?.isVisible ?? false || welcomeWindow != nil }
    var welcomeForTest: WelcomeModel? { welcomeWindow == nil ? nil : welcome }
    var welcomeWindowForTest: NSWindow? { welcomeWindow }
    var statusScreenForTest: NSScreen? { statusItem.button?.window?.screen }
    var statusFrameForTest: String {
        guard let button = statusItem.button, let window = button.window else { return "none" }
        return "\(window.convertToScreen(button.convert(button.bounds, to: nil))) visible=\(window.occlusionState.contains(.visible)) screen=\(window.screen?.frame.debugDescription ?? "none") place=\(menuBarPlace.debugDescription)"
    }
    func finishWelcomeForTest() { finishWelcome() }
    #endif

    var hotKeyRegistered: Bool { hotKey?.isRegistered ?? false }
}

/// Lets the window frame define the hosting view's size instead of the content hugging it.
final class WindowHostingView: NSHostingView<AnyView> {
    required init(rootView: AnyView) {
        super.init(rootView: rootView)
        sizingOptions = []
        safeAreaRegions = []
        translatesAutoresizingMaskIntoConstraints = true
        autoresizingMask = [.width, .height]
    }

    @MainActor required dynamic init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}
