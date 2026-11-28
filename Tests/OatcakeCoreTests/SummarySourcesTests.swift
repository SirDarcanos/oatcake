import Foundation
@testable import OatcakeCore
import Testing

/// Where a summary's points come from: the time each rests on, and your notes under their own heading.
@Suite struct SummarySourcesTests {
    let transcript = "**[00:00] John Doe:** Morning. Jane, where are we with the deck?\n\n**[00:04] Jane Doe:** I will send the deck on Friday.\n\n**[01:05] John Doe:** And the budget is 4,000 pounds.\n"
    let rel = "Team/2026-11-09 1000 Weekly sync"
    let meta = #"{"title":"Weekly sync","startedAt":"2026-11-09T10:00:00.000Z","participants":["John Doe","Jane Doe"]}"#

    /// What the model sends is text from a stranger: a time stays only when a line of the transcript
    /// starts at it. Any other is taken out, and its point is kept where it was.
    @Test func timeIsKeptOnlyAsATranscriptLines() {
        // A line's time, written as the transcript writes it.
        #expect(checkedTimes("- Jane sends the deck on Friday. [0:04]", in: transcript) == "- Jane sends the deck on Friday. [00:04]")
        #expect(checkedTimes("- Agreed. [62:03]", in: transcript + "\n**[1:02:03] Jane Doe:** Agreed.\n") == "- Agreed. [1:02:03]")
        // A second later than a line: not moved back to that line, and the point stays.
        #expect(checkedTimes("- The budget is 4,000 pounds. [01:06]", in: transcript) == "- The budget is 4,000 pounds.")
        // What only held the time goes with it: brackets round it, the dash before it, its space.
        #expect(checkedTimes("- The budget ([09:59]) is 4,000 pounds — [09:59]", in: transcript) == "- The budget is 4,000 pounds")
        #expect(checkedTimes("[09:59] The budget.", in: transcript) == "The budget.")
        // Several in one pair of brackets are each checked.
        #expect(checkedTimes("- Deck and budget. [00:04, 01:05, 02:00]", in: transcript) == "- Deck and budget. [00:04] [01:05]")
        #expect(checkedTimes("- Deck. [00:04–00:09]", in: transcript) == "- Deck. [00:04]")
        // A link's text isn't a time, and a line that loses nothing is left exactly as it is.
        let untouched = "- See [09:59](https://example.com) — and (so) on -"
        #expect(checkedTimes(untouched, in: transcript) == untouched)
        // Change Summary…: a time the summary had already is yours, and stays as you typed it.
        #expect(checkedTimes("- Typed by hand. [0:30]\n- New. [00:31]", in: transcript, keeping: [30]) == "- Typed by hand. [0:30]\n- New.")
        // A transcript without times (some imports) has no line for any time.
        #expect(checkedTimes("- Deck. [00:04]", in: "Jane said the deck goes out on Friday.\n") == "- Deck.")

        #expect(times(in: "- A [00:04] and [1:05, 2:00]\n- B [09:59](x)") == [4, 65, 120])
        #expect(withoutTimes("## Deck\n- Jane sends it. [00:04]\n- Budget (see [01:05]) agreed — [01:05]\n") == "## Deck\n- Jane sends it.\n- Budget (see) agreed\n")
    }

    /// Your notes go at the end of a summary under their own heading, word for word, and come off
    /// again whole: everything from the heading on, whatever headings the notes have themselves.
    @Test func yourNotesSection() {
        let summary = "## Deck\n- Jane sends it. [00:04]\n"
        let whole = "## Deck\n- Jane sends it. [00:04]\n\n## Your notes\n\n- [00:03] Deck timing\n- Ask about the budget\n"
        #expect(withYourNotes(summary, notes: "- [00:03] Deck timing\n- Ask about the budget\n") == whole)
        #expect(withoutYourNotes(whole) == summary)
        let parts = summaryParts(whole)
        #expect(parts.body == "## Deck\n- Jane sends it. [00:04]\n\n" && parts.body + parts.yourNotes == whole)
        // No notes, no section, and none on a summary with nothing in it; a summary without one comes back as it is.
        #expect(withYourNotes(summary, notes: " \n") == summary)
        #expect(withYourNotes("\n", notes: "- Deck timing\n") == "\n")
        #expect(withoutYourNotes(summary) == summary && summaryParts(summary).yourNotes.isEmpty)

        // Notes with headings of their own, an indented line and blank lines round them.
        let headed = withYourNotes(summary, notes: "\n# Prep\n- Ask about the budget\n\n## During\n\n  - Indented\n\n")
        #expect(headed == "## Deck\n- Jane sends it. [00:04]\n\n## Your notes\n\n# Prep\n- Ask about the budget\n\n## During\n\n  - Indented\n")
        #expect(withoutYourNotes(headed) == summary)
        // The title block older versions opened notes.md with isn't your notes.
        #expect(withYourNotes(summary, notes: "# Weekly sync\n- **Date:** 9 Nov\n\n- Deck timing\n") == "## Deck\n- Jane sends it. [00:04]\n\n## Your notes\n\n- Deck timing\n")

        // The heading restyled by hand is still your notes; under another name it's part of the summary.
        #expect(withoutYourNotes("## Deck\n- A.\n\n### **Your Notes:**\n- Mine\n") == "## Deck\n- A.\n")
        #expect(withoutYourNotes("## Deck\n- A.\n\n## My notes\n- Mine\n") == "## Deck\n- A.\n\n## My notes\n- Mine\n")
        #expect(withoutYourNotes("- Your notes were a help.\n") == "- Your notes were a help.\n")
        #expect(withoutYourNotes("## Your notes\n\n- Only these\n") == "")

        // Renaming speakers changes what's outside the section and nothing in it.
        #expect(outsideYourNotes("## Deck\n- Jane sends it.\n\n## Your notes\n\n- Jane was late\n") { $0.replacingOccurrences(of: "Jane", with: "Jane Doe") }
                == "## Deck\n- Jane Doe sends it.\n\n## Your notes\n\n- Jane was late\n")

        // A section the model headed "Your notes" itself goes, up to its next heading of that level:
        // under that heading are your own words or nothing.
        #expect(withoutNotesSectionOfModels("## Deck\n- A.\n\n## Your notes\n- Reworded.\n### More\n- Reworded too.\n\n## Budget\n- B.\n") == "## Deck\n- A.\n\n## Budget\n- B.\n")
        #expect(withoutNotesSectionOfModels("## Deck\n- A.\n\n### Your notes\n- Reworded.\n") == "## Deck\n- A.\n")
        #expect(withoutNotesSectionOfModels(summary) == summary)
    }

    /// A summary is asked for with each point's time whatever its instructions are (a template of
    /// your own here), comes back with only the times that are a line's, and is written with your
    /// notes as they are at that moment. Regenerate writes the section afresh.
    @Test func summaryIsWrittenWithTimesAndYourNotes() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        try meetings.write(rel, .transcript, transcript, meta: meta)
        try meetings.write(rel, .notes, "- [00:03] Deck timing\n")
        let server = try await StandIn.model { _ in
            "## Deck\n- Jane Doe will send the deck on Friday. [0:04]\n- A draft exists already. [00:07]\n\n## Your notes\n- Deck timing came up.\n\n## Budget\n- The budget is 4,000 pounds. [01:05] [12:00]\n"
        }
        var config = server.config
        config.outputDir = meetings.root.path
        config.todosEnabled = false
        config.summaryTemplates = [SummaryTemplate(name: "Mine", instructions: "Write one paragraph, in French.")]
        let store = Meetings(root: meetings.root)

        let draft = try await draftSummary(config, meeting: rel, template: .picked("Mine"))
        let written = "## Deck\n- Jane Doe will send the deck on Friday. [00:04]\n- A draft exists already.\n\n## Budget\n- The budget is 4,000 pounds. [01:05]\n"
        #expect(draft.summary == written)
        #expect(server.requests.count == 1)
        let asked = server.requests[0].messages.user
        #expect(asked.hasSuffix("Write one paragraph, in French.\n" + summaryTimesFormat))
        #expect(summaryTimesFormat.contains("[12:34]") && summaryTimesFormat.contains("no time rather than guess"))
        // The model has the notes to steer by, and is told the section isn't its to write.
        #expect(asked.contains("[00:03] Deck timing") && asked.contains("write a section for them"))

        // Edited while the model wrote: the notes as they are when the summary is written.
        try store.write(rel, .notes, "- [00:03] Deck timing\n- Budget!\n")
        try writeSummary(draft, config: config, meeting: rel)
        let section = "\n## Your notes\n\n- [00:03] Deck timing\n- Budget!\n"
        #expect(try store.read(rel).summary == written + section)
        // Written again over a summary that's there (a save tried twice): still one section, at the end.
        try writeSummary(draft, config: config, meeting: rel)
        #expect(try store.read(rel).summary == written + "\n" + written + section)

        // The section taken out by hand stays out, until Regenerate, which replaces the summary.
        let edited = "## Deck\n- Friday.\n"
        try store.write(rel, .summary, edited)
        try store.write(rel, .notes, "## Prep\n- Ask about the budget\n")
        let again = try await draftSummary(config, meeting: rel, only: .summary)
        #expect(try store.read(rel).summary == edited)
        try writeRegenerated(.summary, again, config: config, meeting: rel, previous: edited)
        #expect(try store.read(rel).summary == written + "\n## Your notes\n\n## Prep\n- Ask about the budget\n")
        // A meeting with no notes has no section.
        try store.write(rel, .notes, "")
        try writeRegenerated(.summary, again, config: config, meeting: rel, previous: try store.read(rel).summary)
        #expect(try store.read(rel).summary == written)

        // A transcript without times (some imports): none are asked for, and none the model gives are kept.
        try store.write(rel, .transcript, "Jane said the deck goes out on Friday.\n")
        let plain = try await draftSummary(config, meeting: rel, only: .summary)
        #expect(server.requests.last?.messages.user.hasSuffix(defaultSummaryInstructions) == true)
        #expect(plain.summary == "## Deck\n- Jane Doe will send the deck on Friday.\n- A draft exists already.\n\n## Budget\n- The budget is 4,000 pounds.\n")
    }

    /// Change Summary…: the model isn't shown the "Your notes" section, so it can't reword it, and
    /// the section goes back exactly as it was, hand edits and all. A time is checked unless the
    /// summary had it already.
    @Test func changeSummaryLeavesYourNotesAndYourTimes() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        try meetings.write(rel, .transcript, transcript, meta: meta)
        try meetings.write(rel, .notes, "- [00:03] Deck timing\n")
        // The section as it was edited by hand since, and a time typed by hand that no line starts at.
        let section = "## Your notes\n\n- [00:03] Deck timing\n- Added by hand later\n"
        let body = "## Deck\n- Jane Doe will send the deck on Friday. [00:04]\n- Checked by mail. [00:30]\n"
        let before = body + "\n\n" + section
        try meetings.write(rel, .summary, before)
        let server = try await StandIn.model { _ in
            body + "- The budget is 4,000 pounds. [01:05]\n- It was agreed quickly. [01:07]\n\n## Your notes\n- Deck timing, as the model would put it.\n"
        }
        var config = server.config
        config.outputDir = meetings.root.path
        let store = Meetings(root: meetings.root)

        let change = try await changeSummary(config, meeting: rel, request: "Add the budget")
        let changed = body + "- The budget is 4,000 pounds. [01:05]\n- It was agreed quickly.\n\n\n" + section
        #expect(change.summary == changed)
        let sent = try #require(server.requests.first).messages.user
        // Your notes as notes, and the summary without its copy of them.
        #expect(sent.contains("John Doe's own notes ([mm:ss] is the time into the call):\n- [00:03] Deck timing\n\n"))
        #expect(sent.contains("The summary as it stands:\n\(body)\n\(changeTask)\n\(changeTimesFormat)\n\n"))
        #expect(!sent.contains("Your notes") && !sent.contains("Added by hand later"))
        // Put in place as it is: notes.md, changed since, isn't copied in again.
        try store.write(rel, .notes, "- Changed since\n")
        try writeRegenerated(.summary, change.draft, config: config, meeting: rel, previous: before)
        #expect(try store.read(rel).summary == changed)

        // Sent back as it was, the summary is the file as it was.
        let same = try await StandIn.model { _ in body }
        config.llm = same.config.llm
        try store.write(rel, .summary, before)
        #expect(try await changeSummary(config, meeting: rel, request: "Shorter").summary == before)
        // A section taken out by hand isn't put back, and a time the summary didn't have is checked.
        try store.write(rel, .summary, "## Deck\n- Friday.\n")
        #expect(try await changeSummary(config, meeting: rel, request: "Longer").summary
                == "## Deck\n- Jane Doe will send the deck on Friday. [00:04]\n- Checked by mail.\n")
        // Nothing but your notes: there's no summary for the model to change.
        try store.write(rel, .summary, section)
        await #expect(throws: OatcakeError("This meeting has no summary to change.")) {
            try await changeSummary(config, meeting: rel, request: "Shorter")
        }
        #expect(same.requests.count == 2)
    }
}
