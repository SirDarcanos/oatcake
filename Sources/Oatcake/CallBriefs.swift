import Foundation
import OatcakeCore
import SwiftUI

/// A call's brief as Record a call shows it: being written, written, or why it couldn't be.
struct CallBrief {
    let id = UUID()
    /// The folder chosen on Record a call when it was asked for: its meetings are what it's written from.
    var folder: String
    /// The folder that screen had suggested, which may be another: see folderForRecording.
    var suggested: String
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
    /// there for the same folder stays until the new one is ready, and if it can't be written.
    func write(for event: String?, folder: String, suggested: String, earlier: [String], config: Config, downloads: ModelDownloads, meetings: Meetings) {
        let key = PrepNotes.key(event)
        tasks[key]?.cancel()
        let brief = CallBrief(folder: folder, suggested: suggested, text: briefs[key].flatMap { $0.folder == folder ? $0.text : nil })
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
 * A call's brief: its two parts side by side, each from its own Markdown, or one above the other
 * where each would be under 200 points; or, when it isn't in the two parts it was asked for, the
 * whole of it in one. Plain stacks, as a meeting's summary has its text in, so its height follows
 * the width it's given as the window is resized.
 */
struct BriefText: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    let text: String
    /// How wide it's drawn. Always the whole width it's given, whichever way its parts are laid out,
    /// so laying them out the other way doesn't change it.
    @ViewState private var width: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let parts = briefParts(text) {
                if (width - 28) / 2 < 200 * TextScale.clamped(textScale) {
                    VStack(alignment: .leading, spacing: 12) {
                        part("Agreed last time", parts.agreed)
                        part("Still open", parts.stillOpen)
                    }
                } else {
                    HStack(alignment: .top, spacing: 28) {
                        part("Agreed last time", parts.agreed)
                        part("Still open", parts.stillOpen)
                    }
                }
            } else {
                markdown(text, label: "Brief").frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// No narrower than nothing, so the two share the width equally: the text alone would ask for
    /// 400 points (SelectableMarkdown.narrowest).
    private func part(_ title: String, _ text: String) -> some View {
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
}
