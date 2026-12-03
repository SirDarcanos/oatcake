import Darwin
import Foundation

/// Read-only access to the exact GGUF in Ollama's content-addressed store. Tags can point to
/// different quantizations or MLX weights, so a matching model name is not enough.
public actor OllamaModels {
    public static let shared = OllamaModels(directory: defaultDirectory)

    private let directory: URL
    private var checked: [URL: (stamp: Stamp, matches: Bool)] = [:]

    init(directory: URL) { self.directory = directory }

    private static var defaultDirectory: URL {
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
        if let previous = checked[file], previous.stamp == stamp { return previous.matches ? file : nil }
        guard let digest = try? ModelDownload.sha256(of: file), Stamp(file) == stamp else { return nil }
        let matches = digest == model.sha256
        checked[file] = (stamp, matches)
        return matches ? file : nil
    }

    /// Startup needs to tell a cancelled checksum read apart from a missing model.
    func fileForStartup(_ model: LocalModel) throws -> URL {
        let file = verifiedFile(model)
        try Task.checkCancellation()
        guard let file else { throw OatcakeError(modelNotDownloadedMessage) }
        return file
    }

    private struct Stamp: Equatable {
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
