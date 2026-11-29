// Small shared pieces of the design: avatars, chips, notices, the recording dot, checkboxes, meters.

import OatcakeCore
import SwiftUI

extension Color {
    static let amber = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua]) == .darkAqua ? NSColor(srgbRed: 1, green: 0.70, blue: 0.25, alpha: 1) : NSColor(srgbRed: 0.63, green: 0.28, blue: 0, alpha: 1) })
    static let fill = Color.primary.opacity(0.06)
    /// The edge of a field to type in, a card or the Ask bar: at least 3:1 against the window, light
    /// (white to #ececec) or dark (#1e1e1e to #323232), and more with Increase Contrast.
    static let line = Color(nsColor: NSColor(name: nil) { appearance in
        switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
        case .darkAqua: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.4)
        case .accessibilityHighContrastDarkAqua: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.6)
        case .accessibilityHighContrastAqua: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.65)
        default: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)
        }
    })
}

/// A visible hint for an existing shortcut; the menu or control still owns the key binding.
struct ShortcutHint: View {
    let keys: String

    init(_ keys: String) { self.keys = keys }

    var body: some View {
        Text(verbatim: keys)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

struct ColourSwatchPopover: View {
    let title: String
    let selected: SwatchColour?
    let choose: (SwatchColour) -> Void
    var reset: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            ColourSwatches(selected: selected, choose: choose)
            if let reset {
                Button("Use the colour Oatcake gave them", action: reset).buttonStyle(.link)
            }
        }
        .padding(16)
    }
}

private struct ColourSwatches: View {
    let selected: SwatchColour?
    let choose: (SwatchColour) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
            ForEach(SwatchColour.allCases, id: \.self) { colour in
                Button { choose(colour) } label: {
                    Circle().fill(colour.swatch).frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(Color.primary, lineWidth: 2).padding(-3).opacity(selected == colour ? 1 : 0))
                }
                .buttonStyle(.plain)
                .help(colour.title)
                .accessibilityLabel(colour.title)
                .accessibilityAddTraits(selected == colour ? .isSelected : [])
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct Avatar: View {
    let name: String
    var size: CGFloat = 24
    var remember = true
    var color: Color?
    /// Read so a colour chosen in Settings shows straight away.
    @AppStorage(colorsChangedKey) private var colorsChanged = 0
    /// For the photo Gravatar has for someone of this name, when Settings › People shows them (PersonPhotos).
    @Environment(AppModel.self) private var model: AppModel?

    var body: some View {
        let _ = colorsChanged
        let p = person(name, remember: false)
        let photo = model?.photos.image(for: name)
        Text(p.initial)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(color ?? p.color))
            // The photo takes the circle's place, rather than lying over it: the colour would show round its edge.
            .opacity(photo == nil ? 1 : 0)
            .overlay {
                if let photo {
                    Image(nsImage: photo).resizable().interpolation(.high).scaledToFill().frame(width: size, height: size).clipShape(Circle())
                }
            }
            // Their colour is claimed once the avatar is on screen, not while it's being drawn.
            .task(id: name) { if remember { rememberColor(name) } }
            // Always beside the name it stands for: read out, its initials would come before it.
            .accessibilityHidden(true)
    }
}

/**
 * Someone as they're shown in a meeting's header or on a to-do, where clicking them opens their page:
 * the meetings they were in and the to-dos they own. `name` is whose page; the label is how they're
 * shown here (their avatar and "You", say). A label that isn't one person ("Voice 2") is only shown.
 */
struct PersonLink<Label: View>: View {
    @Environment(AppModel.self) private var model
    let name: String
    /// In a rounded box of its own, where it stands in a line of people.
    var boxed = false
    @ViewBuilder var label: Label

    var body: some View {
        // At least 24 points to click, with what's shown no bigger. A row aligned on its top lines
        // up the label's own top, so the room around it doesn't push it below the text beside it.
        let shown = HStack(spacing: 5) { label }
            .padding(.leading, boxed ? 2 : 0)
            .padding(.trailing, boxed ? 9 : 0)
            .alignmentGuide(.top) { $0[.top] }
            .frame(minHeight: 24)
        // Whose page it is: their name without a note in brackets after it.
        let person = plainName(name)
        if isAPerson(person) {
            let what = model.config.todosEnabled ? "meetings and to-dos" : "meetings"
            Button { model.openPerson(person) } label: {
                shown.background { if boxed { Capsule().fill(Color.fill) } }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(personKey(person) == personKey(model.config.myName) ? "Show your \(what)" : "Show \(person)’s \(what)")
        } else {
            shown
        }
    }
}

/// A time like 12:34 in a small rounded box; tappable when it jumps somewhere.
struct Chip: View {
    enum Style { case normal, prep, outline, pending }
    let text: String
    var style = Style.normal
    var help = "Jump to this moment in the transcript"
    var action: (() -> Void)?
    @AppStorage(TextScale.key) private var textScale = 1.0
    @Environment(\.colorSchemeContrast) private var contrast

    /// The accent as text on its own light tint. The accent alone is under 4.5:1 there, light and
    /// dark, so it's taken towards black or white: far enough for each of macOS's accent colours
    /// (yellow in light, purple in dark need the most) on a window from #ececec to #323232.
    private static let tintText = Color(nsColor: NSColor(name: nil) { appearance in
        let accent = NSColor.controlAccentColor
        return switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
        case .darkAqua: accent.blended(withFraction: 0.4, of: .white) ?? accent
        case .accessibilityHighContrastDarkAqua: accent.blended(withFraction: 0.55, of: .white) ?? accent
        case .accessibilityHighContrastAqua: accent.blended(withFraction: 0.65, of: .black) ?? accent
        default: accent.blended(withFraction: 0.5, of: .black) ?? accent
        }
    })

    var body: some View {
        let label = Text(text)
            .font(.system(size: 11 * TextScale.clamped(textScale), weight: .medium).monospacedDigit())
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .foregroundStyle(style == .normal ? AnyShapeStyle(Self.tintText) : AnyShapeStyle(.secondary))
            .background(RoundedRectangle(cornerRadius: 4).fill(style == .normal ? AnyShapeStyle(.tint.opacity(0.12)) : style == .prep ? AnyShapeStyle(Color.fill) : AnyShapeStyle(.clear)))
            // With Increase Contrast every chip has an edge: a tint that faint barely shows its box.
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(style == .outline || contrast == .increased ? Color.line : .clear))
        if let action {
            Button(action: action) {
                // At least 24 points to click, with the box itself no bigger. A row aligned on its top
                // lines up the box's own top, so the room around it doesn't push the box down.
                label.alignmentGuide(.top) { $0[.top] }
                    .frame(minWidth: 24, minHeight: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(help).accessibilityLabel("\(help): \(text)")
        } else {
            label
        }
    }
}

/**
 * A warning or a failure, as a band across a screen has it (NoticeBand) and a card on a page does
 * (Notice): the system's yellow or red over the window's own colour, a hairline of the same colour
 * along its edge, and a symbol. A failure always has the octagon, so it differs from a warning in
 * more than colour.
 *
 * Primary text on either is above 6:1 in light and dark (yellow 18% and red 12% over #ececec to
 * white, and over #1e1e1e to #323232). A card's links (Details, Open Settings) are drawn in its
 * primary colour too, not the link blue, which is under 4.5:1 on the yellow in a dark window.
 */
enum NoticeTone {
    case warning, failure

    var tint: Color { self == .failure ? .red : .yellow }
    var opacity: Double { self == .failure ? 0.12 : 0.18 }
    /// The system's yellow is too light to see as a symbol on its own tint, so a warning's is amber.
    var symbolColor: Color { self == .failure ? .red : .amber }

    /// What the notice is about (`chosen`: a clock for something timed, a pause sign); a failure's is
    /// always the octagon.
    func symbol(_ chosen: String = "exclamationmark.triangle") -> String { self == .failure ? "xmark.octagon" : chosen }

    /// The hairline along its edge. With Increase Contrast it's the edge fields and cards have.
    func edge(_ contrast: ColorSchemeContrast) -> Color { contrast == .increased ? Color.line : tint.opacity(0.45) }

    /// Its tint over the window's colour, so it's the same whatever it's drawn on.
    var fill: some View { tint.opacity(opacity).background(Color(nsColor: .windowBackgroundColor)) }
}

/**
 * A notice on a page, in a rounded card: a warning or a failure in the band's tones (NoticeTone),
 * with what has happened in bold and the rest in regular, as the band has it; or something to know
 * (grey), or work under way (blue, with a spinner).
 */
struct Notice<Content: View>: View {
    enum Tone { case amber, red, grey, blue }
    let tone: Tone
    @ViewBuilder var content: Content
    @Environment(\.colorSchemeContrast) private var contrast

    private var shared: NoticeTone? {
        switch tone {
        case .amber: .warning
        case .red: .failure
        case .grey, .blue: nil
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        HStack(alignment: .top, spacing: 10) {
            if let shared {
                Image(systemName: shared.symbol()).foregroundStyle(shared.symbolColor)
            } else if tone == .grey {
                Image(systemName: "doc.text").foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 2) {
                // Its first line in bold. A grey note is only something to know, so none of it is.
                Group(subviews: content) { lines in
                    ForEach(lines) { line in line.bold(tone != .grey && line.id == lines.first?.id) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(tone == .grey ? .callout : .body)
        .foregroundStyle(tone == .grey ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            if let shared {
                shared.fill.clipShape(shape)
            } else {
                shape.fill(tone == .grey ? Color.fill : Color.accentColor.opacity(0.12))
            }
        }
        .overlay {
            if let shared {
                shape.strokeBorder(shared.edge(contrast))
            } else if contrast == .increased {
                // With Increase Contrast the box has an edge: its tint alone hardly stands off the window.
                shape.strokeBorder(Color.line)
            }
        }
    }
}

/// A model failure in plain words, with the raw message behind Details when that says more.
struct ModelError: View {
    let raw: String
    var prefix = ""
    @ViewState private var details = false

    var body: some View {
        let plain = explainModelError(raw)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(prefix + plain).fixedSize(horizontal: false, vertical: true)
                if plain != raw { Button(details ? "Hide details" : "Details") { details.toggle() }.buttonStyle(.link) }
            }
            if details { Text(raw).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
        }
    }
}

extension View {
    /// Room at each end for what a screen says of itself in the middle of the toolbar (the recording's
    /// state, "Who’s who · …"). macOS 26 draws a capsule behind a toolbar item, hard against whatever is
    /// in it: without this the words run into the capsule's rounded ends.
    func toolbarStatusPadding() -> some View { padding(.horizontal, 12) }
}

/// A transcript beside a screen's own column (the call's notes, Who's who's voices): 340 points,
/// narrowing to 220 before that column goes under 380. In a narrow window there isn't room for both
/// at full width.
func sidePanelWidth(in paneWidth: CGFloat) -> CGFloat { min(340, max(220, paneWidth - 380)) }

/// The toolbar beside the meeting list when no meeting is open: a space, so the search button stays
/// over the list rather than sliding along to the window's end.
struct EmptyPaneToolbar: ToolbarContent {
    var body: some ToolbarContent {
        if #available(macOS 26, *) { ToolbarSpacer(.flexible) }
    }
}

extension ToolbarContent {
    /// A title or a status in the toolbar, without the glass capsule macOS 26 draws behind toolbar
    /// items: in one, words read as a button.
    @ToolbarContentBuilder func withoutCapsule() -> some ToolbarContent {
        if #available(macOS 26, *) { sharedBackgroundVisibility(.hidden) } else { self }
    }
}

/// The pulsing red dot of a recording in progress; a steady one with Reduce Motion.
struct RecDot: View {
    @ViewState private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Circle().fill(.red).frame(width: 7, height: 7)
            .opacity(dim && !reduceMotion ? 0.3 : 1)
            .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 0.7).repeatForever()) { dim = true } } }
    }
}

struct TodoCheckbox: View {
    let checked: Bool
    /// The to-do's text, so the button can be told apart from the next one without seeing it.
    var what = ""
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Counts ticks, not unticks: the box gives a little bounce only as a to-do is done.
    @ViewState private var ticks = 0

    var body: some View {
        Button(action: action) {
            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15))
                .foregroundStyle(checked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                // The circle fills and the tick appears in it, then the box bounces. With Reduce
                // motion the tick only fades in.
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, options: .nonRepeating, value: ticks)
                .animation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.25), value: checked)
                .onChange(of: checked) { _, now in if now && !reduceMotion { ticks += 1 } }
                // At least 24 points to click, with the circle no bigger. A row aligned on its top
                // lines up the circle's own top, so the room around it doesn't push it below the text.
                .alignmentGuide(.top) { $0[.top] }
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(checked ? "Mark as not done" : "Mark as done")
        .accessibilityLabel((checked ? "Mark as not done" : "Mark as done") + (what.isEmpty ? "" : ": \(what)"))
    }
}

/// 14 segments on a rough log scale (speech peaks sit around 0.05–0.5); the last two are "hot".
struct Meter: View {
    let label: String
    let level: Double?

    var body: some View {
        let l = level ?? 0
        let fraction = l > 0 ? min(1, max(0, (100 + 25 * log10(l)) / 100)) : 0
        let lit = Int((fraction * 14).rounded())
        HStack(spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 28, alignment: .leading)
            HStack(spacing: 2) {
                ForEach(0..<14, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(i < lit ? (i >= 12 ? Color.orange : Color.green) : Color.primary.opacity(0.12))
                        .frame(width: 5, height: 12)
                }
            }
        }
        // Read out as one thing with a level, rather than as a word and fourteen unnamed bars.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label == "You" ? "Your microphone’s level" : "\(label) audio level")
        .accessibilityValue(level == nil ? "Nothing yet" : lit == 0 ? "Silent" : "\(lit) of 14")
    }
}

struct SectionLabel: View {
    let text: String
    @AppStorage(TextScale.key) private var textScale = 1.0
    var body: some View {
        Text(text).font(.system(size: 11 * TextScale.clamped(textScale), weight: .semibold)).foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

struct PageTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 24, weight: .bold)).tracking(-0.4).textSelection(.enabled)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Home's patterns, on the pages beside it in the sidebar

extension View {
    /**
     * The column Home, To-dos, People and a person's page are laid out in, as Home has it: no wider
     * than 800 points and centred, with the same room above and beside it. Each page's title is then
     * in the same place, so nothing moves as you go from one to another in the sidebar.
     */
    func pageColumn() -> some View {
        frame(maxWidth: 800, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
    }
}

/// The title at the top of a page in `pageColumn`: the same size and weight on each.
struct ColumnTitle: View {
    let text: String
    var body: some View {
        // Selectable, as every page's title is (PageTitle).
        Text(text).font(.largeTitle.bold()).textSelection(.enabled).accessibilityAddTraits(.isHeader)
    }
}

/**
 * A section's heading on Home and a person's page, with how many it has beside it ("Your to-dos 5"),
 * read as one heading ("Your to-dos, 5 to-dos"). Nothing to count, and there's no number. `scale`:
 * the text size a person's page has its headings grow with; Home's stay the size they are.
 */
struct SectionHeading: View {
    let title: String
    var count = 0
    /// How the number is read out ("5 to-dos").
    var counted = ""
    var scale: Double?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(font(.bold))
            if count > 0 {
                Text("\(count)").font(font(.regular)).foregroundStyle(.secondary).monospacedDigit()
                    .accessibilityLabel(counted)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func font(_ weight: Font.Weight) -> Font {
        scale.map { .scaled(.title2, $0, weight: weight) } ?? .title2.weight(weight)
    }
}

/**
 * A meeting as Home's Recent meetings and a person's page list it: its folder and title, its day,
 * and its summary's first line. It opens the meeting.
 */
struct PageMeetingRow: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    let meeting: TreeNode

    var body: some View {
        let title = meetingTitle(meeting)
        let folder = parentOf(meeting.path)
        let date = meetingDate(meeting).map { shortDay($0) }
        Button { model.openMeeting(meeting.path) } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    name(title, folder).lineLimit(1)
                    Spacer(minLength: 8)
                    if let date { Text(date).font(.scaled(.callout, textScale)).foregroundStyle(.secondary).fixedSize() }
                }
                // The meeting list's line from the summary, read with the Meetings folder. None yet, and
                // the row is one line.
                if !meeting.preview.isEmpty {
                    Text(meeting.preview).font(.scaled(.caption1, textScale)).foregroundStyle(.secondary).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .font(.scaled(.body, textScale))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open this meeting")
        // Read as its parts, without the dot between the folder and the title.
        .accessibilityLabel([folder.isEmpty ? nil : folderPath(folder), folder.isEmpty || !sameAsFolder(title, folder) ? title : nil, date]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(meeting.preview)
    }

    /// The folder, then the title where it says something the folder's name doesn't; a meeting at the
    /// top level has only its title.
    private func name(_ title: String, _ folder: String) -> Text {
        guard !folder.isEmpty else { return Text(title).fontWeight(.semibold) }
        let path = Text(folderPath(folder)).fontWeight(.semibold)
        return sameAsFolder(title, folder) ? path : path + Text(" · \(title)").foregroundStyle(.secondary)
    }
}

/**
 * A page or pane with nothing on it, in the system's empty-state layout as Home's first launch has
 * it: a symbol, the title as heavy as "No meetings yet", what to know in the system's own style, and
 * what can be done. It's as tall as what's in it, so it sits in a page that scrolls as well as in a
 * pane of its own.
 */
struct EmptyState<Actions: View>: View {
    let title: String
    let symbol: String
    var description = ""
    @ViewBuilder var actions: Actions

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title).font(.title.weight(.heavy)).foregroundStyle(.primary).accessibilityAddTraits(.isHeader)
            } icon: {
                Image(systemName: symbol)
            }
        } description: {
            if !description.isEmpty { Text(description).frame(maxWidth: 400) }
        } actions: {
            actions
        }
    }
}

extension EmptyState where Actions == EmptyView {
    init(title: String, symbol: String, description: String = "") {
        self.init(title: title, symbol: symbol, description: description) { EmptyView() }
    }
}

/// Says something to VoiceOver that it wouldn't notice by itself: a toast, an answer arriving.
@MainActor func announce(_ text: String, priority: NSAccessibilityPriorityLevel = .medium) {
    guard let window = NSApp.mainWindow ?? NSApp.keyWindow else { return }
    NSAccessibility.post(element: window, notification: .announcementRequested,
                         userInfo: [.announcement: text, .priority: priority.rawValue])
}

extension View {
    /**
     * Oatcake's own controls that float over the page (Ask's field, a toast): Liquid Glass from
     * macOS 26, as the system's own controls there are. Before macOS 26 they keep what they had: a
     * material, with a hairline edge (`edge`) and a shadow (`shadow`, its radius and drop).
     */
    @ViewBuilder func floatingGlass<S: InsettableShape>(in shape: S, edge: Bool = true, shadow: (radius: CGFloat, y: CGFloat)? = nil) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay { if edge { shape.strokeBorder(Color.line) } }
                .shadow(color: .black.opacity(shadow == nil ? 0 : 0.15), radius: shadow?.radius ?? 0, y: shadow?.y ?? 0)
        }
    }
}

/// One toast at a time, gone after a couple of seconds. One that says something went wrong is
/// marked as such, stays longer, runs to several lines if it has to, and goes when it's clicked,
/// pressed with VoiceOver, or Escape is pressed. With Reduce Motion it fades rather than slides.
struct ToastView: View {
    let text: String
    var isError = false
    var dismiss: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if isError { Image(systemName: "xmark.octagon.fill").foregroundStyle(.red) }
            Text(text).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            if isError { Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: isError ? 560 : nil)
        // As round as a capsule on one line, and still a tidy box on three.
        .floatingGlass(in: RoundedRectangle(cornerRadius: 17), edge: false, shadow: (8, 2))
        .contentShape(RoundedRectangle(cornerRadius: 17))
        .onTapGesture { if isError { dismiss() } }
        .help(isError ? "Click or press Escape to dismiss" : "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isError ? .isButton : [])
        .accessibilityHint(isError ? "Dismisses this message" : "")
        .modifier(DismissOnPress(enabled: isError, dismiss: dismiss))
        .modifier(DismissOnEscape(enabled: isError, dismiss: dismiss))
        .padding(.bottom, 80)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
    }
}

/// VoiceOver's press for a note that goes when pressed (an error's), and none for one that doesn't.
private struct DismissOnPress: ViewModifier {
    let enabled: Bool
    let dismiss: () -> Void

    func body(content: Content) -> some View {
        if enabled { content.accessibilityAction { dismiss() } } else { content }
    }
}

/**
 * Escape dismisses an error's note, as a click does, so it can be put away without the pointer. The
 * first Escape goes to the note, before whatever Escape would otherwise do in the window (close search,
 * hide Ask), which the next one then does. Not while an alert or sheet is up: Escape is its Cancel.
 */
private struct DismissOnEscape: ViewModifier {
    let enabled: Bool
    let dismiss: () -> Void
    @ViewState private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onChange(of: enabled, initial: true) { watch(enabled) }
            .onDisappear { watch(false) }
    }

    private func watch(_ on: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard on else { return }
        let dismiss = dismiss
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Escape alone: ⌘. and the like are left to whatever else answers them. Only the modifier keys
            // count; an event can carry other flags (a posted one did).
            guard event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  // A key event names its window; one posted to the app (by an assistive app, say) may not,
                  // and goes to the key window.
                  // Not in an alert or sheet (it has the keyboard while it's up), nor in a window that has one.
                  let window = event.window ?? NSApp.keyWindow, window.isKeyWindow, window.sheetParent == nil,
                  window.attachedSheet == nil, NSApp.modalWindow == nil else { return event }
            MainActor.assumeIsolated { dismiss() }
            return nil
        }
    }
}

/// How big the reading text is: summaries, answers, transcripts (the meeting's, the live one and Who's
/// who's), your notes, the Markdown editors, the meeting list, to-dos, times and section labels. View ›
/// Bigger Text and Smaller Text move it a step; everything else stays the size it is.
enum TextScale {
    static let key = "textScale"
    static let steps: [Double] = [0.85, 1, 1.15, 1.3, 1.45, 1.6]

    static func bigger(_ scale: Double) -> Double { steps.first { $0 > scale + 0.001 } ?? steps.last! }
    static func smaller(_ scale: Double) -> Double { steps.last { $0 < scale - 0.001 } ?? steps.first! }
    /// A stored value that isn't one of the steps (edited by hand) is kept within them.
    static func clamped(_ scale: Double) -> Double { min(steps.last!, max(steps.first!, scale)) }
}

/// Settings' panes, as Settings is opened on them and remembers the last one shown.
enum SettingsPane: String {
    case general, calendar, people, models, summaries, storage, updates
    static let key = "settingsPane"
}

extension Font {
    /// One of the system's text styles (13 points for body, 10 for a caption) at the size View ›
    /// Bigger Text has set. On the Mac the styles themselves don't change size.
    static func scaled(_ style: NSFont.TextStyle, _ scale: Double, weight: Font.Weight = .regular) -> Font {
        .system(size: NSFont.preferredFont(forTextStyle: style).pointSize * TextScale.clamped(scale), weight: weight)
    }
}

/// Opens Settings on one of its panes, however it's pressed: a click, the keyboard or VoiceOver.
struct SettingsPaneLink: View {
    @Environment(\.openSettings) private var openSettings
    let pane: SettingsPane
    let title: String

    var body: some View {
        Button(title) { showSettingsPane(pane, openSettings) }
    }
}

/// The one place that says which pane Settings opens on.
@MainActor func showSettingsPane(_ pane: SettingsPane, _ open: OpenSettingsAction) {
    UserDefaults.standard.set(pane.rawValue, forKey: SettingsPane.key)
    open()
}

/// SwiftUI's State property wrapper. In the macOS 27 SDK `@State` is a macro whose plugin ships only
/// with Xcode, so with the Command Line Tools alone views use the property wrapper through this name.
typealias ViewState<Value> = SwiftUI.State<Value>

/// The words of a search or a Find: a meeting matches when it has all of them, anywhere.
func searchWords(_ query: String) -> [String] { query.split(whereSeparator: \.isWhitespace).map(String.init) }

/// The text with each of the words marked wherever it appears, in any case or accent: the system's
/// find highlight, with the dark text it's made for (white on its see-through yellow can't be read
/// in a dark window).
func markingFound(_ text: AttributedString, _ words: [String]) -> AttributedString {
    var out = text
    for word in words where !word.isEmpty {
        var from = out.startIndex
        while from < out.endIndex, let found = out[from...].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
            out[found].backgroundColor = Color(nsColor: .findHighlightColor)
            out[found].foregroundColor = .black
            from = found.upperBound
        }
    }
    return out
}

func markingFound(_ text: String, _ words: [String]) -> AttributedString { markingFound(AttributedString(text), words) }

/// A text field that leaves ↑, ↓, Return and Escape to the view around it, takes the keyboard when it
/// appears, and gives it back to what had it when it goes. In a SwiftUI TextField the field editor
/// gets those keys first.
struct KeyedTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var font: NSFont
    var onMove: (Int) -> Void = { _ in }
    var onReturn: () -> Void = {}
    var onEscape: () -> Void = {}

    final class Field: NSTextField {
        /// What had the keyboard before this field took it.
        private weak var before: NSResponder?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                // Another field being typed in has the field editor as the responder: that field is what had it.
                let had = window.firstResponder
                if let editor = had as? NSText, editor.isFieldEditor { before = editor.delegate as? NSResponder } else { before = had }
                window.makeFirstResponder(self)
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            // Going: the keyboard goes back, unless what had it has gone too (a meeting closed by opening another).
            if newWindow == nil, let window, let before, before === window || (before as? NSView)?.window === window {
                window.makeFirstResponder(before)
            }
            super.viewWillMove(toWindow: newWindow)
        }
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = Field()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = font
        field.placeholderString = placeholder
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.delegate = context.coordinator
        // Return through accessibility (VoiceOver's press) comes as the field's action.
        field.target = context.coordinator
        field.action = #selector(Coordinator.confirmed)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: KeyedTextField
        init(parent: KeyedTextField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            if let field = note.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.onMove(-1)
            case #selector(NSResponder.moveDown(_:)): parent.onMove(1)
            case #selector(NSResponder.insertNewline(_:)): parent.onReturn()
            case #selector(NSResponder.cancelOperation(_:)): parent.onEscape()
            default: return false
            }
            return true
        }

        @objc func confirmed() { parent.onReturn() }
    }
}
