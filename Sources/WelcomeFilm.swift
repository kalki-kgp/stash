import AppKit
import SwiftUI

/// The moving parts of the welcome window: the opening, where copies fly into Stash's icon, and the
/// short film of a copy being found and pasted again. Both are drawn from the time alone, so any
/// moment can be shown, skipped to, or rendered to a file by the tests.

/// How far `time` is through the span that starts at `start` and lasts `length`, from 0 to 1, eased.
func span(_ time: Double, _ start: Double, _ length: Double, _ curve: UnitCurve = .linear) -> Double {
    curve.value(at: min(max((time - start) / length, 0), 1))
}

extension UnitCurve {
    /// Fast away, long soft landing.
    static let landing = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.22, y: 1), endControlPoint: UnitPoint(x: 0.36, y: 1))
    static let glide = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.65, y: 0), endControlPoint: UnitPoint(x: 0.35, y: 1))
}

enum Welcome {
    static var reduceMotion: Bool {
        #if STASH_TEST
        if ProcessInfo.processInfo.environment["STASH_REDUCE_MOTION"] != nil { return true }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    static let size = CGSize(width: 720, height: 560)
    static let sampleLine = "Meeting moved to Thursday, 4 pm"
    static let sampleLink = "maps.apple.com/blue-door-cafe"
}

// MARK: - Pieces

/// Icons of the apps that come with macOS, for showing where a copy came from.
enum AppIcon {
    static let mail = "com.apple.mail", safari = "com.apple.Safari", notes = "com.apple.Notes"
    static let terminal = "com.apple.Terminal", photos = "com.apple.Photos", textEdit = "com.apple.TextEdit"
    private static var cache: [String: NSImage] = [:]

    static func image(_ bundleID: String) -> NSImage {
        if let cached = cache[bundleID] { return cached }
        let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
        let icon = path.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSApp.applicationIconImage!
        cache[bundleID] = icon
        return icon
    }
}

/// A key that goes down when `pressed` nears 1.
struct Keycap: View {
    let label: String
    var pressed: Double = 0
    var size: CGFloat = 40
    var tint: Color = Chrome.accent

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        Text(verbatim: label)
            .font(.system(size: size * (label.count > 1 ? 0.3 : 0.44), weight: .medium))
            .foregroundStyle(pressed > 0.5 ? Color.white : Chrome.primaryText)
            .padding(.horizontal, label.count > 1 ? size * 0.24 : 0)
            .frame(minWidth: size, minHeight: size)
            .fixedSize()
            .background {
                shape.fill(FilmCard.paper)
                    .shadow(color: .black.opacity(0.22 * (1 - pressed)), radius: 0, y: size * 0.05)
                    .shadow(color: .black.opacity(0.14), radius: size * 0.12, y: size * 0.08)
                shape.fill(tint.opacity(pressed))
            }
            .overlay { shape.strokeBorder(Chrome.overlay(0.14), lineWidth: 0.5) }
            .offset(y: pressed * size * 0.05)
    }
}

/// An opaque sheet, as the film's documents are: glass inside glass would blur into the window.
enum FilmCard {
    static let paper = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.2, alpha: 1) : .white
    })
}

extension View {
    func filmCard(radius: CGFloat = 14) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background { shape.fill(FilmCard.paper) }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Chrome.overlay(0.1), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.2), radius: 14, y: 7)
    }
}

/// A small drawn photo: the sun going down behind two hills.
struct PhotoTile: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .linearGradient(Gradient(colors: [Color(red: 0.36, green: 0.55, blue: 0.86), Color(red: 0.98, green: 0.76, blue: 0.55)]),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: h * 0.8)))
            context.fill(Path(ellipseIn: CGRect(x: w * 0.58, y: h * 0.3, width: h * 0.3, height: h * 0.3)), with: .color(Color(red: 1, green: 0.93, blue: 0.78)))
            var far = Path()
            far.move(to: CGPoint(x: 0, y: h * 0.66))
            far.addCurve(to: CGPoint(x: w, y: h * 0.58), control1: CGPoint(x: w * 0.3, y: h * 0.38), control2: CGPoint(x: w * 0.6, y: h * 0.8))
            far.addLine(to: CGPoint(x: w, y: h)); far.addLine(to: CGPoint(x: 0, y: h))
            context.fill(far, with: .color(Color(red: 0.31, green: 0.47, blue: 0.45)))
            var near = Path()
            near.move(to: CGPoint(x: 0, y: h * 0.86))
            near.addCurve(to: CGPoint(x: w, y: h * 0.78), control1: CGPoint(x: w * 0.35, y: h * 0.98), control2: CGPoint(x: w * 0.65, y: h * 0.58))
            near.addLine(to: CGPoint(x: w, y: h)); near.addLine(to: CGPoint(x: 0, y: h))
            context.fill(near, with: .color(Color(red: 0.16, green: 0.29, blue: 0.31)))
        }
    }
}

/// One copied thing, as a slip that can fly around.
struct ClipSlip: View {
    enum Look: Equatable { case text(String), code(String), color(String, Color), photo }
    let look: Look
    var app: String?

    var body: some View {
        switch look {
        case .photo:
            PhotoTile().frame(width: 92, height: 64).filmCard(radius: 11)
        case .text(let string):
            slip { Text(verbatim: string) }
        case .code(let string):
            slip { Text(verbatim: string).font(.system(size: 12, design: .monospaced)) }
        case .color(let name, let color):
            slip {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(color).frame(width: 16, height: 16)
                Text(verbatim: name).font(.system(size: 12, design: .monospaced))
            }
        }
    }

    private func slip<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 7) {
            if let app { Image(nsImage: AppIcon.image(app)).resizable().frame(width: 18, height: 18) }
            content()
        }
        .font(.system(size: 12.5))
        .foregroundStyle(Chrome.primaryText)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 11)
        .frame(height: 34)
        .filmCard(radius: 11)
    }
}

/// The point `t` of the way along a curve from `a` to `b` that bows by `bend`.
private func arc(_ a: CGPoint, _ b: CGPoint, bend: CGSize, _ t: Double) -> CGPoint {
    let c = CGPoint(x: (a.x + b.x) / 2 + bend.width, y: (a.y + b.y) / 2 + bend.height)
    let u = 1 - t
    return CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
}

/// The size of something that was just hit at each of `hits`: a quick swell that rings out.
private func bump(_ time: Double, _ hits: [Double], by amount: Double) -> Double {
    hits.reduce(1) { scale, hit in
        let t = time - hit
        return t > 0 ? scale + amount * exp(-t * 8) * sin(t * 20) : scale
    }
}

// MARK: - Opening

/// Copies from around the Mac fly into Stash's icon, then its name arrives under it.
struct OpeningView: View {
    let time: Double
    static let length = 4.2

    private static let icon = CGPoint(x: 360, y: 196)
    private static let slips: [(look: ClipSlip.Look, app: String?, from: CGPoint, bend: CGSize)] = [
        (.text("hello@example.com"), AppIcon.mail, CGPoint(x: -110, y: 120), CGSize(width: 0, height: -120)),
        (.photo, nil, CGPoint(x: 800, y: 70), CGSize(width: 10, height: 130)),
        (.code("git push origin main"), AppIcon.terminal, CGPoint(x: 120, y: 620), CGSize(width: -120, height: -40)),
        (.color("#7C5CFF", Color(red: 0.486, green: 0.361, blue: 1)), nil, CGPoint(x: 590, y: 620), CGSize(width: 110, height: -30)),
        (.text(Welcome.sampleLink), AppIcon.safari, CGPoint(x: 850, y: 330), CGSize(width: -20, height: -130)),
        (.text("Oat milk, limes, batteries"), AppIcon.notes, CGPoint(x: -120, y: 420), CGSize(width: 10, height: 110)),
        (.text(Welcome.sampleLine), AppIcon.mail, CGPoint(x: 360, y: -60), CGSize(width: 190, height: 0)),
    ]
    private static func start(_ index: Int) -> Double { 0.3 + 0.13 * Double(index) }
    private static let flight = 1.4
    /// Slow enough in the middle to be read on the way.
    private static let drift = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.2, y: 0.35), endControlPoint: UnitPoint(x: 0.6, y: 1))
    private static let hits = slips.indices.map { start($0) + flight * 0.72 }

    var body: some View {
        ZStack {
            ForEach(Self.slips.indices, id: \.self) { index in
                let slip = Self.slips[index]
                let t = span(time, Self.start(index), Self.flight, Self.drift)
                let at = arc(slip.from, Self.icon, bend: slip.bend, t)
                ClipSlip(look: slip.look, app: slip.app)
                    .scaleEffect(1 - 0.72 * pow(t, 3))
                    .rotationEffect(.degrees((index.isMultiple(of: 2) ? -9 : 8) * (1 - t)))
                    .opacity(t <= 0 || t >= 1 ? 0 : 1 - span(t, 0.9, 0.1))
                    .position(at)
            }
            let arrived = SwiftUI.Spring(duration: 0.7, bounce: 0.28).value(target: 1.0, time: max(time - 0.1, 0))
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 148, height: 148)
                .shadow(color: .black.opacity(0.28), radius: 22, y: 12)
                .scaleEffect((0.6 + 0.4 * arrived) * bump(time, Self.hits, by: 0.055))
                .opacity(span(time, 0.1, 0.3))
                .position(Self.icon)
            let name = span(time, 2.35, 0.9, .landing)
            Text(verbatim: "Stash")
                .font(.system(size: 46, weight: .bold))
                .tracking(10 * (1 - name) - 0.6)
                .foregroundStyle(Chrome.primaryText)
                .blur(radius: 12 * (1 - name))
                .opacity(name)
                .offset(y: 16 * (1 - name))
                .position(x: 360, y: 318)
            let line = span(time, 2.75, 0.8, .landing)
            Text(verbatim: "Everything you copy, ready to paste again.")
                .font(.system(size: 16))
                .foregroundStyle(Chrome.secondaryText)
                .opacity(line)
                .offset(y: 10 * (1 - line))
                .position(x: 360, y: 362)
        }
        .frame(width: Welcome.size.width, height: Welcome.size.height)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "Stash. Everything you copy, ready to paste again."))
    }

    /// Get Started, which comes last.
    static func action(_ time: Double) -> Double { span(time, 3.2, 0.7, .landing) }
}

// MARK: - Film

/// Three things are copied, the panel brings them back, a few letters find one, and it's pasted.
struct FilmView: View {
    let time: Double
    /// The keys of the person's own shortcut.
    let keys: [String]
    static let length = 12.0

    private static let copies = [0.95, 1.95, 2.95]
    private static let opens = 5.2, types = [6.5, 6.72, 6.94], pastes = 8.8
    private static let icon = CGPoint(x: 360, y: 62)
    /// Where each copied thing sits in the document, and how big it is there.
    private static let blocks: [CGRect] = [
        CGRect(x: 208, y: 168, width: 222, height: 24), CGRect(x: 208, y: 204, width: 108, height: 74), CGRect(x: 208, y: 292, width: 214, height: 24),
    ]

    var body: some View {
        ZStack {
            source
            flying
            target
            panel
            stashIcon
            caption
            keycaps
        }
        .frame(width: Welcome.size.width, height: Welcome.size.height)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "Copy as usual. \(keys.joined()) brings it all back. Type to find the one you want. Option Return pastes it where you were."))
    }

    private var leaving: Double { span(time, 4.1, 0.6, .glide) }

    /// The document things are copied from.
    private var source: some View {
        let arrives = span(time, 0, 0.7, .landing)
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    Image(nsImage: AppIcon.image(AppIcon.notes)).resizable().frame(width: 18, height: 18)
                    Text(verbatim: "Thursday").font(.system(size: 13, weight: .semibold))
                }
                .padding(.leading, 20).padding(.top, 14)
            }
            block(0) { Text(verbatim: Welcome.sampleLine) }
            block(1) { PhotoTile().clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)) }
            block(2) { Text(verbatim: Welcome.sampleLink).foregroundStyle(Chrome.accent) }
        }
        .font(.system(size: 13.5))
        .foregroundStyle(Chrome.primaryText)
        .frame(width: 350, height: 224, alignment: .topLeading)
        .filmCard()
        .position(x: 360, y: 232)
        .opacity(arrives * (1 - leaving))
        .offset(x: -70 * leaving, y: 26 * (1 - arrives))
    }

    /// One thing in the document, with the selection that grows over it before ⌘C.
    private func block<Content: View>(_ index: Int, @ViewBuilder _ content: () -> Content) -> some View {
        let frame = Self.blocks[index].offsetBy(dx: -185, dy: -120)
        let copied = Self.copies[index]
        let selected = span(time, copied - 0.45, 0.35, .glide)
        let cleared = span(time, copied + 0.45, 0.25)
        return content()
            .frame(width: frame.width, height: frame.height, alignment: .leading)
            .background(alignment: .leading) {
                RoundedRectangle(cornerRadius: index == 1 ? 10 : 4, style: .continuous)
                    .fill(Chrome.accent.opacity(0.32))
                    .padding(index == 1 ? -4 : 0)
                    .frame(width: frame.width * selected)
                    .opacity(selected > 0 ? 1 - cleared : 0)
            }
            .offset(x: frame.minX, y: frame.minY)
    }

    private var flying: some View {
        ForEach(Self.copies.indices, id: \.self) { index in
            let frame = Self.blocks[index]
            let t = span(time, Self.copies[index] + 0.06, 0.8, .glide)
            let at = arc(CGPoint(x: frame.midX, y: frame.midY), Self.icon, bend: CGSize(width: 150, height: 10), t)
            Group {
                switch index {
                case 0: ClipSlip(look: .text(Welcome.sampleLine))
                case 1: ClipSlip(look: .photo)
                default: ClipSlip(look: .text(Welcome.sampleLink))
                }
            }
            .scaleEffect(1 - 0.74 * pow(t, 2))
            .opacity(t <= 0 || t >= 1 ? 0 : 1 - span(t, 0.88, 0.12))
            .position(at)
        }
    }

    private var stashIcon: some View {
        let shown = span(time, 0.15, 0.5, .landing) * (1 - leaving)
        return Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .frame(width: 62, height: 62)
            .scaleEffect((0.8 + 0.2 * shown) * bump(time, Self.copies.map { $0 + 0.78 }, by: 0.1))
            .opacity(shown)
            .position(Self.icon)
    }

    /// The reply the copied line ends up in.
    private var target: some View {
        let arrives = span(time, 4.35, 0.7, .landing)
        let pasted = time >= Self.pastes + 0.14
        let glow = pasted ? 1 - span(time, Self.pastes + 0.5, 0.9) : 0
        let caret = time.truncatingRemainder(dividingBy: 1) < 0.55
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 7) {
                Image(nsImage: AppIcon.image(AppIcon.mail)).resizable().frame(width: 18, height: 18)
                Text(verbatim: "Reply to Maya").font(.system(size: 13, weight: .semibold))
            }
            Text(verbatim: "When are we meeting this week?")
                .foregroundStyle(Chrome.secondaryText)
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Capsule().fill(Chrome.overlay(0.2)).frame(width: 2.5) }
            HStack(spacing: 1) {
                if pasted {
                    Text(verbatim: Welcome.sampleLine)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Chrome.accent.opacity(0.32 * glow)).padding(.horizontal, -3))
                }
                Rectangle().fill(Chrome.accent).frame(width: 1.5, height: 17).opacity(caret ? 1 : 0)
            }
            .frame(height: 22)
            Spacer(minLength: 0)
        }
        .font(.system(size: 13.5))
        .foregroundStyle(Chrome.primaryText)
        .padding(18)
        .frame(width: 350, height: 224, alignment: .topLeading)
        .filmCard()
        .position(x: 250 + 110 * span(time, Self.pastes + 0.1, 0.8, .glide), y: 216)
        .opacity(arrives)
        .offset(x: 70 * (1 - arrives))
    }

    /// Stash's panel, smaller than life, over the reply.
    private var panel: some View {
        // Shown at once, like the real one.
        let shown = span(time, Self.opens + 0.08, 0.1) * (1 - span(time, Self.pastes + 0.04, 0.1))
        let typed = String("thu".prefix(Self.types.filter { time >= $0 }.count))
        let narrowed = span(time, Self.types[0] + 0.06, 0.35, .landing)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Chrome.secondaryText)
                Text(verbatim: typed.isEmpty ? "Search" : typed).foregroundStyle(typed.isEmpty ? Chrome.secondaryText : Chrome.primaryText)
                Spacer()
            }
            .font(.system(size: 12.5))
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Capsule().fill(Chrome.overlay(0.07)))
            VStack(spacing: 2) {
                row(Welcome.sampleLink, "now", app: AppIcon.safari, number: 1, selected: 1 - narrowed, kept: 1 - narrowed)
                row("Image 1600×1067", "now", app: nil, number: 2, selected: 0, kept: 1 - narrowed)
                row(Welcome.sampleLine, "now", app: AppIcon.notes, number: narrowed > 0.5 ? 1 : 3, selected: narrowed, kept: 1)
                row("git push origin main", "5 minutes ago", app: AppIcon.terminal, number: 4, selected: 0, kept: 1 - narrowed)
                row("Thursday: pick up the cake", "yesterday", app: AppIcon.notes, number: narrowed > 0.5 ? 2 : 5, selected: 0, kept: 1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: 320, height: 286, alignment: .top)
        .filmCard(radius: 18)
        .scaleEffect(0.97 + 0.03 * shown, anchor: .topLeading)
        .opacity(shown)
        .position(x: 512, y: 226)
    }

    private func row(_ title: String, _ when: String, app: String?, number: Int, selected: Double, kept: Double) -> some View {
        HStack(spacing: 9) {
            Group {
                if let app { Image(nsImage: AppIcon.image(app)).resizable().frame(width: 22, height: 22) } else {
                    PhotoTile().frame(width: 32, height: 24).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
            .frame(width: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(.system(size: 12)).foregroundStyle(Chrome.primaryText).lineLimit(1)
                Text(verbatim: when).font(.system(size: 9.5)).foregroundStyle(Chrome.secondaryText)
            }
            Spacer(minLength: 4)
            Text(verbatim: "⌘\(number)").font(.system(size: 10, weight: .medium)).foregroundStyle(Chrome.secondaryText)
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Chrome.overlay(0.1 * selected)))
        .frame(height: 44 * kept, alignment: .top)
        .clipped()
        .opacity(kept)
    }

    private var captions: [(text: String, from: Double, to: Double)] {
        [("Copy like you always do.", 0.25, 4.0), ("\(keys.joined()) brings it all back.", 4.5, 6.2),
         ("Type to find the one you want.", 6.4, 8.35), ("⌥↩ pastes it where you were.", 8.6, 11.75)]
    }

    private var caption: some View {
        ForEach(captions, id: \.from) { caption in
            let shown = span(time, caption.from, 0.5, .landing), gone = span(time, caption.to, 0.22)
            Text(verbatim: caption.text)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Chrome.primaryText)
                .opacity(shown * (1 - gone))
                .offset(y: 12 * (1 - shown) - 6 * gone)
                .position(x: 360, y: 420)
        }
    }

    private var keycaps: some View {
        ZStack {
            keyRow(["⌘", "C"], from: 0.35, to: 4.0, presses: Self.copies)
            keyRow(keys, from: 4.6, to: 6.2, presses: [Self.opens])
            HStack(spacing: 8) {
                ForEach(Array("THU".enumerated()), id: \.offset) { index, letter in
                    Keycap(label: String(letter), pressed: press([Self.types[index]]))
                }
            }
            .opacity(shown(6.3, 8.35))
            keyRow(["⌥", "↩"], from: 8.45, to: 11.75, presses: [Self.pastes])
        }
        .position(x: 360, y: 478)
    }

    private func keyRow(_ labels: [String], from: Double, to: Double, presses: [Double]) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(labels.enumerated()), id: \.offset) { _, label in Keycap(label: label, pressed: press(presses)) }
        }
        .opacity(shown(from, to))
    }

    private func shown(_ from: Double, _ to: Double) -> Double { span(time, from, 0.3) * (1 - span(time, to, 0.15)) }

    /// Down just before each press lands, up a little after.
    private func press(_ at: [Double]) -> Double {
        at.map { span(time, $0 - 0.1, 0.1) * (1 - span(time, $0 + 0.12, 0.2)) }.max() ?? 0
    }
}
