import AVFoundation
import CryptoKit
import Foundation
import Network
@testable import OatcakeCore
import Testing

@Suite struct AskTests {
    /// When the questions are asked, and where: a link to a meeting writes its date for the region.
    let november = gregorian.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12))!
    let american = Locale(identifier: "en_US")
    let british = Locale(identifier: "en_GB")

    /// Ask: the open meeting whole, then (only when the model says the question reaches beyond it)
    /// what a search of the others finds. The model's tags become links to the meetings and times.
    @Test func ask() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let sync = "Team/2026-11-09 1000 Weekly sync", earlier = "Team/2026-11-02 1000 Weekly sync", review = "Design/2026-11-06 1400 Design review"
        try meetings.write(sync, .transcript, "**[00:00] John Doe:** Morning.\n\n**[12:34] Jane Doe:** I will book the café for the offsite.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"2026-11-09T10:00:00.000Z","participants":["John Doe","Jane Doe"]}"#)
        try meetings.write(sync, .todo, "- [x] Book the café — Jane Doe\n")
        var config = Config.defaults()
        config.outputDir = meetings.root.path

        // On its own: one request, and a bare time can only be in this meeting.
        let alone = try await StandIn.model { _ in "Jane Doe said she would book it [M1 12:34], which is done [M1]. See also [00:00]. A link: [x](https://example.com)." }
        config.llm = alone.config.llm
        let first = try await OatcakeCore.ask(config, meeting: sync, question: "Who is booking the café?", now: november, locale: american)
        let here = "Team/2026-11-09%201000%20Weekly%20sync"
        #expect(first == "Jane Doe said they would book it [12:34](\(here)#12:34), which is done [Weekly sync · Nov 9](\(here)). See also [00:00](\(here)#00:00). A link: [x](https://example.com).")
        #expect(alone.requests.count == 1 && alone.requests[0].leavesSampling)
        let only = alone.requests[0].messages
        #expect(only.system.contains("[M1 12:34]") && only.user.hasPrefix("[M1] Weekly sync · Mon, Nov 9, 2026 (the meeting "))
        #expect(only.user.contains("To-dos ([x] = done):\n- [x] Book the café — Jane Doe") && only.user.contains("**[12:34] Jane Doe:** I will book the café"))
        #expect(only.user.hasSuffix("Question: Who is booking the café?"))

        // With other meetings: the model is asked first whether the question reaches them.
        try meetings.write(earlier, .summary, "## Offsite\n- The offsite is in March.\n", meta: #"{"title":"Weekly sync","startedAt":"2026-11-02T10:00:00.000Z"}"#)
        try meetings.write(earlier, .transcript, "**[03:10] Jane Doe:** The offsite budget is five thousand.\n\n**[04:00] John Doe:** Fine.\n")
        try meetings.write(review, .summary, "## Colours\n- New tokens agreed.\n", meta: #"{"title":"Design review","startedAt":"2026-11-06T14:00:00.000Z"}"#)
        let stays = try await StandIn.model { $0.json["response_format"] != nil ? #"{"beyond":false,"search":[]}"# : "Jane Doe [M1 12:34]." }
        config.llm = stays.config.llm
        config.llm.reasoning.ask = false
        _ = try await OatcakeCore.ask(config, meeting: sync, question: "Who is booking the café?")
        #expect(stays.requests.count == 2 && !stays.requests[1].messages.user.contains("[M2]"))
        #expect(stays.requests.allSatisfy { $0.leavesSampling })

        let reaches = try await StandIn.model {
            $0.json["response_format"] != nil ? #"{"beyond":true,"search":["offsite budget","zebra"]}"#
                : "The budget is five thousand [M2 03:10], and Jane Doe is booking the café [M1, 12:34]. Nothing on colours [M3]. Not [M7]."
        }
        config.llm = reaches.config.llm
        let history = [AskExchange(question: "Who is booking the café?", answer: "Jane Doe [12:34](\(here)#12:34).")]
        let second = try await OatcakeCore.ask(config, meeting: sync, question: "What was the budget for the offsite?", history: history, now: november, locale: american)
        let before = "Team/2026-11-02%201000%20Weekly%20sync"
        #expect(second == "The budget is five thousand [Weekly sync · Nov 2 · 03:10](\(before)#03:10), and Jane Doe is booking the café [12:34](\(here)#12:34). Nothing on colours [M3]. Not [M7].")
        let route = reaches.requests[0].messages.user, answer = reaches.requests[1].messages.user
        // Both begin with the open meeting, word for word: read once, kept for the answer and the next question.
        let open = try #require(route.range(of: "I will book the café for the offsite.")).upperBound
        #expect(answer.hasPrefix(route[..<open]) && route.hasSuffix("when \"beyond\" is false."))
        // The earlier meeting in the series was found by the search; the design review, which has neither phrase, wasn't.
        #expect(answer.contains("[M2] Weekly sync · Mon, Nov 2, 2026\n") && answer.contains("- The offsite is in March."))
        #expect(answer.contains("**[03:10] Jane Doe:** The offsite budget is five thousand.") && !answer.contains("**[04:00]") && !answer.contains("Design review"))
        #expect(answer.contains("Earlier in this conversation:\nQuestion: Who is booking the café?\nAnswer: Jane Doe 12:34."))
        #expect(answer.hasSuffix("Question: What was the budget for the offsite?"))
    }

    /// The open meeting's notes are given to the model once, as notes: its summary comes without its
    /// "Your notes" section. A meeting the search finds is given without its notes, as before.
    @Test func yourNotesAreGivenOnce() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let sync = "Team/2026-11-09 1000 Weekly sync", earlier = "Team/2026-11-02 1000 Weekly sync"
        try meetings.write(sync, .transcript, "**[12:34] Jane Doe:** I will book the café for the offsite.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"2026-11-09T10:00:00.000Z","participants":["John Doe","Jane Doe"]}"#)
        try meetings.write(sync, .summary, "## Offsite\n- Jane Doe books the café. [12:34]\n\n## Your notes\n\n- Ask about the giraffe\n")
        try meetings.write(sync, .notes, "- Ask about the giraffe\n")
        try meetings.write(earlier, .summary, "## Offsite\n- The offsite is in March. [03:10]\n\n## Your notes\n\n- Zebra budget?\n",
                           meta: #"{"title":"Weekly sync","startedAt":"2026-11-02T10:00:00.000Z"}"#)
        try meetings.write(earlier, .notes, "- Zebra budget?\n")
        try meetings.write(earlier, .transcript, "**[03:10] Jane Doe:** The offsite is in March.\n")
        let server = try await StandIn.model { $0.json["response_format"] != nil ? #"{"beyond":true,"search":["offsite"]}"# : "In March [M2 03:10]." }
        var config = server.config
        config.outputDir = meetings.root.path
        _ = try await OatcakeCore.ask(config, meeting: sync, question: "When is the offsite?")
        let given = try #require(server.requests.last).messages.user
        #expect(given.contains("Summary:\n## Offsite\n- Jane Doe books the café. [12:34]\n\nJohn Doe's own notes:\n- Ask about the giraffe\n\n"))
        #expect(given.components(separatedBy: "Ask about the giraffe").count == 2)
        // Another meeting's notes weren't given before summaries carried them, and still aren't.
        #expect(given.contains("[M2] Weekly sync") && given.contains("- The offsite is in March. [03:10]") && !given.contains("Zebra") && !given.contains("Your notes"))
    }

    @Test func askFromHome() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        var config = Config.defaults()
        config.outputDir = meetings.root.path
        let empty = try await OatcakeCore.ask(config, meeting: nil, question: "What did we decide?")
        #expect(empty == "There are no saved meetings to search yet.")

        let planning = "Team/2026-11-09 1000 Offsite planning"
        let unrelated = "Team/2026-11-10 1000 Design review"
        try meetings.write(planning, .transcript, "**[12:34] Jane Doe:** The café booking is confirmed.\n",
                           meta: #"{"title":"Offsite planning","startedAt":"2026-11-09T10:00:00.000Z"}"#)
        try meetings.write(unrelated, .summary, "New colours agreed.")
        let server = try await StandIn.model {
            $0.json["response_format"] != nil ? #"{"beyond":true,"search":["offsite"]}"#
                : "The café booking is confirmed [M1 12:34]."
        }
        config.llm = server.config.llm
        let history = [AskExchange(question: "What about the offsite?", answer: "We discussed booking a café.")]
        let answer = try await OatcakeCore.ask(config, meeting: nil, question: "Was it confirmed?", history: history, now: november, locale: american)
        #expect(answer == "The café booking is confirmed [Offsite planning · Nov 9 · 12:34](Team/2026-11-09%201000%20Offsite%20planning#12:34).")
        let requests = server.requests
        try #require(requests.count == 2)
        #expect(requests[0].messages.user.contains("No meeting is open."))
        #expect(requests[0].messages.user.contains("Question: What about the offsite?"))
        #expect(requests[1].messages.user.hasPrefix("[M1] Offsite planning"))
        #expect(requests[1].messages.user.contains("The café booking is confirmed."))
        #expect(!requests[1].messages.user.contains("Design review"))

        let noMatch = try await StandIn.model { _ in #"{"beyond":true,"search":["zebra"]}"# }
        config.llm = noMatch.config.llm
        let missing = try await OatcakeCore.ask(config, meeting: nil, question: "What about the zebra?")
        #expect(missing.contains("I couldn’t find a saved meeting"))
        #expect(noMatch.requests.count == 1)
    }

    /// What Ask looks through besides the open meeting: every meeting, one folder's (and those of the
    /// folders inside it) or one person's. A scope with nothing in it is said, from Home, without
    /// asking the model.
    @Test func askScope() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let kickoff = "Clients/2026-11-09 1000 Kickoff", pricing = "Clients/Acme/2026-11-10 1000 Pricing"
        let archived = "Clients archive/2026-11-01 1000 Old pricing", sync = "Team/2026-11-11 1000 Weekly sync"
        try meetings.write(kickoff, .summary, "- Pricing comes later.\n",
                           meta: #"{"title":"Kickoff","startedAt":"2026-11-09T10:00:00.000Z","participants":["John Doe","Jane Smith"]}"#)
        try meetings.write(pricing, .transcript, "**[02:00] Jane Smith:** The pricing is nine thousand.\n",
                           meta: #"{"title":"Pricing","startedAt":"2026-11-10T10:00:00.000Z","participants":["John Doe"," jane smith ","Joe Bloggs"]}"#)
        try meetings.write(archived, .summary, "- The old pricing was five thousand.\n", meta: #"{"title":"Old pricing","participants":["John Doe","Richard Roe"]}"#)
        try meetings.write(sync, .transcript, "**[01:00] Richard Roe:** Pricing is on the agenda.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"2026-11-11T10:00:00.000Z","participants":["John Doe","Richard Roe"]}"#)
        let lib = Meetings(root: meetings.root)
        let all = lib.tree().allMeetings
        func paths(_ scope: AskScope) -> Set<String> { Set(scope.narrowed(all).map(\.path)) }
        #expect(paths(.everything).count == 4 && paths(.folder("")).count == 4)
        // A folder takes in the folders inside it, and not one whose name only starts the same.
        #expect(paths(.folder("Clients")) == [kickoff, pricing] && paths(.folder("Clients/Acme")) == [pricing] && paths(.folder("Nowhere")).isEmpty)
        // A person, whatever the capitals and the space around the name, here or in meeting.json; not part of a name.
        #expect(paths(.person(" JANE SMITH ")) == [kickoff, pricing] && paths(.person("Jane")).isEmpty && paths(.person(" ")).isEmpty)
        #expect(AskScope.everything.label == "All meetings" && AskScope.folder("Clients/Acme").label == "Folder: Acme")
        #expect(AskScope.person(" Jane Smith ").label == "Person: Jane Smith")

        // From Home, only the folder's meetings are searched, though every meeting has the word.
        let server = try await StandIn.model { $0.json["response_format"] != nil ? #"{"beyond":true,"search":["pricing"]}"# : "Nine thousand [M1 02:00]." }
        var config = server.config
        config.outputDir = meetings.root.path
        let question = "What is the pricing?"
        let inFolder = try await OatcakeCore.ask(config, meeting: nil, question: question, meetings: lib, scope: .folder("Clients"), now: november, locale: american)
        #expect(inFolder == "Nine thousand [Pricing · Nov 10 · 02:00](Clients/Acme/2026-11-10%201000%20Pricing#02:00).")
        var read = try #require(server.requests.last).messages.user
        #expect(read.hasPrefix("[M1] Pricing") && read.contains("[M2] Kickoff") && !read.contains("Old pricing") && !read.contains("Weekly sync"))
        // And only the person's: the one with the word in its title as well first.
        _ = try await OatcakeCore.ask(config, meeting: nil, question: question, meetings: lib, scope: .person("richard roe"))
        read = try #require(server.requests.last).messages.user
        #expect(read.hasPrefix("[M1] Old pricing") && read.contains("[M2] Weekly sync") && !read.contains("Kickoff") && !read.contains("nine thousand"))

        // The open meeting is read first whatever is chosen: the rest come from the scope.
        _ = try await OatcakeCore.ask(config, meeting: sync, question: question, meetings: lib, scope: .folder("Clients/Acme"))
        read = try #require(server.requests.last).messages.user
        #expect(read.hasPrefix("[M1] Weekly sync") && read.contains("Pricing is on the agenda.") && read.contains("[M2] Pricing"))
        #expect(!read.contains("Kickoff") && !read.contains("Old pricing"))
        // With nothing else in the scope, it's answered from the open meeting alone, in one request.
        var asked = server.requests.count
        _ = try await OatcakeCore.ask(config, meeting: sync, question: question, meetings: lib, scope: .person("Jane Doe"))
        read = try #require(server.requests.last).messages.user
        #expect(server.requests.count == asked + 1 && read.hasPrefix("[M1] Weekly sync") && !read.contains("[M2]"))

        // From Home there's nothing to read then, and the model isn't asked.
        asked = server.requests.count
        let noFolder = try await OatcakeCore.ask(config, meeting: nil, question: question, meetings: lib, scope: .folder("Nowhere"))
        #expect(noFolder == "There are no saved meetings in the “Nowhere” folder. Choose All meetings to look through everything.")
        let noPerson = try await OatcakeCore.ask(config, meeting: nil, question: question, meetings: lib, scope: .person("Jane Doe"))
        #expect(noPerson == "There are no saved meetings that Jane Doe took part in. Choose All meetings to look through everything.")
        #expect(server.requests.count == asked)
        // Meetings in the scope, and none with the words: it says where it looked.
        let noMatch = try await StandIn.model { _ in #"{"beyond":true,"search":["zebra"]}"# }
        config.llm = noMatch.config.llm
        let missing = try await OatcakeCore.ask(config, meeting: nil, question: "What about the zebra?", meetings: lib, scope: .folder("Clients"))
        #expect(missing.hasPrefix("I couldn’t find a meeting in the “Clients” folder that matches.") && noMatch.requests.count == 1)
    }

    /// This meeting: only the open meeting is read, in one request, though other meetings have what's
    /// asked about and the model would reach for them. It's what a conversation starts on beside a
    /// meeting, and it widens to All meetings once none is open.
    @Test func thisMeetingScope() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let sync = "Team/2026-11-09 1000 Weekly sync", earlier = "Team/2026-11-02 1000 Weekly sync"
        try meetings.write(sync, .transcript, "**[12:34] Jane Doe:** I will book the café for the offsite.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"2026-11-09T10:00:00.000Z","participants":["John Doe","Jane Doe"]}"#)
        try meetings.write(earlier, .transcript, "**[03:10] Jane Doe:** The offsite budget is five thousand.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"2026-11-02T10:00:00.000Z","participants":["John Doe","Jane Doe"]}"#)
        let lib = Meetings(root: meetings.root)
        #expect(AskScope.thisMeeting.narrowed(lib.tree().allMeetings).isEmpty && AskScope.thisMeeting.label == "This meeting")

        let server = try await StandIn.model {
            $0.json["response_format"] != nil ? #"{"beyond":true,"search":["offsite budget"]}"# : "Jane Doe is booking it [M1 12:34]."
        }
        var config = server.config
        config.outputDir = meetings.root.path
        let answer = try await OatcakeCore.ask(config, meeting: sync, question: "What was the offsite budget?", meetings: lib, scope: .thisMeeting)
        #expect(answer == "Jane Doe is booking it [12:34](Team/2026-11-09%201000%20Weekly%20sync#12:34).")
        let read = try #require(server.requests.last).messages.user
        #expect(server.requests.count == 1 && read.hasPrefix("[M1] Weekly sync") && read.contains("I will book the café"))
        #expect(!read.contains("[M2]") && !read.contains("five thousand"))

        // From Home there's nothing it could read, and the model isn't asked.
        let fromHome = try await OatcakeCore.ask(config, meeting: nil, question: "What was the offsite budget?", meetings: lib, scope: .thisMeeting)
        #expect(fromHome.hasPrefix("There’s no meeting open to ask about.") && server.requests.count == 1)

        // Where a conversation starts, and what each choice becomes away from a meeting.
        #expect(AskScope.starting(meetingOpen: true) == .thisMeeting && AskScope.starting(meetingOpen: false) == .everything)
        #expect(AskScope.thisMeeting.withoutOpenMeeting == .everything && AskScope.everything.withoutOpenMeeting == .everything)
        #expect(AskScope.folder("Team").withoutOpenMeeting == .folder("Team") && AskScope.person("Jane Doe").withoutOpenMeeting == .person("Jane Doe"))
    }

    /// The people Ask's pop-up offers: those in the most meetings first, then A–Z, without you. A
    /// name twice in a meeting counts once, whatever its capitals. For one meeting, its participants.
    @Test func peopleToAskAbout() {
        func meeting(_ number: Int, _ people: [String]?) -> TreeNode {
            TreeNode(name: "Call \(number)", path: "Team/Call \(number)", kind: .meeting, participants: people ?? [])
        }
        let meetings = [meeting(1, ["John Doe", "Jane Doe", "Joe Bloggs"]), meeting(2, ["John Doe", " jane doe ", "JANE DOE", "Richard Roe"]),
                        meeting(3, ["Jane Doe", "Jane Smith", " "]), meeting(4, nil)]
        #expect(askPeople(meetings, besides: " john doe") == ["Jane Doe", "Jane Smith", "Joe Bloggs", "Richard Roe"])
        #expect(askPeople(meetings, besides: "John Doe", limit: 2) == ["Jane Doe", "Jane Smith"])
        #expect(askPeople([meetings[0]], besides: "John Doe") == ["Jane Doe", "Joe Bloggs"] && askPeople([], besides: "John Doe").isEmpty)
    }

    /// To-dos turned off: Ask isn't given them, in the open meeting or in the others it looks through.
    @Test func askWithoutTodos() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let sync = "Team/2026-11-09 1000 Weekly sync", review = "Design/2026-11-06 1400 Design review"
        try meetings.write(sync, .transcript, "**[12:34] Jane Doe:** I will book the café.\n", meta: #"{"title":"Weekly sync"}"#)
        try meetings.write(sync, .todo, "- [x] Book the café — Jane Doe\n")
        var config = Config.defaults()
        config.outputDir = meetings.root.path
        config.todosEnabled = false
        let server = try await StandIn.model { _ in "Jane Doe [M1 12:34]." }
        config.llm = server.config.llm
        _ = try await OatcakeCore.ask(config, meeting: sync, question: "Who is booking the café?")
        #expect(server.requests.count == 1)
        #expect(!server.requests[0].messages.user.contains("To-dos") && !server.requests[0].messages.user.contains("Book the café"))

        // Another meeting whose only mention of the deck is a to-do isn't found, and isn't given its to-dos.
        try meetings.write(review, .summary, "## Colours\n- New tokens agreed.\n", meta: #"{"title":"Design review"}"#)
        try meetings.write(review, .todo, "- [ ] Send the deck — Jane\n")
        let lib = Meetings(root: meetings.root)
        let others = lib.tree().allMeetings.filter { $0.path != sync }
        #expect(otherMeetings(lib, others: others, besides: sync, phrases: ["deck"], tokens: 2_000).map(\.path) == [review])
        #expect(otherMeetings(lib, others: others, besides: sync, phrases: ["deck"], tokens: 2_000, todos: false).isEmpty)
        let found = otherMeetings(lib, others: others, besides: sync, phrases: ["tokens"], tokens: 2_000, todos: false)
        #expect(found.map(\.path) == [review] && !found[0].text.contains("To-dos"))
    }

    /// What a search finds is ranked by how well it matches, not by how many phrases match: a word few
    /// meetings have counts for more than one most of them have, and a meeting that says it more
    /// often comes first. Ties still go to the newest.
    @Test func otherMeetingsRanking() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        // Six newer meetings match "budget review"; only the oldest has the venue, once.
        for day in 2...7 {
            try meetings.write("Team/2026-11-0\(day) 1000 Sync", .summary, "- The budget review is next week.\n", meta: #"{"title":"Sync"}"#)
        }
        let venue = "Events/2026-11-01 1000 Offsite"
        try meetings.write(venue, .summary, "- The offsite is at the Zeppelin Hall.\n", meta: #"{"title":"Offsite"}"#)
        let lib = Meetings(root: meetings.root)
        let all = lib.tree().allMeetings
        // Each phrase matched counted the same before, so the newest five were read and the venue wasn't.
        let found = otherMeetings(lib, others: all, besides: nil, phrases: ["budget review", "Zeppelin"], tokens: 2_000).map(\.path)
        #expect(found.count == 5 && found.first == venue)
        // Matching equally, the newest first.
        #expect(otherMeetings(lib, others: all, besides: nil, phrases: ["budget review"], tokens: 2_000).map(\.path)
            == (3...7).reversed().map { "Team/2026-11-0\($0) 1000 Sync" })

        // Said three times beats said once, in meetings the same length.
        let once = "Design/2026-11-08 1000 Review", thrice = "Design/2026-10-30 1000 Review"
        try meetings.write(once, .summary, "- Zeppelin, then the brochure, then the tickets.\n", meta: #"{"title":"Review"}"#)
        try meetings.write(thrice, .summary, "- Zeppelin, then Zeppelin, then the Zeppelin.\n", meta: #"{"title":"Review"}"#)
        let design = lib.tree().allMeetings.filter { $0.path.hasPrefix("Design/") }
        #expect(otherMeetings(lib, others: design, besides: nil, phrases: ["zeppelin"], tokens: 2_000).map(\.path) == [thrice, once])
    }

    /// With a meeting open, its folder's meetings count for more, and come after every match when
    /// they match nothing, as a series' meetings did before.
    @Test func otherMeetingsFavourTheFolder() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let open = "Team/2026-11-09 1000 Weekly sync", series = "Team/2026-11-02 1000 Weekly sync"
        let elsewhere = "Design/2026-11-08 1000 Review", planning = "Team/2026-11-01 1000 Planning"
        try meetings.write(open, .summary, "- Nothing yet.\n", meta: #"{"title":"Weekly sync"}"#)
        try meetings.write(series, .summary, "- The budget is set.\n", meta: #"{"title":"Weekly sync"}"#)
        try meetings.write(elsewhere, .summary, "- The budget is set.\n", meta: #"{"title":"Review"}"#)
        try meetings.write(planning, .summary, "- Hiring comes first.\n", meta: #"{"title":"Planning"}"#)
        let lib = Meetings(root: meetings.root)
        let others = lib.tree().allMeetings.filter { $0.path != open }
        #expect(otherMeetings(lib, others: others, besides: open, phrases: ["budget"], tokens: 2_000).map(\.path) == [series, elsewhere, planning])
        // A meeting found only inside a word ("plain" in "explain") scores nothing, and still comes
        // before a newer one in the folder that wasn't found at all.
        let explained = "Design/2026-10-20 1000 Walkthrough"
        try meetings.write(explained, .summary, "- We explain the colours.\n", meta: #"{"title":"Walkthrough"}"#)
        let withExplained = Meetings(root: meetings.root).tree().allMeetings.filter { $0.path != open }
        #expect(otherMeetings(lib, others: withExplained, besides: open, phrases: ["plain"], tokens: 2_000).map(\.path).prefix(2) == [explained, series])
        // From Home no folder is favoured, and a meeting that matches nothing isn't read.
        #expect(otherMeetings(lib, others: others, besides: nil, phrases: ["budget"], tokens: 2_000).map(\.path) == [elsewhere, series])
    }

    @Test func wordStartsCounted() {
        #expect(wordStarts("plan", in: "explain the plan, then planning") == 2)
        // A dash or a curly quote before a word doesn't join onto it.
        #expect(wordStarts("plan", in: "—plan “plan”") == 2)
        // Without spaces between words, every time it's there.
        #expect(wordStarts("予算", in: "来年度の予算と予算案") == 2)
        #expect(wordStarts("", in: "plan") == 0 && wordStarts("plan", in: "") == 0 && wordStarts("planning", in: "plan") == 0)
        #expect(matchScores([:]).isEmpty)
        // A word every meeting has still counts for a little; one meeting without any word scores 0.
        let scores = matchScores(["a": ([1, 0], 100), "b": ([1, 2], 100), "c": ([0, 0], 100)])
        #expect(scores["c"] == 0 && scores["b"]! > scores["a"]! && scores["a"]! > 0)
    }

    /// Each other meeting's share of the room is counted in bytes, as the model's tokens are, so it
    /// holds in Chinese and Japanese, where a character is three bytes; and it's cut at a whole character.
    @Test func otherMeetingsInChineseAndJapanese() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let phrases = ["预算", "予算"]
        for (i, line) in ["我们讨论了明年的预算和招聘计划。", "来年度の予算と採用計画について話し合いました。"].enumerated() {
            let summary = (0..<200).map { "- \(line) 第\($0)項\n" }.joined()
            try meetings.write("Team/2026-11-0\(i + 1) 1000 Sync", .summary, summary, meta: #"{"title":"Sync"}"#)
        }
        let lib = Meetings(root: meetings.root)
        let tokens = 600
        let found = otherMeetings(lib, others: lib.tree().allMeetings, besides: nil, phrases: phrases, tokens: tokens)
        #expect(found.count == 2)
        let share = LocalModels.bytes(forTokens: tokens / found.count)
        for meeting in found {
            #expect(meeting.text.utf8.count <= share && meeting.text.utf8.count > share - 4)
            #expect(meeting.text.contains("预算") || meeting.text.contains("予算"))
        }
        // A whole character, however many bytes it takes: a family emoji is one.
        #expect("ab👨‍👩‍👧".prefix(utf8: 5) == "ab" && "ab👨‍👩‍👧".prefix(utf8: 100) == "ab👨‍👩‍👧" && "日本語".prefix(utf8: 7) == "日本")
    }

    @Test func askPieces() {
        // A tag with several times, a time past the hour, and a path that needs encoding.
        let odd = "Board (Q4)/2026-10-29 1630 Budget & plan #2"
        #expect(citationLinks("See [M1 1:02:03, 12:34].", sources: [odd]) == "See [1:02:03](Board%20%28Q4%29/2026-10-29%201630%20Budget%20%26%20plan%20%232#1:02:03), [12:34](Board%20%28Q4%29/2026-10-29%201630%20Budget%20%26%20plan%20%232#12:34).")
        // With more than one meeting in front of the model, a bare time is left alone: it could be in any of them.
        #expect(citationLinks("At [12:34].", sources: ["a/2026-10-29 1630 X", "b/2026-10-30 1630 Y"]) == "At [12:34].")
        #expect(citationLinks("Already [M1](x) a link.", sources: ["a/2026-10-29 1630 X"]) == "Already [M1](x) a link.")
        // A link to a meeting writes its date as the Mac's region does, with the year once it isn't this one.
        let two = ["a/2026-10-29 1630 X", "b/2025-10-30 1630 Y"]
        #expect(citationLinks("See [M1] and [M2 01:15].", sources: two, hasOpenMeeting: false, now: november, locale: british)
                == "See [X · 29 Oct](a/2026-10-29%201630%20X) and [Y · 30 Oct 2025 · 01:15](b/2025-10-30%201630%20Y#01:15).")
        #expect(meetingLinkText("a/2026-10-29 1630 X", now: november, locale: american) == "X · Oct 29")
        #expect(meetingLinkText("a/2026-10-29 X", now: november, locale: british) == "X · 29 Oct")
        // Not a meeting's folder, or not a day there has been: no date to write.
        #expect(meetingLinkText("a/Notes") == nil && meetingLinkText("a/2026-13-01 1630 X") == nil && meetingLinkText("a/2026-02-30 1630 X") == nil)
        // A transcript that fits is given whole; one that doesn't, as the parts that share a word with the question.
        let turns = (0..<60).map { "**[\(clock(Double($0) * 60))] Jane:** " + ($0 == 40 ? "The zebra budget is nine thousand." : String(repeating: "filler ", count: 80).trimmed) }
        let whole = turns.joined(separator: "\n\n")
        #expect(transcriptFor(whole, question: "anything", tokens: 100_000) == (whole, true))
        let near = transcriptFor(whole, question: "What was the zebra budget?", tokens: 2_000)
        #expect(!near.whole && near.text == turns[39...41].joined(separator: "\n\n"))
        let start = transcriptFor(whole, question: "What happened?", tokens: 2_000)
        #expect(!start.whole && start.text.hasPrefix(turns[0]) && LocalModels.tokens(in: start.text) <= 2_000)
        #expect(questionWords("What did Joe Bloggs say about the Café budget?") == ["bloggs", "cafe", "budget"])
    }
}
