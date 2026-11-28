import Foundation
@testable import OatcakeCore
import Testing

@Suite struct ChaptersTests {
    /// A call of twenty minutes, in five paragraphs.
    static let transcript = """
        **[00:05] John Doe:** Morning. Shall we start with pricing?

        **[04:10] Jane Doe:** I will send the new price list on Friday.

        **[09:58] John Doe:** On to hiring.

        **[12:30] Jane Doe:** Two offers are out.

        **[20:05] John Doe:** Last thing, the offsite.

        """

    static func topics(_ pairs: [(String?, String?)]) -> [ChapterTopic] { pairs.map { ChapterTopic(title: $0.0, at: $0.1) } }

    /// chapters.md is a chapter to a line. It's read as it was written, and as someone might write it by hand.
    @Test func chaptersFile() throws {
        let chapters = [Chapter(title: "Pricing", stamp: "00:05", at: 5), Chapter(title: "The offsite", stamp: "1:02:03", at: 3723)]
        let written = chaptersMarkdown(chapters)
        #expect(written == "- [00:05] Pricing\n- [1:02:03] The offsite\n")
        #expect(parseChapters(written) == chapters)
        #expect(chaptersMarkdown([]) == "" && parseChapters("") == [])
        // By hand: a star for the dash, a time without its leading zero, lines that aren't chapters.
        let typed = "# Chapters\n\n* [0:20]   Hiring plan \n- [12:34]\n- No time here\n- [ ] A to-do\n  - [12:34] Pricing — and discounts\n"
        #expect(parseChapters(typed) == [Chapter(title: "Hiring plan", stamp: "00:20", at: 20), Chapter(title: "Pricing — and discounts", stamp: "12:34", at: 754)])

        // In the meeting's folder, written and read as its other files are.
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .transcript, Self.transcript)
        let store = Meetings(root: meetings.root)
        #expect(try store.read(rel).chapters == "")
        writeChapters([], meetings: store, meeting: rel)
        #expect(!FileManager.default.fileExists(atPath: meetings.root.appendingPathComponent(rel + "/chapters.md").path))
        writeChapters([Chapter(title: "Zeppelins", stamp: "09:58", at: 598)], meetings: store, meeting: rel)
        #expect(try store.read(rel).chapters == "- [09:58] Zeppelins\n")
        // None to write leaves the ones there.
        writeChapters([], meetings: store, meeting: rel)
        #expect(parseChapters(try store.read(rel).chapters).map(\.title) == ["Zeppelins"])
        // Search looks in the summary, to-dos, notes and transcript, not here.
        #expect(store.search("zeppelins", in: [(rel, "Weekly sync")]).isEmpty && store.search("hiring", in: [(rel, "Weekly sync")]).count == 1)

        // A chapters.md that's a link out of the Meetings folder counts as not there, and writing replaces the link.
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-chapters-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: outside) }
        try "- [00:05] From outside\n".write(to: outside, atomically: true, encoding: .utf8)
        let file = meetings.root.appendingPathComponent(rel + "/chapters.md")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: outside)
        #expect(try store.read(rel).chapters == "")
        writeChapters([Chapter(title: "Pricing", stamp: "00:05", at: 5)], meetings: store, meeting: rel)
        #expect(try store.read(rel).chapters == "- [00:05] Pricing\n" && readText(outside) == "- [00:05] From outside\n")
    }

    /// What the model names is checked against the transcript before any of it is kept.
    @Test func topicsAreCheckedAgainstTheTranscript() {
        let kept = { (pairs: [(String?, String?)]) in chapters(Self.topics(pairs), in: Self.transcript) }
        // A time is the time of a line in the transcript: its own, or the line it falls in.
        #expect(kept([("Pricing", "[00:05]"), ("Hiring", "10:15"), ("The offsite", "0:20:05")]) == [
            Chapter(title: "Pricing", stamp: "00:05", at: 5), Chapter(title: "Hiring", stamp: "09:58", at: 598), Chapter(title: "The offsite", stamp: "20:05", at: 1205),
        ])
        // Past the end, it's the last line's. Before the first line there's no line for it, and it goes.
        #expect(kept([("Hello", "00:00"), ("Pricing", "00:05"), ("Goodbyes", "59:00")]).map(\.stamp) == ["00:05", "20:05"])
        // In the order of their times, whatever order they came in.
        #expect(kept([("The offsite", "20:05"), ("Pricing", "00:05"), ("Hiring", "09:58")]).map(\.title) == ["Pricing", "Hiring", "The offsite"])
        // One chapter to a line: the first named there stays.
        #expect(kept([("Pricing", "00:05"), ("Hiring", "09:58"), ("Recruitment", "10:40"), ("Price list", "00:30")]).map(\.title) == ["Pricing", "Hiring"])
        // Not a time, or no title: dropped, and the rest kept.
        #expect(kept([("Pricing", "soon"), ("Hiring", nil), ("Offers", "about 12:30"), ("", "04:10"), (nil, "04:10"), (" N/A ", "04:10"), ("The offsite", "20:05")]).map(\.title) == ["The offsite"])
        // A title is one short line of plain text.
        #expect(kept([("  **Pricing**\n and  discounts ", "00:05"), ("## Hiring [09:58]", "09:58")]).map(\.title) == ["Pricing and discounts", "Hiring"])
        let long = kept([(String(repeating: "word ", count: 40), "00:05")])[0].title
        #expect(long.count == longestChapterTitle && long.hasSuffix("word…"))

        // Twelve at most, from the start of the call.
        let turns = (0..<20).map { "**[\(clock(Double($0) * 60))] Jane Doe:** Next." }.joined(separator: "\n\n") + "\n"
        let many = chapters((0..<20).map { ChapterTopic(title: "Topic \($0 + 1)", at: clock(Double($0) * 60)) }, in: turns)
        #expect(many.count == maxChapters && many.first?.title == "Topic 1" && many.last?.title == "Topic 12")

        // None for a call under ten minutes, or a transcript without times (an import).
        let short = "**[00:05] John Doe:** Morning.\n\n**[09:59] Jane Doe:** That’s all.\n"
        #expect(chapters(Self.topics([("Pricing", "00:05")]), in: short) == [])
        #expect(chapters(Self.topics([("Pricing", "00:05")]), in: short.replacingOccurrences(of: "09:59", with: "10:00")).count == 1)
        #expect(chapters(Self.topics([("Pricing", "00:05")]), in: "Morning. Shall we start with pricing?\n\nI will send the price list.\n") == [])
        #expect(hasRoomForChapters(parseTranscript(Self.transcript)) && !hasRoomForChapters(parseTranscript(short)) && !hasRoomForChapters([]))
    }

    /// The reply is the JSON asked for, or it's no chapters. The title comes before the time in what's asked.
    @Test func chaptersReply() throws {
        #expect(chapterTopics(#"Here you go: {"chapters":[{"title":"Pricing","at":"[00:05]"},{"title":"Hiring","at":null}]}"#) == Self.topics([("Pricing", "[00:05]"), ("Hiring", nil)]))
        #expect(chapterTopics(#"{"chapters":[]}"#) == [])
        #expect(chapterTopics("Sure! The call covered pricing and hiring.") == nil && chapterTopics(#"{"todos":[]}"#) == nil && chapterTopics(#"{"chapters":[{"title":"Pri"#) == nil)
        #expect((try JSONSerialization.jsonObject(with: Data(chaptersSchema.utf8))) is [String: Any])
        let title = try #require(chaptersSchema.range(of: #""title""#)), at = try #require(chaptersSchema.range(of: #""at""#))
        #expect(title.lowerBound < at.lowerBound)
        #expect(chaptersTask(atMost: 6).contains("at most 6") && chaptersTask(atMost: 6).contains(#"{"chapters": [{"title": ..., "at": ...}]}"#))
    }

    /// Answers as a model would: the summary, then the to-dos and the chapters as JSON.
    static func reply(_ request: StandIn.Request, chapters: String) -> String {
        if request.json["response_format"] == nil { return "## Pricing\n- Jane Doe will send the new price list on Friday.\n" }
        return request.messages.user.contains(#"{"chapters":"#) ? chapters
            : #"{"todos":[{"task":"send the new price list","owner":"Jane Doe","due":"Friday","at":"[04:10]"}]}"#
    }

    /// Writing a summary asks a third thing of the same transcript, and puts the answer in chapters.md.
    /// Regenerate Summary asks again; Regenerate To-dos doesn't.
    @Test func summaryWritesChapters() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .transcript, Self.transcript, meta: #"{"title":"Weekly sync","participants":["John Doe","Jane Doe"]}"#)
        let named = Locked(#"{"chapters":[{"title":"The offsite","at":"20:05"},{"title":"Pricing","at":"[00:05]"},{"title":"Hiring","at":"10:15"}]}"#)
        let server = try await StandIn.model { Self.reply($0, chapters: named.value) }
        var config = server.config
        config.outputDir = meetings.root.path
        config.llm.own.reasoningControl = .ollama
        let store = Meetings(root: meetings.root)

        try await writeSummary(config, meeting: rel)
        var files = try store.read(rel)
        #expect(files.summary == "## Pricing\n- Jane Doe will send the new price list on Friday.\n")
        #expect(files.todo == "- [ ] Send the new price list — Jane Doe — due Friday — [04:10]\n")
        #expect(files.chapters == "- [00:05] Pricing\n- [09:58] Hiring\n- [20:05] The offsite\n")
        // The third request: after the same transcript as the other two, held to the chapters' shape
        // as it's written (the title first), with the to-dos' reasoning switch.
        #expect(server.requests.count == 3)
        let asked = server.requests[2]
        let shared = try #require(server.requests[0].messages.user.range(of: "Last thing, the offsite.\n\n")).upperBound
        #expect(asked.messages.user.hasPrefix(server.requests[0].messages.user[..<shared]) && asked.messages.system == server.requests[0].messages.system)
        #expect(asked.messages.user.hasSuffix(chaptersTask(atMost: maxChapters)))
        #expect(String(decoding: asked.body, as: UTF8.self).contains(chaptersSchema))
        #expect(server.requests.map { $0.json["reasoning_effort"] as? String } == ["medium", "none", "none"])

        // Regenerate To-dos leaves the chapters alone, and asks nothing about them.
        let todos = try await draftSummary(config, meeting: rel, only: .todos)
        #expect(server.requests.count == 4 && todos.chapters.isEmpty)
        try writeRegenerated(.todos, todos, config: config, meeting: rel, previous: files.todo)
        #expect(try store.read(rel).chapters == files.chapters)

        // Regenerate Summary asks for both again, with the switches as they are now, and the new chapters replace the old.
        named.value = #"{"chapters":[{"title":"Prices","at":"00:05"},{"title":"Offsite plans","at":"20:05"}]}"#
        config.llm.reasoning.todos = true
        config.llm.reasoning.summary = false
        let again = try await draftSummary(config, meeting: rel, only: .summary)
        #expect(server.requests.count == 6 && server.requests[4...].map { $0.json["reasoning_effort"] as? String } == ["none", "medium"])
        #expect(again.chapters.map(\.title) == ["Prices", "Offsite plans"])
        try writeRegenerated(.summary, again, config: config, meeting: rel, previous: files.summary)
        files = try store.read(rel)
        #expect(files.chapters == "- [00:05] Prices\n- [20:05] Offsite plans\n" && files.todo.hasPrefix("- [ ] Send the new price list"))

        // With to-dos turned off, the summary still comes with its chapters.
        config.todosEnabled = false
        let without = try await draftSummary(config, meeting: rel)
        #expect(server.requests.count == 8 && without.todo.isEmpty && without.chapters.count == 2)

        // A short call isn't asked about: two requests, as before there were chapters.
        let brief = "Team/2026-11-10 1000 Catch-up"
        try meetings.write(brief, .transcript, "**[00:05] John Doe:** Morning.\n\n**[04:10] Jane Doe:** I will send the new price list on Friday.\n")
        config.todosEnabled = true
        try await writeSummary(config, meeting: brief)
        #expect(server.requests.count == 10 && server.requests[8...].allSatisfy { !$0.messages.user.contains("chapters") })
        #expect(!FileManager.default.fileExists(atPath: meetings.root.appendingPathComponent(brief + "/chapters.md").path))
    }

    /// A call too long to take in at once is asked about part by part: the parts share the meeting's
    /// twelve chapters between them, and each part's are checked against the whole transcript.
    @Test func longCallSharesItsChapters() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "2026-11-09 1000 Planning"
        let turns = (0..<200).map { "**[\(clock(Double($0) * 30))] Jane Doe:** " + String(repeating: "We went through the plan for the quarter in detail. ", count: 12) }
        try meetings.write(rel, .transcript, turns.joined(separator: "\n\n") + "\n", meta: #"{"title":"Planning","participants":["Jane Doe"]}"#)
        let server = try await StandIn.model { request in
            let user = request.messages.user
            if request.json["response_format"] == nil { return "## Plan\n- Agreed.\n" }
            guard user.contains(#"{"chapters":"#) else { return #"{"todos":[]}"# }
            return user.contains("part 1 of 2") ? #"{"chapters":[{"title":"This quarter","at":"00:30"}]}"# : #"{"chapters":[{"title":"Next quarter","at":"1:30:10"}]}"#
        }
        var config = server.config
        config.outputDir = meetings.root.path
        let draft = try await draftSummary(config, meeting: rel)
        let asked = server.requests.map(\.messages.user).filter { $0.contains(#"{"chapters":"#) }
        #expect(asked.count == 2 && asked.allSatisfy { $0.hasSuffix(chaptersTask(atMost: 6)) })
        #expect(draft.chapters == [Chapter(title: "This quarter", stamp: "00:30", at: 30), Chapter(title: "Next quarter", stamp: "1:30:00", at: 5400)])
    }

    /// The summary and its to-dos are written whatever becomes of the chapters: a request for them
    /// that fails, or a reply that can't be read, only means the meeting has none.
    @Test func summarySurvivesFailedChapters() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .transcript, Self.transcript, meta: #"{"title":"Weekly sync","participants":["John Doe","Jane Doe"]}"#)
        let store = Meetings(root: meetings.root)
        let chaptersFile = meetings.root.appendingPathComponent(rel + "/chapters.md")
        let summary = "## Pricing\n- Jane Doe will send the new price list on Friday.\n"
        let todo = "- [ ] Send the new price list — Jane Doe — due Friday — [04:10]\n"

        // The server fails the chapters request outright.
        let failing = try await StandIn { request in
            request.messages.user.contains(#"{"chapters":"#) ? StandIn.Response(status: 500, body: Data("out of memory".utf8)) : .chat(Self.reply(request, chapters: ""))
        }
        var config = failing.config
        config.outputDir = meetings.root.path
        try await writeSummary(config, meeting: rel)
        var files = try store.read(rel)
        #expect(failing.requests.count == 3 && files.summary == summary && files.todo == todo)
        #expect(files.chapters == "" && !FileManager.default.fileExists(atPath: chaptersFile.path))

        // Replies that aren't the chapters asked for: prose, other JSON, topics with nothing usable in them.
        for unread in ["Sure! The call covered pricing and hiring.", #"{"todos":[]}"#, #"{"chapters":[{"title":"","at":"00:05"},{"title":"Pricing","at":"later"}]}"#] {
            try FileManager.default.removeItem(at: meetings.root.appendingPathComponent(rel + "/summary.md"))
            try FileManager.default.removeItem(at: meetings.root.appendingPathComponent(rel + "/todo.md"))
            let loose = try await StandIn.model { Self.reply($0, chapters: unread) }
            config.llm = loose.config.llm
            let draft = try await draftSummary(config, meeting: rel)
            #expect(draft == SummaryDraft(summary: summary, todo: todo))
            try writeSummary(draft, config: config, meeting: rel)
            files = try store.read(rel)
            #expect(files.summary == summary && files.todo == todo && !FileManager.default.fileExists(atPath: chaptersFile.path))
        }

        // Regenerate Summary when the chapters can't be had: the new summary is written, and the
        // chapters the meeting already has stay.
        try store.write(rel, .chapters, "- [00:05] Pricing\n")
        config.llm = failing.config.llm
        let again = try await draftSummary(config, meeting: rel, only: .summary)
        try store.write(rel, .summary, "## Old\n")
        try writeRegenerated(.summary, again, config: config, meeting: rel, previous: "## Old\n")
        files = try store.read(rel)
        #expect(files.summary == summary && files.todo == todo && files.chapters == "- [00:05] Pricing\n")
    }
}
