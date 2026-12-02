// A brief before a call: what was agreed last time and what's still open, written by the model on
// this Mac from the earlier meetings of the call's series, with a link to the meeting each point comes from. It's
// written when it's asked for on Record a call or Home, and never saved. The model is given each
// meeting's summary and to-dos and nothing else: not the transcript, and not your notes. A summary
// is what you've read and put right, and a brief is no place for what it left out.

import Foundation

/// A brief is written from the latest three meetings that have a summary, looked for among the
/// latest eight: as far back as Record a call looks for open to-dos.
private let briefMeetings = 3
private let briefLooksBack = 8

/**
 * A call's earlier meetings, newest first: its own series' and no other's, wherever the call is
 * saved. A meeting recorded from the same recurring calendar event (`series`) is in, whatever it's
 * called and wherever it's kept; one recorded from another series is out, whatever its title or
 * folder, since a title like "1:1" can be several people's series and a folder can hold several.
 * A meeting that doesn't say which series it was (saved before series were kept, imported, or not
 * recorded from a recurring event) is in when it has the call's title, compared as loosely as
 * folder names are, or is in the folder named like the call, which is the series by its name. So
 * is any meeting for a one-off event, which has only its title to go by. With no title either,
 * there are none. (A call with no calendar event goes by its folder: earlierMeetings(in:folder:).)
 */
public func earlierMeetings(in tree: TreeNode, title: String, series: String?) -> [TreeNode] {
    let key = loose(title)
    let named = key.isEmpty ? nil : matchingFolder(title, in: tree)
    return tree.allMeetings.filter { meeting in
        if let series, meeting.series != nil { return sameSeries(meeting.series, series) }
        guard !key.isEmpty else { return false }
        return loose(meeting.title ?? withoutFolderDate(meeting.name)) == key || (meeting.path as NSString).deletingLastPathComponent == named
    }.sorted(by: newestFirst)
}

/**
 * The folder Record a call opens on. The screen suggests one (`suggested`: the calendar event's, or
 * the one selected in the sidebar), and a brief kept for the call was written for the folder chosen
 * then, which may be another one, picked by hand. Coming back to the screen takes that folder again,
 * so the brief is still the call's. Not when the screen suggests another folder than it did then
 * (Record here in a different folder, say): that's a new choice, and it stands. Nor when the brief's
 * folder has gone (`exists`).
 */
public func folderForRecording(suggested: String, brief: (folder: String, suggested: String)?, exists: (String) -> Bool) -> String {
    guard let brief, brief.suggested == suggested, exists(brief.folder) else { return suggested }
    return brief.folder
}

/// Where Record a call suggests putting a calendar call's recording, before anything is chosen.
public enum CallFolder: Equatable, Sendable {
    /// The top level of the Meetings folder.
    case topLevel
    /// A folder that's there, by its path.
    case existing(String)
    /// A new top-level folder, by the name it would be given.
    case new(String)
}

/**
 * The earlier meetings of a call with no calendar event, newest first: the meetings in the folder
 * chosen for it, which is all it has to go by. The top level ("") isn't a series, and a folder can
 * have no meetings in it yet.
 */
public func earlierMeetings(in tree: TreeNode, folder: String) -> [TreeNode] {
    let chosen = folder.isEmpty ? nil : tree.find(folder)
    return (chosen?.kind == .folder ? chosen?.meetings ?? [] : []).sorted(by: newestFirst)
}

/**
 * The folder Record a call opens on for a calendar call, and Home keeps its brief with: the folder
 * named like the event (punctuation ignored), or else where the latest meeting of its series is
 * (latestMeeting). Failing both, a recurring event gets a new folder named after it and a one-off
 * goes at the top level. (Meetings.folderForEvent makes the same choice for a call started from a
 * notification, and makes the new folder.)
 */
public func suggestedFolder(forCall title: String, recurring: Bool, series: String? = nil, in tree: TreeNode?) -> CallFolder {
    if let tree, let match = matchingFolder(title, in: tree) { return .existing(match) }
    if let earlier = tree.flatMap({ latestMeeting(titled: title, series: series, in: $0) }) {
        let parent = (earlier.path as NSString).deletingLastPathComponent
        return parent.isEmpty ? .topLevel : .existing(parent)
    }
    // Folder names can't contain "/" or ":" ("John & Jane 1:1" becomes "John & Jane 1-1").
    return recurring ? .new(title.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression)) : .topLevel
}

/// A brief's two parts as Home shows them, side by side: the Markdown under its "Agreed last time"
/// heading and under its "Still open" one, without the headings.
public struct BriefParts: Equatable, Sendable {
    public var agreed: String
    public var stillOpen: String
}

/**
 * A brief split at the two headings the model is asked to write it under (callBrief). A heading of
 * any level counts, in any case and with a colon after it or not. nil when the brief doesn't have
 * both, or has something before the first: then it isn't the brief that was asked for, and it's
 * shown whole rather than cut up wrongly.
 */
public func briefParts(_ brief: String) -> BriefParts? {
    let headings = [loose("Agreed last time"): 1, loose("Still open"): 2]
    // Each line by the part it's in: 0 before either heading, 1 agreed last time, 2 still open.
    var lines: [[String]] = [[], [], []]
    var part = 0, seen = Set<Int>()
    for line in brief.components(separatedBy: "\n") {
        let text = line.trimmed
        if text.range(of: #"^#{1,6}\s"#, options: .regularExpression) != nil,
           let heading = headings[loose(text.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression))] {
            part = heading
            seen.insert(heading)
            continue
        }
        lines[part].append(line)
    }
    let parts = lines.map { $0.joined(separator: "\n").trimmed }
    guard seen == [1, 2], parts[0].isEmpty else { return nil }
    return BriefParts(agreed: parts[1], stillOpen: parts[2])
}

/// What a brief takes from a meeting: its summary, to-dos and meeting.json, or nil when it has no
/// summary. Its transcript and notes aren't read, so the summary comes without its "Your notes"
/// section, and without its times in the call, as the to-dos do (briefTodos).
private func briefFiles(_ meetings: Meetings, _ rel: String) -> (summary: String, todo: String, meta: MeetingMeta)? {
    guard !rel.isEmpty, let dir = try? resolveInside(meetings.root, rel) else { return nil }
    let text = { (file: MeetingFile) in fileInside(meetings.root, dir, file.rawValue).map(readText) ?? "" }
    let summary = withoutTimes(withoutYourNotes(forReading(text(.summary)))).trimmed
    guard !summary.isEmpty else { return nil }
    return (summary, text(.todo), fileInside(meetings.root, dir, "meeting.json").flatMap { tryJSON(MeetingMeta.self, $0) } ?? MeetingMeta())
}

/// The meetings a brief is written from, of a call's `earlier` meetings (their paths, newest
/// first): the latest three with a summary. None means there's nothing to write a brief from.
public func briefSources(_ meetings: Meetings, earlier: [String]) -> [String] {
    Array(earlier.prefix(briefLooksBack).lazy.filter { briefFiles(meetings, $0) != nil }.prefix(briefMeetings))
}

let noBriefSourcesMessage = "There’s no earlier meeting with a summary to write a brief from."

private func briefSystem(_ config: Config) -> String {
    let todos = config.todosEnabled
    return [
        "You write \(config.myName) a short brief to read before a call, from the earlier meetings written out below, newest first. Each one starts with a tag like [M1] and its date.",
        "Write two parts in Markdown, under the headings \"## Agreed last time\" and \"## Still open\", with a few short bullet points under each and nothing before or after them.",
        "\"Agreed last time\" is what the latest meeting, [M1], decided. \"Still open\" is what is left to do or to settle from any of the meetings: \(todos ? "to-dos that aren't done, and " : "")questions and plans left without an answer. Leave out anything a later meeting settled\(todos ? " or a to-do shows as done" : "").",
        "Name who agreed to or owes each thing, and end each point with the tag of the meeting it comes from, like [M1].",
        "Use only what the meetings say. If they say nothing for a part, write \"Nothing noted.\" under its heading rather than guessing.",
        config.jargonLine,
    ].filter { !$0.isEmpty }.joined(separator: " ")
}

/// A meeting's to-dos as the model is given them: each with its box, owner and due date, and
/// without its time in the call, which the model might cite as if it had read the transcript.
private func briefTodos(_ todo: String) -> String {
    parseTodos(todo).map { t in
        "- [\(t.done ? "x" : " ")] " + [t.text, t.owner.isEmpty ? nil : t.owner, t.due.isEmpty ? nil : "due \(t.due)"].compactMap { $0 }.joined(separator: " — ")
    }.joined(separator: "\n")
}

/**
 * Writes the brief for a call from its `earlier` meetings (their paths, newest first; see
 * earlierMeetings): what was agreed last time and what's still open, as Markdown that links to the
 * meetings it cites (see citationLinks). The latest three with a summary are given to the model,
 * tagged [M1], [M2]… with their dates, each as its summary and (unless to-dos are turned off) its
 * to-dos. With no such meeting the model isn't asked. Nothing is written to disk.
 */
public func callBrief(_ config: Config, from earlier: [String], meetings: Meetings? = nil,
                      now: Date = Date(), locale: Locale = .autoupdatingCurrent) async throws -> String {
    let meetings = meetings ?? Meetings(root: config.meetingsRoot)
    let sources = briefSources(meetings, earlier: earlier).compactMap { path in briefFiles(meetings, path).map { (path: path, files: $0) } }
    guard !sources.isEmpty else { throw OatcakeError(noBriefSourcesMessage) }
    let system = ChatMessage("system", briefSystem(config))
    let tail = "Today is \(longDate(now)).\nWrite the brief."
    let room = replyRoom(config.llm)
    let fixed = LocalModels.tokens(in: system.content + tail) + room + 300
    // The room is shared out between the meetings as Ask shares it between the other meetings it finds.
    let each = max(1_000, min(otherMeetingsTokens, largestContext(config.llm) - fixed)) / sources.count
    let given = sources.enumerated().map { index, source in
        [
            heading(index + 1, source.path, source.files.meta),
            section("Summary", source.files.summary),
            config.todosEnabled ? section("To-dos ([ ] = still open, [x] = done)", briefTodos(source.files.todo)) : nil,
        ].compactMap { $0 }.joined(separator: "\n\n").prefix(utf8: LocalModels.bytes(forTokens: each))
    }
    let prompt = (given + [tail]).joined(separator: "\n\n")
    let reply = try await withModel(config.llm, tokens: LocalModels.tokens(in: given.joined(separator: "\n\n")) + fixed) { model, _ in
        try await model.complete([system, ChatMessage("user", prompt)], think: config.llm.reasoning.ask, maxTokens: room)
    }
    let brief = theyThem(sharingBody(reply), names: sources.flatMap { $0.files.meta.participants ?? [] })
    return citationLinks(brief, sources: sources.map(\.path), hasOpenMeeting: false, now: now, locale: locale)
}
