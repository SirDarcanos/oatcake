import Darwin
import Foundation

/// Read-only access to the exact GGUF in Ollama's content-addressed store. Tags can point to
/// different quantizations or MLX weights, so a matching model name is not enough.
public actor OllamaModels {
    public static let shared = OllamaModels(directory: defaultDirectory, notes: LocalModels.directory)

    private let directory: URL
    /// Where what a check found is noted, so the next launch needn't read gigabytes again: Oatcake's
    /// own folder, never Ollama's.
    private let notes: URL
    private let checksum: @Sendable (URL) throws -> String
    private var checked: [URL: (stamp: Stamp, matches: Bool)] = [:]
    /// A read that failed (the disk, not a mismatch) is tried again a minute later, not at every
    /// look: Settings looks every two seconds.
    private var failed: [URL: (stamp: Stamp, at: Date)] = [:]

    /// `checksum` is a test's when it counts the reads.
    init(directory: URL, notes: URL, checksum: @escaping @Sendable (URL) throws -> String = { try ModelDownload.sha256(of: $0) }) {
        self.directory = directory
        self.notes = notes
        self.checksum = checksum
    }

    static var defaultDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["OLLAMA_MODELS"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ollama/models", isDirectory: true)
    }

    private nonisolated func blob(_ model: LocalModel) -> URL {
        directory.appendingPathComponent("blobs", isDirectory: true).appendingPathComponent("sha256-\(model.sha256)")
    }

    /// A cheap check for UI copy while the checksum hasn't been read yet.
    public nonisolated func hasCandidate(_ model: LocalModel) -> Bool {
        Stamp(blob(model))?.size == model.bytes
    }

    /// Verifies on this actor, not the main actor. Never writes to Ollama's store, even on failure.
    public func verifiedFile(_ model: LocalModel) -> URL? {
        guard !Task.isCancelled else { return nil }
        let file = blob(model)
        guard let stamp = Stamp(file), stamp.size == model.bytes else {
            checked.removeValue(forKey: file)
            return nil
        }
        if let previous = checked[file] ?? noted(model, file: file), previous.stamp == stamp {
            checked[file] = previous
            return previous.matches ? file : nil
        }
        if let failure = failed[file], failure.stamp == stamp, Date().timeIntervalSince(failure.at) < 60 { return nil }
        let digest: String
        do {
            digest = try checksum(file)
        } catch {
            // Stopped part-way isn't a failure: whoever asks next reads it through.
            if !isCancellation(error) { failed[file] = (stamp, Date()) }
            return nil
        }
        guard Stamp(file) == stamp else { return nil }
        let matches = digest == model.sha256
        checked[file] = (stamp, matches)
        failed.removeValue(forKey: file)
        note(model, Note(path: file.path, stamp: stamp, matches: matches))
        return matches ? file : nil
    }

    /// Startup needs to tell a cancelled checksum read apart from a missing model.
    func fileForStartup(_ model: LocalModel) throws -> URL {
        let file = verifiedFile(model)
        try Task.checkCancellation()
        guard let file else { throw OatcakeError(modelNotDownloadedMessage) }
        return file
    }

    /// What the last check of this file found, as long as it was this file: a store moved elsewhere
    /// (OLLAMA_MODELS changed) is checked afresh.
    private func noted(_ model: LocalModel, file: URL) -> (stamp: Stamp, matches: Bool)? {
        guard let data = try? Data(contentsOf: noteFile(model)), let note = try? JSONDecoder().decode(Note.self, from: data),
              note.path == file.path else { return nil }
        return (note.stamp, note.matches)
    }

    private func note(_ model: LocalModel, _ note: Note) {
        guard let data = try? JSONEncoder().encode(note) else { return }
        try? FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try? data.write(to: noteFile(model), options: .atomic)
    }

    private nonisolated func noteFile(_ model: LocalModel) -> URL { notes.appendingPathComponent(model.file + ".ollama-checked") }

    private struct Note: Codable {
        let path: String
        let stamp: Stamp
        let matches: Bool
    }

    /// The file as the disk describes it. Any change to it (rewritten, replaced, moved away and back)
    /// changes one of these, and means reading it again.
    private struct Stamp: Equatable, Codable {
        let device: dev_t
        let inode: ino_t
        let size: Int64
        let changedSeconds: Int
        let changedNanos: Int
        let modifiedSeconds: Int
        let modifiedNanos: Int

        init?(_ file: URL) {
            var info = stat()
            guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanos = info.st_ctimespec.tv_nsec
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanos = info.st_mtimespec.tv_nsec
        }
    }
}
