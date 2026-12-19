import AppKit
import SwiftUI

/// A small panel that stays under System Settings while the person turns on Accessibility for Stash:
/// it says what to do there and holds an icon to drag straight into the list. It closes by itself
/// once access arrives or System Settings quits.
final class AccessGuide {
    static let shared = AccessGuide()
    private static let settingsID = "com.apple.systempreferences"

    private var panel: NSPanel?
    private var openedAt = Date.distantPast

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Opens the Accessibility list and the guide under it.
    func show() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        openedAt = Date()
        guard panel == nil else { return }
        let host = NSHostingView(rootView: AccessGuideView { [weak self] in self?.close() })
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = false
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = host
        self.panel = panel
        follow()
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }

    /// Keeps the panel under the System Settings window. macOS only reports another app's window moves
    /// to apps that already have Accessibility, so its place is read again while it's in front.
    private func follow() {
        guard let panel else { return }
        if Permissions.isTrusted { return close() }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: Self.settingsID).first
        // It takes a moment to launch; after that, quitting it ends the guide.
        if running == nil, Date().timeIntervalSince(openedAt) > 8 { return close() }
        var next = 0.2
        if let running, running.isActive, let frame = Self.mainWindow(of: running.processIdentifier) {
            let origin = Self.origin(for: panel.frame.size, under: frame, in: Self.screen(for: frame))
            if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
            if !panel.isVisible {
                panel.alphaValue = 0
                panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.25
                    panel.animator().alphaValue = 1
                }
            }
            next = 1.0 / 60
        } else if panel.isVisible {
            panel.orderOut(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + next) { [weak self] in self?.follow() }
    }

    /// Centred under the window, or over its bottom edge where the screen has no room below.
    static func origin(for size: CGSize, under window: CGRect, in screen: CGRect) -> CGPoint {
        let x = min(max(window.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        return CGPoint(x: x.rounded(), y: max(window.minY - size.height - 10, screen.minY + 10).rounded())
    }

    private static func screen(for frame: CGRect) -> CGRect {
        (NSScreen.screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) } ?? NSScreen.screens[0]).visibleFrame
    }

    /// The app's largest ordinary window, in AppKit's coordinates: its password sheet is a smaller one.
    private static func mainWindow(of pid: pid_t) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let frames: [CGRect] = list.compactMap { info in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        guard var frame = frames.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        frame.origin.y = NSScreen.screens[0].frame.maxY - frame.maxY
        return frame
    }
}

private struct AccessGuideView: View {
    let close: () -> Void
    @State private var lifted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 14) {
            VStack(spacing: 3) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Chrome.accent)
                    .offset(y: lifted ? -3 : 2)
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 52, height: 52)
                    .overlay(AppDragSource().accessibilityLabel(Text(verbatim: "Stash, drag into the list")))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: "Drag Stash into the list above")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Chrome.primaryText)
                Text(verbatim: "macOS asks for Touch ID or your password. If Stash is already in the list, turn its switch on.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Chrome.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 270, alignment: .leading)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Chrome.secondaryText)
                    .frame(width: 22, height: 22).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .frame(maxHeight: .infinity, alignment: .top)
            .accessibilityLabel(Text(verbatim: "Close"))
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 12)
        .fixedSize()
        .background(WindowGlass())
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { lifted = true }
        }
    }
}

/// Lets the icon be dragged out as the app itself, the way it would be from Finder.
private struct AppDragSource: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}

    final class DragView: NSView, NSDraggingSource {
        // The panel never becomes the active window, so every click on it is a first click.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {}

        override func mouseDragged(with event: NSEvent) {
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            item.setDraggingFrame(bounds, contents: NSApp.applicationIconImage)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            [.copy, .link, .generic]
        }
    }
}
