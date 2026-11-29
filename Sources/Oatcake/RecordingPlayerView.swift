import OatcakeCore
import SwiftUI

struct RecordingPlayerView: View {
    let url: URL?
    let playback: RecordingPlayback
    /// The meeting's chapters, marked along the slider. None in a meeting that has no chapters.
    var chapters: [Chapter] = []
    let showInFinder: () -> Void
    /// The recording has been handed on to a view made in this one's place, which plays it from here:
    /// going, this one leaves it playing.
    var keepsPlaying: (RecordingPlayback) -> Bool = { _ in false }
    @ViewState private var recordingRemoved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let url { controls(url) }
            if let failure = recordingRemoved ? .missingFile : playback.failure {
                message(for: failure)
            }
        }
        .padding(.top, url != nil || recordingRemoved ? 12 : 0)
        .onChange(of: url) { old, new in
            // Don't silently lose the player if Finder removes audio someone was trying to hear.
            recordingRemoved = old != nil && new == nil && (playback.duration > 0 || playback.failure != nil)
            playback.stop()
            if let new { playback.prepare(new) }
        }
        .onAppear { if let url { playback.prepare(url) } }
        .task(id: playback.isPlaying) {
            while playback.isPlaying && !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(200)) }
                catch { break }
                playback.refreshPosition()
            }
        }
        .onDisappear { if !keepsPlaying(playback) { playback.stop() } }
        .task(id: url) { if let url { await answerKeys(url) } }
    }

    /// Space plays and pauses, and ⌥← and ⌥→ go back and on 15 seconds, while nothing that takes those
    /// keys itself has the keyboard (a text field, a button) and nothing is open over the window. For
    /// as long as the player is showing.
    private func answerKeys(_ url: URL) async {
        let playback = playback
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated {
                guard let window = event.window, window.identifier?.rawValue == "main", window.attachedSheet == nil,
                      !takesKeys(window.firstResponder) else { return false }
                let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
                switch (event.keyCode, modifiers) {
                case (49, []): playback.toggle(url)
                case (123, [.option]), (124, [.option]):
                    guard playback.duration > 0 else { return false }
                    playback.refreshPosition()
                    playback.seek(to: playback.elapsed + (event.keyCode == 123 ? -15 : 15))
                default: return false
                }
                return true
            }
            return handled ? nil : event
        }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    private func controls(_ url: URL) -> some View {
        HStack(spacing: 12) {
            Button { playback.toggle(url) } label: {
                if playback.duration > 0 {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 16)
                } else {
                    Label("Play recording", systemImage: "play.fill")
                }
            }
            .accessibilityLabel(playback.isPlaying ? "Pause recording" : "Play recording")
            .help(playback.isPlaying ? "Pause recording (Space)" : "Play recording (Space; ⌥← and ⌥→ go back and on 15 seconds)")

            if playback.duration > 0 {
                Slider(value: Binding(get: { playback.elapsed }, set: { playback.seek(to: $0) }),
                       in: 0...playback.duration) { Text("Recording position") }
                    .labelsHidden()
                    .accessibilityValue("\(clock(playback.elapsed)) of \(clock(playback.duration))")
                    .overlay { if !chapters.isEmpty { chapterMarks } }
                Text("\(clock(playback.elapsed)) / \(clock(playback.duration))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        }
        .controlSize(.small)
        .frame(maxWidth: 380, alignment: .leading)
    }

    /// How wide the slider's knob is. Its middle stops half of this short of each end of the slider,
    /// so that's where the recording's start and end are along it. Asked of AppKit once the marks are
    /// on screen, never while the view is being worked out: making a slider there starts a second
    /// update inside the first, which SwiftUI stops the app for. Until then, a small slider's usual knob.
    @ViewState private var knobWidth: CGFloat = 16

    @MainActor private static func measuredKnobWidth() -> CGFloat {
        let slider = NSSlider()
        slider.controlSize = .small
        return slider.knobThickness
    }

    /// A small mark where each chapter starts, with its title to hover for. The marks hang just
    /// under the slider, not on it, so none is in the way of a click or a drag there. VoiceOver
    /// has the chapters as the list on the Transcript tab.
    private var chapterMarks: some View {
        GeometryReader { slider in
            let inset = knobWidth / 2
            let travel = max(0, slider.size.width - knobWidth)
            // Known by their place as text, not as a number: the meeting's page finds a line of the
            // transcript to scroll to by its number, and a mark mustn't answer to it.
            ForEach(Array(zip(chapters.indices.map { "mark \($0)" }, chapters)), id: \.0) { _, chapter in
                if chapter.at < playback.duration {
                    Capsule().fill(.secondary).frame(width: 2, height: 5)
                        // More to hover over than the mark itself.
                        .frame(width: 8, height: 8).contentShape(Rectangle())
                        .help(chapter.title)
                        .position(x: inset + travel * chapter.at / playback.duration, y: slider.size.height + 4)
                }
            }
        }
        .accessibilityHidden(true)
        .task { knobWidth = Self.measuredKnobWidth() }
    }

    private func message(for failure: RecordingPlayback.Failure) -> some View {
        let message: LocalizedStringKey = switch failure {
        case .missingFile:
            "Couldn’t play this recording: its audio file isn’t in the meeting’s folder any more. [Show in Finder](oatcake-action://show-in-finder) to check the folder."
        case .accessDenied:
            "Couldn’t play this recording: Oatcake isn’t allowed to read its audio file. [Show in Finder](oatcake-action://show-in-finder) to check its permissions."
        case .unreadableFile:
            "Couldn’t play this recording: its audio file couldn’t be read. [Show in Finder](oatcake-action://show-in-finder) and try playing the file in another app."
        case .playbackFailed:
            "Couldn’t play this recording. [Show in Finder](oatcake-action://show-in-finder) and try playing the file in another app."
        }
        return Text(message)
            .font(.callout)
            .foregroundStyle(.secondary)
            .environment(\.openURL, OpenURLAction { url in
                guard url.absoluteString == "oatcake-action://show-in-finder" else { return .discarded }
                showInFinder()
                return .handled
            })
    }
}

/// A text field, or a control such as a button, uses Space and ⌥← ⌥→ itself. A list doesn't, and
/// neither does text that can only be selected.
@MainActor private func takesKeys(_ responder: NSResponder?) -> Bool {
    if let text = responder as? NSTextView { return text.isEditable }
    return responder is NSControl && !(responder is NSTableView)
}
