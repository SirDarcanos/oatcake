import OatcakeCore
import SwiftUI

/// Over Home and a meeting, at the toolbar's trailing end: opens Ask's column, as ⌘L does. While the
/// column is open, the toggle over it closes it, so this isn't shown then.
struct AskButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.toggleAsk() } label: { Label("Ask", systemImage: "bubble.left") }
            .labelStyle(.titleAndIcon)
            .help("Ask about your meetings (⌘L)")
    }
}

/**
 * Ask, in a column down the right of the window: the conversation at the window's full height, the
 * field alone at the bottom, and over them, in the column's own part of the toolbar, its title with
 * what it looks through, New chat, and the toggle that closes it. The column is solid, not glass: it
 * holds answers to read, and glass let the page show through them.
 */
struct AskInspector: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @ViewState private var draft = ""
    /// From Home, the people in the most meetings: counted when the Meetings folder has been read,
    /// not as each letter of a question is typed.
    @ViewState private var homePeople: [String] = []
    @FocusState private var focused: Bool
    @AppStorage(TextScale.key) private var textScale = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The meeting a question is asked beside, or nil on Home.
    private var path: String? { model.openMeetingPath }

    var body: some View {
        let chat = model.ask
        VStack(spacing: 0) {
            conversation(chat)
            Divider()
            field(chat).padding(12)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .toolbar { header(chat) }
        // Escape closes Ask wherever the keyboard is, as Hide did when Ask floated over the page; not
        // while search is over the window, when Escape is search's. Find's Done leaves Escape to this
        // while Ask is open.
        .background {
            // Only its key: it can't be seen, clicked, tabbed to or read out.
            Button("Hide Ask") { close() }
                .keyboardShortcut(model.askShown && !model.searching ? .cancelAction : nil)
                .frame(width: 0, height: 0)
                .opacity(0)
                .allowsHitTesting(false)
                .focusable(false)
                .accessibilityHidden(true)
        }
        .onKeyPress(.escape) {
            close()
            return .handled
        }
        .environment(\.openURL, OpenURLAction { url in
            guard let rel = meetingPath(from: url), model.library.tree?.find(rel)?.kind == .meeting else { return .discarded }
            let stamp = meetingStamp(from: url)
            // The time clicked is marked: its chip here, and the line it opens in the transcript. A
            // link to a whole meeting has no line to mark.
            chat.activeCitation = stamp.map { AskCitation(path: rel, stamp: $0) }
            model.openMeeting(rel, jump: stamp.map { Jump(tab: .transcript, stamp: $0) })
            return .handled
        })
        // Counted again when your name changes too: you're the one left out of the list.
        .task(id: "\(model.library.diskVersion) \(model.config.myName) \(path == nil)") {
            if path == nil { homePeople = askPeople(model.library.tree?.allMeetings ?? [], besides: model.config.myName) }
        }
        .onAppear { takeKeyboard() }
        .onChange(of: chat.open) { takeKeyboard() }
        // VoiceOver hears nothing of an answer arriving unless it's told.
        .onChange(of: chat.turns.last.map { !$0.running } ?? false) { _, finished in
            guard finished, let last = chat.turns.last, !last.stopped else { return }
            announce(last.answer != nil ? "Answer ready" : "Couldn’t answer. \(explainModelError(last.error ?? ""))")
        }
    }

    private func close() {
        model.ask.open = false
        focused = false
    }

    /// The field takes the keyboard when the column has just been opened (the Ask button, ⌘L).
    private func takeKeyboard() {
        guard model.ask.open, model.ask.wantsKeyboard else { return }
        model.ask.wantsKeyboard = false
        // Once the field is in the window: the column may only now be being made.
        Task { focused = true }
    }

    // MARK: Header

    /// In the column's part of the toolbar: "Ask" with what it looks through under it, as the meeting
    /// list has its folder's name with how many meetings; New chat; and the toggle that closes it.
    /// Only while the column shows: closed, it's kept, and its toolbar items would join the window's.
    @ToolbarContentBuilder private func header(_ chat: AskChat) -> some ToolbarContent {
        if model.askShown {
            ToolbarItem(placement: .automatic) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Ask").font(.headline).accessibilityAddTraits(.isHeader)
                    scopeMenu
                }
            }
            .withoutCapsule()
            if #available(macOS 26, *) { ToolbarSpacer(.flexible) }
            ToolbarItem(placement: .automatic) {
                Button("New chat") {
                    chat.newChat(meetingOpen: path != nil)
                    focused = true
                }
                .disabled(chat.running != nil)
                .help("Start a new conversation")
            }
            // Two buttons, not one glass capsule shared between them.
            if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
            ToolbarItem(placement: .automatic) {
                Toggle(isOn: Binding(get: { model.askShown }, set: { if !$0 { close() } })) {
                    Label("Show Ask", systemImage: "sidebar.trailing")
                }
                .toggleStyle(.button)
                .help("Hide Ask (⌘L)")
            }
        }
    }

    /**
     * What the menu offers besides everything: This meeting, while one is open; one folder (the open
     * meeting's, or from Home the one the meeting list last showed); and people (the open meeting's,
     * or from Home those in the most meetings). The one chosen stays on offer wherever you've gone
     * since, so the menu can show it.
     */
    private var scopes: (folders: [AskScope], people: [AskScope]) {
        let folder = path.map(parentOf) ?? model.folder
        let names = if let path {
            model.library.tree?.find(path).map { askPeople([$0], besides: model.config.myName) } ?? []
        } else {
            homePeople
        }
        var folders = folder.isEmpty ? [] : [AskScope.folder(folder)]
        var people = names.map(AskScope.person)
        let chosen = model.ask.scope
        if case .folder = chosen, !folders.contains(chosen) { folders.append(chosen) }
        if case .person = chosen, !people.contains(chosen) { people.insert(chosen, at: 0) }
        return (folders, people)
    }

    /// Says what Ask looks through, and changes it for the rest of the conversation.
    private var scopeMenu: some View {
        let offered = scopes
        let scope = model.ask.scope
        return Menu {
            Picker("Ask looks through", selection: Binding(get: { model.ask.scope }, set: { model.ask.scope = $0 })) {
                if path != nil { Text(AskScope.thisMeeting.label).tag(AskScope.thisMeeting) }
                ForEach(offered.folders, id: \.self) { Text($0.label).tag($0) }
                Text(AskScope.everything.label).tag(AskScope.everything)
                if !offered.people.isEmpty {
                    Divider()
                    ForEach(offered.people, id: \.self) { Text($0.label).tag($0) }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(scope.label)
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .fixedSize()
        // The words shown stay in what's read out, so it can be asked for by them.
        .accessibilityLabel("Ask looks through: \(scope.label)")
        .help("What Ask reads to answer. New chat starts again on This meeting beside a meeting, or All meetings on Home.")
    }

    // MARK: Conversation

    private var scale: CGFloat { TextScale.clamped(textScale) }

    /// From Home, Ask finds calls by the words in the question, so these name the latest calls.
    private var homeSuggestions: [String] {
        let latest = newestIn(model.library.tree, 2).map(meetingTitle)
        guard let newest = latest.first else { return [] }
        var questions = ["What did we decide in “\(newest)”?", "Who said they’d follow up after “\(newest)”, and on what?"]
        if latest.count > 1 { questions.append("What’s still open from “\(latest[1])”?") }
        return questions
    }

    /// Beside a meeting. Earlier meetings are only asked about when Ask looks through more than this one.
    private var meetingSuggestions: [String] {
        ["What did we decide in this call?"]
            + (model.ask.scope == .thisMeeting ? [] : ["What’s still open from earlier meetings like this one?"])
            + ["Who said they’d follow up, and on what?"]
    }

    private func conversation(_ chat: AskChat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(chat.turns) { turn in
                        VStack(alignment: .leading, spacing: 18) {
                            if turn.id != chat.turns.first?.id { Divider() }
                            turnView(turn, cited: chat.activeCitation)
                        }
                        .id(turn.id)
                    }
                    if chat.turns.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(chat.scope == .thisMeeting ? "Ask anything about this meeting. Answers link to the moments they draw on."
                                 : "Ask anything across your meetings. Answers link to the meetings they draw on.")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            // Yours first, by the names you gave them, then Oatcake's own.
                            ForEach(model.config.askQuestionChoices, id: \.self) { saved in
                                Button(saved.name) { submit(saved.question) }.buttonStyle(.link).help(saved.question.trimmed)
                            }
                            ForEach(path == nil ? homeSuggestions : meetingSuggestions, id: \.self) { q in
                                Button(q) { submit(q) }.buttonStyle(.link).multilineTextAlignment(.leading)
                            }
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Show the newest question at the top, so a long answer is read from its start.
            .onChange(of: chat.turns.count) {
                if let last = chat.turns.last { withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(last.id, anchor: .top) } }
            }
        }
    }

    private func turnView(_ turn: AskTurn, cited: AskCitation?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(turn.question)
                .font(.system(size: 14 * scale, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let answer = turn.answer {
                // One piece of text, so the whole answer (or any stretch of it) can be selected and copied.
                SelectableMarkdown(markdown: answerMarkdown(answer), fontSize: 14 * scale, cited: cited) { close() }
                    // The text asks for 400 points when asked how narrow it can go, which is wider
                    // than this column: it's given the column's width instead.
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            } else if let error = turn.error {
                ModelError(raw: error).foregroundStyle(.red).textSelection(.enabled)
            } else if turn.stopped {
                Text("Stopped.").foregroundStyle(.secondary)
            } else {
                // The elapsed-time counter while an answer is on its way.
                TimelineView(.periodic(from: turn.startedAt, by: 1)) { context in
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("\(turn.step ?? "Thinking")…").lineLimit(1)
                        Text(shortDuration(context.date.timeIntervalSince(turn.startedAt))).monospacedDigit()
                    }
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Field

    private var placeholder: String {
        if !model.ask.turns.isEmpty { return "Ask a follow-up…" }
        if path == nil { return "Ask about your meetings…" }
        return model.ask.scope == .thisMeeting ? "Ask about this meeting…" : "Ask about this meeting, or any other…"
    }

    /// The field alone at the bottom: glass, as the controls floating over a page are, on the column's
    /// solid strip.
    private func field(_ chat: AskChat) -> some View {
        HStack(spacing: 8) {
            TextField(placeholder, text: $draft)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { submit() }
            savedMenu
            if chat.running != nil {
                Button { chat.cancel() } label: { Image(systemName: "stop.fill").font(.system(size: 10)) }
                    .buttonStyle(RoundButtonStyle(filled: true)).help("Stop").accessibilityLabel("Stop")
            } else {
                Button { submit() } label: { Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)) }
                    .buttonStyle(RoundButtonStyle(filled: !draft.trimmed.isEmpty)).help("Send (Return)").accessibilityLabel("Send")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(minHeight: 40)
        .floatingGlass(in: Capsule())
    }

    /// Your saved questions (Settings › Summaries), on the field whatever the conversation has come to.
    private var savedMenu: some View {
        let saved = model.config.askQuestionChoices
        return Menu {
            ForEach(saved, id: \.self) { question in
                Button(question.name) { submit(question.question) }.disabled(model.ask.running != nil)
            }
            if saved.isEmpty { Text("No saved questions yet") }
            Divider()
            Button("Edit Saved Questions…") { showSettingsPane(.summaries, openSettings) }
        } label: {
            // The symbol's own description is what's read out as the menu's (it was "bookmark", beside the
            // menu's name), so the image is made with the description to give.
            Image(nsImage: NSImage(systemSymbolName: "bookmark", accessibilityDescription: "Saved questions") ?? NSImage())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Saved questions")
        .help("Saved questions")
    }

    private func submit(_ text: String? = nil) {
        let question = (text ?? draft).trimmed
        guard !question.isEmpty, model.ask.running == nil else { return }
        // Only what was typed is cleared by sending it: a saved question or a suggestion can be
        // chosen part-way through typing another, which stays in the field.
        if text == nil { draft = "" }
        model.ask.send(question, meeting: path, config: model.config, downloads: model.downloads, meetings: model.library.meetings)
    }
}

private struct RoundButtonStyle: ButtonStyle {
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(filled ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .frame(width: 28, height: 28)
            .background(Circle().fill(filled ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.fill)))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
