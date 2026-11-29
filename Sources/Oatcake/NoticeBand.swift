// A notice across the whole width of a screen, directly above the controls it's about.

import SwiftUI

/**
 * A notice that runs the width of the screen, just above the controls it's about (on the call's
 * screen, the strip with the field and the meters): a tinted band with a hairline along its top, a
 * symbol, what has happened in bold and what to know or do next, and its buttons at the end. It's
 * solid, not glass: it's read, and nothing scrolls under it. The words wrap rather than being cut off.
 *
 * The tints are the system's yellow and red over the window's own colour; primary text on them is
 * above 6:1 in light and dark (yellow 18% and red 12% over #ececec to white, and over #1e1e1e to #323232).
 */
struct NoticeBand<Buttons: View>: View {
    enum Tone { case warning, failure }
    let tone: Tone
    /// What it's about (a clock for something timed, a pause sign). A failure always has the octagon,
    /// so it differs from a warning in more than colour.
    var symbol = "exclamationmark.triangle"
    let title: String
    var detail = ""
    /// What there wasn't room for in the band: shown on hover, and VoiceOver's help.
    var more = ""
    /// Where the words start from the band's leading edge, to line them up with a column above it.
    var textInset: CGFloat = 48
    @ViewBuilder var buttons: Buttons
    @Environment(\.colorSchemeContrast) private var contrast

    private static var symbolWidth: CGFloat { 20 }
    private static var gap: CGFloat { 12 }

    var body: some View {
        let tint = tone == .failure ? Color.red : Color.yellow
        HStack(spacing: Self.gap) {
            Image(systemName: tone == .failure ? "xmark.octagon" : symbol)
                .font(.title2)
                .foregroundStyle(tone == .failure ? Color.red : Color.amber)
                .frame(width: Self.symbolWidth)
                .accessibilityHidden(true)
            // Not a fixed height: one measured at no width at all would be the screen's least height,
            // and pushed the rest of the window out of it. The words still wrap, given the room.
            (Text(title).bold() + Text(detail.isEmpty ? "" : "  \(detail)"))
                .frame(maxWidth: .infinity, alignment: .leading)
                // One notice, read with a pause between what happened and what to do.
                .accessibilityLabel(detail.isEmpty ? title : "\(title). \(detail)")
                .help(more)
            HStack(spacing: 8) { buttons }.fixedSize()
        }
        .padding(.leading, max(16, textInset - Self.symbolWidth - Self.gap))
        .padding(.trailing, 20)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity)
        // Over the window's colour, so the tint is the same whatever the window is drawn with.
        .background { tint.opacity(tone == .failure ? 0.12 : 0.18).background(Color(nsColor: .windowBackgroundColor)) }
        // With Increase Contrast the edge is the one fields and cards have.
        .overlay(alignment: .top) { (contrast == .increased ? Color.line : tint.opacity(0.45)).frame(height: 1) }
        .accessibilityElement(children: .contain)
    }
}

extension NoticeBand where Buttons == EmptyView {
    init(tone: Tone, symbol: String = "exclamationmark.triangle", title: String, detail: String = "", more: String = "", textInset: CGFloat = 48) {
        self.init(tone: tone, symbol: symbol, title: title, detail: detail, more: more, textInset: textInset) { EmptyView() }
    }
}
