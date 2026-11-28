// Photos for the people Oatcake recognises, from Gravatar. This is the one place Oatcake asks a
// server about a person, so what it sends is kept to the least that works: a request to
// gravatar.com for the SHA-256 of the address a calendar invite had for them, with no cookies and
// nothing kept by the connection. It happens only while Settings › People › Show photos from
// Gravatar is on (Config.gravatarPhotos, off to start with), and only for people in
// voiceprints.json who have an address. What comes back is kept in the `avatars` folder beside it
// (AvatarCache), so each address is asked about once a month at most.

import CryptoKit
import Foundation
import ImageIO

public enum Gravatar {
    /// Where photos are asked for. Tests put a stand-in on this Mac here; the app never asks anywhere else.
    public static let address = URL(string: "https://gravatar.com")!

    /// What stands for an email address in the request: the SHA-256 of it, trimmed and in lower
    /// case, as Gravatar itself works it out.
    public static func hash(_ email: String) -> String {
        SHA256.hash(data: Data(email.trimmed.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The photo for an email address.
    public static func photoURL(for email: String) -> URL { photoURL(hash: hash(email), at: address) }

    /// 160 pixels across (an avatar is drawn at 30 points at most), and `d=404` so that someone with
    /// no photo is a plain "not found" rather than a picture Gravatar makes up for them.
    static func photoURL(hash: String, at base: URL) -> URL {
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        parts.path = "/avatar/" + hash
        parts.query = "s=160&d=404"
        return parts.url ?? base
    }

    /// Whether photos may be asked for at `base`: over https only. (http is let through for this
    /// Mac's own address, which is how the tests stand in for Gravatar, as for a calendar.)
    static func mayAsk(_ base: URL) -> Bool {
        let host = (base.host(percentEncoded: false) ?? "").lowercased()
        guard !host.isEmpty, let scheme = base.scheme?.lowercased() else { return false }
        return scheme == "https" || (scheme == "http" && ["127.0.0.1", "localhost"].contains(host))
    }

    /// Whether a redirect may be followed: only to `base` itself or a host of its own
    /// ("secure.gravatar.com"), over the same kind of connection. Hosts are compared whole, so
    /// "gravatar.com.example.net" and "notgravatar.com" aren't Gravatar's.
    static func isOwn(_ url: URL, of base: URL) -> Bool {
        guard let own = base.host(percentEncoded: false)?.lowercased(), let host = url.host(percentEncoded: false)?.lowercased(),
              let scheme = url.scheme?.lowercased(), scheme == base.scheme?.lowercased() else { return false }
        return (host == own || host.hasSuffix("." + own)) && url.port == base.port
    }

    /// A photo is refused at this size: one drawn 160 pixels across is a few thousand bytes.
    static let sizeLimit = 1_000_000

    /// What asking for one person's photo came to.
    enum Answer: Equatable, Sendable {
        case photo(Data)
        /// Gravatar has no photo for that address.
        case none
        /// It couldn't be asked: offline, or it took too long.
        case unreachable
        /// It answered with something that isn't kept: not a picture, too large, or a redirect elsewhere.
        case refused
    }

    /// Whether the bytes are a picture: one image of a size Gravatar gives (2,048 pixels across at
    /// most), which can be drawn. It's drawn small here, so more than its first bytes are read.
    static func isImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...2048).contains(width), (1...2048).contains(height) else { return false }
        let small = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 160] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, small) != nil
    }
}

/// Follows a redirect only within Gravatar. Any other comes back as the answer itself, which isn't
/// a photo, so the address's hash is never sent on to a host that wasn't asked.
private final class GravatarRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    let base: URL
    init(base: URL) { self.base = base }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map { Gravatar.isOwn($0, of: base) } == true ? request : nil)
    }
}

/// The connection photos are asked over, for one pass through the people: it keeps no cookies, no
/// cache and no credentials, in memory or on disk, and says only that it's Oatcake.
struct GravatarSession: Sendable {
    let base: URL
    private let session: URLSession

    init(base: URL = Gravatar.address) {
        self.base = base
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        // Short: a photo that doesn't come is only a letter avatar for a while longer.
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        // In place of what macOS would say by itself: the system's version and the Mac's languages.
        configuration.httpAdditionalHeaders = ["User-Agent": "Oatcake", "Accept": "image/png, image/jpeg", "Accept-Language": "en"]
        session = URLSession(configuration: configuration, delegate: GravatarRedirects(base: base), delegateQueue: nil)
    }

    func finish() { session.invalidateAndCancel() }

    /// Asks for the photo of the address with this hash. Nothing is written here.
    func photo(hash: String) async -> Gravatar.Answer {
        guard Gravatar.mayAsk(base) else { return .refused }
        do {
            let (bytes, response) = try await session.bytes(for: URLRequest(url: Gravatar.photoURL(hash: hash, at: base)))
            // Whatever is left of an answer that's refused part-way isn't waited for.
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse else { return .refused }
            if http.statusCode == 404 { return .none }
            // The type it says it is, not one macOS has guessed from the bytes.
            let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").trimmed.lowercased()
            guard http.statusCode == 200, type.hasPrefix("image/"), response.expectedContentLength < Int64(Gravatar.sizeLimit) else { return .refused }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                guard data.count < Gravatar.sizeLimit else { return .refused }
            }
            return Gravatar.isImage(data) ? .photo(data) : .refused
        } catch {
            return .unreachable
        }
    }
}

/**
 * The photos fetched from Gravatar, in the `avatars` folder of Oatcake's data folder: each a file
 * named by its address's hash, and `checked.json`, which says when each hash was last asked about
 * and what came back. "No photo" is remembered too, so the same address isn't asked about again:
 * either answer stands for 30 days. Everything here can be read only by your user account, and the
 * whole folder goes when the switch is turned off.
 */
public struct AvatarCache: Sendable {
    public var folder: URL
    var base = Gravatar.address
    var now: @Sendable () -> Date = { Date() }

    public init(folder: URL = Paths.avatars) { self.folder = folder }

    /// A photo, or a miss, is asked about again after this long.
    static let askAgainAfter: TimeInterval = 30 * 86_400
    /// After a pass that couldn't reach Gravatar, and after an answer that was refused: later, not in a loop.
    static let retryUnreachableAfter: TimeInterval = 3_600
    static let retryRefusedAfter: TimeInterval = 86_400
    /// How many people are asked about at once.
    static let atOnce = 3

    /// What checked.json holds for one hash.
    struct Entry: Codable, Equatable {
        /// Gravatar's last answer: a photo (the file beside this one) or none. nil until it has answered.
        var photo: Bool?
        var answeredAt: String?
        /// Asking failed since: not before this time again.
        var retryAt: String?
    }

    private var indexFile: URL { folder.appendingPathComponent("checked.json") }
    private func photoFile(_ hash: String) -> URL { folder.appendingPathComponent(hash) }

    func entries() -> [String: Entry] { tryJSON([String: Entry].self, indexFile) ?? [:] }

    private func save(_ entries: [String: Entry]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try writeAtomic(indexFile, try encodeJSON(entries) + "\n", permissions: 0o600)
    }

    private func isDue(_ entry: Entry?, at time: Date) -> Bool {
        guard let entry else { return true }
        if let retry = parseISO(entry.retryAt) { return time >= retry }
        guard let answered = parseISO(entry.answeredAt) else { return true }
        return time.timeIntervalSince(answered) >= Self.askAgainAfter
    }

    /// The people who have an address, each with its hash.
    private func addressed(_ voiceprints: URL) -> [(name: String, hash: String)] {
        knownVoices(voiceprints).compactMap { voice in inviteEmail(voice.email).map { (voice.name, Gravatar.hash($0)) } }
    }

    /// The photo kept for each person who has one, by name. Reads the disk only.
    public func photos(voiceprints: URL = Paths.voiceprints) -> [String: URL] {
        let entries = entries()
        return Dictionary(addressed(voiceprints).compactMap { person in
            let file = photoFile(person.hash)
            return entries[person.hash]?.photo == true && FileManager.default.exists(file) ? (person.name, file) : nil
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Turning the switch off: every photo fetched, and the record of what was asked, is deleted.
    public func clear() { try? FileManager.default.removeItem(at: folder) }

    /**
     * One pass, for the app to run in the background at launch, when the switch or the people
     * change, and now and then while it's open. With the switch off, nothing is asked and the folder
     * is deleted. With it on: what's kept for an address nobody has any more is deleted (someone
     * forgotten, an address removed or replaced by a newer one), then Gravatar is asked about each
     * address that's due, a few at a time. Only people in voiceprints.json who have an address are
     * ever asked about. A failure says nothing and changes nothing on screen: it's tried again on a
     * later pass. Returns the photo for each person who has one, by name.
     */
    @concurrent @discardableResult
    public func refresh(_ config: Config, voiceprints: URL = Paths.voiceprints) async -> [String: URL] {
        guard config.gravatarPhotos else {
            clear()
            return [:]
        }
        let wanted = Set(addressed(voiceprints).map(\.hash))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name != indexFile.lastPathComponent && !wanted.contains(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        var entries = entries()
        let kept = entries.filter { wanted.contains($0.key) }
        if kept != entries {
            entries = kept
            try? save(entries)
        }

        let started = now()
        let due = wanted.filter { isDue(entries[$0], at: started) }.sorted()
        if !due.isEmpty {
            let gravatar = GravatarSession(base: base)
            defer { gravatar.finish() }
            await withTaskGroup(of: (String, Gravatar.Answer).self) { group in
                var waiting = due[...]
                for hash in waiting.prefix(Self.atOnce) { group.addTask { (hash, await gravatar.photo(hash: hash)) } }
                waiting = waiting.dropFirst(Self.atOnce)
                for await (hash, answer) in group {
                    // Stopped part-way (the switch went off, or the people changed and a new pass is
                    // waiting): what was cut short isn't a failure to remember.
                    guard !Task.isCancelled else {
                        group.cancelAll()
                        break
                    }
                    record(answer, for: hash, in: &entries)
                    if let next = waiting.popFirst() { group.addTask { (next, await gravatar.photo(hash: next)) } }
                }
            }
        }
        return photos(voiceprints: voiceprints)
    }

    /// Keeps one answer: the photo's file (written in one step, readable only by you) and what
    /// checked.json says of it. A photo that can't be written is tried again like any other failure.
    private func record(_ answer: Gravatar.Answer, for hash: String, in entries: inout [String: Entry]) {
        let time = now()
        var entry = entries[hash] ?? Entry()
        switch answer {
        case .photo(let data):
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try writeAtomic(photoFile(hash), data, permissions: 0o600)
                entry = Entry(photo: true, answeredAt: isoString(time))
            } catch {
                entry.retryAt = isoString(time.addingTimeInterval(Self.retryUnreachableAfter))
            }
        case .none:
            try? FileManager.default.removeItem(at: photoFile(hash))
            entry = Entry(photo: false, answeredAt: isoString(time))
        // The photo already kept, if there is one, stays until Gravatar gives another answer.
        case .unreachable: entry.retryAt = isoString(time.addingTimeInterval(Self.retryUnreachableAfter))
        case .refused: entry.retryAt = isoString(time.addingTimeInterval(Self.retryRefusedAfter))
        }
        entries[hash] = entry
        try? save(entries)
    }
}
