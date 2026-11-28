import SwiftUI

/// A grouped `Form` keeps rounded fills on black, hence these; no scroll view, so the window sizes to its content.
struct Pane<Content: View>: View {
    let width: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 24) { content }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 20)
            .frame(width: width, alignment: .leading)
            // Its ideal height, never squeezed: rows would otherwise shrink unevenly to fit.
            .fixedSize(horizontal: false, vertical: true)
            .background(Color.black)
            .foregroundStyle(.white)
            .labeledContentStyle(PaneRowStyle())
            .preferredColorScheme(.dark)
    }
}

struct PaneSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            Hairline()
            content
        }
    }
}

/// Uses `LabeledContent` so VoiceOver keeps the label attached to the control.
private struct PaneRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
                configuration.content
                    .monospacedDigit()
            }
            .padding(.vertical, 7)
            .frame(minHeight: 30)
            Hairline()
        }
    }
}

struct PaneNotice: View {
    enum Tone {
        case warning, info
    }

    let text: String
    var tone: Tone = .warning

    var body: some View {
        Label(text, systemImage: tone == .warning ? "exclamationmark.triangle.fill" : "info.circle")
            .foregroundStyle(tone == .warning ? Color.orange : .white)
            // The triangle and the orange are visual; VoiceOver hears the tone in words.
            .accessibilityLabel(tone == .warning ? "Warning: \(text)" : text)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 7)
    }
}

/// A notice laid out as a row: the notice, any button on the trailing side, and a hairline under
/// both, so a section ending in one closes like any other.
struct PaneNoticeRow<Trailing: View>: View {
    let text: String
    var tone: PaneNotice.Tone = .warning
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                PaneNotice(text: text, tone: tone)
                Spacer()
                trailing
            }
            Hairline()
        }
    }
}

extension PaneNoticeRow where Trailing == EmptyView {
    init(text: String, tone: PaneNotice.Tone = .warning) {
        self.init(text: text, tone: tone) { EmptyView() }
    }
}

/// A row's label with a caption under it, inside the row's band: what the value does, or how to
/// change it.
struct PaneRowLabel: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One callout sentence laid out as a row under a section title: what the rows below are about.
struct PaneLead: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 7)
            Hairline()
        }
    }
}

/// Firmer under Increase Contrast, like the system's own separators.
struct Hairline: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Rectangle()
            .fill(.white.opacity(contrast == .increased ? 0.4 : 0.14))
            .frame(height: 1)
    }
}
