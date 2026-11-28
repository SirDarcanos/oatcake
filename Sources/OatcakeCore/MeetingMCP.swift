import Foundation
import Darwin

/// The MCP view exposes only the saved meeting documents, never recordings or app settings.
final class MeetingMCP: Sendable {
    private let fd: Int32
    private let configuredPath: String
    let identity: MCPServer.RootIdentity
    private static let files = ["summary", "transcript", "notes", "todo"]
    /// What `list_todos` says with Collect to-dos off, rather than an empty list that reads as "none to do".
    static let todosOff = "To-dos are turned off in Oatcake’s Settings › General (“Collect to-dos”)."

    init(root: URL, approved: MCPServer.RootIdentity?) throws {
        let configuredPath = root.standardizedFileURL.path
        let fd = open(configuredPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        var identity = stat()
        guard fd >= 0, fstat(fd, &identity) == 0 else {
            if fd >= 0 { close(fd) }
            throw OatcakeError("Can’t read the Meetings folder. Choose an accessible folder in Storage.")
        }
        let opened = MCPServer.RootIdentity(identity)
        guard approved == nil || approved == opened else {
            close(fd)
            throw OatcakeError("The Meetings folder has changed. Check the folder in Storage, then turn MCP off and on again.")
        }
        self.fd = fd
        self.configuredPath = configuredPath
        self.identity = opened
    }

    deinit { if fd >= 0 { close(fd) } }

    /// Whether this is the folder the settings name, as it was approved.
    func serves(_ root: URL, approved: MCPServer.RootIdentity) -> Bool {
        root.standardizedFileURL.path == configuredPath && approved == identity
    }

    func rootStillSelected() -> Bool {
        var current = stat()
        return lstat(configuredPath, &current) == 0 && current.st_mode & S_IFMT == S_IFDIR && MCPServer.RootIdentity(current) == identity
    }

    /// A tool's result, or nil for input that names nothing that can be read. With `todos` off
    /// (Collect to-dos), to-dos are left out of what's read and searched, as the window leaves them
    /// out; `list_todos` isn't asked for at all (the server answers that itself).
    func call(_ name: String, _ args: [String: Any], todos collected: Bool = true) -> [String: Any]? {
        if name == "read_meeting" {
            guard let path = args["path"] as? String else { return nil }
            return atMeeting(fd, Array(path.utf8.split(separator: 47, omittingEmptySubsequences: false))[...]) { dir in
                guard file(dir, "meeting.json") != nil else { return nil }
                return ["path": path, "documents": documents(dir, todos: collected)]
            }
        }
        let words = (args["query"] as? String ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split(whereSeparator: \.isWhitespace)
        guard ["browse_meetings", "search_meetings", "list_todos"].contains(name), name != "search_meetings" || !words.isEmpty else { return nil }
        var folders: [String] = [], meetings: [[String: Any]] = [], todos: [[String: Any]] = []
        func appendTodos(_ dir: Int32, _ path: String, _ title: String) {
            for item in parseTodos(string(dir, "todo.md") ?? "") {
                todos.append(["path": path, "title": title, "text": item.text, "done": item.done,
                              "owner": item.owner, "due": item.due])
            }
        }
        func walk(_ dir: Int32, _ path: String, _ depth: Int) {
            guard depth < 128 else { return }
            // A fresh open has its own directory cursor; dup would share it with the pinned root.
            let cursor = openat(dir, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard cursor >= 0 else { return }
            guard let stream = fdopendir(cursor) else { close(cursor); return }
            defer { closedir(stream) }
            var names: [String] = []
            while let entry = readdir(stream) {
                let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes in
                    String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
                }
                if !name.isEmpty, !name.hasPrefix(".") { names.append(name) }
            }
            for namePart in names.sorted() {
                let child = openat(dir, namePart, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
                guard child >= 0 else { continue }
                defer { close(child) }
                let next = path.isEmpty ? namePart : path + "/" + namePart
                if let meta = file(child, "meeting.json") {
                    let decoded = try? JSONDecoder().decode(MeetingMeta.self, from: meta)
                    let title = decoded?.title ?? namePart
                    if name == "list_todos" { appendTodos(child, next, title); continue }
                    if name == "search_meetings" {
                        let haystack = ([next, title] + Array(documents(child, todos: collected).values)).joined(separator: "\n")
                            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                        guard words.allSatisfy({ haystack.contains($0) }) else { continue }
                    }
                    var result: [String: Any] = ["path": next, "title": title]
                    result["startedAt"] = decoded?.startedAt
                    meetings.append(result)
                } else {
                    folders.append(next)
                    walk(child, next, depth + 1)
                }
            }
        }
        if name == "list_todos" { appendTodos(fd, "", "To-dos") }
        walk(fd, "", 0)
        switch name {
        case "list_todos": return ["todos": todos]
        case "search_meetings": return ["meetings": meetings]
        default: return ["folders": folders, "meetings": meetings]
        }
    }

    private func atMeeting<T>(_ dir: Int32, _ path: ArraySlice<Substring.UTF8View>, _ body: (Int32) -> T?) -> T? {
        guard let part = path.first else { return body(dir) }
        guard !part.isEmpty, part.first != 46, path.count <= 128, !part.contains(0), !part.contains(47) else { return nil }
        let child = openat(dir, String(decoding: part, as: UTF8.self), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard child >= 0 else { return nil }
        defer { close(child) }
        if path.count > 1, file(child, "meeting.json") != nil { return nil }
        return atMeeting(child, path.dropFirst(), body)
    }

    /// A meeting's documents. The summary comes without its "Your notes" section: the notes are a
    /// document of their own, and are given once.
    private func documents(_ dir: Int32, todos: Bool) -> [String: String] {
        Dictionary(uniqueKeysWithValues: Self.files.filter { todos || $0 != "todo" }.compactMap { name in
            string(dir, name + ".md").map { (name, name == "summary" ? withoutYourNotes($0) : $0) }
        })
    }

    private func string(_ dir: Int32, _ name: String) -> String? {
        file(dir, name).map { String(decoding: $0, as: UTF8.self) }
    }

    // Resolve relative to an already-open directory, and never follow symlinks even if a file is replaced during a request.
    private func file(_ dir: Int32, _ name: String) -> Data? {
        let fd = openat(dir, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return try? handle.readToEnd() ?? Data()
    }
}
