import Foundation
import OatcakeCore
import SwiftUI

struct AskTurn: Identifiable {
    let id = UUID()
    var question: String
    var answer: String?
    var error: String?
    var stopped = false
    var step: String?
    var startedAt = Date()
    var running: Bool { answer == nil && error == nil && !stopped }
}

/// A time in an answer that was clicked: the meeting it's in and the moment in its transcript.
struct AskCitation: Equatable {
    var path: String
    var stamp: String
}

/// One conversation for as long as the app is open. It carries on as you move between meetings, so
/// following a link in an answer doesn't lose it. From Home there's no open meeting to start with.
@MainActor @Observable
final class AskChat {
    var turns: [AskTurn] = []
    /// Ask's column is open. It shows on Home and beside a meeting, and stays open (out of sight) on
    /// the screens without Ask, so it's there again on the way back.
    var open = false {
        didSet { if open != oldValue { openChanged?(oldValue) } }
    }
    /// What this conversation's questions look through (the menu under Ask's title): This meeting
    /// when it starts beside a meeting, All meetings from Home. It isn't kept from one launch to the next.
    var scope = AskScope.everything
    /// The time in an answer last clicked, which its chip and the transcript line it opened show.
    /// It goes with New chat, and when another link in an answer is clicked.
    var activeCitation: AskCitation?
    /// Told when the column opens or closes, with whether it was open: the window may need the
    /// meeting list folded away, or back (AppModel).
    @ObservationIgnored var openChanged: ((_ was: Bool) -> Void)?
    /// The column was opened, and its field takes the keyboard once it's there: not each time the
    /// column is made again, which moving between Home and a meeting does.
    @ObservationIgnored var wantsKeyboard = false
    private var tasks: [UUID: Task<Void, Never>] = [:]

    var running: AskTurn? { turns.first(where: \.running) }

    /// Opens the column. A conversation that hasn't begun starts on the scope for where you are; one
    /// under way keeps the one it has.
    func show(meetingOpen: Bool) {
        guard !open else { return }
        if turns.isEmpty { scope = .starting(meetingOpen: meetingOpen) }
        wantsKeyboard = true
        open = true
    }

    func send(_ question: String, meeting: String?, config: Config, downloads: ModelDownloads, meetings: Meetings) {
        // Shown first, so a question asked from the menu with the column closed starts on its scope.
        show(meetingOpen: meeting != nil)
        let history = turns.compactMap { turn in turn.answer.map { AskExchange(question: turn.question, answer: $0) } }
        let turn = AskTurn(question: question)
        // As it is now: the menu may be changed while the model is still on its way.
        let scope = scope
        turns.append(turn)
        tasks[turn.id] = Task {
            do {
                // The first question may find the model still on its way.
                let waiting = Task {
                    while !Task.isCancelled {
                        if let status = downloads.modelDownloadStatus { update(turn.id) { $0.step = status } }
                        try? await Task.sleep(for: .seconds(1))
                    }
                }
                defer { waiting.cancel() }
                try await downloads.ensureModel()
                waiting.cancel()
                let answer = try await OatcakeCore.ask(config, meeting: meeting, question: question, history: history, meetings: meetings, scope: scope) { step in
                    Task { @MainActor in self.update(turn.id) { $0.step = step } }
                }
                update(turn.id) { $0.answer = answer }
            } catch {
                let message = error.localizedDescription
                update(turn.id) { if Task.isCancelled || isCancellation(error) { $0.stopped = true } else { $0.error = message } }
            }
            tasks.removeValue(forKey: turn.id)
        }
    }

    func cancel() {
        if let running { tasks[running.id]?.cancel() }
    }

    /// Starts again by the same rule as opening: This meeting beside a meeting, All meetings from Home.
    func newChat(meetingOpen: Bool) {
        turns = []
        scope = .starting(meetingOpen: meetingOpen)
        activeCitation = nil
        open = true
    }

    private func update(_ id: UUID, _ change: (inout AskTurn) -> Void) {
        if let i = turns.firstIndex(where: { $0.id == id }) { change(&turns[i]) }
    }
}
