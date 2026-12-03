#if STASH_TEST
import AppKit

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
}
#endif
