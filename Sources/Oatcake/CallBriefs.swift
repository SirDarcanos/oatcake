import Foundation
import OatcakeCore
import SwiftUI

/// A call's brief as Record a call shows it: being written, written, or why it couldn't be.
struct CallBrief {
    let id = UUID()
    /// The folder chosen on Record a call when it was asked for, which coming back to that screen
    /// chooses again (folderForRecording).
    var folder: String
    /// The folder that screen had suggested, which may be another: see folderForRecording.
    var suggested: String
    /// The title its earlier meetings were looked for by: a call with no calendar event is known by
    /// the title it'll be saved under, and another title is another call's (earlierMeetings).
    var title: String
    var text: String?
    var error: String?
    var writing = true
}

/// The briefs written on Record a call, for as long as the app is open: one being written carries on
/// when you leave the screen, and it's there when you come back. Each is kept for its call the way
/// prep notes are (PrepNotes.key), but only here: a brief is never saved, and isn't carried into the call.
@MainActor @Observable
final class CallBriefs {
    private var briefs: [String: CallBrief] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]

    var isWriting: Bool { briefs.values.contains(where: \.writing) }

    subscript(event: String?) -> CallBrief? { briefs[PrepNotes.key(event)] }

    /// Writes a call's brief from its `earlier` meetings (their paths, newest first). A brief already
    /// there for the same folder and title stays until the new one is ready, and if it can't be written.
    func write(for event: String?, folder: String, suggested: String, title: String, earlier: [String], config: Config,
               downloads: ModelDownloads, meetings: Meetings) {
        let key = PrepNotes.key(event)
        tasks[key]?.cancel()
        let kept = briefs[key].flatMap { $0.folder == folder && $0.title == title ? $0.text : nil }
        let brief = CallBrief(folder: folder, suggested: suggested, title: title, text: kept)
        briefs[key] = brief
        tasks[key] = Task {
            do {
                // The first brief may find the model still on its way.
                try await downloads.ensureModel()
                let text = try await callBrief(config, from: earlier, meetings: meetings)
                finish(key, brief.id) { $0.text = text }
            } catch {
                let message = error.localizedDescription
                finish(key, brief.id) { $0.error = message }
            }
        }
    }

    /// Forgets a call's brief, and stops one that's being written.
    func forget(_ event: String?) {
        let key = PrepNotes.key(event)
        tasks.removeValue(forKey: key)?.cancel()
        briefs[key] = nil
    }

    /// Not for a brief that has been forgotten or asked for again since: that one's task was stopped,
    /// and what it ends with isn't the call's brief.
    private func finish(_ key: String, _ id: UUID, _ change: (inout CallBrief) -> Void) {
        guard var brief = briefs[key], brief.id == id else { return }
        change(&brief)
        brief.writing = false
        briefs[key] = brief
        tasks[key] = nil
    }
}

// MARK: - A brief as Home and Record a call show it

/// "Brief · from Partner check-in, Thu 26 Nov": over a call's brief, the newest of the meetings it's
/// written from (`sources`, newest first).
struct BriefLabel: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    let sources: [String]

    var body: some View {
        let newest = sources.first.flatMap { model.library.tree?.find($0) }
        let from = newest.map { m in "from \(meetingTitle(m))\(meetingDate(m).map { ", \(shortDay($0))" } ?? "")" }
        Text(from.map { "Brief · \($0)" } ?? "Brief")
            .font(.scaled(.subheadline, textScale, weight: .semibold)).foregroundStyle(.secondary)
            .accessibilityLabel(from.map { "Brief, \($0)" } ?? "Brief")
            .accessibilityAddTraits(.isHeader)
    }
}

/**
 * A call's brief as one text, so one drag (or ⌘A in it) selects all of it, both parts and their
 * headings, and VoiceOver reads it as one. Its two parts are side by side in two columns of that
 * text, or, where each would be under 200 points, the brief's Markdown as it stands, one part above
 * the other. One that isn't in the two parts it was asked for is shown whole.
 */
struct BriefText: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    let text: String
    /// How wide it's drawn: always the whole width it's given, whichever way its parts are laid out.
    @ViewState private var width: CGFloat = 0

    var body: some View {
        let parts = briefParts(text).flatMap { (width - 28) / 2 < 200 * TextScale.clamped(textScale) ? nil : $0 }
        SelectableMarkdown(markdown: answerMarkdown(parts.map { "## Agreed last time\n\n\($0.agreed)" } ?? text),
                           fontSize: 13 * TextScale.clamped(textScale), label: "Brief",
                           beside: parts.map { answerMarkdown("## Still open\n\n\($0.stillOpen)") })
            .environment(\.openURL, OpenURLAction { url in
                // The model's own links go nowhere: only a meeting in the Meetings folder is opened.
                guard let rel = meetingPath(from: url) else { return .discarded }
                model.openMeeting(rel, jump: meetingStamp(from: url).map { Jump(tab: .transcript, stamp: $0) })
                return .handled
            })
            // No narrower than nothing: the text alone would ask for 400 points (SelectableMarkdown.narrowest).
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}
