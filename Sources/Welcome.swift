import AppKit
import SwiftUI

/// What the welcome window is showing, kept outside the view so the window and the tests can drive it.
final class WelcomeModel: ObservableObject {
    enum Step: Int, CaseIterable { case opening, film, access, practice, finish }

    @Published var step = Step.opening
    /// When the opening or the film started; nil once it has been skipped to its end.
    @Published var started: Date? = Date()
    @Published var copiedSample = false
    @Published var opensAtLogin: Bool

    init(opensAtLogin: Bool) { self.opensAtLogin = opensAtLogin }

    var reduceMotion: Bool { Welcome.reduceMotion }

    func go(to next: Step) {
        // The film is only movement; its captions are said again by the steps after it.
        let target = next == .film && reduceMotion ? Step.access : next
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.45)) {
            step = target
            started = target == .film ? Date() : nil
        }
    }
}

/// First launch: an opening, a short film of what Stash does, then the few things macOS has to allow,
/// a first try of the shortcut, and where Stash lives from then on.
struct WelcomeView: View {
    @ObservedObject var model: WelcomeModel
    @ObservedObject var permissions: Permissions
    @ObservedObject var shortcut: ShortcutSetting
    /// Saves the choices and closes the window.
    let finish: () -> Void

    var body: some View {
        ZStack {
            switch model.step {
            case .opening: opening.transition(.opacity)
            case .film: film.transition(.opacity)
            case .access: page { AccessScene(permissions: permissions) } content: { access }.id(2).transition(Self.slide)
            case .practice: page { PracticeScene(shortcut: shortcut, worked: permissions.shortcutWorked) } content: { practice }
                .id(3).transition(Self.slide)
            case .finish: page { MenuBarScene() } content: { ending }.id(4).transition(Self.slide)
            }
            if model.step.rawValue >= WelcomeModel.Step.access.rawValue { footer.transition(.opacity) }
        }
        .frame(width: Welcome.size.width, height: Welcome.size.height)
        .clipShape(RoundedRectangle(cornerRadius: Chrome.windowCornerRadius, style: .continuous))
    }

    private static var slide: AnyTransition {
        guard !Welcome.reduceMotion else { return .opacity }
        return .asymmetric(insertion: .opacity.combined(with: .offset(y: 16)).animation(.smooth(duration: 0.5).delay(0.16)),
                           removal: .opacity.combined(with: .offset(y: -10)).animation(.easeIn(duration: 0.18)))
    }

    // MARK: Opening and film

    private var opening: some View {
        TimelineView(.animation(paused: model.started == nil)) { context in
            let time = model.reduceMotion ? OpeningView.length : model.started.map { context.date.timeIntervalSince($0) } ?? OpeningView.length
            ZStack {
                OpeningView(time: time)
                let action = OpeningView.action(time)
                WelcomeButton(title: "Get Started") { model.go(to: .film) }
                    .opacity(action)
                    .offset(y: 12 * (1 - action))
                    .position(x: 360, y: 452)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(OpeningView.length))
            if model.step == .opening { model.started = nil }
        }
    }

    private var film: some View {
        ZStack {
            TimelineView(.animation) { context in
                FilmView(time: model.started.map { context.date.timeIntervalSince($0) } ?? FilmView.length, keys: shortcut.current.keys)
            }
            ChromeTextButton(symbol: "forward.end.fill", title: "Skip", help: "Go to setup") { model.go(to: .access) }
                .keyboardShortcut(.defaultAction)
                .position(x: 656, y: 522)
        }
        .task {
            try? await Task.sleep(for: .seconds(FilmView.length))
            if !Task.isCancelled, model.step == .film { model.go(to: .access) }
        }
    }

    // MARK: Steps

    /// A picture on top, then a title, a line about it and the controls.
    private func page<Scene: View, Content: View>(@ViewBuilder scene: () -> Scene, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            scene().frame(width: Welcome.size.width, height: 206)
            content()
            Spacer(minLength: 0)
        }
        .padding(.top, 26)
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Text(verbatim: title).font(.system(size: 24, weight: .bold)).foregroundStyle(Chrome.primaryText)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: detail).font(.system(size: 13.5)).foregroundStyle(Chrome.secondaryText)
        }
        .multilineTextAlignment(.center)
        .padding(.bottom, 18)
    }

    private var access: some View {
        VStack(spacing: 0) {
            heading("Let Stash copy and paste", "macOS asks you first. What you copy stays on this Mac.")
            ChromeCard {
                if ClipboardAccess.isGated {
                    ClipboardAccessRow(permissions: permissions)
                    ChromeRowDivider(inset: 50)
                }
                PasteAccessRow(permissions: permissions)
            }
            .frame(width: 480)
        }
        .animation(.smooth(duration: 0.3), value: permissions.canPaste)
        .animation(.smooth(duration: 0.3), value: permissions.clipboardAllowed)
    }

    private var practice: some View {
        VStack(spacing: 0) {
            heading("Try it once", "Copy this line, then press \(shortcut.current.display) to see it in Stash.")
            ChromeCard {
                ChromeRow(title: Welcome.sampleLine) {
                    IconTile(symbol: "text.quote", hue: 2)
                } control: {
                    if model.copiedSample { Granted(label: "Copied") } else {
                        ChromeTextButton(symbol: "doc.on.doc", title: "Copy", help: "Copy this line") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(Welcome.sampleLine, forType: .string)
                            withAnimation(.smooth(duration: 0.3)) { model.copiedSample = true }
                        }
                    }
                }
                ChromeRowDivider(inset: 50)
                ChromeRow(title: "Open Stash", detail: shortcutDetail) {
                    IconTile(symbol: "keyboard.fill", hue: 1)
                } control: {
                    HStack(spacing: 10) {
                        if permissions.shortcutWorked && !shortcut.isRecording { Granted(label: "Works") }
                        ShortcutRecorder(setting: shortcut)
                    }
                }
                if permissions.maccyRunning && !permissions.shortcutWorked {
                    ChromeRowDivider(inset: 50)
                    MaccyRunningRow(permissions: permissions, shortcut: shortcut)
                }
            }
            .frame(width: 480)
        }
        .animation(.smooth(duration: 0.3), value: permissions.shortcutWorked)
    }

    private var shortcutDetail: String {
        if let problem = shortcut.problem { return problem }
        return shortcut.isRecording ? "Press the new shortcut. Esc cancels." : "Click the keys to choose your own."
    }

    private var ending: some View {
        VStack(spacing: 0) {
            heading("Stash lives in your menu bar", "Click it there, or press \(shortcut.current.display) in any app.")
            ChromeCard {
                ChromeRow(title: "Open at login", detail: "Starts with your Mac so no copy is missed.") {
                    IconTile(symbol: "power", hue: 4)
                } control: {
                    SettingsSwitch(isOn: $model.opensAtLogin).accessibilityLabel(Text(verbatim: "Open at login"))
                }
                if Permissions.maccyInstalled {
                    ChromeRowDivider(inset: 50)
                    MaccyImportRow(permissions: permissions)
                }
            }
            .frame(width: 480)
        }
    }

    // MARK: Footer

    private static let steps: [WelcomeModel.Step] = [.access, .practice, .finish]

    private var footer: some View {
        ZStack {
            HStack(spacing: 7) {
                ForEach(Self.steps, id: \.self) { step in
                    Capsule()
                        .fill(step == model.step ? Chrome.accent : Chrome.overlay(0.18))
                        .frame(width: step == model.step ? 18 : 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: "Step \(model.step.rawValue - 1) of \(Self.steps.count)"))
            HStack {
                if model.step != .access {
                    ChromeTextButton(symbol: "chevron.left", title: "Back", help: "Go back") { model.go(to: model.step == .finish ? .practice : .access) }
                } else {
                    ChromeTextButton(symbol: "play.fill", title: "Watch Again", help: "Show how Stash works again") { model.go(to: .film) }
                        .opacity(model.reduceMotion ? 0 : 1)
                        .disabled(model.reduceMotion)
                }
                Spacer()
                WelcomeButton(title: next.title, isProminent: next.ready) {
                    switch model.step {
                    case .access: model.go(to: .practice)
                    case .practice: model.go(to: .finish)
                    default: finish()
                    }
                }
            }
        }
        .padding(.horizontal, 26)
        .frame(width: Welcome.size.width)
        .position(x: Welcome.size.width / 2, y: 518)
    }

    /// Blue only once the step is done: until then the thing to press is in the step itself.
    private var next: (title: String, ready: Bool) {
        switch model.step {
        case .access:
            let ready = permissions.canPaste && (permissions.clipboardAllowed || !ClipboardAccess.isGated)
            return (ready ? "Continue" : "Not Now", ready)
        case .practice: return (permissions.shortcutWorked ? "Continue" : "Skip", permissions.shortcutWorked)
        default: return ("Start Using Stash", true)
        }
    }
}

extension Shortcut {
    /// Each key on its own: "⇧⌘F5" as ⇧, ⌘ and F5.
    var keys: [String] {
        let text = display
        let modifiers = text.prefix { "⌃⌥⇧⌘".contains($0) }
        let key = String(text.dropFirst(modifiers.count))
        return modifiers.map(String.init) + [key]
    }
}

/// The one button that moves setup along; Return presses it.
struct WelcomeButton: View {
    let title: String
    var isProminent = true
    let action: () -> Void

    var body: some View {
        if #available(macOS 26.0, *) {
            if isProminent { button.buttonStyle(.glassProminent) } else { button.buttonStyle(.glass) }
        } else {
            if isProminent { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
        }
    }

    private var button: some View {
        Button(action: action) {
            Text(verbatim: title).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 8).frame(minWidth: 74)
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .keyboardShortcut(.defaultAction)
        .fixedSize()
    }
}

// MARK: - Pictures

/// Apps on the left copying into Stash, Stash pasting into the app on the right. Each side starts
/// moving when macOS allows it.
private struct AccessScene: View {
    @ObservedObject var permissions: Permissions

    var body: some View {
        let reads = permissions.clipboardAllowed, pastes = permissions.canPaste
        let still = Welcome.reduceMotion
        ZStack {
            TimelineView(.animation(paused: still || !(reads || pastes))) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                Canvas { canvas, _ in
                    for y in [52.0, 103, 154] { wire(canvas, from: CGPoint(x: 190, y: y), to: CGPoint(x: 310, y: 103), on: reads, time: time + y, still: still) }
                    wire(canvas, from: CGPoint(x: 412, y: 103), to: CGPoint(x: 532, y: 103), on: pastes, time: time, still: still)
                }
            }
            ForEach(Array([AppIcon.safari, AppIcon.notes, AppIcon.mail].enumerated()), id: \.offset) { index, app in
                icon(AppIcon.image(app), size: 46).position(x: 160, y: 52 + 51 * Double(index))
            }
            icon(NSApp.applicationIconImage, size: 104).position(x: 360, y: 103)
            icon(AppIcon.image(AppIcon.textEdit), size: 66).position(x: 566, y: 103)
            badge(on: reads).position(x: 250, y: 103)
            badge(on: pastes).position(x: 472, y: 103)
        }
        .accessibilityHidden(true)
    }

    private func icon(_ image: NSImage, size: CGFloat) -> some View {
        Image(nsImage: image).resizable().frame(width: size, height: size).shadow(color: .black.opacity(0.18), radius: size * 0.09, y: size * 0.05)
    }

    private func badge(on: Bool) -> some View {
        Image(systemName: on ? "checkmark" : "lock.fill")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(on ? Color.white : Chrome.secondaryText)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 26, height: 26)
            .background(Circle().fill(on ? Chrome.success : FilmCard.paper))
            .overlay(Circle().strokeBorder(Chrome.overlay(on ? 0 : 0.14), lineWidth: 0.5))
            .animation(.smooth(duration: 0.35), value: on)
    }

    /// A dotted line that turns solid with copies running along it.
    private func wire(_ canvas: GraphicsContext, from: CGPoint, to: CGPoint, on: Bool, time: Double, still: Bool) {
        var path = Path()
        path.move(to: from)
        path.addCurve(to: to, control1: CGPoint(x: (from.x + to.x) / 2, y: from.y), control2: CGPoint(x: (from.x + to.x) / 2, y: to.y))
        canvas.stroke(path, with: .color(on ? Chrome.accent.opacity(0.45) : Chrome.overlay(0.22)),
                      style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: on ? [] : [1, 6]))
        guard on, !still else { return }
        for offset in [0.0, 0.5] {
            let t = (time * 0.55 + offset).truncatingRemainder(dividingBy: 1)
            guard let point = path.trimmedPath(from: 0, to: max(t, 0.001)).currentPoint else { continue }
            canvas.fill(Path(roundedRect: CGRect(x: point.x - 7, y: point.y - 4.5, width: 14, height: 9), cornerRadius: 3),
                        with: .color(Chrome.accent.opacity(sin(.pi * t))))
        }
    }
}

/// The shortcut as big keys that go down with the real ones, and turn green once it has opened Stash.
private struct PracticeScene: View {
    @ObservedObject var shortcut: ShortcutSetting
    let worked: Bool
    @State private var held: NSEvent.ModifierFlags = []
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 14) {
            ForEach(shortcut.current.keys, id: \.self) { key in
                Keycap(label: key, pressed: worked || isHeld(key) ? 1 : 0, size: 78, tint: worked ? Chrome.success : Chrome.accent)
            }
        }
        .animation(.smooth(duration: 0.14), value: held.rawValue)
        .animation(.smooth(duration: 0.4), value: worked)
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                held = event.modifierFlags
                return event
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        .accessibilityHidden(true)
    }

    private func isHeld(_ key: String) -> Bool {
        switch key {
        case "⌘": held.contains(.command)
        case "⇧": held.contains(.shift)
        case "⌥": held.contains(.option)
        case "⌃": held.contains(.control)
        default: false
        }
    }
}

/// The right end of the menu bar, with Stash's icon picked out.
private struct MenuBarScene: View {
    @State private var arrived = false

    var body: some View {
        HStack(spacing: 22) {
            Spacer()
            Image(systemName: "list.clipboard")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 46, height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Chrome.accent))
                .scaleEffect(arrived ? 1 : 0.4)
                .opacity(arrived ? 1 : 0)
            Group {
                Image(systemName: "wifi")
                Image(systemName: "battery.75percent")
                Image(systemName: "switch.2")
            }
            .font(.system(size: 18, weight: .medium))
            TimelineView(.everyMinute) { context in
                Text(context.date, format: .dateTime.weekday(.abbreviated).hour().minute()).font(.system(size: 17, weight: .medium))
            }
        }
        .foregroundStyle(Chrome.primaryText)
        .padding(.horizontal, 22)
        .frame(width: 480, height: 56)
        .filmCard(radius: 16)
        .onAppear {
            withAnimation(Welcome.reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.6, bounce: 0.35).delay(0.45)) {
                arrived = true
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Into the menu bar

/// Sends Stash's icon from the closing window up to its place in the menu bar.
final class MenuBarFlight: NSObject, CAAnimationDelegate {
    private let panel: NSPanel
    private let landed: () -> Void

    /// `from` and `to` are in screen coordinates, on the same screen.
    init(from: CGRect, to: CGRect, on screen: NSScreen, landed: @escaping () -> Void) {
        self.landed = landed
        panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        panel.contentView = view

        let side = 148.0
        let local = { (rect: CGRect) in CGPoint(x: rect.midX - screen.frame.minX, y: rect.midY - screen.frame.minY) }
        let start = local(from), end = local(to)
        let icon = CALayer()
        icon.contentsScale = screen.backingScaleFactor
        icon.contents = NSApp.applicationIconImage.layerContents(forContentsScale: screen.backingScaleFactor)
        icon.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        icon.position = end
        icon.opacity = 0
        view.layer?.addSublayer(icon)
        panel.orderFrontRegardless()

        let path = CGMutablePath()
        path.move(to: start)
        path.addQuadCurve(to: end, control: CGPoint(x: start.x + (end.x - start.x) * 0.25, y: max(start.y, end.y) - 20))
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        move.calculationMode = .paced
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = 20 / side
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.12, 0.9, 1]
        let all = CAAnimationGroup()
        all.animations = [move, shrink, fade]
        all.duration = 0.75
        all.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.2, 1)
        all.delegate = self
        icon.add(all, forKey: "flight")
    }

    func animationDidStop(_ animation: CAAnimation, finished: Bool) {
        panel.orderOut(nil)
        landed()
    }
}

/// The note that points at Stash in the menu bar right after setup.
struct MenuBarNote: View {
    let shortcut: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: "Stash is up here").font(.system(size: 13, weight: .semibold))
            Text(verbatim: "Click it, or press \(shortcut) in any app.").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .fixedSize()
    }
}
