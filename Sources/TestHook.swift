#if STASH_TEST
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Test builds only (`./build.sh test`): lets the test script drive the real panel through
/// distributed notifications and read its state back as JSON.
enum TestHook {
    private static var token: NSObjectProtocol?

    static func install(app: AppDelegate, history: History, watcher: Watcher, screenshots: Screenshots) {
        token = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("dev.kalki.stash.test"), object: nil, queue: .main
        ) { [weak app, weak history, weak screenshots] note in
            guard let app, let history, let command = note.object as? String else { return }
            let parts = command.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            let window = app.panelWindow
            switch parts[0] {
            case "open": app.showPanel(atCursor: parts.count > 1 && parts[1] == "cursor")
            case "close": app.hidePanel()
            case "key":
                // key:<keyCode>:<modifier flags raw value>:<characters>
                let flags = NSEvent.ModifierFlags(rawValue: UInt(parts.count > 2 ? parts[2] : "0") ?? 0)
                let chars = parts.count > 3 ? parts[3].replacingOccurrences(of: "ESC", with: "\u{1b}") : ""
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                                windowNumber: window.windowNumber, context: nil, characters: chars,
                                                charactersIgnoringModifiers: chars, isARepeat: false,
                                                keyCode: UInt16(parts[1]) ?? 0) {
                    window.sendEvent(event)
                }
            case "type":
                for ch in parts.dropFirst().joined(separator: ":") {
                    if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: window.windowNumber, context: nil, characters: String(ch),
                                                    charactersIgnoringModifiers: String(ch), isARepeat: false, keyCode: 0) {
                        window.sendEvent(event)
                    }
                }
            case "hotkey": app.togglePanelForTest()
            // The event macOS sends for the global shortcut, so its real handler runs.
            case "pressshortcut":
                var event: EventRef?
                CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
                SendEventToEventTarget(event, GetApplicationEventTarget())
            // shortcut:<keyCode>:<Carbon modifiers> sets it the way a recording would.
            case "shortcut": app.shortcutForTest.apply(Shortcut(keyCode: UInt32(parts[1]) ?? 0, modifiers: UInt32(parts[2]) ?? 0))
            case "record": app.shortcutForTest.startRecording()
            // presskey:<keyCode>:<modifier flags raw value>, through the app's event queue like a real press.
            case "presskey":
                let flags = NSEvent.ModifierFlags(rawValue: UInt(parts[2]) ?? 0)
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                                isARepeat: false, keyCode: UInt16(parts[1]) ?? 0) {
                    NSApp.postEvent(event, atStart: false)
                }
            case "welcome": app.showWelcome()
            // grantpaste pretends Accessibility was just turned on, which only a person can really do.
            case "grantpaste": Permissions.pretendsTrusted = true
            case "settings": app.showOnboarding()
            case "look": NSApp.appearance = NSAppearance(named: parts[1] == "light" ? .aqua : .darkAqua)
            // welcomestep:<0 to 4> goes to a step as its button would; finishwelcome presses the last one.
            case "welcomestep": WelcomeModel.Step(rawValue: Int(parts[1]) ?? 0).map { app.welcomeForTest?.go(to: $0) }
            // welcomeclick:<x>:<y> presses the welcome window there, measured from its top left corner.
            case "welcomeclick":
                guard let target = app.welcomeWindowForTest else { return }
                let at = NSPoint(x: Double(parts[1]) ?? 0, y: target.frame.height - (Double(parts[2]) ?? 0))
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: target.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                        NSApp.postEvent(event, atStart: false)
                    }
                }
            // welcomebar puts the window on the display whose menu bar has Stash's icon.
            case "welcomebar":
                if let window = app.welcomeWindowForTest, let screen = app.statusScreenForTest {
                    window.setFrameOrigin(NSPoint(x: screen.frame.midX - 360, y: screen.frame.midY - 280))
                }
            case "finishwelcome": app.finishWelcomeForTest()
            // welcomeframes:<folder> draws the opening and the film to PNGs, two a second.
            case "welcomeframes":
                MainActor.assumeIsolated { drawFrames(to: URL(fileURLWithPath: parts[1], isDirectory: true), keys: app.shortcutForTest.current.keys) }
            case "quitmaccy": app.permissionsForTest.quitMaccy()
            case "import": app.permissionsForTest.importMaccy()
            case "hover": history.hoverArmed = true
            case "pause": watcher.isPaused = parts[1] == "1"
            // screenshotfolder:<path> watches that folder instead of the real setting; empty goes back.
            case "screenshotfolder":
                let path = parts.dropFirst().joined(separator: ":")
                Screenshots.testFolder = path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
                screenshots?.update()
            case "screenshots": screenshots?.isEnabled = parts[1] == "1"
            // pasteitem:<id>:<1 if it has files>:<file to write when done> runs the paste helper the way
            // picking an item with a picture does, off the main thread.
            case "pasteitem":
                let id = Int64(parts[1]) ?? 0, hasFiles = parts[2] == "1", done = parts[3]
                watcher.isHeld = true
                DispatchQueue.global().async {
                    let change = ImageWorker.paste(id, hasFiles: hasFiles)
                    DispatchQueue.main.async {
                        watcher.skipCurrent()
                        watcher.isHeld = false
                        try? Data("\(change ?? -1) \(ImageWorker.lastWait)".utf8).write(to: URL(fileURLWithPath: done))
                    }
                }
            case "ignorenext": watcher.ignoreNext = true
            case "dump":
                let selected = history.rows.firstIndex { $0.id == history.selection }
                let state: [String: Any] = [
                    "visible": app.isPanelVisible,
                    "key": window.isKeyWindow,
                    "query": history.query,
                    "rows": history.rows.prefix(12).map { ["preview": $0.preview, "kind": $0.kind.rawValue, "pinned": $0.pinned] },
                    "rowCount": history.rows.count,
                    "selected": selected ?? -1,
                    "hotKey": app.hotKeyRegistered,
                    "openMs": app.lastOpenMs,
                    "shortcut": app.shortcutForTest.current.display,
                    "screenshotFolder": screenshots?.folder?.path ?? "",
                    "screenshotsBlocked": screenshots?.blocked ?? false,
                    "shortcutProblem": app.shortcutForTest.problem ?? "",
                    "recording": app.shortcutForTest.isRecording,
                    "setup": [
                        "visible": app.onboardingVisibleForTest,
                        "step": app.welcomeForTest.map { "\($0.step)" } ?? "",
                        "windowNumber": app.welcomeWindowForTest?.windowNumber ?? 0,
                        "guideVisible": AccessGuide.shared.isVisible,
                        "menuBarIcon": app.statusFrameForTest,
                        "canPaste": app.permissionsForTest.canPaste,
                        "clipboardAllowed": app.permissionsForTest.clipboardAllowed,
                        "maccyRunning": app.permissionsForTest.maccyRunning,
                        "shortcutWorked": app.permissionsForTest.shortcutWorked,
                        "import": "\(app.permissionsForTest.maccyImport)",
                    ],
                ]
                if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: URL(fileURLWithPath: parts[1]))
                }
            default: break
            }
        }
    }

    @MainActor private static func drawFrames(to folder: URL, keys: [String]) {
        @MainActor func draw<V: View>(_ name: String, _ time: Double, dark: Bool, _ view: V) {
            let renderer = ImageRenderer(content: view.background(dark ? Color(white: 0.12) : Color(white: 0.95))
                .environment(\.colorScheme, dark ? .dark : .light))
            guard let image = renderer.cgImage else { return }
            let file = folder.appendingPathComponent(String(format: "%@-%@-%05.2f.png", name, dark ? "dark" : "light", time))
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
        }
        for dark in [false, true] {
            NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                MainActor.assumeIsolated {
                    for t in stride(from: 0.0, through: OpeningView.length, by: 0.5) { draw("opening", t, dark: dark, OpeningView(time: t)) }
                    for t in stride(from: 0.0, through: FilmView.length, by: 0.5) { draw("film", t, dark: dark, FilmView(time: t, keys: keys)) }
                }
            }
        }
        FileManager.default.createFile(atPath: folder.appendingPathComponent("done").path, contents: nil)
    }
}
#endif
