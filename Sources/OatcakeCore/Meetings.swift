// The Meetings folder on disk is the source of truth: a folder holding meeting.json is a meeting,
// any other folder is a folder you organise meetings into. Renames and moves here are plain
// filesystem renames, so Finder and the app stay in step.

import Foundation

public struct TreeNode: Identifiable, Equatable, Hashable, Sendable {
    public enum Kind: Sendable { case folder, meeting }
    public var name: String
    /// Path relative to the Meetings folder ("" for the root).
    public var path: String
    public var kind: Kind
    public var children: [TreeNode] = []
    /// Meetings only, from meeting.json.
    public var title: String?
    public var summaryTemplate: String?
    public var calendarIDs: [UUID]?
    /// The recurring calendar event it was recorded from (MeetingMeta.series).
    public var series: String?
    public var startedAt: Date?
    public var endedAt: Date?
    /// Imported from a Granola export.
    public var granola = false
    /// Who was in it, as meeting.json names them. Read with the tree, so a person's page needn't open every meeting.
    public var participants: [String] = []
    /// The summary's first line of prose.
    public var preview = ""
    public var id: String { path }

    public var subfolders: [TreeNode] { children.filter { $0.kind == .folder } }
    public var meetings: [TreeNode] { children.filter { $0.kind == .meeting } }

    public func find(_ path: String) -> TreeNode? {
        if self.path == path { return self }
        for child in children {
            if child.kind == .folder, path == child.path || path.hasPrefix(child.path + "/") { return child.find(path) }
            if child.path == path { return child }
        }
        return nil
    }

    /// Every meeting at any depth.
    public var allMeetings: [TreeNode] { kind == .meeting ? [self] : children.flatMap(\.allMeetings) }

    /// Every folder below this one, depth first.
    public var allFolders: [TreeNode] { subfolders.flatMap { [$0] + $0.allFolders } }
}

/// What meeting.json holds. Its other keys (granolaNote, recording) are kept when a meeting is retitled.
public struct MeetingMeta: Codable, Equatable, Sendable {
    public var title: String?
    public var startedAt: String?
    public var endedAt: String?
    public var participants: [String]?
    /// Local calendar identifiers only; never store feed addresses or calendar names with a meeting.
    public var calendarIDs: [UUID]?
    /// For a call recorded from a recurring calendar event, that event's UID, which its occurrences
    /// share (CalendarEvent.seriesId), so the series' later calls know their meetings by it, whatever
    /// they're called and wherever they're kept. The invite's own identifier and nothing more: never
    /// a calendar's address or name.
    public var series: String?
    public var source: String?
    /// The recording it was saved from (Oatcake's own recordings only).
    public var recording: String?
    /// The summary template it was last regenerated with, by name (Config.summaryTemplates). nil = the
    /// summary instructions.
    public var template: String?
    /// Seconds recorded, for a call that was paused: its end minus its start counts the time paused.
    /// nil for any other meeting, whose length is that.
    public var length: Double?
    public init() {}
}

public struct MeetingFiles: Equatable, Sendable {
    public var summary: String
    public var transcript: String
    public var notes: String
    public var todo: String
    /// The draft for sharing (Draft for Sharing…), in meetings it has been written for; "" elsewhere.
    public var draft: String
    /// The call's chapters (chapters.md), in meetings they've been written for; "" elsewhere.
    public var chapters: String
    public var meta: MeetingMeta
}

/// A meeting that a search found.
public struct SearchHit: Equatable, Sendable {
    public var path: String
    /// The file the line below is from. nil when every word is in the meeting's title or folder.
    public var file: MeetingFile?
    /// The first line with one of the words, as plain text, cut to start near the word.
    public var line = ""
    /// That line's time in the transcript ("12:34"), when it has one.
    public var stamp: String?
}

public enum MeetingFile: String, CaseIterable, Sendable {
    case summary = "summary.md", transcript = "transcript.md", notes = "notes.md", todo = "todo.md", draft = "draft.md"
    case chapters = "chapters.md"
}

/// The most folded text search keeps between searches. A bigger library has the rest read again each time.
private let searchCacheLimit = 64 << 20

/// When a file was last changed; nil when there's nothing there. Asked of every meeting each time the
/// tree is read, so without FileManager's dictionary of attributes.
private func modificationDate(_ file: URL) -> Date? {
    var info = stat()
    guard stat(file.path, &info) == 0 else { return nil }
    return Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1e9)
}

// Sendable by its lock: `root` never changes, and the caches below are only touched inside `lock`.
public final class Meetings: @unchecked Sendable {
    public let root: URL
    private let lock = NSLock()
    /// Previews, and what each meeting.json says, are re-read only when their file changes, since the
    /// tree is rebuilt on every change in the Meetings folder (Oatcake's own saves included). Dates
    /// in particular are slow to parse.
    private var previews: [String: (Date, String)] = [:]
    private var metas: [String: (Date, TreeNode)] = [:]
    /// Each file's text for search, with case and accents folded away, kept the same way: only the
    /// folded copy, as the text as written is needed only for a meeting that's found. Up to
    /// `searchCacheLimit` bytes of it, counted in `textBytes`.
    private var texts: [String: (modified: Date, folded: String)] = [:]
    private var textBytes = 0

    public init(root: URL) { self.root = root }

    private func preview(_ file: URL) -> String {
        guard let modified = modificationDate(file) else { return "" }
        if let cached = lock.withLock({ previews[file.path] }), cached.0 == modified { return cached.1 }
        let text = String(previewOf(readText(file)).prefix(240))
        lock.withLock { previews[file.path] = (modified, text) }
        return text
    }

    /// A meeting's node as meeting.json describes it, without its name, path or preview.
    private func meetingNode(_ file: URL, modified: Date) -> TreeNode {
        if let cached = lock.withLock({ metas[file.path] }), cached.0 == modified { return cached.1 }
        // A hand-edited meeting.json shouldn't hide the meeting.
        let meta = tryJSON(MeetingMeta.self, file)
        let node = TreeNode(name: "", path: "", kind: .meeting, title: meta?.title, summaryTemplate: meta?.template,
                            calendarIDs: meta?.calendarIDs, series: meta?.series, startedAt: parseISO(meta?.startedAt),
                            endedAt: parseISO(meta?.endedAt), granola: meta?.source == "granola",
                            participants: meta?.participants ?? [])
        lock.withLock { metas[file.path] = (modified, node) }
        return node
    }

    public func tree() -> TreeNode {
        let fm = FileManager.default
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        var found = Set<String>()
        func walk(_ rel: String) -> TreeNode? {
            // A link that leads out of the Meetings folder isn't listed: nothing could be read through it.
            guard let full = try? resolveInside(root, rel) else { return nil }
            let name = rel.isEmpty ? root.lastPathComponent : (rel as NSString).lastPathComponent
            // A meeting.json or summary.md that's a link out of the Meetings folder is as good as not there.
            if !rel.isEmpty, let metaFile = fileInside(root, full, "meeting.json"), let modified = modificationDate(metaFile) {
                found.insert(full.path)
                var node = meetingNode(metaFile, modified: modified)
                node.name = name
                node.path = rel
                node.preview = fileInside(root, full, "summary.md").map { preview($0) } ?? ""
                return node
            }
            let entries = (try? fm.contentsOfDirectory(at: full, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            var children = entries.filter { fm.isDirectory($0) }.compactMap { walk(rel.isEmpty ? $0.lastPathComponent : rel + "/" + $0.lastPathComponent) }
            // Folders first (A–Z), then meetings, newest first.
            children.sort {
                if $0.kind != $1.kind { return $0.kind == .folder }
                return $0.kind == .folder
                    ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    : $0.name > $1.name
            }
            return TreeNode(name: name, path: rel, kind: .folder, children: children)
        }
        let tree = walk("") ?? TreeNode(name: root.lastPathComponent, path: "", kind: .folder)
        // What was kept for meetings that have gone (renamed, moved, in the Trash) goes too.
        let inMeeting = { (file: String) in found.contains((file as NSString).deletingLastPathComponent) }
        lock.withLock {
            previews = previews.filter { inMeeting($0.key) }
            metas = metas.filter { inMeeting($0.key) }
            texts = texts.filter { inMeeting($0.key) }
            textBytes = texts.values.reduce(0) { $0 + $1.folded.utf8.count }
        }
        return tree
    }

    public func read(_ rel: String) throws -> MeetingFiles {
        let dir = try resolveInside(root, rel)
        // A file that's a link out of the Meetings folder reads as empty, as if it weren't there.
        let text = { (name: String) in fileInside(self.root, dir, name).map(readText) ?? "" }
        return MeetingFiles(summary: text("summary.md"), transcript: text("transcript.md"), notes: text("notes.md"),
                            todo: text("todo.md"), draft: text(MeetingFile.draft.rawValue), chapters: text(MeetingFile.chapters.rawValue),
                            meta: fileInside(root, dir, "meeting.json").flatMap { tryJSON(MeetingMeta.self, $0) } ?? MeetingMeta())
    }

    /// The saved recording, not the temporary tracks or speaker clips used to process a call.
    public func recordingAudio(_ rel: String) -> URL? {
        // The folder can't be a link out of the Meetings folder (resolveInside); the file can't be a link at all.
        guard !rel.isEmpty, let dir = try? resolveInside(root, rel) else { return nil }
        let file = dir.appendingPathComponent("audio.m4a")
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        return file
    }

    private func searchable(_ file: URL) -> String {
        guard let modified = modificationDate(file) else {
            lock.withLock { if let gone = texts.removeValue(forKey: file.path) { textBytes -= gone.folded.utf8.count } }
            return ""
        }
        if let cached = lock.withLock({ texts[file.path] }), cached.modified == modified { return cached.folded }
        var folded = foldedForSearch(readText(file))
        // Kept as UTF-8 in one piece, so counting words in it (wordCounts) doesn't copy it each time.
        folded.makeContiguousUTF8()
        lock.withLock {
            let before = texts.removeValue(forKey: file.path)?.folded.utf8.count ?? 0
            textBytes -= before
            if textBytes + folded.utf8.count <= searchCacheLimit {
                texts[file.path] = (modified, folded)
                textBytes += folded.utf8.count
            }
        }
        return folded
    }

    /**
     * The meetings that have every word of `query`, in the order given. A word can be in a meeting's
     * `label` (what the list shows for it: its title and folder) or anywhere in its summary, to-dos,
     * notes or transcript. Case and accents don't matter. A hit carries the first line with a word that
     * the label doesn't have, so the list can show why the meeting was found. With `todos` false (to-dos
     * turned off in Settings), todo.md isn't looked in. A search whose task is cancelled (the words
     * have changed, or Ask was stopped) stops looking at the next meeting.
     */
    public func search(_ query: String, in meetings: [(path: String, label: String)], todos: Bool = true) -> [SearchHit] {
        let words = foldedForSearch(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let order: [MeetingFile] = todos ? [.summary, .todo, .notes, .transcript] : [.summary, .notes, .transcript]
        return meetings.compactMap { meeting in
            // Words typed since: what's found from here on would be thrown away.
            guard !Task.isCancelled, let dir = try? resolveInside(root, meeting.path) else { return nil }
            let label = foldedForSearch(meeting.label)
            let files = order.map { ($0, fileInside(root, dir, $0.rawValue).map { searchable($0) } ?? "") }
            guard words.allSatisfy({ w in label.contains(w) || files.contains { $0.1.contains(w) } }) else { return nil }
            let wanted = words.filter { !label.contains($0) }
            guard !wanted.isEmpty else { return SearchHit(path: meeting.path) }
            for (file, content) in files where wanted.contains(where: { content.contains($0) }) {
                for raw in (fileInside(root, dir, file.rawValue).map(readText) ?? "").components(separatedBy: "\n") {
                    let folded = foldedForSearch(raw)
                    guard let word = wanted.first(where: { folded.contains($0) }) else { continue }
                    let plain = plainLine(raw)
                    guard file == .transcript else { return SearchHit(path: meeting.path, file: file, line: excerpt(plain, around: word)) }
                    // A transcript line keeps who said it, however far into it the word is.
                    var line = excerpt(plain, around: word)
                    if let said = firstMatch(transcriptSpeaker, plain), let whole = said[0], let speaker = said[1] {
                        line = "\(speaker): \(excerpt(String(plain.dropFirst(whole.count)), around: word))"
                    }
                    return SearchHit(path: meeting.path, file: file, line: line, stamp: firstMatch(transcriptStamp, raw)?[1] ?? nil)
                }
            }
            return SearchHit(path: meeting.path)
        }
    }

    /**
     * For ranking what a search finds (Ask's otherMeetings): how many times each of `words` starts a
     * word in each meeting, in its `label` and in the files `search` reads, and how many bytes those
     * files have. Words are folded as search folds them. A meeting whose folder has gone is left out.
     */
    func wordCounts(_ words: [String], in meetings: [(path: String, label: String)], todos: Bool = true) -> [String: (counts: [Int], length: Int)] {
        let words = words.map(foldedForSearch)
        let order: [MeetingFile] = todos ? [.summary, .todo, .notes, .transcript] : [.summary, .notes, .transcript]
        var counts: [String: (counts: [Int], length: Int)] = [:]
        for meeting in meetings {
            guard !Task.isCancelled, let dir = try? resolveInside(root, meeting.path) else { continue }
            let files = order.map { fileInside(root, dir, $0.rawValue).map { searchable($0) } ?? "" }
            let label = foldedForSearch(meeting.label)
            counts[meeting.path] = (words.map { word in files.reduce(wordStarts(word, in: label)) { $0 + wordStarts(word, in: $1) } },
                                    files.reduce(0) { $0 + $1.utf8.count })
        }
        return counts
    }

    /// One change to a meeting's files at a time, whichever `Meetings` makes it: a file that's read,
    /// changed and written back mustn't have another change land in between (the summary's to-dos
    /// arriving as one is ticked, say).
    private static let changing = NSLock()

    /// Saves an edit made in the app. Only the meeting's Markdown files can be written.
    public func write(_ rel: String, _ file: MeetingFile, _ content: String) throws {
        let target = try resolveInside(root, rel).appendingPathComponent(file.rawValue)
        if content.isEmpty && !FileManager.default.exists(target) { return }
        try Self.changing.withLock { try writeAtomic(target, content) }
    }

    /// Saves typing from the app, but only over the file as it was when `loaded` was read from it. If
    /// it has changed since (its summary arrived, or it was edited somewhere else), nothing is written
    /// and this returns false.
    @discardableResult
    public func write(_ rel: String, _ file: MeetingFile, _ content: String, ifUnchangedFrom loaded: String) throws -> Bool {
        try update(rel, file) { $0 == loaded ? content : nil }
    }

    /// Keeps an edit whose file had changed beside that file, for you to take what you want from:
    /// "summary.md" goes to "summary (your version).md", or "… 2" and on if that's taken. Returns the name.
    public func setAside(_ rel: String, _ file: MeetingFile, _ content: String) throws -> String {
        let dir = try resolveInside(root, rel)
        let base = (file.rawValue as NSString).deletingPathExtension
        return try Self.changing.withLock {
            var n = 1
            while FileManager.default.exists(dir.appendingPathComponent(asideName(base, n))) { n += 1 }
            try writeAtomic(dir.appendingPathComponent(asideName(base, n)), content)
            return asideName(base, n)
        }
    }

    private func asideName(_ base: String, _ n: Int) -> String { "\(base) (your version\(n > 1 ? " \(n)" : "")).md" }

    /// Reads one of a meeting's files and writes back what `change` makes of it, with no other change to
    /// a meeting's files in between. nil from `change` leaves the file as it is, and returns false.
    @discardableResult
    func update(_ rel: String, _ file: MeetingFile, _ change: (String) throws -> String?) throws -> Bool {
        let dir = try resolveInside(root, rel)
        let target = dir.appendingPathComponent(file.rawValue)
        return try Self.changing.withLock {
            // A link out of the Meetings folder isn't read; what's written takes its place (writeAtomic).
            let now = fileInside(root, dir, file.rawValue).map(readText) ?? ""
            guard let changed = try change(now) else { return false }
            // Unchanged is left alone: an empty file isn't made where there was none.
            if changed != now { try writeAtomic(target, changed) }
            return true
        }
    }

    /// Ticks or unticks a to-do in a meeting's todo.md ("" is the Meetings folder's own), read afresh:
    /// what's on screen may be older than the file, which the summary's to-dos are also added to.
    @discardableResult
    public func toggleTodo(_ rel: String, line: Int, text: String) throws -> Bool {
        try update(rel, .todo) { OatcakeCore.toggleTodo($0, line: line, text: text) }
    }

    /// Adds a to-do to the end of a meeting's todo.md ("" is the Meetings folder's own), read afresh.
    public func addTodo(_ rel: String, _ text: String) throws {
        try update(rel, .todo) { OatcakeCore.addTodo($0, text) }
    }

    /// Rewrites a to-do in a meeting's todo.md ("" is the Meetings folder's own), read afresh, or
    /// takes it out when `body` is nil. False when it isn't in the file any more: nothing was written.
    public func editTodo(_ rel: String, line: Int, text: String, to body: String?) throws -> Bool {
        let dir = try resolveInside(root, rel)
        let file = dir.appendingPathComponent(MeetingFile.todo.rawValue)
        let now = fileInside(root, dir, MeetingFile.todo.rawValue).map(readText) ?? ""
        guard let changed = OatcakeCore.editTodo(now, line: line, text: text, to: body) else { return false }
        try writeAtomic(file, changed)
        return true
    }

    /// A meeting's todo.md on its own ("" is the Meetings folder's own), without the rest of the
    /// meeting: "" when it has none.
    public func readTodo(_ rel: String) throws -> String {
        fileInside(root, try resolveInside(root, rel), MeetingFile.todo.rawValue).map(readText) ?? ""
    }

    private func checkName(_ name: String) throws -> String {
        let clean = name.trimmed
        if clean.isEmpty || clean.contains("/") || clean.contains(":") {
            throw OatcakeError("Names can't be empty or contain / or :")
        }
        // A name that starts with a dot is hidden, here as in Finder: the folder would be made and never shown.
        if clean.hasPrefix(".") { throw OatcakeError("Names can't start with a dot") }
        return clean
    }

    /// Refuses to overwrite, unless `self` is the item already there (a capitalisation-only rename on a case-insensitive disk).
    private func ensureFree(_ target: URL, self source: URL? = nil) throws {
        let fm = FileManager.default
        guard fm.exists(target) else { return }
        if let source, let a = (try? fm.attributesOfItem(atPath: target.path))?[.systemFileNumber] as? Int,
           let b = (try? fm.attributesOfItem(atPath: source.path))?[.systemFileNumber] as? Int, a == b { return }
        throw OatcakeError("Something called “\(target.lastPathComponent)” is already there")
    }

    /// Renames in place; returns the new relative path.
    @discardableResult
    public func rename(_ rel: String, to newName: String) throws -> String {
        guard !rel.isEmpty else { throw OatcakeError("The Meetings folder itself can't be renamed here") }
        let from = try resolveInside(root, rel)
        let parent = (rel as NSString).deletingLastPathComponent
        let name = try checkName(newName)
        let to = try resolveInside(root, parent.isEmpty ? name : parent + "/" + name)
        if from.path == to.path { return rel }
        try ensureFree(to, self: from)
        try FileManager.default.moveItem(at: from, to: to)
        return relativePath(to, to: root)
    }

    /// Moves into another folder; returns the new relative path.
    @discardableResult
    public func move(_ rel: String, into folder: String) throws -> String {
        let from = try resolveInside(root, rel)
        let name = (rel as NSString).lastPathComponent
        let to = try resolveInside(root, folder.isEmpty ? name : folder + "/" + name)
        if to.path == from.path { return rel }
        if to.path.hasPrefix(from.path + "/") { throw OatcakeError("A folder can't go inside itself") }
        try ensureFree(to)
        try FileManager.default.moveItem(at: from, to: to)
        return relativePath(to, to: root)
    }

    /**
     * Gives a meeting a new title: in meeting.json (its other keys are kept) and in its folder's name,
     * which keeps its date. Returns the meeting's path afterwards. When a folder with the new name is
     * already there, only the title changes.
     */
    @discardableResult
    public func retitle(_ rel: String, to title: String) throws -> String {
        let clean = title.trimmed
        guard !clean.isEmpty else { throw OatcakeError("Give the meeting a title") }
        guard !rel.isEmpty else { throw OatcakeError("That isn't a meeting") }
        let dir = try resolveInside(root, rel)
        let file = dir.appendingPathComponent("meeting.json")
        guard let data = fileInside(root, dir, "meeting.json").flatMap({ try? Data(contentsOf: $0) }),
              var meta = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw OatcakeError("This meeting's details (meeting.json) can't be read")
        }
        meta["title"] = clean
        let written = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try writeAtomic(file, written + Data("\n".utf8))
        let name = (rel as NSString).lastPathComponent
        guard let date = name.range(of: folderDate, options: .regularExpression) else { return rel }
        return (try? rename(rel, to: String(name[date]) + folderSafe(clean))) ?? rel
    }

    /// Keeps the summary template a meeting was regenerated with, in meeting.json (its other keys are
    /// kept). nil = the summary instructions.
    public func setSummaryTemplate(_ rel: String, _ name: String?) throws {
        guard !rel.isEmpty else { throw OatcakeError("That isn't a meeting") }
        let dir = try resolveInside(root, rel)
        let file = dir.appendingPathComponent("meeting.json")
        guard let data = fileInside(root, dir, "meeting.json").flatMap({ try? Data(contentsOf: $0) }),
              var meta = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw OatcakeError("This meeting's details (meeting.json) can't be read")
        }
        let before = meta["template"] as? String
        if before == name { return }
        if let name { meta["template"] = name } else { meta.removeValue(forKey: "template") }
        let written = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try writeAtomic(file, written + Data("\n".utf8))
    }

    @discardableResult
    public func createFolder(in parent: String, named name: String) throws -> String {
        let clean = try checkName(name)
        let target = try resolveInside(root, parent.isEmpty ? clean : parent + "/" + clean)
        try ensureFree(target)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        return relativePath(target, to: root)
    }

    /// Moves a meeting or folder to the Trash. Returns where it is in the Trash, to put it back from.
    @discardableResult
    public func trash(_ rel: String) throws -> URL? {
        guard !rel.isEmpty else { throw OatcakeError("The Meetings folder itself can't be moved to the Trash") }
        var inTrash: NSURL?
        try FileManager.default.trashItem(at: try resolveInside(root, rel), resultingItemURL: &inTrash)
        return inTrash as URL?
    }

    /// Undo for Move to Trash: puts `trashed` back at `rel`, unless something else has taken its place
    /// meanwhile or the folder it was in has gone.
    public func putBack(_ trashed: URL, to rel: String) throws {
        let target = try resolveInside(root, rel)
        try ensureFree(target)
        guard FileManager.default.isDirectory(target.deletingLastPathComponent()) else {
            throw OatcakeError("The folder “\(((rel as NSString).deletingLastPathComponent as NSString).lastPathComponent)” isn't there any more")
        }
        try FileManager.default.moveItem(at: trashed, to: target)
    }

    /**
     * The folder a calendar event's recording goes in: the folder named like the event (punctuation
     * ignored, so "John & Jane 1:1" finds "John & Jane 1-1"), by its own name or its whole path. With no
     * such folder, it goes where the latest meeting of its series is (a "Weekly sync" kept in Team
     * stays in Team; see latestMeeting). Failing that, a recurring event gets a new top-level folder
     * named after it, and a one-off goes at the top level. `tree` is the one the app has just read,
     * when it has: the Meetings folder isn't walked again while the call waits to be recorded.
     */
    public func folderForEvent(title: String, recurring: Bool, series: String? = nil, in tree: TreeNode? = nil) throws -> String {
        let tree = tree ?? self.tree()
        if let match = matchingFolder(title, in: tree) { return match }
        if let earlier = latestMeeting(titled: title, series: series, in: tree) { return (earlier.path as NSString).deletingLastPathComponent }
        if !recurring { return "" }
        let name = safeName(title).isEmpty ? "Calls" : safeName(title)
        return FileManager.default.exists(try resolveInside(root, name)) ? name : try createFolder(in: "", named: name)
    }

    /// Every meeting's todo.md, for the combined To-dos page. Meetings without one are left out.
    public func allTodos() -> [MeetingTodos] { allTodos(in: tree()) }

    /// The same, for a tree that has just been read: the Meetings folder isn't walked a second time.
    public func allTodos(in tree: TreeNode) -> [MeetingTodos] {
        var out: [MeetingTodos] = []
        for meeting in tree.allMeetings {
            guard let dir = try? resolveInside(root, meeting.path), let file = fileInside(root, dir, "todo.md"),
                  FileManager.default.exists(file) else { continue }
            out.append(MeetingTodos(path: meeting.path, title: meeting.title ?? meeting.name, startedAt: meeting.startedAt, todo: readText(file)))
        }
        // To-dos added on the To-dos page itself live in the Meetings folder's own todo.md.
        if let own = fileInside(root, root.standardizedFileURL, "todo.md"), FileManager.default.exists(own) { out.insert(MeetingTodos(path: "", title: "To-dos", startedAt: nil, todo: readText(own)), at: 0) }
        return out
    }
}

public struct MeetingTodos: Equatable, Sendable {
    /// The meeting, relative to the Meetings folder; "" for the Meetings folder's own list.
    public var path: String
    public var title: String
    public var startedAt: Date?
    /// todo.md's text.
    public var todo: String
}

/// The folder (by its own name, or its whole path) named like a title, ignoring punctuation.
/// A title that is all punctuation matches nothing.
public func matchingFolder(_ title: String, in tree: TreeNode) -> String? {
    let key = loose(title)
    guard !key.isEmpty else { return nil }
    let folders = tree.allFolders.map(\.path)
    return folders.first { loose(($0 as NSString).lastPathComponent) == key } ?? folders.first { loose($0) == key }
}

/**
 * Whether a meeting recorded from the recurring event `recorded` (MeetingMeta.series) is of the
 * series `series`. Google's "this and following events" splits a series in two, and the later
 * part's identifier is the first's with "_R" and the date and time it starts from
 * ("abc_R20261209T160000@google.com"): moving a weekly call to another time does that, and it's
 * still the same call, so that ending is left out of both.
 */
public func sameSeries(_ recorded: String?, _ series: String) -> Bool {
    let unsplit = { (id: String) in id.replacingOccurrences(of: #"_R\d{8}T\d{6}Z?"#, with: "", options: .regularExpression) }
    return recorded.map(unsplit) == unsplit(series)
}

/**
 * The most recent meeting of a call's series: the latest recorded from the same recurring calendar
 * event (`series`, MeetingMeta.series), whatever it's called, when there's one. Otherwise the latest
 * with this title, compared as loosely as folder names are, and for a call with a series not one
 * recorded from another: a title like "1:1" can be several people's.
 */
public func latestMeeting(titled title: String, series: String? = nil, in tree: TreeNode) -> TreeNode? {
    let latest = { (meetings: [TreeNode]) in meetings.max { ($0.startedAt ?? .distantPast, $0.name) < ($1.startedAt ?? .distantPast, $1.name) } }
    if let series, let same = latest(tree.allMeetings.filter { sameSeries($0.series, series) }) { return same }
    let key = loose(title)
    guard !key.isEmpty else { return nil }
    let named = { (m: TreeNode) in m.title ?? withoutFolderDate(m.name) }
    return latest(tree.allMeetings.filter { loose(named($0)) == key && (series == nil || $0.series == nil) })
}

/// The summary template a call with this title starts with: the one its series' latest saved meeting
/// was written with (latestMeeting), while that's still a template. nil is the summary instructions.
/// Asked wherever a calendar call's recording starts (Record a call, a reminder's button, the "On a
/// call?" notice), so a weekly call gets the same summary however it was started.
public func suggestedSummaryTemplate(for title: String, series: String? = nil, in tree: TreeNode?, config: Config) -> String? {
    guard let tree, let earlier = latestMeeting(titled: title, series: series, in: tree) else { return nil }
    return config.summaryTemplate(named: earlier.summaryTemplate)?.name
}

/// A meeting's folder name: "2026-11-05 1400 Weekly sync", in local time.
public func meetingFolderName(title: String, startedAt: Date) -> String {
    let c = gregorian.dateComponents([.year, .month, .day, .hour, .minute], from: startedAt)
    let stamp = String(format: "%04d-%02d-%02d %02d%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!)
    let clean = folderSafe(title)
    return "\(stamp) \(clean.isEmpty ? "Call" : clean)"
}

/// A title as it can appear in a folder name: no "/", ":" or "\".
func folderSafe(_ title: String) -> String {
    title.replacingOccurrences(of: #"[/:\\]"#, with: "-", options: .regularExpression).trimmed
}

/// A folder name made from free text such as an event title: no "/" or ":", and no dots to start
/// with, which would make a hidden folder (or "." and "..") that the app never shows.
public func safeName(_ name: String) -> String {
    name.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression)
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .replacingOccurrences(of: #"^[.\s]+"#, with: "", options: .regularExpression).trimmed
}

/// A meeting's title: the one in meeting.json, or its folder's name without the date it starts with.
func titleOfMeeting(_ rel: String, _ meta: MeetingMeta) -> String {
    meta.title ?? withoutFolderDate((rel as NSString).lastPathComponent)
}

/// The date and time a meeting's folder name starts with: "2026-11-05 1400 ".
private let folderDate = #"^\d{4}-\d{2}-\d{2} \d{4} "#

/// A meeting folder's name without the date it starts with.
func withoutFolderDate(_ name: String) -> String {
    name.replacingOccurrences(of: folderDate, with: "", options: .regularExpression)
}

/// "Team 51 – Leads sync · 29 Oct" for the folder "…/2026-10-29 1630 Team 51 – Leads sync": what a
/// link to a meeting reads as, its date written as the Mac's region writes one (and with its year
/// when that isn't this one). nil for a folder that isn't named like a meeting.
public func meetingLinkText(_ rel: String, now: Date = Date(), locale: Locale = .autoupdatingCurrent) -> String? {
    let name = rel.split(separator: "/").last.map(String.init) ?? rel
    let regex = try! NSRegularExpression(pattern: #"^(\d{4})-(\d\d)-(\d\d)(?: \d{4})? (.+)$"#)
    guard let m = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
          let year = Range(m.range(at: 1), in: name).flatMap({ Int(name[$0]) }),
          let month = Range(m.range(at: 2), in: name).flatMap({ Int(name[$0]) }),
          let day = Range(m.range(at: 3), in: name).flatMap({ Int(name[$0]) }),
          let title = Range(m.range(at: 4), in: name).map({ String(name[$0]) }) else { return nil }
    // Midday, so the day is the folder's whatever the clocks did that night.
    let parts = DateComponents(calendar: gregorian, year: year, month: month, day: day, hour: 12)
    guard parts.isValidDate, let date = parts.date else { return nil }
    return "\(title.replacingOccurrences(of: "]", with: "\\]")) · \(compactDate(date, now: now, locale: locale))"
}

/// Letters and digits only (any script), for matching names that differ only in punctuation.
public func loose(_ name: String) -> String {
    String(name.lowercased().unicodeScalars.filter { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }.map(Character.init))
}

// MARK: - Reading meeting files

/**
 * Drops the block older meeting files open with: a "# Title" line followed by "- **Date:** …"
 * style metadata lines. The meeting view shows that information from meeting.json instead. Only
 * that block: the lines are the ones older versions and the first Granola import wrote (Date,
 * Participants, Granola note, Granola folders), and a "# Title" without any of them under it is a
 * summary's own heading, which stays, as does a bullet of the summary's that happens to start bold.
 */
public func stripHeader(_ markdown: String) -> String {
    let lines = markdown.components(separatedBy: "\n")
    var i = 0
    while i < lines.count, lines[i].trimmed.isEmpty { i += 1 }
    guard i < lines.count, lines[i].range(of: #"^#\s"#, options: .regularExpression) != nil else { return markdown }
    i += 1
    var metadata = 0
    while i < lines.count {
        if lines[i].range(of: #"^\s*[-*]\s+\*\*(Date|Participants|Granola note|Granola folders):\*\*"#, options: .regularExpression) != nil {
            metadata += 1
        } else if !lines[i].trimmed.isEmpty, lines[i].trimmed.range(of: #"^-{3,}$"#, options: .regularExpression) == nil {
            break
        }
        i += 1
    }
    return metadata > 0 ? lines[i...].joined(separator: "\n") : markdown
}

/// A meeting file's content for reading: older files' title block and Granola's lone "## Summary" heading are dropped.
public func forReading(_ markdown: String) -> String {
    stripHeader(markdown).replacingOccurrences(of: #"^\s*#{1,3}\s+Summary\s*\n"#, with: "", options: [.regularExpression, .caseInsensitive])
}

/// The first line of prose in a summary, as plain text, for the meeting list.
public func previewOf(_ summary: String) -> String {
    for raw in stripHeader(summary).components(separatedBy: "\n") {
        let line = raw.trimmed
        if line.isEmpty || line.hasPrefix("#") || line.range(of: #"^-{3,}$"#, options: .regularExpression) != nil { continue }
        return plainLine(line)
    }
    return ""
}

/// One line of a meeting's Markdown as plain text, for the meeting list: no heading or list marker,
/// emphasis, link address or [mm:ss] time.
func plainLine(_ line: String) -> String {
    line.trimmed
        .replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"^[-*]\s+(\[[ xX]\]\s+)?"#, with: "", options: .regularExpression)
        // Granola escapes Markdown characters ("Updates \& Welcomes").
        .replacingOccurrences(of: #"\\([\\`*_{}\[\]()#+\-.!~&<>|])"#, with: "$1", options: .regularExpression)
        .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        .replacingOccurrences(of: "\\s*\\[\(stampForm)\\]", with: "", options: .regularExpression)
        // A to-do that ended with its time ("… — Jane — [12:34]") is left with the dash before it.
        .replacingOccurrences(of: #"\s+[—–-]\s*$"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: "[*_`]", with: "", options: .regularExpression)
        .trimmed
}

/// Text with case and accents folded away, so a search for "cafe" finds "Café".
func foldedForSearch(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
}

/**
 * How many times `word` starts a word in `text`: "plan" counts in "plan" and "planning", not in
 * "explain". Only ASCII letters and digits join onto a word, so in a script written without spaces
 * between words (Chinese, Japanese) it's every time the word is there.
 */
func wordStarts(_ word: String, in text: String) -> Int {
    var word = word, text = text
    return word.withUTF8 { w in
        text.withUTF8 { t in
            guard let wordStart = w.baseAddress, let textStart = t.baseAddress, !w.isEmpty else { return 0 }
            var count = 0, from = 0
            while t.count - from >= w.count, let found = memmem(textStart + from, t.count - from, wordStart, w.count) {
                let at = UnsafeRawPointer(textStart).distance(to: UnsafeRawPointer(found))
                if at == 0 || !isASCIIWordByte(t[at - 1]) { count += 1 }
                from = at + 1
            }
            return count
        }
    }
}

private func isASCIIWordByte(_ byte: UInt8) -> Bool {
    (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
}

/// Whether `text` has every word of `query`, folded as `Meetings.search` folds them: how search
/// matches a meeting's title and folder before every meeting's text has been looked through.
public func hasEveryWord(of query: String, in text: String) -> Bool {
    let folded = foldedForSearch(text)
    return foldedForSearch(query).split(whereSeparator: \.isWhitespace).allSatisfy { folded.contains($0) }
}

/// The time a transcript line starts with: "**[12:34] Jane:** …".
private let transcriptStamp = try! NSRegularExpression(pattern: "^\\**\\[(\(stampForm))\\]")

/// Who is speaking in a transcript line once it's plain text: "Jane Doe: …".
private let transcriptSpeaker = try! NSRegularExpression(pattern: #"^([^:]{1,60}):\s+"#)

/// A long line cut to start a few words before `word` (already folded), so the word shows in the two
/// lines the meeting list has room for.
func excerpt(_ line: String, around word: String) -> String {
    let lead = 40
    let folded = foldedForSearch(line)
    guard let found = folded.range(of: word) else { return line }
    // Folding can change a line's length by a character or two; this only decides where the excerpt starts.
    let offset = folded.distance(from: folded.startIndex, to: found.lowerBound)
    guard offset > lead, offset < line.count else { return line }
    // Start at a word, not in the middle of one.
    let from = line.index(line.startIndex, offsetBy: offset - lead)
    let start = line[from...].firstIndex(of: " ").map { line.index(after: $0) } ?? from
    return "…" + line[start...]
}
