import OatcakeCore
import SwiftUI

/// The palette, to choose someone's colour from: it's theirs on every screen from then on.
private struct ColorChoice: View {
    let name: String
    let done: () -> Void

    var body: some View {
        let chosen = chosenColor(name)
        let palette = SwatchColour.allCases
        ColourSwatchPopover(title: "\(name)’s colour", selected: chosen.map { palette[$0] }, choose: { colour in
            chooseColor(palette.firstIndex(of: colour), for: name)
            done()
        }, reset: chosen == nil ? nil : {
            chooseColor(nil, for: name)
            done()
        })
    }
}

/**
 * People: everyone named in a saved meeting, and everyone whose voice Oatcake recognises. Clicking
 * someone opens their page (the meetings they were in and the to-dos they own). Their ⋯ menu chooses
 * their colour and, for a voice Oatcake recognises, renames, merges or forgets it and removes its
 * email address: what Settings › People used to list.
 */
struct PeopleView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    /// Listed by name, rather than whoever was met most recently first.
    @AppStorage("peopleByName") private var byName = false
    /// The voices Oatcake recognises: nil until they've been read.
    @ViewState private var voices: [KnownVoice]?
    /// Everyone listed, as last worked out: when the Meetings folder, the voices or your name change,
    /// not each time the page is drawn (every letter typed into Rename draws it).
    @ViewState private var everyone: [PersonSummary] = []
    @ViewState private var renaming: KnownVoice?
    @ViewState private var forgetting: KnownVoice?
    /// Who's being merged, and into whom: asked first, as the two can't be told apart again.
    @ViewState private var merging: (voice: KnownVoice, into: KnownVoice, dropsOldest: Bool)?
    /// Whose colour is being chosen (their row's ID).
    @ViewState private var coloring: String?
    @ViewState private var draft = ""

    var body: some View {
        let todos = model.config.todosEnabled
        let listed = byName ? everyone.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } : everyone
        let known = everyone.filter { $0.voice != nil }.count
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                PageTitle(text: "People")
                // Until the Meetings folder and the voices have been read, just after launch: not "nobody".
                if model.library.tree != nil, voices != nil {
                    if listed.isEmpty {
                        Text("Nobody yet. People are listed here once a meeting is saved with their names.")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 40)
                    } else {
                        Text("\(listed.count == 1 ? "1 person" : "\(listed.count) people") from your meetings\(known == 0 ? "" : ", \(known) recognised by voice"). Click someone for their meetings\(todos ? " and to-dos" : "").")
                            .foregroundStyle(.secondary).padding(.top, 6).padding(.bottom, 14)
                        ForEach(listed) { person in
                            if person.id != listed.first?.id { Divider() }
                            row(person, todos: todos)
                        }
                    }
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Picker("Sort by", selection: $byName) {
                    Text("Most recent first").tag(false)
                    Text("By name").tag(true)
                }
                .fixedSize()
                // Named here too: alone in its toolbar item, the picker was read out as its arrows' image.
                .accessibilityLabel("Sort by")
            }
        }
        // Read off the main thread, and again when a meeting is saved: that's when a voice is learnt.
        .task(id: model.library.diskVersion) { voices = await Task.detached { knownVoices() }.value }
        .onChange(of: Source(disk: model.library.diskVersion, voices: voices, me: model.config.myName, todos: todos), initial: true) {
            // A label like "Voice 2" is someone different in each meeting, so it isn't a person here.
            everyone = people(in: model.library.tree, voices: voices ?? [], items: model.library.todoItems, myName: model.config.myName, todos: todos)
                .filter { isAPerson($0.name) }
        }
        .alert("Rename \(renaming?.name ?? "")", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $draft)
            Button("Rename") {
                if let voice = renaming {
                    change {
                        try renameVoice(voice.name, to: draft)
                        carryChosenColor(from: voice.name, to: draft.trimmed)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let voice = renaming, draft.trimmed != voice.name, (voices ?? []).contains(where: { $0.name == draft.trimmed }) {
                Text("\(draft.trimmed) is already here: the two become one person.")
            } else {
                Text("The name Oatcake uses when it recognises their voice from now on. Meetings already saved keep the name they were saved with: Rename People… in a meeting’s ⋯ menu changes it there.")
            }
        }
        .alert(merging.map { "Merge \($0.voice.name) into \($0.into.name)?" } ?? "", isPresented: Binding(get: { merging != nil }, set: { if !$0 { merging = nil } })) {
            Button("Merge", role: .destructive) {
                if let m = merging {
                    change {
                        try mergeVoice(m.voice.name, into: m.into.name)
                        carryChosenColor(from: m.voice.name, to: m.into.name)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let m = merging {
                Text("Oatcake recognises both voices as \(m.into.name) from now on, and \(m.voice.name)’s voice is no longer kept apart. Meetings already saved keep the names they have."
                     + (m.dropsOldest ? " Oatcake keeps \(maxSamplesPerPerson) fingerprints for one person, so the oldest of theirs go." : ""))
            }
        }
        .alert("Forget \(forgetting?.name ?? "")’s voice?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button("Forget", role: .destructive) { if let voice = forgetting { change { try forgetVoice(voice.name) } } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Oatcake won’t recognise their voice or suggest their name any more, and their email address goes too. Meetings already saved aren’t changed, so anyone in one stays listed here.")
        }
    }

    /// What the list is worked out from. A to-do ticked or a meeting saved changes the Meetings
    /// folder, which is read again and counted in `disk`.
    private struct Source: Equatable {
        var disk: Int
        var voices: [KnownVoice]?
        var me: String
        var todos: Bool
    }

    /// One person: clicking anywhere but their menu opens their page.
    private func row(_ person: PersonSummary, todos: Bool) -> some View {
        let me = personKey(person.name) == personKey(model.config.myName)
        let what = todos ? "meetings and to-dos" : "meetings"
        return HStack(spacing: 12) {
            Button { model.openPerson(person.name) } label: {
                HStack(spacing: 12) {
                    Avatar(name: person.name, size: 32)
                        .popover(isPresented: Binding(get: { coloring == person.id }, set: { if !$0 { coloring = nil } }), arrowEdge: .bottom) {
                            ColorChoice(name: person.name) { coloring = nil }
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(person.name).fontWeight(.medium).lineLimit(1)
                            if me { Text("You").foregroundStyle(.secondary) }
                        }
                        .font(.scaled(.body, textScale))
                        Text(detail(person, todos: todos)).font(.scaled(.callout, textScale)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(me ? "Show your \(what)" : "Show \(person.name)’s \(what)")
            .accessibilityLabel("\(person.name)\(me ? ", you" : ""), \(detail(person, todos: todos))")
            if let voice = person.voice {
                Image(systemName: "waveform").foregroundStyle(.secondary)
                    .help(recognised(voice))
                    .accessibilityLabel(recognised(voice))
            }
            Menu {
                actions(person)
            } label: {
                Image(systemName: "ellipsis").accessibilityLabel("More")
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More for \(person.name)")
            .help(person.voice == nil ? "Show their \(what) or choose their colour" : "Show their \(what), choose their colour, or rename, merge or forget their voice")
        }
        .padding(.vertical, 8)
        .contextMenu { actions(person) }
    }

    /// What can be done about one person, in their ⋯ menu and when they're right-clicked.
    @ViewBuilder private func actions(_ person: PersonSummary) -> some View {
        Button("Show Meetings") { model.openPerson(person.name) }
        Button("Choose Colour…") { coloring = person.id }
        if let voice = person.voice {
            let others = (voices ?? []).filter { $0.name != voice.name }
            Divider()
            Button("Rename…") {
                draft = voice.name
                renaming = voice
            }
            if !others.isEmpty {
                // Two people Oatcake recognises become one, under the name picked.
                Menu("Merge Into") {
                    ForEach(others) { other in
                        Button(other.name) { merging = (voice, other, mergedFingerprints(voice.name, into: other.name) > maxSamplesPerPerson) }
                    }
                }
            }
            Button("Forget Voice…") { forgetting = voice }
            if voice.email != nil { Button("Remove Email") { change { try removeVoiceEmail(voice.name) } } }
        }
    }

    /// "3 meetings · last 24 Nov · 2 open to-dos · jane@example.com", under their name.
    private func detail(_ person: PersonSummary, todos: Bool) -> String {
        let meetings = person.meetings == 0 ? "No saved meetings" : "\(person.meetings) meeting\(person.meetings == 1 ? "" : "s")"
        return [meetings,
                person.lastMet.map { "last \(compactDate($0))" },
                todos && person.openTodos > 0 ? "\(person.openTodos) open to-do\(person.openTodos == 1 ? "" : "s")" : nil,
                // Their address from a calendar invite, if a call has given them one. It stays on this Mac.
                person.voice?.email]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// What the voice mark beside someone says.
    private func recognised(_ voice: KnownVoice) -> String {
        if voice.calls == 0 { return "Oatcake will recognise their voice again after the next call you save with them" }
        let calls = "Oatcake recognises their voice, from \(voice.calls) call\(voice.calls == 1 ? "" : "s")"
        return voice.lastSaved.map { "\(calls), last \(compactDate($0))" } ?? calls
    }

    /// A change to the voices Oatcake keeps. One that couldn't be made is said in a note; either way
    /// the list is read again.
    private func change(_ work: () throws -> Void) {
        do { try work() } catch { model.toast(error.localizedDescription, isError: true) }
        voices = knownVoices()
        // Someone forgotten, or an email address removed or moved to another name: their photo goes or moves too.
        model.photos.refresh()
    }
}
