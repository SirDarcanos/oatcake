// People, as the Meetings folder has them: who was in each meeting (meeting.json's participants) and
// who owns each to-do. Nothing about anyone is looked up anywhere else.

import Foundation

/// A name without what's in brackets after it: "Jane Doe" for "Jane Doe (Acme)". The brackets are a
/// note typed with the name in Who's who or Rename People, not part of it: a meeting's header has
/// always left them out, and so do avatars' initials. A name that is nothing but brackets stays as it is.
public func plainName(_ name: String) -> String {
    let plain = name.trimmed.replacingOccurrences(of: #"\s*\(.*\)$"#, with: "", options: .regularExpression).trimmed
    return plain.isEmpty ? name.trimmed : plain
}

/// A name as people are told apart by it: case, the space around it and a note in brackets after
/// it don't count, so "Jane Doe (Acme)" in one meeting is the Jane Doe who owns a to-do in another.
/// Nothing else is folded away: "John" and "John Smith" are two people until one of them is renamed.
public func personKey(_ name: String) -> String { plainName(name).lowercased() }

/// Is this owner you? "John" counts for "John Smith".
public func isMe(_ owner: String?, _ myName: String) -> Bool {
    guard let owner = owner?.trimmed.lowercased(), !owner.isEmpty, !myName.isEmpty else { return false }
    return [myName.lowercased(), (myName.split(separator: " ").first.map(String.init) ?? myName).lowercased()].contains(owner)
}

/// Whether a to-do with this owner is `person`'s. Yours are the ones the To-dos page lists under
/// Mine, so your first name alone counts for you there; anyone else's carry their name.
public func owns(_ person: String, todoOwnedBy owner: String, myName: String) -> Bool {
    let key = personKey(person)
    guard !key.isEmpty else { return false }
    return personKey(owner) == key || (key == personKey(myName) && isMe(owner, myName))
}

/// What a person's page shows.
public struct PersonPage: Equatable, Sendable {
    /// Their name as the newest meeting they were in writes it, or else as it was asked for, in
    /// either case without what's in brackets after it.
    public var name: String
    /// The meetings they were in, newest first.
    public var meetings: [TreeNode]
    /// The to-dos they own, each with its meeting, earliest due first.
    public var open: [TodoItem]
    public var done: [TodoItem]

    /// Nobody of this name has been met: no meetings, and no to-dos.
    public var isEmpty: Bool { meetings.isEmpty && open.isEmpty && done.isEmpty }
}

/**
 * A person's page, from the tree as it was last read and every to-do (`items`). With `todos` false
 * (to-dos turned off in Settings), only their meetings. Your own name has a page like anyone else's.
 */
public func personPage(_ name: String, in tree: TreeNode?, items: [TodoItem], myName: String, todos: Bool = true) -> PersonPage {
    let key = personKey(name)
    let meetings = key.isEmpty ? [] : (tree?.allMeetings ?? []).filter { $0.participants.contains { personKey($0) == key } }.sorted(by: newestFirst)
    let theirs = todos ? items.filter { owns(name, todoOwnedBy: $0.todo.owner, myName: myName) } : []
    let written = meetings.first?.participants.first { personKey($0) == key }
    return PersonPage(name: plainName(written ?? name), meetings: meetings,
                      open: theirs.filter { !$0.todo.done }.sorted(by: dueFirst),
                      done: theirs.filter { $0.todo.done }.sorted(by: dueFirst))
}

/// One person as the People page lists them.
public struct PersonSummary: Identifiable, Equatable, Sendable {
    /// One row each: their name as people are told apart by it (personKey), or, for a second voice
    /// that goes by the same name with another note in brackets after it, that voice's name in full.
    public var id: String
    /// Their name as the newest meeting they were in writes it, without what's in brackets after it.
    /// For someone in no meeting, the name their voice is known by.
    public var name: String
    /// How many saved meetings they were in, and when the newest of them was.
    public var meetings = 0
    public var lastMet: Date?
    /// The open to-dos they own. Yours include the ones under your first name alone.
    public var openTodos = 0
    /// Their voice, when Oatcake recognises it: what can be renamed, merged or forgotten.
    public var voice: KnownVoice?
}

/**
 * Everyone on the People page: each person named in a saved meeting, and each person Oatcake
 * recognises by voice, whether or not a saved meeting has them. Whoever was met most recently comes
 * first; people in no meeting come last, by name. You are one of them, as you have a page like anyone
 * else's. With `todos` false (to-dos turned off in Settings) nobody has any counted.
 */
public func people(in tree: TreeNode?, voices: [KnownVoice], items: [TodoItem], myName: String, todos: Bool = true) -> [PersonSummary] {
    // The same few names come round in meeting after meeting: each is worked out once.
    var keys: [String: String] = [:]
    func key(_ name: String) -> String {
        if let known = keys[name] { return known }
        let made = personKey(name)
        keys[name] = made
        return made
    }
    var found: [String: PersonSummary] = [:]
    // Newest first, so the first spelling met of a name is the newest meeting's.
    for meeting in (tree?.allMeetings ?? []).sorted(by: newestFirst) {
        var counted: Set<String> = [""]
        for name in meeting.participants where counted.insert(key(name)).inserted {
            found[key(name), default: PersonSummary(id: key(name), name: plainName(name), lastMet: meetingDate(meeting))].meetings += 1
        }
    }
    for voice in voices where !key(voice.name).isEmpty {
        let id = key(voice.name)
        if found[id] != nil, found[id]?.voice == nil {
            found[id]?.voice = voice
        } else if found[id] == nil {
            found[id] = PersonSummary(id: id, name: plainName(voice.name), voice: voice)
        } else {
            // "Jane Doe" and "Jane Doe (Acme)" are two voices and one page: the second has a row of
            // its own, under its name in full, so it can still be merged or forgotten.
            found["voice " + voice.name] = PersonSummary(id: "voice " + voice.name, name: voice.name.trimmed, voice: voice)
        }
    }
    if todos {
        let me = key(myName)
        for item in items where !item.todo.done {
            let owner = key(item.todo.owner)
            let whose = owner != me && isMe(item.todo.owner, myName) ? me : owner
            found[whose]?.openTodos += 1
        }
    }
    return found.values.sorted { a, b in
        if a.lastMet != b.lastMet { return (a.lastMet ?? .distantPast) > (b.lastMet ?? .distantPast) }
        return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }
}
