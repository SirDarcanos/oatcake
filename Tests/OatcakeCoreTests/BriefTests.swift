import AVFoundation
import CryptoKit
import Foundation
import Network
@testable import OatcakeCore
import Testing

@Suite struct BriefTests {
    /// When the brief is asked for, and where: a link to a meeting writes its date for the region.
    let november = gregorian.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12))!
    let american = Locale(identifier: "en_US")

    private func sync(_ day: String) -> String { "Team/2026-\(day) 1000 Weekly sync" }
    private func meta(_ title: String, _ day: String, participants: String = "", series: String? = nil) -> String {
        let people = participants.isEmpty ? "" : #","participants":[\#(participants)]"#
        return #"{"title":"\#(title)","startedAt":"2026-\#(day)T10:00:00.000Z"\#(people)\#(series.map { #","series":"\#($0)""# } ?? "")}"#
    }

    /// A call's earlier meetings are the ones with its title, newest first, wherever they're kept,
    /// and a brief is written from the latest three of them that have a summary. The folder the
    /// call goes in doesn't bring in the other meetings there.
    @Test func whichMeetings() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        for day in ["10-19", "10-26", "11-02", "11-09"] {
            try meetings.write(sync(day), .summary, "## Offsite\n- Planned on \(day).\n", meta: meta("Weekly sync", day))
        }
        // The latest hasn't been summarised yet. Team holds other series too, in it and in a folder inside it.
        try meetings.write(sync("11-16"), .transcript, "**[00:00] Jane Doe:** Morning.\n", meta: meta("Weekly sync", "11-16"))
        try meetings.write("Team/2026-11-12 1000 Planning", .summary, "- Plans made.\n", meta: meta("Planning", "11-12"))
        try meetings.write("Team/Hiring/2026-11-17 1000 Interviews", .summary, "- Two offers made.\n", meta: meta("Interviews", "11-17"))
        try meetings.write("2026-11-10 1400 Budget review", .summary, "- Budget agreed.\n", meta: meta("Budget review", "11-10"))
        try meetings.write("Design/2026-11-03 1400 Budget review", .summary, "- Budget drafted.\n", meta: meta("Budget: review!", "11-03"))
        let lib = Meetings(root: meetings.root)
        let tree = lib.tree()

        let team = earlierMeetings(in: tree, title: "Weekly sync", series: nil).map(\.path)
        #expect(team == ["11-16", "11-09", "11-02", "10-26", "10-19"].map(sync))
        #expect(briefSources(lib, earlier: team) == ["11-09", "11-02", "10-26"].map(sync))
        // Compared as loosely as folder names are, and wherever they are.
        let budget = ["2026-11-10 1400 Budget review", "Design/2026-11-03 1400 Budget review"]
        #expect(earlierMeetings(in: tree, title: "budget-review", series: nil).map(\.path) == budget)
        #expect(earlierMeetings(in: tree, title: "Standup", series: nil).isEmpty && earlierMeetings(in: tree, title: "!?", series: nil).isEmpty)
        // A call with no title of its own (no event, no title typed, no folder) has none.
        #expect(earlierMeetings(in: tree, title: "", series: nil).isEmpty)

        // No further back than the latest eight: a summary older than that isn't a brief for the next call.
        for day in 10...17 { try meetings.write("Old/2026-09-\(day) 1000 Standup", .transcript, "**[00:00] John Doe:** Hello.\n") }
        try meetings.write("Old/2026-09-09 1000 Standup", .summary, "- Agreed long ago.\n")
        let old = earlierMeetings(in: lib.tree(), title: "Standup", series: nil).map(\.path)
        #expect(old.count == 9 && old.last == "Old/2026-09-09 1000 Standup" && briefSources(lib, earlier: old).isEmpty)
    }

    /// A call from a recurring calendar event is briefed from its own series: the meetings recorded
    /// from that event, whatever they're called and wherever they're kept, and never another's,
    /// though it has the same title ("1:1") or shares a folder. A meeting that doesn't say which
    /// series it was (saved before series were kept, or imported) goes by its title, or by being in
    /// the folder named like the call.
    @Test func onlyTheCallsOwnSeries() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let jane = "series-jane-doe", john = "series-john-smith"
        try meetings.write("1-1s/2026-11-09 1000 1-1", .summary, "- Jane Doe's latest.\n", meta: meta("1:1", "11-09", series: jane))
        try meetings.write("1-1s/2026-11-04 1000 1-1", .summary, "- John Smith's.\n", meta: meta("1:1", "11-04", series: john))
        try meetings.write("1-1s/2026-11-02 1000 1-1", .summary, "- Jane Doe's first.\n", meta: meta("1:1", "11-02", series: jane))
        // Called something else then, and kept somewhere else.
        try meetings.write("Archive/2026-10-26 1000 Jane and John", .summary, "- Before the rename.\n", meta: meta("Jane and John", "10-26", series: jane))
        // From before series were kept: it has the title, so it's either's.
        try meetings.write("1-1s/2026-10-19 1000 1-1", .summary, "- Whose?\n", meta: meta("1:1", "10-19"))
        // The same folder, another series.
        try meetings.write("1-1s/2026-11-10 1000 Planning", .summary, "- Plans made.\n", meta: meta("Planning", "11-10"))
        let tree = Meetings(root: meetings.root).tree()
        let paths = { (title: String, series: String?) in earlierMeetings(in: tree, title: title, series: series).map(\.path) }

        #expect(paths("1:1", jane) == ["1-1s/2026-11-09 1000 1-1", "1-1s/2026-11-02 1000 1-1", "Archive/2026-10-26 1000 Jane and John", "1-1s/2026-10-19 1000 1-1"])
        #expect(paths("1:1", john) == ["1-1s/2026-11-04 1000 1-1", "1-1s/2026-10-19 1000 1-1"])
        // A series with no meetings of its own yet: none of the others' with its title.
        #expect(paths("1:1", "series-joe-bloggs") == ["1-1s/2026-10-19 1000 1-1"])
        // A call with no series of its own (no calendar event, or a one-off) is known by its title alone.
        #expect(paths("1-1", nil) == ["1-1s/2026-11-09 1000 1-1", "1-1s/2026-11-04 1000 1-1", "1-1s/2026-11-02 1000 1-1", "1-1s/2026-10-19 1000 1-1"])
        #expect(paths("Jane and John", nil) == ["Archive/2026-10-26 1000 Jane and John"])
    }

    /// Google's "this and following events" (moving a weekly call to another time) splits a series:
    /// the later part's identifier is the first's with "_R" and when it starts from. It's still the
    /// same call, so its brief and folder carry on from the meetings recorded before the split.
    @Test func aSplitSeriesIsStillOne() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let before = "series-jane-doe@google.com", after = "series-jane-doe_R20261209T160000@google.com"
        try meetings.write("Jane Doe/2026-12-02 1000 1-1", .summary, "- Before the move.\n", meta: meta("1:1", "12-02", series: before))
        try meetings.write("Jane Doe/2026-12-16 1600 1-1", .summary, "- After it.\n", meta: meta("1:1", "12-16", series: after))
        try meetings.write("John Smith/2026-12-03 1000 1-1", .summary, "- Someone else's.\n", meta: meta("1:1", "12-03", series: "series-john-smith_R20261209T160000@google.com"))
        let tree = Meetings(root: meetings.root).tree()

        #expect(earlierMeetings(in: tree, title: "1:1", series: after).map(\.path) == ["Jane Doe/2026-12-16 1600 1-1", "Jane Doe/2026-12-02 1000 1-1"])
        #expect(earlierMeetings(in: tree, title: "1:1", series: before).map(\.path) == ["Jane Doe/2026-12-16 1600 1-1", "Jane Doe/2026-12-02 1000 1-1"])
        #expect(latestMeeting(titled: "1:1", series: "series-jane-doe_R20261223T090000@google.com", in: tree)?.path == "Jane Doe/2026-12-16 1600 1-1")
        // Only that ending is left out: an identifier that merely starts the same is another series.
        #expect(!sameSeries("series-jane-doe@google.com", "series-jane-doe-2@google.com"))
        #expect(!sameSeries(nil, before))
    }

    /// A folder named like the call is its series by that name: a meeting in it that doesn't say
    /// which series it was is the call's, whatever it's called. One that says it was another's isn't.
    @Test func theFolderNamedLikeTheCall() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let folder = "John & Jane 1-1"
        try meetings.write("\(folder)/2026-11-02 1000 1-1 with Jane", .summary, "- Older.\n", meta: meta("1-1 with Jane", "11-02"))
        try meetings.write("\(folder)/2026-11-09 1000 Catch-up", .summary, "- Recorded from the series.\n", meta: meta("Catch-up", "11-09", series: "series-jj"))
        try meetings.write("\(folder)/2026-11-10 1000 Interview", .summary, "- Someone else's call.\n", meta: meta("Interview", "11-10", series: "series-richard-roe"))
        try meetings.write("2026-11-03 1000 1-1 with Jane", .summary, "- Not in the folder.\n", meta: meta("1-1 with Jane", "11-03"))
        let tree = Meetings(root: meetings.root).tree()

        #expect(earlierMeetings(in: tree, title: "John & Jane 1:1", series: "series-jj").map(\.path)
                == ["\(folder)/2026-11-09 1000 Catch-up", "\(folder)/2026-11-02 1000 1-1 with Jane"])
        // A call with no event, left without a title in that folder, is saved under the folder's name.
        #expect(earlierMeetings(in: tree, title: folder, series: nil).map(\.path)
                == ["\(folder)/2026-11-10 1000 Interview", "\(folder)/2026-11-09 1000 Catch-up", "\(folder)/2026-11-02 1000 1-1 with Jane"])
    }

    /// A call with no event left untitled is saved in the folder chosen, under its name: that folder
    /// is the one named like it, not another of the same name somewhere else.
    @Test func theFolderChosenOfTwoWithOneName() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        try meetings.write("Clients/Hiring/2026-11-09 1000 Agency call", .summary, "- Theirs.\n", meta: meta("Agency call", "11-09"))
        try meetings.write("Team/Hiring/2026-11-02 1000 Panel", .summary, "- Ours.\n", meta: meta("Panel", "11-02"))
        try meetings.write("Team/Hiring/2026-11-04 1000 Hiring", .summary, "- Ours too.\n", meta: meta("Hiring", "11-04"))
        let tree = Meetings(root: meetings.root).tree()

        #expect(earlierMeetings(in: tree, title: "Hiring", series: nil, named: "Team/Hiring").map(\.path)
                == ["Team/Hiring/2026-11-04 1000 Hiring", "Team/Hiring/2026-11-02 1000 Panel"])
        #expect(earlierMeetings(in: tree, title: "Hiring", series: nil, named: "Clients/Hiring").map(\.path)
                == ["Clients/Hiring/2026-11-09 1000 Agency call", "Team/Hiring/2026-11-04 1000 Hiring"])
    }

    /// Coming back to Record a call opens on the folder its brief was written for, when that was
    /// chosen by hand, so the brief isn't thrown away for being another folder's.
    @Test func recordACallOpensOnItsBriefsFolder() {
        let there = { (folder: String) in folder != "Gone" }
        // No brief, or one written for the folder suggested: the suggestion.
        #expect(folderForRecording(suggested: "Team", brief: nil, exists: there) == "Team")
        #expect(folderForRecording(suggested: "Team", brief: ("Team", "Team"), exists: there) == "Team")
        // A brief written for a folder chosen instead of the one suggested: that folder again.
        #expect(folderForRecording(suggested: "Team", brief: ("Design", "Team"), exists: there) == "Design")
        // The screen suggests another folder now (Record here, somewhere else): that one stands.
        #expect(folderForRecording(suggested: "Hiring", brief: ("Design", "Team"), exists: there) == "Hiring")
        #expect(folderForRecording(suggested: "Hiring", brief: ("Team", "Team"), exists: there) == "Hiring")
        // The brief's folder has gone since.
        #expect(folderForRecording(suggested: "Team", brief: ("Gone", "Team"), exists: there) == "Team")
    }

    /// Record a call, and Home's brief for a call, start from the folder named like the call, or the
    /// one its series' latest meeting is in. Failing both, a recurring call gets a new folder and a
    /// one-off goes at the top level.
    @Test func whereACallGoes() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        try meetings.write(sync("11-09"), .summary, "- Agreed.\n", meta: meta("Weekly sync", "11-09"))
        try meetings.write("Clients/2026-11-10 1400 Partner check-in", .summary, "- Signed.\n", meta: meta("Partner check-in", "11-10"))
        try meetings.write("2026-11-10 1600 Budget review", .summary, "- Agreed.\n", meta: meta("Budget review", "11-10"))
        try meetings.write("Jane Doe/2026-11-02 1000 1-1", .summary, "- Agreed.\n", meta: meta("1:1", "11-02", series: "series-jane-doe"))
        try meetings.write("Jane Doe/2026-10-26 1000 Catch-up", .summary, "- Agreed.\n", meta: meta("Catch-up", "10-26", series: "series-jane-doe"))
        try meetings.write("John Smith/2026-11-04 1000 1-1", .summary, "- Agreed.\n", meta: meta("1:1", "11-04", series: "series-john-smith"))
        try meetings.write("2026-10-19 1000 1-1", .summary, "- Agreed.\n", meta: meta("1:1", "10-19"))
        let tree = Meetings(root: meetings.root).tree()
        // The folder named like it, case and punctuation aside.
        #expect(suggestedFolder(forCall: "TEAM!", recurring: false, in: tree) == .existing("Team"))
        // The folder its latest meeting of the same name is in, which may be the top level.
        #expect(suggestedFolder(forCall: "Weekly sync", recurring: true, in: tree) == .existing("Team"))
        #expect(suggestedFolder(forCall: "partner check-in", recurring: false, in: tree) == .existing("Clients"))
        #expect(suggestedFolder(forCall: "Budget review", recurring: true, in: tree) == .topLevel)
        // The latest of its series, whatever that was called, before a later one of the same title
        // from another series. A series with none yet passes over the others' and takes one that
        // doesn't say, and a call with no series of its own goes by its title alone.
        #expect(suggestedFolder(forCall: "1:1", recurring: true, series: "series-jane-doe", in: tree) == .existing("Jane Doe"))
        #expect(suggestedFolder(forCall: "Jane & John", recurring: true, series: "series-jane-doe", in: tree) == .existing("Jane Doe"))
        #expect(latestMeeting(titled: "1:1", series: "series-jane-doe", in: tree)?.path == "Jane Doe/2026-11-02 1000 1-1")
        #expect(suggestedFolder(forCall: "1:1", recurring: true, series: "series-joe-bloggs", in: tree) == .topLevel)
        #expect(suggestedFolder(forCall: "1:1", recurring: false, in: tree) == .existing("John Smith"))
        // Nothing like it yet: a new folder, named without the characters a folder can't have.
        #expect(suggestedFolder(forCall: "John & Jane 1:1", recurring: true, in: tree) == .new("John & Jane 1-1"))
        #expect(suggestedFolder(forCall: "Coffee", recurring: false, in: tree) == .topLevel)
        // The Meetings folder not read yet.
        #expect(suggestedFolder(forCall: "Team", recurring: true, in: nil) == .new("Team"))
        #expect(suggestedFolder(forCall: "Team", recurring: false, in: nil) == .topLevel)
    }

    /// Home shows a brief's two parts side by side, split at the headings the model writes them under.
    @Test func briefsTwoParts() {
        let link = "[Weekly sync · Nov 9](Team/2026-11-09%201000%20Weekly%20sync)"
        let brief = "## Agreed last time\n- The offsite is in March \(link).\n- The budget stays.\n\n## Still open\n- John Doe owes the deck \(link).\n"
        #expect(briefParts(brief) == BriefParts(agreed: "- The offsite is in March \(link).\n- The budget stays.", stillOpen: "- John Doe owes the deck \(link)."))
        // A heading of any level, in any case, with a colon after it, and the parts in either order.
        #expect(briefParts("### STILL OPEN:\n- Nothing noted.\n# Agreed last time\n- Done.") == BriefParts(agreed: "- Done.", stillOpen: "- Nothing noted."))
        // Any other heading stays in the part it's under.
        #expect(briefParts("## Agreed last time\n### Offsite\n- March.\n## Still open\nNothing noted.") == BriefParts(agreed: "### Offsite\n- March.", stillOpen: "Nothing noted."))
        // Not the brief that was asked for: it's shown whole.
        #expect(briefParts("## Agreed last time\n- The offsite is in March.") == nil)
        #expect(briefParts("Here's your brief.\n\n## Agreed last time\n- March.\n## Still open\n- The deck.") == nil)
        #expect(briefParts("- Agreed last time: March.\n- Still open: the deck.") == nil)
        #expect(briefParts("#Agreed last time\n- March.\n#Still open\n- The deck.") == nil)
        #expect(briefParts("") == nil)
    }

    /// The model is given each meeting's summary and to-dos under its tag and date, newest first, and
    /// nothing else of the meeting: not the summary's "Your notes" section, or its times in the call.
    /// Its tags come back as links, and its "she" as "they".
    @Test func brief() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let latest = sync("11-09"), before = sync("11-02")
        try meetings.write(latest, .summary, "## Offsite\n- The offsite is in March. [12:34]\n\n## Your notes\n\n- [03:00] Ask about the giraffe.\n",
                           meta: meta("Weekly sync", "11-09", participants: #""John Doe","Jane Doe""#))
        try meetings.write(latest, .todo, "- [x] Book the café — Jane Doe — [12:34]\n- [ ] Send the deck — John Doe — due Fri, Nov 13 — [14:02]\n")
        try meetings.write(latest, .transcript, "**[12:34] Jane Doe:** I will book the café, not the zebra house.\n")
        try meetings.write(latest, .notes, "- [03:00] Ask about the giraffe.\n")
        try meetings.write(before, .summary, "# Weekly sync\n- **Date:** 2 Nov\n\n## Budget\n- The budget wasn't settled.\n", meta: meta("Weekly sync", "11-02"))
        try meetings.write(before, .transcript, "**[03:10] Jane Doe:** The zebra budget is five thousand.\n")
        // Not summarised yet: passed over, and given no tag.
        try meetings.write(sync("11-16"), .transcript, "**[00:00] Jane Doe:** Zebra.\n", meta: meta("Weekly sync", "11-16"))

        let server = try await StandIn.model { _ in
            "## Agreed last time\n- Jane Doe said she would hold the offsite in March [M1].\n\n## Still open\n- John Doe owes the deck [M1], and the budget isn't settled [M2].\n- Nothing from [M3].\n"
        }
        var config = server.config
        config.outputDir = meetings.root.path
        config.jargon = ["Oatcake"]
        config.llm.own.reasoningControl = .llamaCpp
        let lib = Meetings(root: meetings.root)
        let earlier = earlierMeetings(in: lib.tree(), title: "Weekly sync", series: nil).map(\.path)
        let brief = try await callBrief(config, from: earlier, now: november, locale: american)
        let first = "[Weekly sync · Nov 9](Team/2026-11-09%201000%20Weekly%20sync)", second = "[Weekly sync · Nov 2](Team/2026-11-02%201000%20Weekly%20sync)"
        #expect(brief == "## Agreed last time\n- Jane Doe said they would hold the offsite in March \(first).\n\n## Still open\n- John Doe owes the deck \(first), and the budget isn't settled \(second).\n- Nothing from [M3].")

        try #require(server.requests.count == 1)
        let request = server.requests[0], asked = request.messages
        #expect(asked.system.contains("## Agreed last time") && asked.system.contains("## Still open") && asked.system.contains("[M1]"))
        #expect(asked.system.contains("to-dos that aren't done") && asked.system.contains("exactly as written here") && asked.system.contains("Oatcake"))
        #expect(asked.user.hasPrefix("[M1] Weekly sync · Mon, Nov 9, 2026\nParticipants: John Doe, Jane Doe\n\nSummary:\n## Offsite\n- The offsite is in March.\n\nTo-dos"))
        #expect(asked.user.contains("To-dos ([ ] = still open, [x] = done):\n- [x] Book the café — Jane Doe\n- [ ] Send the deck — John Doe — due Fri, Nov 13\n\n[M2] Weekly sync · Mon, Nov 2, 2026\n\nSummary:\n## Budget\n- The budget wasn't settled."))
        #expect(asked.user.hasSuffix("Today is Fri, Nov 20, 2026.\nWrite the brief."))
        // No transcript, none of your own notes, and no to-do's time in the call.
        #expect(!asked.user.contains("[M3]") && !asked.user.lowercased().contains("zebra") && !asked.user.contains("giraffe") && !asked.user.contains("12:34")
                && !asked.user.contains("Your notes"))
        // Ask's reasoning switch is the one it goes by.
        #expect((request.json["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool == true)
        config.llm.reasoning.ask = false
        _ = try await callBrief(config, from: earlier, meetings: lib)
        #expect((server.requests.last?.json["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool == false)
    }

    /// To-dos turned off: the brief isn't given them, or asked about them.
    @Test func briefWithoutTodos() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        try meetings.write(sync("11-09"), .summary, "- The offsite is in March.\n", meta: meta("Weekly sync", "11-09"))
        try meetings.write(sync("11-09"), .todo, "- [ ] Send the deck — John Doe\n")
        let server = try await StandIn.model { _ in "```markdown\n## Agreed last time\n- The offsite is in March [M1].\n```" }
        var config = server.config
        config.outputDir = meetings.root.path
        config.todosEnabled = false
        let brief = try await callBrief(config, from: [sync("11-09")], now: november, locale: american)
        // A code fence around the reply is dropped.
        #expect(brief == "## Agreed last time\n- The offsite is in March [Weekly sync · Nov 9](Team/2026-11-09%201000%20Weekly%20sync).")
        let asked = try #require(server.requests.first).messages
        #expect(asked.user.contains("- The offsite is in March.") && !asked.user.contains("To-dos") && !asked.user.contains("Send the deck"))
        #expect(!asked.system.lowercased().contains("to-do"))
    }

    /// With no earlier meeting, or none with a summary, the model isn't asked.
    @Test func nothingToWriteABriefFrom() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        try meetings.write(sync("11-09"), .transcript, "**[00:00] Jane Doe:** Morning.\n", meta: meta("Weekly sync", "11-09"))
        let server = try await StandIn.model { _ in "## Agreed last time\n- Nothing noted." }
        var config = server.config
        config.outputDir = meetings.root.path
        for earlier in [[], [sync("11-09")], ["Team/2026-11-02 1000 Gone"], ["../outside"]] {
            await #expect(throws: OatcakeError(noBriefSourcesMessage)) { try await callBrief(config, from: earlier) }
        }
        #expect(server.requests.isEmpty)
    }

    /// Long summaries are cut to an equal share of the room, so three of them still fit the model.
    @Test func briefStaysInTheModelsRoom() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let days = ["11-09", "11-02", "10-26"]
        for day in days {
            try meetings.write(sync(day), .summary, (0..<2_000).map { "- Point \($0) of \(day) was agreed.\n" }.joined(), meta: meta("Weekly sync", day))
        }
        let server = try await StandIn.model { _ in "## Agreed last time\n- Point 0 [M1]." }
        var config = server.config
        config.outputDir = meetings.root.path
        _ = try await callBrief(config, from: days.map(sync))
        let asked = try #require(server.requests.first).messages.user
        #expect(days.allSatisfy { asked.contains("- Point 0 of \($0) was agreed.") } && asked.contains("[M3] Weekly sync"))
        #expect(LocalModels.tokens(in: asked) <= 6_100)
    }
}
