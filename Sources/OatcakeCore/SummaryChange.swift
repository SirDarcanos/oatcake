// Change Summary…: one change to a meeting's summary, made by the model as you ask for it ("shorter",
// "add the numbers we agreed"), where Regenerate writes the whole summary again. The model is given
// the transcript and your notes, so it can add something that was said, and the summary as it
// stands, edits included, and is told to leave alone whatever the request doesn't touch. The
// summary's "Your notes" section isn't the model's to change: it's taken off before the model is
// asked and put back as it was. Nothing is written here: the app puts the result in place as
// Regenerate does (writeRegenerated), so the old summary stays if the request fails or the file is
// changed meanwhile.

import Foundation

/// A summary as the model changed it.
public struct SummaryChange: Sendable, Equatable {
    public var summary: String
    /// False when the call was too long for the model to take in beside the summary: it was given the
    /// parts of the transcript nearest the request, as Ask is for a long call.
    public var wholeTranscript: Bool

    /// As Regenerate takes a new summary (writeRegenerated). The to-dos aren't part of it, and the
    /// "Your notes" section the summary had is in place already.
    public var draft: SummaryDraft {
        var draft = SummaryDraft(summary: summary, todo: "")
        draft.addsYourNotes = false
        return draft
    }
}

private let changeSystem = "You edit a meeting's summary as its note-taker asks. Use only what the transcript, the note-taker's own notes and the summary say. Name who said or decided what."

/// What the model is told once it has the transcript, your notes and the summary. The request follows it.
let changeTask = """
    Make the change asked for below to this summary, and only that change.
    - Leave everything the request doesn't touch exactly as it is: the same '## ' headings in the same order, the same wording and the same Markdown style.
    - Anything you add must come from the transcript or the notes above, written the way the rest of the summary is.
    - Do not list action items; they are collected separately.
    - Reply with the whole summary as it is after the change, and write nothing before or after it.
    """

/// What Change Summary… says when nothing was asked for.
public let noChangeAskedMessage = "Say what should change in the summary."

/**
 * Asks the model to change a meeting's summary as `request` says. Nothing is written. What comes
 * back is cleaned up as a written summary is: it starts at its first '## ' heading, everyone is
 * they/them, and a time is kept only if a line of the transcript starts at it or the summary had
 * it before (one you typed is yours). The summary's "Your notes" section goes back on the end
 * exactly as it was. An empty request is refused before the model is asked.
 */
public func changeSummary(_ config: Config, meeting rel: String, request: String) async throws -> SummaryChange {
    let request = request.trimmed
    guard !request.isEmpty else { throw OatcakeError(noChangeAskedMessage) }
    let files = try Meetings(root: config.meetingsRoot).read(rel)
    // As it is in the file, not as it's read: whatever the request doesn't touch goes back as it was.
    // Without "Your notes", which the model has as notes below: it can't reword what it isn't shown.
    let parts = summaryParts(files.summary)
    let summary = parts.body.trimmed
    guard !summary.isEmpty else { throw OatcakeError("This meeting has no summary to change.") }
    let participants = files.meta.participants ?? [config.myName]
    let head = ["Meeting: \(titleOfMeeting(rel, files.meta))", "Participants: \(participants.joined(separator: ", "))", config.jargonLine]
        .filter { !$0.isEmpty }.joined(separator: "\n")
    let notes = files.notes.trimmed.isEmpty ? "" : "\(config.myName)'s own notes ([mm:ss] is the time into the call):\n\(files.notes.trimmed)"
    // Last, after the transcript: the request is what's freshest when the model starts to write.
    let task = parseTranscript(files.transcript).isEmpty ? changeTask : changeTask + "\n" + changeTimesFormat
    let tail = "The summary as it stands:\n\(summary)\n\n\(task)\n\nThe change asked for: \(request)"
    let room = replyRoom(config.llm)
    let fixed = LocalModels.tokens(in: head + notes + tail) + room + 200
    // A call too long to give whole can't be done in parts, as a summary is: a change to each part's
    // notes wouldn't add up to this change. So it's given as Ask gives one, by the request's words.
    let (transcript, whole) = transcriptFor(files.transcript, question: request, tokens: max(500, largestContext(config.llm) - fixed))
    let said = transcript.isEmpty ? "" : (whole ? "Transcript ([mm:ss] is the time into the call):\n"
        : "Transcript ([mm:ss] is the time into the call; the call is too long to give whole, so these are the parts nearest the request):\n") + transcript
    let prompt = [head, notes, said, tail].filter { !$0.isEmpty }.joined(separator: "\n\n")
    let reply = try await withModel(config.llm, tokens: LocalModels.tokens(in: prompt) + room + 200) { model, _ in
        try await model.complete([ChatMessage("system", changeSystem), ChatMessage("user", prompt)],
                                 think: config.llm.reasoning.summary, maxTokens: room)
    }
    // A summary that opens with something of your own before its first heading keeps it: only a
    // summary that starts at a heading has what the model put before one taken off.
    let body = summary.hasPrefix("## ") ? summaryBody(reply) : sharingBody(reply)
    let changed = checkedTimes(theyThem(withoutNotesSectionOfModels(body), names: participants), in: files.transcript,
                               keeping: times(in: summary)).trimmed
    guard !changed.isEmpty else { throw OatcakeError("The model returned an empty summary.") }
    // Your notes go back after the space that was before them, so a summary sent back as it was is the file as it was.
    let gap = parts.body[(parts.body.lastIndex { !$0.isWhitespace }.map(parts.body.index(after:)) ?? parts.body.startIndex)...]
    return SummaryChange(summary: parts.yourNotes.isEmpty ? changed + "\n" : changed + gap + parts.yourNotes, wholeTranscript: whole)
}
