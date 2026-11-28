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
