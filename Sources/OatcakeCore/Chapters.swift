// A meeting's chapters: the topics the call covered, each with the time it starts. The model names
// them when the summary is written, and they're kept in the meeting's chapters.md, one to a line, so
// they're read without the model from then on. They're for finding your way around the transcript
// and the recording: search, Ask and the MCP server don't read them.

import Foundation

/// One topic of a call, and the line of the transcript it starts at.
public struct Chapter: Equatable, Hashable, Sendable {
    public var title: String
    /// The time into the call as the transcript writes it: "12:34", or "1:02:03" past an hour.
    public var stamp: String
    /// The same time in seconds.
    public var at: Double
}

/// The most chapters a meeting gets. More than this is a list of everything that was said.
let maxChapters = 12

/// A call shorter than this (ten minutes) gets no chapters: it's read through sooner than a list is.
let shortestCallWithChapters = 600.0

/// The most characters of a chapter's title that are kept.
let longestChapterTitle = 80

private let chapterFormat = try! NSRegularExpression(pattern: #"^\s*[-*]\s+\[(\#(stampForm))\]\s+(.*)$"#)

/// chapters.md as chapters: "- [12:34] Pricing", one to a line, in the file's order. The file can be
/// edited by hand, so a line that isn't a chapter is passed over.
public func parseChapters(_ markdown: String) -> [Chapter] {
    markdown.components(separatedBy: "\n").compactMap { line in
        guard let found = firstMatch(chapterFormat, line), let stamp = found[1], let title = found[2]?.trimmed, !title.isEmpty else { return nil }
        return Chapter(title: title, stamp: padStamp(stamp), at: seconds(stamp))
    }
}

/// Chapters as chapters.md has them.
func chaptersMarkdown(_ chapters: [Chapter]) -> String {
    chapters.map { "- [\($0.stamp)] \($0.title)\n" }.joined()
}

/// Whether a transcript is one to ask for chapters of: it has times (an import may have none), and
/// its last line starts ten minutes in or later.
func hasRoomForChapters(_ lines: [TranscriptLine]) -> Bool {
    (lines.map(\.at).max() ?? 0) >= shortestCallWithChapters
}

/// What the model is asked for a call's chapters, after it has been given the transcript. The app
/// reads the reply back, so this isn't for changing in Settings. `limit` is the most to name for
/// this transcript: a call done in parts shares the meeting's twelve between them.
func chaptersTask(atMost limit: Int) -> String {
    """
    List the main topics of this meeting in the order they came up, so that someone can find each one later. A topic is a part of the conversation that runs for a few minutes or more, not a single point made in it. Name at most \(limit), and fewer when the conversation kept to a few subjects.
    For each: title (two to six words naming the topic, not a sentence), at (the [mm:ss] time of the transcript line where the topic starts).
    Reply as JSON: {"chapters": [{"title": ..., "at": ...}]}.
    """
}

/// The shape the chapters come back in. The title is before the time, as a to-do's task is before
/// its time: the model fills the fields in this order, and with the time first it walks the call
/// minute by minute instead of naming its topics.
let chaptersSchema = #"{"type":"object","properties":{"chapters":{"type":"array","items":{"type":"object","properties":{"title":{"type":"string"},"at":{"type":"string"}},"required":["title","at"]}}},"required":["chapters"]}"#

/// A topic as the model named it. Nothing about it has been checked yet.
struct ChapterTopic: Decodable, Equatable {
    var title: String?
    var at: String?
}

/// The topics in the model's JSON, or nil when the reply isn't that JSON at all.
func chapterTopics(_ reply: String) -> [ChapterTopic]? {
    struct Reply: Decodable { var chapters: [ChapterTopic] }
    return (try? parseJsonObject(Reply.self, reply))?.chapters
}

/// A topic's title as one short line of plain text, or nil when there's nothing to it.
private func chapterTitle(_ said: String?) -> String? {
    guard let said else { return nil }
    // One line, whatever the model put in it: chapters.md has a chapter to a line.
    let line = plainLine(said.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression))
    guard !line.isEmpty, !wordsForNothing.contains(line.lowercased()) else { return nil }
    return line.count > longestChapterTitle ? String(line.prefix(longestChapterTitle - 1)).trimmed + "…" : line
}

/**
 * The chapters to keep from the topics the model named, checked against the transcript they're
 * about. What the model sends is text from a stranger: a time is kept only as the time of a line
 * that's in the transcript (the line a click on that time goes to: the last one starting at or
 * before it), a topic with no such line or no title is dropped, and so is a second topic at a line
 * that has one. They come back in the order of their times, twelve at most, and none at all for a
 * call under ten minutes or a transcript without times.
 */
func chapters(_ topics: [ChapterTopic], in transcript: String) -> [Chapter] {
    let lines = parseTranscript(transcript)
    guard hasRoomForChapters(lines) else { return [] }
    var found: [Chapter] = []
    for topic in topics {
        guard let title = chapterTitle(topic.title),
              let said = topic.at?.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
              said.range(of: "^\(stampForm)$", options: .regularExpression) != nil,
              let line = lines.last(where: { $0.at <= seconds(said) }) else { continue }
        found.append(Chapter(title: title, stamp: line.stamp, at: line.at))
    }
    // In the order of their times, and as the model gave them where two share one.
    let ordered = found.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
    var taken = Set<Double>()
    return Array(ordered.filter { taken.insert($0.at).inserted }.prefix(maxChapters))
}

/// Asks the model for the topics of the transcript that `messages` end with. A request that fails,
/// or a reply that isn't the JSON asked for, is no topics: the summary this is asked alongside is
/// never held up or lost for its chapters' sake.
func askForChapters(_ model: LocalChat, _ messages: [ChatMessage], think: Bool, room: Int) async -> [ChapterTopic] {
    guard let reply = try? await model.complete(messages, schema: chaptersSchema, think: think, maxTokens: room) else { return [] }
    return chapterTopics(reply) ?? []
}

/// Puts a summary's chapters in the meeting's chapters.md, in place of any there. With none (a
/// short call, or a reply that couldn't be read) the file is left as it is. The summary is written
/// by now, and a chapters.md that can't be written doesn't make that a failure.
func writeChapters(_ chapters: [Chapter], meetings: Meetings, meeting rel: String) {
    guard !chapters.isEmpty else { return }
    try? meetings.write(rel, .chapters, chaptersMarkdown(chapters))
}
