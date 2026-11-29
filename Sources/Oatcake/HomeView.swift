import AppKit
import OatcakeCore
import SwiftUI

/// What Home knows of a call's brief before one is written: the folder Record a call would open on
/// (and the one it suggests), and the earlier meetings with a summary a brief would be written from.
private struct CallBriefPrep: Equatable {
    var folder: String
    var suggested: String
    var sources: [String]
}

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @AppStorage(TextScale.key) private var textScale = 1.0
    /// Whether the window is showing the sidebar, as it keeps that (ContentView): the first launch's
    /// arrow points into the sidebar, so there's nothing for it to point at while it's hidden.
    @AppStorage("sidebarShown") private var sidebarShown = true
    /// Each of the next calls' brief folder and sources, by its event's ID.
    @ViewState private var briefPrep: [String: CallBriefPrep] = [:]
    /// How wide each next call's time and calendar dots are drawn, by its event's ID: each column is
    /// as wide as the widest in it.
    @ViewState private var timeWidths: [String: CGFloat] = [:]
    @ViewState private var dotWidths: [String: CGFloat] = [:]

    var body: some View {
        Group {
            if isFirstLaunch {
                FirstLaunch(sidebarShown: sidebarShown)
            } else {
                dashboard
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// Nothing recorded or imported yet: no meetings, and no recording on its way to being one.
    private var isFirstLaunch: Bool {
        guard let tree = model.library.tree else { return false }
        return tree.allMeetings.isEmpty && model.jobs.list.isEmpty && model.recording.live == nil && model.library.importingRecording == nil
    }

    private var dashboard: some View {
        let now = model.calendar.now
        let upcoming = model.calendar.hasCalendars ? upcomingCalls(model.calendar.events, at: now) : []
        // The next two only: the rest are under Upcoming in the sidebar.
        let calls = Array(upcoming.prefix(2))
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // No Record a call of its own: the sidebar's (or Return to the call) is beside it.
                Text("Home").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                nextCalls(calls, empty: upcoming.isEmpty, next: upcoming.first(where: { $0.startDate > now }), now: now)
                    .padding(.top, 22)
                HomeColumns(spacing: 32, stackedSpacing: 28, narrowest: 280 * TextScale.clamped(textScale)) {
                    recentMeetings
                    if model.config.todosEnabled { TodosView(homePreview: true) }
                }
                .padding(.top, 28)
            }
            .frame(maxWidth: 800, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .task(id: briefKey(calls)) { await loadBriefPrep(calls) }
    }

    // MARK: Next calls

    @ViewBuilder private func nextCalls(_ calls: [CalendarEvent], empty: Bool, next: CalendarEvent?, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Next calls")
            if model.calendar.hasCalendars {
                // Refreshing is beside Upcoming in the sidebar, and File › Refresh Calendars (⌘R).
                UpcomingNote(empty: empty)
                if !calls.isEmpty { callRows(calls, next: next, now: now) }
            } else {
                Text("Connect your calendar to see what’s coming up.").foregroundStyle(.secondary)
                Button("Connect calendar") { showSettingsPane(.calendar, openSettings) }
            }
        }
    }

    /**
     * The calls in plain stacks, with the times and the calendar dots each as wide as the widest of
     * them, so the titles line up and a brief under a title starts where it does. Not a Grid: a brief
     * in one kept the height it had at the width it was first laid out at, and when the window was
     * made narrower its text ran out of the box.
     */
    private func callRows(_ calls: [CalendarEvent], next: CalendarEvent?, now: Date) -> some View {
        // Half the height of the title's lower-case letters.
        let halfLetter = 3.5 * TextScale.clamped(textScale)
        let timeColumn = calls.compactMap { timeWidths[$0.id] }.max() ?? 0
        let dotColumn = calls.compactMap { dotWidths[$0.id] }.max() ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(calls.enumerated()), id: \.element.id) { index, event in
                if index > 0 { Divider().padding(.vertical, 12) }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    let status = UpcomingStatus(event, next: next, now: now, recording: model.recording)
                    Text(status.text).font(.scaled(.callout, textScale, weight: status.bold ? .semibold : .regular)).monospacedDigit()
                        .foregroundStyle(status.color).fixedSize()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { timeWidths[event.id] = $0 }
                        .frame(minWidth: timeColumn, alignment: .leading)
                    Color.clear.frame(width: dotColumn, height: 7)
                        .overlay(alignment: .leading) {
                            CalendarBadges(calendars: model.calendar.labels(for: event))
                                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { dotWidths[event.id] = $0 }
                        }
                        // Its middle level with the middle of the title's lower-case letters.
                        .alignmentGuide(.firstTextBaseline) { $0.height / 2 + halfLetter }
                    // On now or next, the call can be joined from here, as before.
                    NextCall(event: event, joinable: event.startDate <= now || event.id == next?.id, prep: briefPrep[event.id])
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.line).allowsHitTesting(false) }
    }

    /// Looked for again when the calls change, when anything in the Meetings folder does (a summary
    /// may have been written since), and when a call's brief is written for a folder chosen by hand.
    private func briefKey(_ calls: [CalendarEvent]) -> String {
        calls.map { event in
            let kept = model.briefs[event.id].map { "\($0.folder)\t\($0.suggested)" } ?? ""
            return "\(event.id)\t\(event.title)\t\(event.seriesId != nil)\t\(kept)"
        }.joined(separator: "\n") + "\n\(model.library.diskVersion)"
    }

    /// The folder each call's brief would be written for, as Record a call works it out, and which of
    /// its earlier meetings have a summary, read from their files. All of it off the main thread: the
    /// whole library is looked through for meetings with the call's title. Nothing is written here,
    /// and the model isn't loaded: that waits for Write brief.
    private func loadBriefPrep(_ calls: [CalendarEvent]) async {
        guard let tree = model.library.tree else { return }
        let meetings = model.library.meetings
        let kept = calls.map { model.briefs[$0.id] }
        let found = await Task.detached {
            zip(calls, kept).map { event, brief in
                let suggested = pickerValue(suggestedFolder(forCall: event.title, recurring: event.seriesId != nil, in: tree))
                let folder = folderTaken(suggested: suggested, brief: brief, tree: tree)
                let earlier = earlierMeetingPaths(in: tree, folder: folder, eventTitle: event.title)
                return (event.id, CallBriefPrep(folder: folder, suggested: suggested, sources: briefSources(meetings, earlier: earlier)))
            }
        }.value
        // The calls or the Meetings folder changed meanwhile: the look for them is on its way.
        guard !Task.isCancelled else { return }
        briefPrep = Dictionary(found, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Recent meetings

    private var recentMeetings: some View {
        let recent = newestIn(model.library.tree, 3)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                heading("Recent meetings")
                Spacer(minLength: 8)
                Button("All meetings") { model.openFolder("") }.buttonStyle(.link)
            }
            .padding(.bottom, 6)
            // Something is being recorded, transcribed or imported, but isn't a meeting yet.
            if model.library.tree != nil, recent.isEmpty {
                Text("No meetings yet.").foregroundStyle(.secondary).padding(.vertical, 10)
            }
            ForEach(Array(recent.enumerated()), id: \.element.path) { index, meeting in
                if index > 0 { Divider() }
                RecentMeetingRow(meeting: meeting)
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
    }
}

/**
 * A call under Next calls, beside its time: its title and the folder it'll go in, Join the call
 * and Record, and its brief under them. A brief is shown when one has been written, offered when
 * there are earlier meetings to write it from, and never written unless that's pressed: it loads
 * the language model, several gigabytes, which opening Home mustn't do.
 */
private struct NextCall: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    let event: CalendarEvent
    let joinable: Bool
    let prep: CallBriefPrep?
    /// How wide it's drawn: too narrow, and Join the call is its symbol alone, and the brief's two
    /// parts go one above the other.
    @ViewState private var width: CGFloat = 0

    var body: some View {
        let calendars = model.calendar.labels(for: event).map(\.name).joined(separator: ", ")
        let service = event.callLink.flatMap(callApp).map { " · \($0)" } ?? ""
        let brief = brief
        // Too narrow for Join the call's words beside the title as well as Record.
        let narrow = width < 440 * TextScale.clamped(textScale)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(event.title).font(.scaled(.body, textScale, weight: .semibold)).lineLimit(1).layoutPriority(1)
                    .help("\(event.title) · \(timeOfDay(event.startDate))–\(timeOfDay(event.endDate))\(service)\(calendars.isEmpty ? "" : " · \(calendars)")")
                    // Its calendar's dot is beside it for the eye; this says which calendar for VoiceOver.
                    .accessibilityValue(calendars)
                if let folder = shownFolder {
                    Text(folderPath(folder)).font(.scaled(.callout, textScale)).foregroundStyle(.secondary).lineLimit(1)
                        .accessibilityLabel("In \(folderPath(folder))")
                }
                Spacer(minLength: 8)
                if joinable, let link = event.callLink, let url = URL(string: link) {
                    Button { NSWorkspace.shared.open(url) } label: {
                        if narrow { Label("Join the call", systemImage: "video").labelStyle(.iconOnly) } else { Label("Join the call", systemImage: "video") }
                    }
                    .fixedSize()
                    .help("Opens \(callApp(link) ?? "the call") without recording it")
                    .accessibilityLabel("Join the call: \(event.title)")
                }
                // Record a call, filled in for this call, as clicking it under Upcoming opens: its
                // folder, brief and prep notes are there, and Start recording is one Return away.
                Button { model.newRecording(event) } label: {
                    Label("Record", systemImage: "circle.fill").labelStyle(NewRecordingLabelStyle())
                }
                .fixedSize()
                .help("Opens Record a call for this call")
                .accessibilityLabel("Record \(event.title)")
            }
            // As under Upcoming: a call you won't record that you can't rename or decline
            // (someone else's recurring meeting) can be left out of Oatcake.
            .contextMenu {
                if event.seriesId != nil {
                    Button("Ignore This One") { model.ignore(event, series: false) }
                    Button("Ignore This and Following Events") { model.ignore(event, series: true) }
                } else {
                    Button("Ignore This Event") { model.ignore(event, series: false) }
                }
            }
            briefSection(brief)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // VoiceOver hears nothing of a brief arriving unless it's told, as on Record a call.
        .onChange(of: brief?.writing) { was, writing in
            guard was == true, writing == false, let brief else { return }
            announce(brief.error.map { "Couldn’t write the brief. \(explainModelError($0))" } ?? "Brief ready")
        }
    }

    /// The call's brief, when it was written for the folder Record a call would open on.
    private var brief: CallBrief? {
        guard let brief = model.briefs[event.id] else { return nil }
        return prep == nil || brief.folder == prep?.folder ? brief : nil
    }

    /// The folder the call will go in, when it's there already (not the top level, or a folder that
    /// would be made for it). One that only says the title again gives way to the folder it's in.
    private var shownFolder: String? {
        guard let folder = prep?.folder, folder != topLevel, folder != newFolder else { return nil }
        let shown = sameAsFolder(event.title, folder) ? parentOf(folder) : folder
        return shown.isEmpty ? nil : shown
    }

    @ViewBuilder private func briefSection(_ brief: CallBrief?) -> some View {
        let sources = prep?.sources ?? []
        // A call with no earlier meeting to write one from has nothing here.
        if brief != nil || !sources.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    briefLabel(sources)
                    if brief == nil {
                        Button("Write brief", action: write).buttonStyle(.link)
                            .help("Writes what was agreed last time and what’s still open, with the language model on this Mac")
                            .accessibilityLabel("Write a brief for \(event.title)")
                    }
                }
                if let brief, brief.writing {
                    HStack(alignment: .top, spacing: 8) {
                        ProgressView().controlSize(.small)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Writing the brief…")
                            if let status = model.downloads.modelDownloadStatus {
                                Text("\(status). The brief is written as soon as it’s here.").foregroundStyle(.secondary)
                            }
                        }
                    }
                    .font(.scaled(.callout, textScale))
                } else if let error = brief?.error {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        // An octagon, so it isn't told from a warning by its red alone.
                        Image(systemName: "xmark.octagon").foregroundStyle(.red).accessibilityHidden(true)
                        ModelError(raw: error, prefix: "Couldn’t write the brief. ")
                        Button("Try again", action: write).buttonStyle(.link).disabled(sources.isEmpty)
                            .accessibilityLabel("Write the brief for \(event.title) again")
                    }
                    .font(.scaled(.callout, textScale))
                }
                if let text = brief?.text { briefText(text) }
            }
        }
    }

    /// "Brief · from Partner check-in, Thu 26 Nov": the newest of the meetings it's written from.
    private func briefLabel(_ sources: [String]) -> some View {
        let newest = sources.first.flatMap { model.library.tree?.find($0) }
        let from = newest.map { m in "from \(meetingTitle(m))\(meetingDate(m).map { ", \(shortDay($0))" } ?? "")" }
        return Text(from.map { "Brief · \($0)" } ?? "Brief")
            .font(.scaled(.subheadline, textScale, weight: .semibold)).foregroundStyle(.secondary)
            .accessibilityLabel(from.map { "Brief, \($0)" } ?? "Brief")
            .accessibilityAddTraits(.isHeader)
    }

    /**
     * The brief's two parts side by side, each from its own Markdown, or one above the other where
     * each would be under 200 points; or, when it isn't in the two parts it was asked for, the whole
     * of it as Record a call shows it. Plain stacks, as Record a call and a meeting's summary have
     * their text in, so its height follows the width it's given as the window is resized.
     */
    @ViewBuilder private func briefText(_ text: String) -> some View {
        if let parts = briefParts(text) {
            if (width - 28) / 2 < 200 * TextScale.clamped(textScale) {
                VStack(alignment: .leading, spacing: 12) {
                    briefPart("Agreed last time", parts.agreed)
                    briefPart("Still open", parts.stillOpen)
                }
            } else {
                HStack(alignment: .top, spacing: 28) {
                    briefPart("Agreed last time", parts.agreed)
                    briefPart("Still open", parts.stillOpen)
                }
            }
        } else {
            markdown(text, label: "Brief").frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
    }

    /// No narrower than nothing, so the two share the width equally: the text alone would ask for
    /// 400 points (SelectableMarkdown.narrowest).
    private func briefPart(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.scaled(.callout, textScale, weight: .bold)).accessibilityAddTraits(.isHeader)
            if !text.isEmpty { markdown(text, label: title) }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private func markdown(_ text: String, label: String) -> some View {
        SelectableMarkdown(markdown: answerMarkdown(text), fontSize: 13 * TextScale.clamped(textScale), label: label)
            .environment(\.openURL, OpenURLAction { url in
                // The model's own links go nowhere: only a meeting in the Meetings folder is opened.
                guard let rel = meetingPath(from: url) else { return .discarded }
                model.openMeeting(rel, jump: meetingStamp(from: url).map { Jump(tab: .transcript, stamp: $0) })
                return .handled
            })
    }

    /// From the meetings as they are when it's pressed, for the folder Record a call would open on,
    /// so the brief is there when that's opened too.
    private func write() {
        guard let tree = model.library.tree, let prep else { return }
        model.briefs.write(for: event.id, folder: prep.folder, suggested: prep.suggested,
                           earlier: earlierMeetingPaths(in: tree, folder: prep.folder, eventTitle: event.title),
                           config: model.config, downloads: model.downloads, meetings: model.library.meetings)
    }
}

/// One of the recent meetings: its folder and title, its day, and its summary's first line. It
/// opens the meeting.
private struct RecentMeetingRow: View {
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

/// Columns of equal width side by side, or one above another where there isn't room for each to be
/// `narrowest` wide (a narrow window, or bigger text). A column alone takes the whole width.
private struct HomeColumns: Layout {
    var spacing: CGFloat
    var stackedSpacing: CGFloat
    var narrowest: CGFloat

    /// Each column's width side by side in `width`, or nil when they're to be stacked.
    private func columnWidth(_ width: CGFloat?, _ count: Int) -> CGFloat? {
        guard count > 1, let width, width.isFinite else { return nil }
        let column = (width - spacing * CGFloat(count - 1)) / CGFloat(count)
        return column >= narrowest ? column : nil
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        if let column = columnWidth(proposal.width, subviews.count), let width = proposal.width {
            let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }.max() ?? 0
            return CGSize(width: width, height: height)
        }
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        let height = sizes.map(\.height).reduce(0, +) + stackedSpacing * CGFloat(max(0, sizes.count - 1))
        // Asked how wide it would like to be (no width, or no limit): as wide as its widest.
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? sizes.map(\.width).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if let column = columnWidth(bounds.width, subviews.count) {
            for (index, subview) in subviews.enumerated() {
                subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (column + spacing), y: bounds.minY),
                              proposal: ProposedViewSize(width: column, height: nil))
            }
            return
        }
        var y = bounds.minY
        for subview in subviews {
            let height = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height + stackedSpacing
        }
    }
}

// MARK: - First launch

/**
 * Home until the first meeting is there, in the system's empty-state layout: the oatcake, what
 * Oatcake does, and no button of its own. An arrow points at the sidebar's Record a call, so there's
 * one way to start. With the sidebar hidden there's nothing to point at, so Record a call is here
 * instead. Your name, a calendar and importing a recording are in Settings and the File menu.
 */
private struct FirstLaunch: View {
    @Environment(AppModel.self) private var model
    let sidebarShown: Bool

    var body: some View {
        ContentUnavailableView {
            Label {
                // The handoff's size and weight (22 points, heavy), heavier than the system's own.
                Text("No meetings yet").font(.title.weight(.heavy)).foregroundStyle(.primary).accessibilityAddTraits(.isHeader)
            } icon: {
                OatcakeMark(size: 76).anchorPreference(key: MarkBounds.self, value: .bounds) { $0 }
            }
        } description: {
            Text("Record a call, and its summary, to-dos and transcript appear here. Everything stays on this Mac, as Markdown in the folder you chose.")
                .frame(maxWidth: 400)
        } actions: {
            if !sidebarShown {
                Button { model.newRecording() } label: {
                    Label("Record a call", systemImage: "circle.fill").labelStyle(NewRecordingLabelStyle())
                }
                .controlSize(.large)
                .help("Record a call (⌘N)")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlayPreferenceValue(MarkBounds.self) { mark in
            GeometryReader { proxy in
                if sidebarShown, let mark, let arrow = PointingArrow(from: proxy[mark]) {
                    arrow.stroke(Color.arrow, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Where the oatcake is drawn, for the arrow beside it.
private struct MarkBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}

/// The oatcake from the app's icon, drawn small: an oat disc with the icon's waveform pressed into
/// it. Only there to be looked at, so VoiceOver passes over it.
private struct OatcakeMark: View {
    var size: CGFloat
    /// The icon's eleven bars, each as tall as this part of the disc's width.
    private static let bars: [CGFloat] = [64, 120, 176, 236, 300, 246, 196, 262, 156, 98, 58].map { $0 / 600 }

    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [oat(0xF7E2B2), oat(0xE6BF7A), oat(0xC48B44)], center: UnitPoint(x: 0.4, y: 0.36),
                                         startRadius: 0, endRadius: size * 0.72))
            Circle().strokeBorder(oat(0x9C6A35), lineWidth: max(1, size / 50))
            HStack(spacing: size * 26 / 600) {
                ForEach(Self.bars.indices, id: \.self) { index in
                    Capsule().fill(oat(0x7A4A1F)).frame(width: size * 22 / 600, height: size * Self.bars[index])
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// One of the icon's colours, the same in light and dark: it's the oatcake's own.
    private func oat(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/**
 * The first launch's arrow, from beside the oatcake up to the pane's top-left corner, where the
 * sidebar's Record a call is: as if drawn by hand, the line leaves shallow and straightens as it
 * climbs, and the two strokes of its open head aren't quite alike.
 */
private struct PointingArrow: Shape {
    let tail: CGPoint
    let tip: CGPoint

    /// None when the pane is too small for the arrow to say anything.
    init?(from mark: CGRect) {
        let tip = CGPoint(x: 18, y: 18)
        guard mark.minX - tip.x > 120, mark.midY - tip.y > 80 else { return nil }
        self.tip = tip
        tail = CGPoint(x: mark.minX - (mark.minX - tip.x) * 0.25, y: mark.midY - (mark.midY - tip.y) * 0.07)
    }

    func path(in rect: CGRect) -> Path {
        let along = CGPoint(x: tip.x - tail.x, y: tip.y - tail.y)
        let length = hypot(along.x, along.y)
        // Square to the line, on its lower left: the curve bows out that way, more near the tail.
        let side = CGPoint(x: along.y / length, y: -along.x / length)
        func point(_ t: CGFloat, bow: CGFloat) -> CGPoint {
            CGPoint(x: tail.x + along.x * t + side.x * bow * length, y: tail.y + along.y * t + side.y * bow * length)
        }
        let end = point(0.7, bow: 0.02)
        var path = Path()
        path.move(to: tail)
        path.addCurve(to: tip, control1: point(0.3, bow: 0.05), control2: end)
        // The head's two strokes, back from the tip either side of the way the line arrives.
        let back = atan2(end.y - tip.y, end.x - tip.x)
        func stroke(_ turn: CGFloat, _ reach: CGFloat) -> CGPoint {
            CGPoint(x: tip.x + cos(back + turn) * reach, y: tip.y + sin(back + turn) * reach)
        }
        path.move(to: stroke(0.49, 15))
        path.addLine(to: tip)
        path.addLine(to: stroke(-0.42, 13))
        return path
    }
}

private extension Color {
    /// The first launch's arrow: a mid brown on a light window and a tan on a dark one, each over
    /// 5:1 against it.
    static let arrow = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.85, green: 0.64, blue: 0.39, alpha: 1)
            : NSColor(srgbRed: 0.54, green: 0.29, blue: 0.08, alpha: 1)
    })
}
