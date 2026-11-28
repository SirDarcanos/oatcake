import OatcakeCore
import SwiftUI

/// A person's page: the meetings they were in, newest first, and the to-dos they own. All of it is
/// what the Meetings folder already says (each meeting's people, each to-do's owner): nothing about
/// anyone is looked up anywhere.
struct PersonView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    /// How many open to-dos the list below has just now: a tick there shows in it before the app has
    /// read the file back, and the count under the name goes with the list. nil until the list is on screen.
    @ViewState private var openListed: Int?
    let name: String

    var body: some View {
        let todos = model.config.todosEnabled
        let page = personPage(name, in: model.library.tree, items: model.library.todoItems, myName: model.config.myName, todos: todos)
        ScrollView {
            // Lazy: your own page lists every meeting you've saved.
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    Avatar(name: page.name, size: 44)
                    VStack(alignment: .leading, spacing: 4) {
                        PageTitle(text: page.name)
                        if !page.isEmpty { Text(counts(meetings: page.meetings.count, open: todos ? openListed ?? page.open.count : nil)).foregroundStyle(.secondary) }
                    }
                }
                if model.library.tree == nil {
                    // The Meetings folder is still being read, just after launch: not "nobody of this name".
                    EmptyView()
                } else if page.isEmpty {
                    nobody(todos: todos)
                } else {
                    heading("Meetings")
                    if page.meetings.isEmpty {
                        Text("No meetings under this name.").foregroundStyle(.secondary)
                    }
                    ForEach(page.meetings) { meeting in
                        if meeting.id != page.meetings.first?.id { Divider() }
                        row(meeting)
                    }
                    if todos {
                        heading("To-dos")
                        // The To-dos page's own rows, ticked and undone as they are there.
                        TodosView(person: name)
                    }
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(page.name)
        .onPreferenceChange(OpenTodosListed.self) { [listed = $openListed] count in listed.wrappedValue = count }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.scaled(.title2, textScale, weight: .bold)).accessibilityAddTraits(.isHeader)
            .padding(.top, 28)
            .padding(.bottom, 8)
    }

    /// "3 meetings · 1 open to-do", under their name. `open` is nil with to-dos turned off.
    private func counts(meetings: Int, open: Int?) -> String {
        [meetings == 0 ? "No meetings" : "\(meetings) meeting\(meetings == 1 ? "" : "s")",
         open.map { $0 == 0 ? "No open to-dos" : "\($0) open to-do\($0 == 1 ? "" : "s")" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// One of their meetings, written as the meeting list writes it. Clicking it opens the meeting.
    private func row(_ meeting: TreeNode) -> some View {
        let date = meetingDate(meeting), folder = parentOf(meeting.path)
        let spoken = [meetingTitle(meeting), date.map { "\(shortDay($0)), \(timeOfDay($0))" }, folder.isEmpty ? nil : "in \(folderPath(folder))"]
            .compactMap { $0 }.joined(separator: ", ")
        return Button { model.openMeeting(meeting.path) } label: {
            MeetingListRow(meeting: meeting, everything: true)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open this meeting")
        .accessibilityLabel(spoken)
    }

    /// Nobody of this name has been met: no meetings and no to-dos.
    private func nobody(todos: Bool) -> some View {
        VStack(spacing: 6) {
            Text(todos ? "No meetings or to-dos under this name." : "No meetings under this name.")
            Text("A person’s page lists the meetings saved with their name\(todos ? " and the to-dos they own" : ""). If a meeting has them under another spelling, choose Rename People… in that meeting’s ⋯ menu.")
                .font(.callout)
        }
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}
