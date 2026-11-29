import Foundation
@testable import OatcakeCore
import Testing

@Suite struct PeopleTests {
    /// A Meetings folder with three meetings and a list of your own, read as the app reads it: the
    /// tree, and every to-do as an item. You are John Doe.
    private func library() throws -> (folder: TestMeetings, tree: TreeNode, items: [TodoItem]) {
        let folder = TestMeetings()
        try folder.write("Team/2026-11-05 1400 Weekly sync", .todo, """
            - [ ] Send the deck — Jane Doe — due Fri, Nov 6
            - [x] Book the room — Jane Doe
            - [ ] Review the plan — John
            - [ ] Order lunch — Joe Bloggs
            """, meta: #"{"title":"Weekly sync","startedAt":"2026-11-05T14:00:00.000Z","participants":["John Doe","JANE DOE ","Joe Bloggs"]}"#)
        try folder.write("2026-11-12 0900 Catch-up", .todo, "- [ ] Share the notes —  jane doe \n- [ ] Write it up — John Doe — due Nov 20\n",
                         meta: #"{"title":"Catch-up","startedAt":"2026-11-12T09:00:00.000Z","participants":["John Doe","Jane Doe"]}"#)
        try folder.write("2026-10-01 1000 Kick-off", .todo, "- [ ] Call the venue — Jane\n",
                         meta: #"{"title":"Kick-off","startedAt":"2026-10-01T10:00:00.000Z","participants":["John Doe","Jane"]}"#)
        // Your own list (the Meetings folder's todo.md) names owners too.
        try "- [ ] Chase the invoice — Jane Doe — due Nov 3 2026\n".write(to: folder.root.appendingPathComponent("todo.md"), atomically: true, encoding: .utf8)
        let meetings = Meetings(root: folder.root)
        let tree = meetings.tree()
        return (folder, tree, allTodoItems(meetings.allTodos(in: tree)))
    }

    @Test func theTreeSaysWhoWasInEachMeeting() throws {
        let (folder, tree, _) = try library()
        defer { folder.remove() }
        #expect(tree.find("2026-11-12 0900 Catch-up")?.participants == ["John Doe", "Jane Doe"])
        // A meeting.json without any (an import) has nobody.
        try folder.write("2026-11-13 0900 Imported", .summary, "Nothing much.")
        #expect(Meetings(root: folder.root).tree().find("2026-11-13 0900 Imported")?.participants == [])
    }

    @Test func aPersonsMeetingsAndTodos() throws {
        let (folder, tree, items) = try library()
        defer { folder.remove() }
        let page = personPage("Jane Doe", in: tree, items: items, myName: "John Doe")
        // Newest first.
        #expect(page.meetings.map(\.path) == ["2026-11-12 0900 Catch-up", "Team/2026-11-05 1400 Weekly sync"])
        // Earliest due first, then those with no date; each with the meeting it's from ("" is your own list).
        #expect(page.open.map(\.todo.text) == ["Chase the invoice", "Send the deck", "Share the notes"])
        #expect(page.open.map(\.meeting.title) == ["To-dos", "Weekly sync", "Catch-up"])
        #expect(page.open.map(\.meeting.path) == ["", "Team/2026-11-05 1400 Weekly sync", "2026-11-12 0900 Catch-up"])
        #expect(page.done.map(\.todo.text) == ["Book the room"] && page.done.first?.meeting.title == "Weekly sync")
        #expect(!page.isEmpty)
    }

    @Test func caseAndSpaceAroundANameDoNotMatter() throws {
        let (folder, tree, items) = try library()
        defer { folder.remove() }
        let page = personPage("Jane Doe", in: tree, items: items, myName: "John Doe")
        for written in ["jane doe", "  JANE DOE\n", "Jane Doe "] {
            let same = personPage(written, in: tree, items: items, myName: "John Doe")
            #expect(same == page)
            // The name is the newest meeting's spelling of it, however it was asked for.
            #expect(same.name == "Jane Doe")
        }
        #expect(personKey(" Jane Doe ") == personKey("jane doe") && personKey("Jane") != personKey("Jane Doe"))
    }

    @Test func twoSpellingsStayTwoPeople() throws {
        let (folder, tree, items) = try library()
        defer { folder.remove() }
        let short = personPage("Jane", in: tree, items: items, myName: "John Doe")
        #expect(short.meetings.map(\.path) == ["2026-10-01 1000 Kick-off"])
        #expect(short.open.map(\.todo.text) == ["Call the venue"] && short.done.isEmpty)
        let full = personPage("Jane Doe", in: tree, items: items, myName: "John Doe")
        #expect(!full.meetings.contains { $0.path == "2026-10-01 1000 Kick-off" })
        #expect(!(full.open + full.done).contains { $0.todo.text == "Call the venue" })
        #expect(!owns("Jane Doe", todoOwnedBy: "Jane", myName: "John Doe") && !owns("Jane", todoOwnedBy: "Jane Doe", myName: "John Doe"))
    }

    /// A note in brackets after a name isn't part of it: the meeting's header leaves it out, and the
    /// person it links to is the one the name without it names.
    @Test func aNoteInBracketsAfterANameIsSetAside() throws {
        #expect(plainName("Jane Doe (Acme)") == "Jane Doe" && plainName(" Jane Doe  (Acme, London) ") == "Jane Doe")
        #expect(plainName("Jane Doe") == "Jane Doe")
        // Only at the end, and a name that's nothing else keeps it.
        #expect(plainName("Jane (JD) Doe") == "Jane (JD) Doe" && plainName("(guest)") == "(guest)")
        #expect(personKey("Jane Doe (Acme)") == personKey("jane doe") && personKey("Jane Doe (Acme)") == personKey("Jane Doe (Globex)"))
        // Brackets are all that's set aside: another spelling is still another person.
        #expect(personKey("John (Acme)") != personKey("John Smith (Acme)"))

        let folder = TestMeetings()
        defer { folder.remove() }
        try folder.write("2026-11-19 1000 Pitch", .todo, "- [ ] Send the quote — Jane Doe (Acme)\n- [ ] Read the brief — Jane\n",
                         meta: #"{"title":"Pitch","startedAt":"2026-11-19T10:00:00.000Z","participants":["John Doe","Jane Doe (Acme)"]}"#)
        try folder.write("2026-11-12 0900 Catch-up", .todo, "- [x] Share the notes — Jane Doe\n",
                         meta: #"{"title":"Catch-up","startedAt":"2026-11-12T09:00:00.000Z","participants":["John Doe","Jane Doe"]}"#)
        let meetings = Meetings(root: folder.root)
        let tree = meetings.tree(), items = allTodoItems(meetings.allTodos(in: tree))
        // The header's "Jane Doe" and a to-do's "Jane Doe (Acme)" open the one page, with both meetings and both to-dos.
        let page = personPage("Jane Doe", in: tree, items: items, myName: "John Doe")
        #expect(page.meetings.map(\.path) == ["2026-11-19 1000 Pitch", "2026-11-12 0900 Catch-up"])
        #expect(page.open.map(\.todo.text) == ["Send the quote"] && page.done.map(\.todo.text) == ["Share the notes"])
        #expect(personPage("Jane Doe (Acme)", in: tree, items: items, myName: "John Doe") == page)
        // Named without the note, though the newest meeting writes it.
        #expect(page.name == "Jane Doe")
        #expect(owns("Jane Doe", todoOwnedBy: "Jane Doe (Acme)", myName: "John Doe") && owns("Jane Doe (Acme)", todoOwnedBy: "jane doe", myName: "John Doe"))
        #expect(!owns("Jane Doe (Acme)", todoOwnedBy: "Jane", myName: "John Doe"))
        // Your own name with a note after it is still you.
        #expect(owns("John Doe (me)", todoOwnedBy: "John", myName: "John Doe"))
    }

    /// Your own page has the to-dos the To-dos page lists under Mine: your first name alone counts for you.
    @Test func yourOwnNameHasAPage() throws {
        let (folder, tree, items) = try library()
        defer { folder.remove() }
        let mine = personPage("John Doe", in: tree, items: items, myName: "John Doe")
        #expect(mine.meetings.count == 3)
        #expect(mine.open.map(\.todo.text) == ["Write it up", "Review the plan"])
        #expect(Set(mine.open.map(\.todo.owner)) == ["John Doe", "John"])
        #expect(mine.open.allSatisfy { isMe($0.todo.owner, "John Doe") })
        // "John" alone is still his own person: in no meeting under that name, with the to-do that names him.
        let short = personPage("John", in: tree, items: items, myName: "John Doe")
        #expect(short.meetings.isEmpty && short.open.map(\.todo.text) == ["Review the plan"])
        // Someone else called John isn't you.
        #expect(!owns("John Smith", todoOwnedBy: "John", myName: "John Doe"))
        #expect(isMe(" john ", "John Doe") && isMe("JOHN DOE", "John Doe") && !isMe("John Smith", "John Doe") && !isMe("", "John Doe") && !isMe("John", ""))
    }

    @Test func todosAreLeftOutWhenTheyAreTurnedOff() throws {
        let (folder, tree, items) = try library()
        defer { folder.remove() }
        let page = personPage("Jane Doe", in: tree, items: items, myName: "John Doe", todos: false)
        #expect(page.open.isEmpty && page.done.isEmpty)
        #expect(page.meetings.count == 2)
        // Known only by a to-do, they have nothing to show.
        try folder.write("2026-11-14 0900 Aside", .todo, "- [ ] Send the contract — Richard Roe\n")
        let meetings = Meetings(root: folder.root)
        let all = allTodoItems(meetings.allTodos())
        #expect(personPage("Richard Roe", in: meetings.tree(), items: all, myName: "John Doe").open.count == 1)
        #expect(personPage("Richard Roe", in: meetings.tree(), items: all, myName: "John Doe", todos: false).isEmpty)
    }

    @Test func someoneNobodyHasMetHasAnEmptyPage() throws {
        let (folder, tree, items) = try library()
        defer { folder.remove() }
        let page = personPage(" Richard Roe ", in: tree, items: items, myName: "John Doe")
        #expect(page.isEmpty && page.name == "Richard Roe")
        // No name is nobody, not everyone whose to-do has no owner.
        #expect(personPage("  ", in: tree, items: items + allTodoItems([MeetingTodos(path: "", title: "To-dos", startedAt: nil, todo: "- [ ] No owner\n")]), myName: "John Doe").isEmpty)
        // Before the Meetings folder has been read there's no tree.
        #expect(personPage("Jane Doe", in: nil, items: [], myName: "John Doe").isEmpty)
    }

    @Test func thePeoplePageListsEveryoneFromMeetingsAndVoices() throws {
        let (folder, tree, items) = try library()
        defer { folder.remove() }
        let voices = [KnownVoice(name: "Jane Doe", calls: 2, lastSaved: nil, email: "jane@example.com"),
                      // A second voice going by the same name, and one who's in no saved meeting.
                      KnownVoice(name: "Jane Doe (Acme)", calls: 1, lastSaved: nil, email: nil),
                      KnownVoice(name: "Mary Major", calls: 1, lastSaved: nil, email: nil)]
        let listed = people(in: tree, voices: voices, items: items, myName: "John Doe")
        // Whoever was met most recently first (by name within one meeting), then those in no meeting.
        #expect(listed.map(\.name) == ["Jane Doe", "John Doe", "Joe Bloggs", "Jane", "Jane Doe (Acme)", "Mary Major"])
        #expect(listed.map(\.meetings) == [2, 3, 1, 1, 0, 0])
        #expect(listed.map(\.lastMet) == ["2026-11-12T09:00:00.000Z", "2026-11-12T09:00:00.000Z", "2026-11-05T14:00:00.000Z", "2026-10-01T10:00:00.000Z", nil, nil]
            .map { $0.flatMap { parseISO($0) } })
        // Open to-dos only. Yours include the one under your first name; "Jane" isn't Jane Doe.
        #expect(listed.map(\.openTodos) == [3, 2, 1, 1, 0, 0])
        #expect(listed.map { $0.voice?.name } == ["Jane Doe", nil, nil, nil, "Jane Doe (Acme)", "Mary Major"])
        #expect(Set(listed.map(\.id)).count == listed.count)
        // To-dos turned off: nobody has any counted. Before the folder is read: only the voices.
        #expect(people(in: tree, voices: voices, items: items, myName: "John Doe", todos: false).allSatisfy { $0.openTodos == 0 })
        #expect(people(in: nil, voices: voices, items: [], myName: "John Doe").map(\.name) == ["Jane Doe", "Jane Doe (Acme)", "Mary Major"])
    }

    @Test func todosAreListedEarliestDueFirst() {
        let newer = MeetingTodos(path: "b", title: "B", startedAt: parseISO("2026-11-12T09:00:00.000Z"), todo: "")
        let older = MeetingTodos(path: "a", title: "A", startedAt: parseISO("2026-11-05T09:00:00.000Z"), todo: "")
        func item(_ text: String, _ meeting: MeetingTodos, due: String?) -> TodoItem {
            TodoItem(todo: Todo(line: 0, done: false, text: text, owner: "", due: "", stamp: ""), meeting: meeting, dueDate: due.flatMap { parseISO($0) })
        }
        let items = [item("no date, older", older, due: nil), item("later", older, due: "2026-11-20T00:00:00.000Z"),
                     item("no date, newer", newer, due: nil), item("sooner", newer, due: "2026-11-10T00:00:00.000Z")]
        #expect(items.sorted(by: dueFirst).map(\.todo.text) == ["sooner", "later", "no date, newer", "no date, older"])
    }
}
