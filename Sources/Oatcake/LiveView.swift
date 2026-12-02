import OatcakeCore
import SwiftUI

/// The call in progress: points typed into the field at the bottom, each stamped with the time you
/// started typing it, stacking up above it with the newest at the bottom.
///
/// Its parts are views of their own, each reading only what it shows: the recorder's status changes
/// twice a second, the notes with every key, and the transcript with every line.
struct LiveView: View {
    @Environment(AppModel.self) private var model
    let rec: Recording
    @ViewState private var showTranscript = UserDefaults.standard.object(forKey: "liveTranscriptShown") as? Bool ?? true
    /// People Oatcake knows by voice, to say who said a line.
    @ViewState private var knownVoices: [String] = []
    @ViewState private var paneWidth: CGFloat = 900
    /// Where the field's time is, from the screen's leading edge, as laid out: the points start there
    /// too, so their times and words line up with the field's. The design's figure until then.
    @ViewState private var notesInset: CGFloat = 190
    /// The line with the keyboard: the field, or one of the points above it.
    @FocusState private var focus: NoteFocus?

    /// Not the recorder's whole status, which changes twice a second: the clock reads that (LiveClock).
    private var state: RecorderStatus.State { model.recording.state }
    private var started: Bool { model.recording.started }
    private var lines: [LiveLine] { model.recording.liveNotes[rec.id] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    actions.padding(.leading, notesInset).padding(.trailing, 24).padding(.top, 16)
                    LiveNotes(rec: rec, focus: $focus, inset: notesInset)
                    LiveMicWarning(inset: notesInset)
                    LiveDownloadLine(inset: notesInset)
                }
                if showTranscript && model.config.liveTranscript {
                    Divider()
                    LiveTranscriptPane(rec: rec, knownVoices: knownVoices).frame(width: sidePanelWidth(in: paneWidth))
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { paneWidth = $0 }
            LiveNotices(rec: rec, textInset: notesInset)
            Divider()
            LiveBar(rec: rec, focus: $focus, notesInset: $notesInset)
        }
        .coordinateSpace(.named(liveSpace))
        .toolbar { toolbar }
        .onDisappear { model.recording.saveLiveNotes(rec.id) }
        // The voiceprints file is read off the main thread.
        .task { knownVoices = await Task.detached { knownPeople() }.value }
    }

    /// At the top of the notes: the call's link, and the sentence that tells people it's being recorded.
    /// Until that's copied or dismissed, it's asked for, so it's hard to miss (RecordingNoticePrompt).
    private var actions: some View {
        HStack(spacing: 8) {
            // Recording often starts before joining: the event's call link stays to hand.
            if let link = model.recording.liveCallLink {
                Button { NSWorkspace.shared.open(link) } label: { Label("Join the call", systemImage: "video") }
                    .help("Opens \(callApp(link.absoluteString) ?? "the call")")
            }
            if model.recording.asksForNotice {
                Text("Let everyone know you’re recording.").fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                copyNotice.buttonStyle(.borderedProminent)
                Button("Dismiss") { model.recording.answerNotice() }
                    .buttonStyle(.link)
                    .help("Stop asking for this call: Copy recording notice stays here and in the Recording menu")
            } else {
                copyNotice
            }
        }
    }

    /// The people on the call are told by you: this is the sentence, ready to paste.
    private var copyNotice: some View {
        Button { model.copyRecordingNotice() } label: { Label("Copy recording notice", systemImage: "doc.on.doc") }
            .help("Copies “\(model.config.recordingNoticeText)” to paste into the call’s chat")
    }

    // MARK: Header

    /// The recording's state, then what can be done to it.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            HStack(spacing: 8) {
                if started && model.recording.paused {
                    // Not red, and nothing pulsing: nothing is being recorded. The clock stands where it stopped.
                    Image(systemName: "pause.fill").font(.caption)
                    Text("Paused").fontWeight(.semibold)
                    LiveClock()
                } else if started {
                    RecDot()
                    Text("Recording").foregroundStyle(.red).fontWeight(.semibold)
                    LiveClock().foregroundStyle(.red)
                } else if state == .starting && model.recording.recorderFailure == nil {
                    // Waiting on the recorder, often on macOS's permission question: not over, so not grey.
                    Image(systemName: "circle.dashed").font(.caption)
                    Text("Not recording yet").fontWeight(.semibold)
                    Text(clock(0)).monospacedDigit()
                } else {
                    Circle().fill(.secondary).frame(width: 7, height: 7)
                    Text(model.recording.recorderFailure != nil ? "Couldn’t record" : "Recording stopped").foregroundStyle(.secondary)
                }
            }
            .toolbarStatusPadding()
        }
        .withoutCapsule()
        if #available(macOS 26, *) { ToolbarSpacer(.flexible) }
        if model.config.liveTranscript {
            ToolbarItem(placement: .automatic) {
                Toggle(isOn: Binding(get: { showTranscript }, set: { showTranscript = $0; UserDefaults.standard.set($0, forKey: "liveTranscriptShown") })) {
                    Text("Transcript")
                }
                .toggleStyle(.button)
                .help("Show or hide the live transcript")
            }
        }
        // Once audio is arriving, as Stop is. It says what it would do next, and that it's on its way
        // until the recorder says it has done it: "Paused" is never shown before it's true.
        if model.recording.canPause {
            ToolbarItem(placement: .automatic) {
                let paused = model.recording.paused
                let asked = model.recording.pauseAsk
                Button { model.recording.setPaused(!paused) } label: {
                    Label(asked.map { $0.paused ? "Pausing…" : "Resuming…" } ?? (paused ? "Resume" : "Pause"), systemImage: paused ? "play.fill" : "pause.fill")
                        .labelStyle(.titleAndIcon)
                }
                .disabled(asked != nil)
                .help(paused ? "Carry on recording" : "Pause recording: nothing is recorded or transcribed until you resume")
            }
        }
        ToolbarItem(placement: .automatic) {
            // Nothing has been recorded until audio arrives, so until then it's Cancel, not Stop. A
            // recorder that never started has nothing to stop either: Close throws the recording away.
            if model.recording.recorderFailure != nil {
                Button("Close") { model.recording.cancelRecording(hasNotes: lines.contains { !$0.text.trimmed.isEmpty }) }
                    .help("Close this screen: nothing was recorded")
            } else if state == .starting {
                Button("Cancel") { model.recording.cancelRecording(hasNotes: lines.contains { !$0.text.trimmed.isEmpty }) }
                    .help("Cancel recording")
            } else {
                Button { model.recording.confirmStop() } label: { Label("Stop", systemImage: "stop.fill").labelStyle(.titleAndIcon) }
                    .tint(.red)
                    .buttonStyle(.borderedProminent)
                    .help("Stop recording (⇧⌘R)")
            }
        }
    }

}

/// The live screen, which the field in the strip is measured in.
private let liveSpace = "live"

/**
 * What the live screen has to say about the recording, as one band across it just above the strip:
 * only the most pressing thing. Something gone wrong comes first (the recorder failed or stopped),
 * then: it hasn't started, it's paused, it's about to stop by itself, no call audio, a silent
 * microphone. Notes that couldn't be saved have a band of their own above that one. Some of it counts time ("silent for 40 seconds"), so it looks at the
 * clock once a second, on its own: the screen around it isn't drawn again for that.
 */
private struct LiveNotices: View {
    @Environment(AppModel.self) private var model
    let rec: Recording
    /// Where the points start: the band's words line up with them.
    let textInset: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 0) {
                // Above whatever else there is to say, never in its place: when the recorder has failed
                // the notes are all there is of the call, and they're lost if Oatcake quits unsaved.
                if let error = model.recording.liveNotesError {
                    NoticeBand(tone: .failure, title: "Your notes couldn’t be saved", detail: error, textInset: textInset)
                }
                notice(now: context.date)
            }
        }
    }

    @ViewBuilder private func notice(now: Date) -> some View {
        let recording = model.recording
        if let failure = recording.recorderFailure {
            NoticeBand(tone: .failure, title: "This call isn’t being recorded", detail: failure, textInset: textInset)
        } else if recording.state == .error {
            // Read only once it has failed, when the status no longer changes.
            if let error = recording.status.error {
                NoticeBand(tone: .failure, title: error, textInset: textInset)
            } else {
                NoticeBand(tone: .failure, title: "Recording stopped by itself", detail: "What was recorded is kept.", textInset: textInset)
            }
        } else if recording.state == .starting && now.timeIntervalSince(rec.startedAt) > 6 {
            NoticeBand(tone: .warning, symbol: "clock", title: "Recording hasn’t started yet",
                       detail: "If macOS is asking whether Oatcake can use the microphone or record system audio, click Allow.",
                       textInset: textInset) {
                // For when it was turned down before, and macOS won't ask again.
                Button("Open System Settings") { openPrivacySettings("Privacy_Microphone") }.buttonStyle(.borderedProminent)
            }
        } else if recording.started && recording.paused {
            // Said for as long as it lasts: a recording left paused by mistake records none of what follows.
            NoticeBand(tone: .warning, symbol: "pause.fill", title: "Recording is paused",
                       detail: "Nothing is being recorded or transcribed until you resume.",
                       more: "Oatcake keeps the microphone and the call audio open, so macOS still shows its microphone indicator, but throws away what they pick up.",
                       textInset: textInset) {
                Button("Resume") { recording.setPaused(false) }.buttonStyle(.borderedProminent).disabled(recording.pauseAsk != nil)
            }
        } else if let stoppingAt = recording.stoppingAt {
            // The recording is about to stop by itself (Settings › General): say so, with the way to stop it stopping.
            NoticeBand(tone: .warning, symbol: "clock", title: "The call seems to have ended",
                       detail: "Recording stops in \(longDuration(stoppingAt.timeIntervalSince(now).rounded(.up))).",
                       textInset: textInset) {
                // Without asking first, as the countdown would: it's what the countdown is coming to.
                Button("Stop now") { Task { await recording.stopLive() } }.buttonStyle(.bordered)
                Button("Keep recording") { recording.keepRecording() }.buttonStyle(.borderedProminent)
            }
        } else if let since = recording.callQuietSince, now.timeIntervalSince(since) >= 30 {
            NoticeBand(tone: .warning, title: "No call audio for \(longDuration(now.timeIntervalSince(since)))",
                       detail: "If people are talking, allow Oatcake in System Settings › Privacy & Security › Screen & System Audio Recording.",
                       textInset: textInset) {
                Button("Open privacy settings") { openPrivacySettings("Privacy_ScreenCapture") }.buttonStyle(.bordered)
            }
        } else if let since = recording.micQuietSince, now.timeIntervalSince(since) >= 30 {
            NoticeBand(tone: .warning, title: "Your microphone has been silent for \(longDuration(now.timeIntervalSince(since)))",
                       detail: "Check it isn’t muted, or switch to another microphone using the button below.",
                       textInset: textInset)
        }
    }
}

/// One of the panes of System Settings › Privacy & Security.
@MainActor private func openPrivacySettings(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
}

/// The language model starts downloading with the first call, to be there when it ends: a quiet line
/// above the strip, as nothing is wrong. A view of its own, as the download's progress changes often.
private struct LiveDownloadLine: View {
    @Environment(AppModel.self) private var model
    let inset: CGFloat

    var body: some View {
        if let downloading = model.downloads.modelDownloadStatus {
            HStack(spacing: 6) {
                Text("\(downloading). It writes the summary once the call is over.")
                // On Models, however it's pressed: a click, the keyboard or VoiceOver.
                SettingsPaneLink(pane: .models, title: "Settings").buttonStyle(.link)
            }
            .font(.callout).foregroundStyle(.secondary)
            .padding(.leading, inset).padding(.trailing, 24).padding(.bottom, 12)
        }
    }
}

/// The call's clock in the toolbar: drawn again with each status from the recorder, on its own.
private struct LiveClock: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Text(clock(model.recording.status.elapsed ?? 0)).monospacedDigit()
    }
}

// MARK: Live transcript

/// What's been said so far, a moment after each pause. Your microphone is you. A line from the call
/// side has the name of whoever it sounds like, when voices are named (Settings › General), and
/// otherwise an obviously made-up name of its own until the call is over and the voices are told apart.
private struct LiveTranscriptPane: View {
    @Environment(AppModel.self) private var model
    let rec: Recording
    let knownVoices: [String]
    /// New lines are followed while you're at the end; scrolled up to read back, or to say who a voice
    /// is, the transcript stays where you are.
    @ViewState private var following = true
    @AppStorage(TextScale.key) private var textScale = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lines = model.recording.liveShown
        let myName = model.config.myName.isEmpty ? "You" : model.config.myName
        // Names as text, in the shade that reads against the window (the avatar's own is too close to it).
        let colors = provisionalNameColors([myName] + Set(lines.compactMap(\.speaker)).sorted())
        let mine = colors[myName] ?? .primary
        let namesVoices = model.config.liveVoices
        let state = model.recording.liveState
        let stopped: String? = if case .stopped(let why) = state { "The live transcript stopped: \(why)" } else { nil }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionLabel(text: "Live transcript")
                Spacer()
                // Once there's a line, and so a name, to click.
                if !lines.isEmpty {
                    Text(namesVoices ? "Click a name to say who it is" : "Names come after the call").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            // Room under it: a line scrolled half out of sight isn't cut off right against the heading.
            .padding(.bottom, 8)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if lines.isEmpty && stopped == nil && !model.recording.paused {
                                Text(waiting(state))
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            ForEach(lines) { line in
                                HStack(alignment: .top, spacing: 8) {
                                    // Whose line it is, as a meeting's transcript shows them: their photo
                                    // from Gravatar when Settings › People has those on (Avatar), or their
                                    // initial. A voice with no name yet has nobody's.
                                    if line.track == .mic {
                                        Avatar(name: myName, size: 24, remember: false)
                                    } else if namesVoices, let name = line.speaker {
                                        Avatar(name: name, size: 24, remember: false)
                                    } else {
                                        Image(systemName: "person.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                                            .frame(width: 24, height: 24).background(Circle().fill(Color.fill))
                                            .accessibilityHidden(true)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            if line.track == .mic {
                                                Text(myName).fontWeight(.semibold).foregroundStyle(mine)
                                            } else if namesVoices {
                                                speaker(line, myName: myName, color: line.speaker.flatMap { colors[$0] })
                                            } else {
                                                Text(callPlaceholder(for: rec.id, lineAt: line.start)).fontWeight(.semibold).foregroundStyle(.secondary)
                                            }
                                            Text(clock(line.start)).foregroundStyle(.secondary).monospacedDigit()
                                        }
                                        .font(.scaled(.caption1, textScale))
                                        Text(line.text).font(.scaled(.callout, textScale)).textSelection(.enabled)
                                    }
                                }
                            }
                            if let stopped { Text(stopped).font(.callout).foregroundStyle(.red) }
                            if model.recording.paused && stopped == nil {
                                Text("Paused. Nothing is transcribed until you resume.").font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        // Outside the lines' spacing, so the last line ends as far above the strip as the last point does.
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 15)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // From the bottom, as the points are: the newest line level with the newest point, just
                // above the strip, and that's where the pane opens.
                .defaultScrollAnchor(.bottom, for: .alignment)
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                // Only scrolling decides: the transcript growing, or being taken to its end, leaves it as it was.
                .onScrollPhaseChange { _, phase, context in
                    if phase != .animating { following = context.geometry.visibleRect.maxY >= context.geometry.contentSize.height - 30 }
                }
                .onChange(of: lines.count) { if following { withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo("end", anchor: .bottom) } } }
                .overlay(alignment: .bottom) {
                    if !following {
                        Button {
                            following = true
                            withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo("end", anchor: .bottom) }
                        } label: {
                            Label("Jump to latest", systemImage: "arrow.down")
                        }
                        .controlSize(.small)
                        .padding(.bottom, 12)
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// Who said a line from the call side, as a menu to say who it was: people Oatcake knows by voice,
    /// and the people on the calendar invite. Oatcake follows that voice for the rest of the call, and
    /// Who's who starts from it after the call.
    private func speaker(_ line: LiveTranscriptLine, myName: String, color: Color?) -> some View {
        let given = liveName(for: line, in: model.recording.liveNames)?.name
        let invited = (rec.attendees ?? []).filter { $0 != myName && !knownVoices.contains($0) }
        return Menu {
            if !knownVoices.isEmpty {
                Section("People Oatcake knows") { ForEach(knownVoices, id: \.self) { choice($0, for: line, given: given) } }
            }
            if !invited.isEmpty {
                Section("On the invite") { ForEach(invited, id: \.self) { choice($0, for: line, given: given) } }
            }
            if knownVoices.isEmpty && invited.isEmpty {
                Text("Nobody to choose yet: people appear here once Oatcake knows their voice, or when they’re on the calendar invite.")
            }
            if given != nil {
                Divider()
                Button("Not \(given ?? "")") { model.recording.nameLiveLine(line, as: nil) }
            }
        } label: {
            Text(line.speaker ?? callPlaceholder(for: rec.id, lineAt: line.start)).font(.scaled(.caption1, textScale, weight: .semibold))
                .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
        }
        // Drawn as the name it is, like yours beside it: a borderless menu would set it in its own font.
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Who said this?")
    }

    @ViewBuilder private func choice(_ name: String, for line: LiveTranscriptLine, given: String?) -> some View {
        Button { model.recording.nameLiveLine(line, as: name) } label: {
            if given == name { Label(name, systemImage: "checkmark") } else { Text(name) }
        }
    }

    /// What the transcript pane says before there are any lines to show.
    private func waiting(_ state: LiveTranscriptState) -> String {
        switch state {
        case .idle, .at(.listening): "Listening. What’s said appears here a moment after each pause."
        case .starting: "Starting…"
        case .at(let stage): "\(stage.title)…"
        case .stopped: ""
        }
    }
}

// MARK: Notes

/// Which line of the notes has the keyboard: the field in the strip, or one of the points above it.
private enum NoteFocus: Hashable {
    case entry
    case point(UUID)
}

/// The column a line's time is in, and the gap before its words: the same for the points and for the
/// field, so their times and their words line up.
private func timeColumn(_ textScale: Double) -> CGFloat { 58 * TextScale.clamped(textScale) }
private let timeGap: CGFloat = 10

/**
 * Typing the call's notes, which the points and the field share. The notes are one list, kept by the
 * recording so leaving the screen keeps them: its last line is the one in the field, and Return there
 * adds a line after it, so the point just typed goes up among the others.
 */
@MainActor private struct NoteEditing {
    let recording: RecordingController
    let id: String
    let focus: FocusState<NoteFocus?>.Binding

    var lines: [LiveLine] { recording.liveNotes[id] ?? [] }

    func focusValue(of line: LiveLine) -> NoteFocus { line.id == lines.last?.id ? .entry : .point(line.id) }

    func update(_ next: [LiveLine], focus target: NoteFocus? = nil) {
        recording.liveNotes[id] = next
        recording.liveNotesChanged(id)
        if let target { DispatchQueue.main.async { self.focus.wrappedValue = target } }
    }

    func setText(_ text: String, of line: LiveLine) {
        // Before audio arrives the clock hasn't started, so a line begun then is stamped 00:00:
        // it's a note from the call, not prep. Only notes written on New recording are prep.
        let started = recording.started, elapsed = recording.status.elapsed ?? 0
        update(lines.map { l in
            guard l.id == line.id else { return l }
            var l = l
            l.text = text
            l.at = l.prep || text.isEmpty ? nil : l.at ?? (started ? elapsed.rounded(.down) : 0)
            return l
        })
    }

    func returnPressed(on line: LiveLine) {
        guard !line.text.trimmed.isEmpty, let i = lines.firstIndex(where: { $0.id == line.id }) else {
            focus.wrappedValue = focusValue(of: line)
            return
        }
        if lines.indices.contains(i + 1), lines[i + 1].text.isEmpty {
            focus.wrappedValue = focusValue(of: lines[i + 1])
            return
        }
        let added = LiveLine(at: nil, prep: false, text: "")
        var next = lines
        next.insert(added, at: i + 1)
        // From the field, the keyboard stays in the field, which now has the new line.
        update(next, focus: i == lines.count - 1 ? nil : .point(added.id))
    }

    func move(from line: LiveLine, by offset: Int) -> KeyPress.Result {
        guard let i = lines.firstIndex(where: { $0.id == line.id }), lines.indices.contains(i + offset) else { return .ignored }
        focus.wrappedValue = focusValue(of: lines[i + offset])
        return .handled
    }

    /// Delete in an empty point takes it away. Not in the field: it stays, and doesn't take in the point above it.
    func removeIfEmpty(_ line: LiveLine) -> KeyPress.Result {
        guard line.text.isEmpty, line.id != lines.last?.id, let i = lines.firstIndex(where: { $0.id == line.id }) else { return .ignored }
        let next = lines.indices.contains(i - 1) ? lines[i - 1] : lines[i + 1]
        update(lines.filter { $0.id != line.id }, focus: focusValue(of: next))
        return .handled
    }
}

/// The points typed so far, above the field and newest at the bottom, each editable where it is.
private struct LiveNotes: View {
    @Environment(AppModel.self) private var model
    let rec: Recording
    var focus: FocusState<NoteFocus?>.Binding
    /// Where the field's time is: the points' times start there.
    let inset: CGFloat
    @AppStorage(TextScale.key) private var textScale = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let editing = NoteEditing(recording: model.recording, id: rec.id, focus: focus)
        let lines = editing.lines
        // The last line is the field's.
        let points = Array(lines.dropLast())
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(points) { line in row(line, editing) }
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .padding(.leading, inset)
                    .padding(.trailing, 24)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Points stack up from the field: the newest is at the bottom, and that's where the list opens.
                .defaultScrollAnchor(.bottom, for: .alignment)
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                // A point added from the field is shown, wherever the list had been scrolled to. A line
                // added between two points isn't followed: it's where you are already.
                .onChange(of: lines.last?.id) {
                    guard let last = points.last else { return }
                    withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            // Until there's a point of the call's own: the first one shows how it works.
            if !points.contains(where: { !$0.prep && !$0.text.trimmed.isEmpty }) {
                Text("One point per line. Each is stamped with the time you started typing it, and you can go back and edit any line.")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.leading, inset).padding(.trailing, 24).padding(.bottom, 12)
            }
        }
        .onAppear(perform: loadNotes)
    }

    /// What's saved (prep notes, or notes from before the window reopened), then the field's line.
    private func loadNotes() {
        if model.recording.liveNotes[rec.id] == nil {
            let saved = Recordings.loadNotes(rec.id).map { LiveLine(at: $0.at, prep: $0.at == nil, text: $0.text) }
            model.recording.liveNotes[rec.id] = saved + [LiveLine(at: nil, prep: false, text: "")]
        }
        focus.wrappedValue = .entry
    }

    private func row(_ line: LiveLine, _ editing: NoteEditing) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: timeGap) {
            Group {
                // A line not begun yet (one added between two points) shows the call's clock, which
                // ticks: only its chip is drawn again for it.
                if line.at == nil && !line.prep {
                    PendingChip()
                } else {
                    Chip(text: line.prep ? "Prep" : clock(line.at ?? 0), style: line.prep ? .prep : .normal)
                }
            }
            .frame(width: timeColumn(textScale), alignment: .leading)
            NoteField(line: line, editing: editing)
        }
    }
}

/// One line of the notes to type in: a point, or the field's own line.
private struct NoteField: View {
    let line: LiveLine
    var placeholder = ""
    let editing: NoteEditing
    @AppStorage(TextScale.key) private var textScale = 1.0

    var body: some View {
        TextField(placeholder, text: Binding(get: { line.text }, set: { editing.setText($0, of: line) }))
            .textFieldStyle(.plain)
            .font(.system(size: 14 * TextScale.clamped(textScale)))
            // Only the field has a placeholder, so each says what it is.
            .accessibilityLabel(line.prep ? "Prep note" : line.at.map { "Note at \(clock($0))" } ?? "New note")
            .focused(editing.focus, equals: editing.focusValue(of: line))
            .onSubmit { editing.returnPressed(on: line) }
            .onKeyPress(.upArrow) { editing.move(from: line, by: -1) }
            .onKeyPress(.downArrow) { editing.move(from: line, by: 1) }
            .onKeyPress(.delete) { editing.removeIfEmpty(line) }
    }
}

/// The time a line not begun yet will be stamped with: the call's clock, which ticks with the recorder's status.
private struct PendingChip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Chip(text: clock(model.recording.started ? model.recording.status.elapsed ?? 0 : 0), style: .pending)
    }
}

// MARK: Bottom strip

/// Across the bottom, under the notes and the transcript: the levels, the field points are typed into,
/// and the microphone. Each reads what it shows and the strip itself reads nothing, so the recorder's
/// status draws the meters and the microphone again, not the field.
private struct LiveBar: View {
    let rec: Recording
    var focus: FocusState<NoteFocus?>.Binding
    @Binding var notesInset: CGFloat

    var body: some View {
        HStack(spacing: 16) {
            LiveMeters()
            LiveEntry(rec: rec, focus: focus, notesInset: $notesInset)
            LiveMicPicker()
        }
        .padding(.leading, 24)
        .padding(.trailing, 20)
        .padding(.vertical, 8)
        .frame(minHeight: 57)
        // Solid: only the field floats.
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// The levels: drawn again with each status from the recorder.
private struct LiveMeters: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let status = model.recording.status
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Meter(label: "You", level: status.micLevel)
                SilenceMark(since: model.recording.micQuietSince, help: "Your microphone has been silent")
            }
            HStack(spacing: 4) {
                Meter(label: "Call", level: status.systemLevel)
                SilenceMark(since: model.recording.callQuietSince, help: "No call audio")
            }
        }
        .fixedSize()
    }
}

/**
 * A warning sign beside a meter once its track has been quiet for as long as the notice above takes
 * to say so, so an empty meter isn't the only sign. Its room is kept when it isn't shown, so the field
 * beside it doesn't move. It looks at the clock once a second only while the track is quiet.
 */
private struct SilenceMark: View {
    let since: Date?
    let help: String

    var body: some View {
        if let since {
            TimelineView(.periodic(from: .now, by: 1)) { context in mark(shown: context.date.timeIntervalSince(since) >= 30) }
        } else {
            mark(shown: false)
        }
    }

    private func mark(shown: Bool) -> some View {
        Image(systemName: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(Color.amber)
            .opacity(shown ? 1 : 0)
            .help(shown ? help : "")
            // The band above says it, in words.
            .accessibilityHidden(true)
    }
}

/// The field points are typed into: the time the point will have, then its words. Return adds the
/// point above, stamped with the time typing started, and empties the field.
private struct LiveEntry: View {
    @Environment(AppModel.self) private var model
    let rec: Recording
    var focus: FocusState<NoteFocus?>.Binding
    @Binding var notesInset: CGFloat
    @AppStorage(TextScale.key) private var textScale = 1.0

    var body: some View {
        let editing = NoteEditing(recording: model.recording, id: rec.id, focus: focus)
        let line = editing.lines.last
        HStack(alignment: .firstTextBaseline, spacing: timeGap) {
            Group {
                // The call's clock, ticking (only its chip is drawn again for it), until typing starts;
                // then the time the point is stamped with.
                if let at = line?.at { Chip(text: clock(at), style: .pending) } else { PendingChip() }
            }
            .frame(width: timeColumn(textScale), alignment: .leading)
            // The points start where this does, so their times and words line up with the field's.
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(liveSpace)).minX } action: { notesInset = $0 }
            if let line {
                NoteField(line: line, placeholder: "Type a point, then Return", editing: editing)
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 40)
        .floatingGlass(in: Capsule())
    }
}

/// What to say of the microphone: the one recording, or what's wrong with it, and in what colour.
@MainActor private func micStatus(_ model: AppModel) -> (text: String, color: Color, warn: Bool) {
    let status = model.recording.status
    guard model.recording.started else { return (model.recording.recorderFailure != nil ? "Not recording." : status.state == .starting ? "Starting…" : "Recording stopped.", .secondary, false) }
    guard let device = status.micDevice else { return ("No microphone found. Connect one to record your side of the call.", .red, true) }
    // Nothing is being recorded from it just now, so nothing below is true.
    if model.recording.paused { return ("Recording is paused.", .secondary, false) }
    if let mic = model.config.mic, device.uid != mic.uid {
        return ("\(mic.name) isn’t connected, so this is recording from \(device.name).", .amber, true)
    }
    return ("Recording from \(device.name).", .secondary, false)
}

/// The microphone, at the end of the strip, with the others to choose from: drawn again with each
/// status from the recorder, as it names the one in use.
private struct LiveMicPicker: View {
    @Environment(AppModel.self) private var model
    @ViewState private var devices: [InputDevice] = []

    var body: some View {
        let mic = micStatus(model)
        return Menu {
            Section("Microphone") {
                ForEach(micChoices(model.config.mic, devices), id: \.value) { choice in
                    Button {
                        model.setMic(chooseMic(choice.value, devices, current: model.config.mic))
                    } label: {
                        if (model.config.mic?.uid ?? "") == choice.value { Label(choice.label, systemImage: "checkmark") } else { Text(choice.label) }
                    }
                }
            }
            Divider()
            Text("Call audio is everything your Mac plays. It’s always recorded, so Oatcake can tell the voices apart.")
        } label: {
            Label(model.recording.status.micDevice?.name ?? model.config.mic?.name ?? "Same as Mac", systemImage: mic.warn ? "exclamationmark.triangle" : "mic")
        }
        .fixedSize()
        .help(mic.text)
        // Looked for again as the pointer reaches the menu, so a microphone plugged in since is there:
        // a menu keeps its clicks to itself, so a tap gesture on it can't be relied on to run.
        .onHover { inside in if inside { Task { devices = (try? await Recordings.listInputs()) ?? devices } } }
        .task { devices = (try? await Recordings.listInputs()) ?? [] }
    }
}

/// What's wrong with the microphone, when something is: a line above the strip, as the menu at its end
/// only names the one in use. Drawn again with each status from the recorder.
private struct LiveMicWarning: View {
    @Environment(AppModel.self) private var model
    let inset: CGFloat

    var body: some View {
        let mic = micStatus(model)
        if mic.warn {
            Label(mic.text, systemImage: "mic").font(.callout).foregroundStyle(mic.color).lineLimit(2)
                .padding(.leading, inset).padding(.trailing, 24).padding(.bottom, 12)
        }
    }
}

extension RecordingController {
    /// Audio is arriving: the call's clock is running.
    var started: Bool { state == .recording && recorderFailure == nil }
}
