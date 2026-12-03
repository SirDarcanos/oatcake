// Ask: questions about your meetings, answered by the model on this Mac. The meeting that's open is
// put in front of the model whole (its summary, to-dos, your notes and the transcript), so nearly
// every question is answered from the words that were said. The model is first asked whether the
// question reaches beyond that meeting. If it does, or if asked from Home, Oatcake searches for
// the names and topics the model gives and adds what it finds: summaries, to-dos and the transcript
// lines that match. The other meetings can be narrowed to one folder's or one person's, or left out
// so only the open meeting is read (AskScope). The model never opens a file or runs anything: it
// only sees the text it's handed.

import Foundation

/// A question already answered in this conversation.
public struct AskExchange: Sendable, Equatable {
    public var question: String
    public var answer: String
    public init(question: String, answer: String) {
        self.question = question
        self.answer = answer
    }
}

/// Which of the other meetings Ask may draw on. The meeting that's open is read whichever this is.
public enum AskScope: Equatable, Hashable, Sendable {
    /// Every saved meeting.
    case everything
    /// The meetings in one folder (its path inside the Meetings folder) and in the folders inside it.
    case folder(String)
    /// The meetings one person took part in, going by the participants each meeting.json lists.
    case person(String)
    /// None of the others: only the meeting that's open is read.
    case thisMeeting

    /// What a conversation starts on: the open meeting alone, as that's what a question asked
    /// beside it is most often about, or every meeting when none is open.
    public static func starting(meetingOpen: Bool) -> AskScope {
        meetingOpen ? .thisMeeting : .everything
    }

    /// What it becomes with no meeting open. This meeting would have nothing to read, so it widens
    /// to every meeting; the others don't depend on a meeting being open.
    public var withoutOpenMeeting: AskScope {
        self == .thisMeeting ? .everything : self
    }

    /// What Ask's pop-up calls it.
    public var label: String {
        switch self {
        case .everything: "All meetings"
        case .folder(let path): "Folder: \(folderName(path))"
        case .person(let name): "Person: \(name.trimmed)"
        case .thisMeeting: "This meeting"
        }
    }

    /// Those of `meetings` it takes in.
    func narrowed(_ meetings: [TreeNode]) -> [TreeNode] {
        switch self {
        case .thisMeeting: return []
        case .everything: return meetings
        // "" is the Meetings folder itself.
        case .folder(let path): return path.isEmpty ? meetings : meetings.filter { $0.path.hasPrefix(path + "/") }
        case .person(let name):
            let wanted = personKey(name)
            return wanted.isEmpty ? [] : meetings.filter { $0.participants.contains { personKey($0) == wanted } }
        }
    }

    /// Said in place of an answer, from Home, when it takes in no meeting at all: there's nothing to
    /// give the model.
    var nothingToRead: String {
        switch self {
        case .everything: "There are no saved meetings to search yet."
        case .folder(let path): "There are no saved meetings in the “\(folderName(path))” folder. Choose All meetings to look through everything."
        case .person(let name): "There are no saved meetings that \(name.trimmed) took part in. Choose All meetings to look through everything."
        case .thisMeeting: thisMeetingClosed
        }
    }

    /// Said in place of an answer, from Home, when none of its meetings has the words searched for.
    var nothingFound: String {
        switch self {
        case .thisMeeting: thisMeetingClosed
        case .everything: "I couldn’t find a saved meeting that matches. Try adding a name, meeting title or topic."
        case .folder(let path):
            "I couldn’t find a meeting in the “\(folderName(path))” folder that matches. Try adding a name, meeting title or topic, or choose All meetings to look through everything."
        case .person(let name):
            "I couldn’t find a meeting that \(name.trimmed) took part in that matches. Try adding a meeting title or topic, or choose All meetings to look through everything."
        }
    }
}

private func folderName(_ path: String) -> String { (path as NSString).lastPathComponent }

/// This meeting chosen with none open. The app widens it to All meetings when you leave a meeting
/// (withoutOpenMeeting), so this is only said if a question gets past that.
private let thisMeetingClosed = "There’s no meeting open to ask about. Open one, or choose All meetings to look through everything."


/**
 * The people Ask's pop-up offers: those who took part in the most of `meetings`, the most first and
 * A–Z among equals, `limit` at most. For one meeting, that's its participants. A name is written as
 * it's first met. `me` is left out: nearly every meeting is yours.
 */
public func askPeople(_ meetings: [TreeNode], besides me: String, limit: Int = 12) -> [String] {
    var people: [String: (name: String, meetings: Int)] = [:]
    for meeting in meetings {
        // Once for a meeting, however often its meeting.json lists them.
        var seen: Set<String> = [personKey(me), ""]
        for name in meeting.participants where seen.insert(personKey(name)).inserted {
            people[personKey(name), default: (name.trimmed, 0)].meetings += 1
        }
    }
    return people.values
        .sorted { $0.meetings != $1.meetings ? $0.meetings > $1.meetings : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        .prefix(limit).map(\.name)
}

private func askSystem(_ config: Config) -> String {
    [
        "You answer \(config.myName)'s questions about their meetings, from the meetings written out below. Each one starts with a tag like [M1].",
        "Use only what the meetings say, and name who said or decided each thing. A transcript line belongs to the person named at its start, so check who is speaking before you say that someone said or agreed to something.",
        "After each point, cite where it comes from: the meeting's tag and the [mm:ss] time of the transcript line you rely on, like [M1 12:34], or the tag alone, like [M1], for something from \(config.todosEnabled ? "a summary, notes or to-dos" : "a summary or notes").",
        "If the meetings below don't answer the question, say so rather than guessing. Answer in concise Markdown.",
        config.jargonLine,
    ].filter { !$0.isEmpty }.joined(separator: " ")
}

private let routeTask = """
    Don't answer the question yet. First: can it be answered from the meeting above alone, or does it reach beyond it, to earlier meetings, other meetings, or how something has gone over time?
    Reply as JSON: {"beyond": true or false, "search": [...]}. "search" is up to four short phrases to look for in the other meetings (a name, a project or a topic, one to three words each), and [] when "beyond" is false.
    """

private let libraryRouteTask = """
    No meeting is open. Don't answer the question yet. Choose up to four short phrases to find relevant calls in the meeting library (names, meeting titles, projects or topics, one to three words each). Use the earlier conversation to resolve references in follow-up questions.
    Reply as JSON: {"beyond":true,"search":[...]}.
    """

/// The shape that comes back in. The model's server holds the reply to it.
let routeSchema = #"{"type":"object","properties":{"beyond":{"type":"boolean"},"search":{"type":"array","items":{"type":"string"}}},"required":["beyond","search"]}"#

struct AskRoute: Decodable, Equatable {
    var beyond: Bool
    var search: [String]
}

/// The most that a search of the other meetings adds, in tokens, and how many meetings it's spread over.
let otherMeetingsTokens = 6_000
private let otherMeetingsCount = 5

/**
 * Answers from the open meeting and, when needed, other meetings. Without an open meeting, searches
 * the library. `scope` narrows the other meetings to one folder's or one person's, or to none: the
 * open meeting is read all the same. `history` is what has been asked and answered so far. `meetings` is the
 * app's own, so what it keeps for search is there for each question. The Markdown answer links to
 * the meetings it cites (see citationLinks).
 */
public func ask(_ config: Config, meeting rel: String?, question: String, history: [AskExchange] = [], meetings: Meetings? = nil,
                scope: AskScope = .everything, now: Date = Date(), locale: Locale = .autoupdatingCurrent,
                onStep: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
    let meetings = meetings ?? Meetings(root: config.meetingsRoot)
    let files = try rel.map { try meetings.read($0) }
    let saved = meetings.tree().allMeetings.filter { $0.path != rel }
    if rel == nil, saved.isEmpty { return AskScope.everything.nothingToRead }
    // With a meeting open and nothing else in the scope, the question is answered from that meeting alone.
    let others = scope.narrowed(saved)
    if rel == nil, others.isEmpty { return scope.nothingToRead }
    let system = ChatMessage("system", askSystem(config))
    let think = config.llm.reasoning.ask
    // Last, after the meetings: the model keeps its reading of them for the next question.
    let tail = "\(historyBlock(history))Today is \(longDate(now)).\nQuestion: \(question)"
    let routing = rel == nil ? libraryRouteTask : routeTask
    let largest = largestContext(config.llm)
    let room = replyRoom(config.llm)
    let fixed = LocalModels.tokens(in: system.content + tail + routing) + room + 300
    let open = if let rel, let files {
        openMeetingText(config, rel, files, question: question, tokens: max(1_000, largest - fixed))
    } else { "" }
    let openTokens = LocalModels.tokens(in: open)
    // Room for what a search may add is asked for now, so the model isn't started again to fit it.
    let extra = others.isEmpty ? 0 : max(0, min(otherMeetingsTokens, largest - fixed - openTokens))

    return try await withModel(config.llm, tokens: openTokens + fixed + extra) { model, _ in
        onStep(rel == nil ? "Looking through your meetings" : "Reading this meeting")
        var found: [(path: String, text: String)] = []
        if extra >= 500 {
            let routePrompt = [open, tail, routing].filter { !$0.isEmpty }.joined(separator: "\n\n")
            do {
                let reply = try await model.complete([system, ChatMessage("user", routePrompt)], schema: routeSchema, think: think, maxTokens: 4_096)
                if let route = try? parseJsonObject(AskRoute.self, reply), rel == nil || route.beyond {
                    if rel != nil { onStep("Looking through your other meetings") }
                    found = otherMeetings(meetings, others: others, besides: rel, phrases: route.search, tokens: extra, todos: config.todosEnabled)
                }
            } catch {
                // With no open meeting there's nothing to fall back on if the search request fails. A
                // reply cut off for room is like one that can't be read: the question's own words are searched.
                if (rel == nil && !(error is ModelOutOfRoom)) || isCancellation(error) { throw error }
            }
            if rel == nil, found.isEmpty {
                found = otherMeetings(meetings, others: others, besides: nil, phrases: questionWords(question), tokens: extra, todos: config.todosEnabled)
            }
        }
        if rel == nil, found.isEmpty { return scope.nothingFound }
        onStep("Writing the answer")
        let prompt = ([open] + found.map(\.text) + [tail]).filter { !$0.isEmpty }.joined(separator: "\n\n")
        let answer = try await model.complete([system, ChatMessage("user", prompt)], think: think, maxTokens: room)
        let sources = [rel].compactMap { $0 } + found.map(\.path)
        return citationLinks(theyThem(answer, names: files?.meta.participants ?? []), sources: sources, hasOpenMeeting: rel != nil, now: now, locale: locale)
    }
}

/// Whether an error is a request that was stopped on purpose.
public func isCancellation(_ error: Error) -> Bool {
    error is CancellationError || (error as? URLError)?.code == .cancelled
}

// MARK: - What the model is given

/// "Thu, Oct 29, 2026": a date the model can't misread.
func longDate(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "EEE, MMM d, yyyy"
    return formatter.string(from: date)
}

func heading(_ tag: Int, _ rel: String, _ meta: MeetingMeta, note: String = "") -> String {
    var lines = ["[M\(tag)] \(titleOfMeeting(rel, meta))\(parseISO(meta.startedAt).map { " · \(longDate($0))" } ?? "")\(note)"]
    if let people = meta.participants, !people.isEmpty { lines.append("Participants: \(people.joined(separator: ", "))") }
    return lines.joined(separator: "\n")
}

func section(_ title: String, _ body: String) -> String? {
    body.trimmed.isEmpty ? nil : "\(title):\n\(body.trimmed)"
}

/// The meeting that's open: everything in it, or as much of the transcript as there's room for.
private func openMeetingText(_ config: Config, _ rel: String, _ files: MeetingFiles, question: String, tokens: Int) -> String {
    let before = [
        heading(1, rel, files.meta, note: " (the meeting \(config.myName) has open)"),
        // Your notes are given below as notes, once.
        section("Summary", withoutYourNotes(forReading(files.summary))),
        config.todosEnabled ? section("To-dos ([x] = done)", files.todo) : nil,
        section("\(config.myName)'s own notes", files.notes),
    ].compactMap { $0 }.joined(separator: "\n\n")
    let (transcript, whole) = transcriptFor(files.transcript, question: question, tokens: max(500, tokens - LocalModels.tokens(in: before) - 50))
    let title = whole ? "Transcript ([mm:ss] is the time into the call)"
        : "Transcript ([mm:ss] is the time into the call; the call is too long to give whole, so these are the parts nearest the question)"
    return [before, section(title, transcript)].compactMap { $0 }.joined(separator: "\n\n")
}

private let commonWords: Set<String> = ["about", "anyone", "been", "call", "could", "does", "earlier", "everything", "from", "have", "meeting", "meetings",
                                        "said", "should", "that", "their", "them", "there", "they", "this", "today", "were", "what", "when", "where",
                                        "which", "will", "with", "would", "your"]

/// The words of a question that are worth looking for.
func questionWords(_ question: String) -> [String] {
    foldedForSearch(question).split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 4 && !commonWords.contains($0) }
}

/**
 * A transcript as it's given to the model: whole when it fits in `tokens`. When it doesn't, the
 * paragraphs that share a word with the question, each with the one before and after it, in order;
 * or its start, when none do.
 */
func transcriptFor(_ transcript: String, question: String, tokens: Int) -> (text: String, whole: Bool) {
    if LocalModels.tokens(in: transcript) <= tokens { return (transcript.trimmed, true) }
    let paragraphs = transcript.components(separatedBy: "\n\n").filter { !$0.trimmed.isEmpty }
    let words = questionWords(question)
    var wanted = Set<Int>()
    for (i, paragraph) in paragraphs.enumerated() {
        let folded = foldedForSearch(paragraph)
        if words.contains(where: folded.contains) { wanted.formUnion([i - 1, i, i + 1]) }
    }
    var kept: [String] = []
    var used = 0
    for (i, paragraph) in paragraphs.enumerated() where wanted.isEmpty || wanted.contains(i) {
        used += LocalModels.tokens(in: paragraph) + 1
        if used > tokens, !kept.isEmpty { break }
        kept.append(paragraph)
    }
    return (kept.joined(separator: "\n\n"), false)
}

private func historyBlock(_ history: [AskExchange]) -> String {
    guard !history.isEmpty else { return "" }
    let recent = history.suffix(4).map { turn -> String in
        // Without the links: the meetings they pointed to may not be in front of the model now.
        let answer = turn.answer.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        return "Question: \(turn.question)\nAnswer: \(answer.prefix(1_500))"
    }
    return "Earlier in this conversation:\n\(recent.joined(separator: "\n\n"))\n\n"
}

/**
 * The other meetings a question reaches for: those with one of the phrases in them (every word of
 * it, anywhere in the meeting), and the ones in the same folder as the open meeting, which is where
 * a series lives. The ones that match the phrases' words best come first (matchScores), with the
 * same folder's counting for 30% more, then those the search found, then the newest. Each is given as its summary, its to-dos
 * (unless `todos` is false: they're turned off) and the transcript lines that match. The tags
 * start at [M2] if a meeting is open and at [M1] otherwise.
 */
func otherMeetings(_ meetings: Meetings, others: [TreeNode], besides rel: String?, phrases: [String], tokens: Int, todos: Bool = true) -> [(path: String, text: String)] {
    let phrases = phrases.map(\.trimmed).filter { !$0.isEmpty }.prefix(4)
    let folderOf = { (path: String) in (path as NSString).deletingLastPathComponent }
    let listed = others.map { (path: $0.path, label: "\($0.title ?? $0.name) \(folderOf($0.path))") }
    var matched: [String: [String]] = [:]
    for phrase in phrases {
        for hit in meetings.search(phrase, in: listed, todos: todos) { matched[hit.path, default: []].append(phrase) }
    }
    let folder = rel.map(folderOf) ?? ""
    let inFolder = { (path: String) in !folder.isEmpty && folderOf(path) == folder }
    let candidates = others.filter { matched[$0.path] != nil || inFolder($0.path) }
    guard !candidates.isEmpty else { return [] }
    var words: [String] = []
    for word in phrases.flatMap({ foldedForSearch($0).split(whereSeparator: \.isWhitespace).map(String.init) }) where !words.contains(word) {
        words.append(word)
    }
    // Scored against every meeting Ask may look through, so a word's rarity is the library's.
    var score = matchScores(meetings.wordCounts(words, in: listed, todos: todos))
    for node in candidates where inFolder(node.path) { score[node.path, default: 0] *= 1.3 }
    // On the same score, a meeting the search found comes before one that's only in the folder: a
    // word search finds inside another ("plan" in "explain") counts nothing here, so both can be 0.
    let order = { (node: TreeNode) in (score[node.path] ?? 0, matched[node.path] == nil ? 0 : 1, node.startedAt ?? .distantPast) }
    let ranked = candidates.sorted { order($0) > order($1) }.prefix(otherMeetingsCount)

    let each = tokens / ranked.count
    var found: [(path: String, text: String)] = []
    for node in ranked {
        guard let files = try? meetings.read(node.path) else { continue }
        let lines = files.transcript.components(separatedBy: "\n\n").filter { paragraph in
            let folded = foldedForSearch(paragraph)
            return (matched[node.path] ?? []).contains { phrase in
                foldedForSearch(phrase).split(whereSeparator: \.isWhitespace).allSatisfy { folded.contains($0) }
            }
        }.prefix(8).map { $0.trimmed.prefix(utf8: 700) }
        let transcript: String?
        if rel == nil, lines.isEmpty {
            // A match on the title or participants alone can still have the answer in the transcript.
            let excerpt = transcriptFor(files.transcript, question: phrases.joined(separator: " "), tokens: min(600, each / 2))
            transcript = section("Transcript excerpt ([mm:ss] is the time into that call)", excerpt.text)
        } else {
            transcript = section("Transcript lines that match the search ([mm:ss] is the time into that call)", lines.joined(separator: "\n\n"))
        }
        let text = [
            heading(found.count + (rel == nil ? 1 : 2), node.path, files.meta),
            // As before summaries carried your notes: the other meetings' notes aren't given.
            section("Summary", withoutYourNotes(forReading(files.summary))) ?? "Summary: none was written.",
            todos ? section("To-dos ([x] = done)", files.todo) : nil,
            transcript,
        ].compactMap { $0 }.joined(separator: "\n\n")
        // Cut to its share of the room, which is counted in bytes.
        found.append((node.path, text.prefix(utf8: LocalModels.bytes(forTokens: each))))
    }
    return found
}

/**
 * How well each meeting matches a search's words, by BM25: a word counts for more the fewer
 * meetings have it, each further time a meeting says it counts for less than the last, and a long
 * meeting needs to say it more often than a short one. `counts` has, for each meeting, how many
 * times it has each word and how long it is (Meetings.wordCounts). Every meeting in it is scored,
 * those with none of the words as 0.
 */
func matchScores(_ counts: [String: (counts: [Int], length: Int)]) -> [String: Double] {
    guard !counts.isEmpty else { return [:] }
    let meetings = Double(counts.count)
    let averageLength = max(1, counts.values.reduce(0.0) { $0 + Double($1.length) } / meetings)
    let wordCount = counts.values.map(\.counts.count).max() ?? 0
    let rarity = (0..<wordCount).map { i in
        let having = Double(counts.values.filter { i < $0.counts.count && $0.counts[i] > 0 }.count)
        return log(1 + (meetings - having + 0.5) / (having + 0.5))
    }
    // BM25's usual settings: how soon saying a word again stops adding much, and how much length counts.
    let saturation = 1.2, lengthWeight = 0.75
    return counts.mapValues { meeting in
        let length = 1 - lengthWeight + lengthWeight * Double(meeting.length) / averageLength
        return zip(meeting.counts, rarity).reduce(0.0) { total, word in
            let times = Double(word.0)
            return total + word.1 * times * (saturation + 1) / (times + saturation * length)
        }
    }
}

// MARK: - Links in the answer

private let hrefCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/")

/**
 * The model cites a meeting by its tag: "[M2]", or "[M2 12:34]" for a line of its transcript. Here
 * each becomes a Markdown link the app opens: to the meeting (its target is the meeting folder's
 * path, percent-encoded), and with a time, to that moment in its transcript ("#12:34" on the end).
 * `sources` are the meetings' paths in tag order. If a meeting is open, it's first and its times
 * are shown as the time alone. A tag for a meeting that wasn't given is left as the model wrote it.
 */
func citationLinks(_ answer: String, sources: [String], hasOpenMeeting: Bool = true, now: Date = Date(),
                   locale: Locale = .autoupdatingCurrent) -> String {
    let time = try! NSRegularExpression(pattern: stampForm)
    func href(_ path: String) -> String { path.addingPercentEncoding(withAllowedCharacters: hrefCharacters) ?? path }
    func label(_ path: String) -> String {
        meetingLinkText(path, now: now, locale: locale) ?? ((path as NSString).lastPathComponent).replacingOccurrences(of: "]", with: "\\]")
    }
    func replacing(_ text: String, _ pattern: String, _ link: ([String?]) -> String?) -> String {
        let regex = try! NSRegularExpression(pattern: pattern)
        var out = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let replacement = link(groups(match, in: text)), let range = Range(match.range, in: out) else { continue }
            out.replaceSubrange(range, with: replacement)
        }
        return out
    }
    // "[M2]", "[M2 12:34]", "[M2, 12:34, 15:02]"; not one that's already a link's text.
    var out = replacing(answer, #"\[M(\d+)([^\]\[]*)\](?!\()"#) { g in
        guard let n = g[1].flatMap({ Int($0) }), n >= 1, n <= sources.count else { return nil }
        let path = sources[n - 1]
        let rest = g[2] ?? ""
        let times = time.matches(in: rest, range: NSRange(rest.startIndex..., in: rest)).compactMap { Range($0.range, in: rest).map { String(rest[$0]) } }
        if times.isEmpty { return "[\(label(path))](\(href(path)))" }
        return times.map { "[\(hasOpenMeeting && n == 1 ? $0 : "\(label(path)) · \($0)")](\(href(path))#\($0))" }.joined(separator: ", ")
    }
    // With only the open meeting in front of it, a bare "[12:34]" can only be a time in that one.
    if hasOpenMeeting, sources.count == 1 {
        out = replacing(out, "\\[(\(stampForm))\\](?!\\()") { g in g[1].map { "[\($0)](\(href(sources[0]))#\($0))" } }
    }
    return out
}
