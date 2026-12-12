import SwiftUI

/// The Update button in the panel and in Settings. After a click it shows the download as a ring
/// that fills with the real progress, spins while the new copy is checked and swapped in, then
/// ticks before Stash reopens.
struct UpdateButton: View {
    @ObservedObject var updater: Updater
    let title: String

    var body: some View {
        Button { updater.install() } label: {
            HStack(spacing: 6) {
                icon
                    .frame(width: 14, height: 14)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                    .id(iconKey)
                Text(verbatim: label)
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            .foregroundStyle(Chrome.primaryText.opacity(0.92))
            .padding(.horizontal, Chrome.capsuleHorizontalPadding)
            .frame(height: Chrome.capsuleContentHeight)
            .padding(.vertical, Chrome.capsuleVerticalPadding)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(updater.isBusy)
        .fixedSize()
        .chromeGlassCapsule()
        .animation(.smooth(duration: 0.35), value: updater.phase)
        .animation(.easeOut(duration: 0.2), value: updater.progress)
        .help(updater.available.map { "Download and install Stash \($0.version)" } ?? "Update Stash")
        .accessibilityLabel(Text(label))
    }

    private var label: String {
        switch updater.phase {
        case .downloading: "Downloading \(Int((updater.progress * 100).rounded()))%"
        case .installing: "Installing…"
        case .restarting: "Restarting…"
        case .failed: "Retry Update"
        default: title
        }
    }

    private var iconKey: String {
        switch updater.phase {
        case .downloading: "ring"
        case .installing: "spin"
        case .restarting: "done"
        case .failed: "retry"
        default: "idle"
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch updater.phase {
        case .downloading:
            ZStack {
                Circle().stroke(Chrome.primaryText.opacity(0.18), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: max(0.03, updater.progress))
                    .stroke(Chrome.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(1)
        case .installing:
            if #available(macOS 15.0, *) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(Chrome.inlineIconFont)
                    .symbolEffect(.rotate, options: .repeating)
            } else {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(Chrome.inlineIconFont)
                    .symbolEffect(.pulse, options: .repeating)
            }
        case .restarting:
            Image(systemName: "checkmark.circle.fill")
                .font(Chrome.inlineIconFont)
                .foregroundStyle(Chrome.success)
        case .failed:
            Image(systemName: "arrow.clockwise").font(Chrome.inlineIconFont)
        default:
            Image(systemName: "arrow.down.circle").font(Chrome.inlineIconFont)
        }
    }
}
