import CoreGraphics
import Foundation
import ImageIO
@testable import OatcakeCore
import Testing

@Suite struct GravatarTests {
    private static let jane = "jane.doe@example.com"
    /// `printf 'jane.doe@example.com' | shasum -a 256`
    private static let janeHash = "86e0b9e56c17cc4d12387e1949b85053fbe73bc3ce5a1188713a9d300cc6133d"

    /// A small picture, as Gravatar would send one.
    private static func png() throws -> Data {
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// Oatcake's data folder for a test: voiceprints.json with these people (name: email address, or
    /// nil for none), and where the `avatars` folder goes.
    private struct Home {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-gravatar-\(UUID().uuidString)")
        var voiceprints: URL { dir.appendingPathComponent("voiceprints.json") }
        var avatars: URL { dir.appendingPathComponent("avatars") }
        let clock = Locked(Date(timeIntervalSince1970: 1_800_000_000))

        init(_ people: [String: String?]) throws {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let sample = Voiceprints.Sample(embedding: [1, 0], call: "a", at: "2026-11-01T10:00:00.000Z")
            try Voiceprints(model: voiceprintModel, people: people.mapValues { .init(samples: [sample], email: $0) }).save(voiceprints)
        }

        /// The cache, asking `standIn` in Gravatar's place, by this test's clock.
        func cache(asking standIn: StandIn) -> AvatarCache { cache(at: standIn.address) }

        func cache(at address: String) -> AvatarCache {
            var cache = AvatarCache(folder: avatars)
            cache.base = URL(string: address)!
            cache.now = { [clock] in clock.value }
            return cache
        }

        func wait(_ seconds: TimeInterval) { clock.value = clock.value.addingTimeInterval(seconds) }
        func kept() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: avatars.path)) ?? []).sorted() }
        func remove() { try? FileManager.default.removeItem(at: dir) }
    }

    private static func mode(_ file: URL) throws -> Int {
        try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int)
    }

    private static var photosOn: Config { with(Config.defaults()) { $0.gravatarPhotos = true } }
    private static func path(_ email: String) -> String { "/avatar/\(Gravatar.hash(email))?s=160&d=404" }

    /// What's sent for an address is the SHA-256 of it, trimmed and in lower case, and nothing else of it.
    @Test func addressForAnEmail() {
        #expect(Gravatar.hash(Self.jane) == Self.janeHash)
        #expect(Gravatar.hash("  Jane.Doe@Example.COM \n") == Self.janeHash)
        #expect(Gravatar.hash("jane.doe@example.org") != Self.janeHash)
        #expect(Gravatar.photoURL(for: " Jane.Doe@example.com").absoluteString == "https://gravatar.com/avatar/\(Self.janeHash)?s=160&d=404")
    }

    /// Photos are asked for over https, and a redirect is followed only to Gravatar's own hosts.
    @Test func onlyGravatarsOwnHosts() throws {
        let gravatar = Gravatar.address
        let own = { (address: String) in Gravatar.isOwn(URL(string: address)!, of: gravatar) }
        #expect(own("https://gravatar.com/avatar/x") && own("https://secure.gravatar.com/avatar/x") && own("https://GRAVATAR.com/avatar/x"))
        #expect(!own("http://gravatar.com/avatar/x") && !own("https://gravatar.com.example.net/avatar/x") && !own("https://notgravatar.com/avatar/x"))
        #expect(!own("https://example.com/gravatar.com") && !own("https://gravatar.com:8443/avatar/x") && !own("https://user@example.com/avatar/x"))
        #expect(Gravatar.mayAsk(gravatar) && Gravatar.mayAsk(URL(string: "http://127.0.0.1:8080")!))
        #expect(!Gravatar.mayAsk(URL(string: "http://gravatar.com")!) && !Gravatar.mayAsk(URL(string: "ftp://gravatar.com")!))
    }

    /// Only something shaped like an address is kept from an invite.
    @Test func addressesFromInvites() {
        #expect(inviteEmail("  jane.doe@example.com\n") == "jane.doe@example.com")
        #expect(inviteEmail("") == nil && inviteEmail(nil) == nil && inviteEmail("Jane Doe") == nil)
        #expect(inviteEmail("jane@") == nil && inviteEmail("@example.com") == nil && inviteEmail("jane doe@example.com") == nil && inviteEmail("a@b@c") == nil)
        #expect(inviteEmail(String(repeating: "a", count: 250) + "@example.com") == nil)
    }

    /// A photo is kept in a file only you can read, and "no photo" is remembered too: neither address
    /// is asked about again for 30 days. Someone with no address is never asked about.
    @Test func keepsAPhotoAndRemembersAMiss() async throws {
        let home = try Home(["Jane Doe": Self.jane, "John Smith": "john.smith@example.com", "Joe Bloggs": nil])
        defer { home.remove() }
        let png = try Self.png()
        let janeHasPhoto = Locked(true)
        let gravatar = try await StandIn { request in
            guard request.path == Self.path(Self.jane), janeHasPhoto.value else { return .init(status: 404, body: Data("Not found".utf8)) }
            return .init(headers: ["Content-Type": "image/png", "Set-Cookie": "visitor=1; Path=/"], body: png)
        }
        let cache = home.cache(asking: gravatar)
        let photo = home.avatars.appendingPathComponent(Self.janeHash)

        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints) == ["Jane Doe": photo])
        #expect(try Data(contentsOf: photo) == png)
        #expect(try Self.mode(photo) == 0o600 && Self.mode(home.avatars.appendingPathComponent("checked.json")) == 0o600 && Self.mode(home.avatars) == 0o700)
        #expect(home.kept() == [Self.janeHash, "checked.json"])
        #expect(cache.entries()[Gravatar.hash("john.smith@example.com")]?.photo == false)
        // One request for each person with an address, for the hash and nothing else; it names itself only as Oatcake.
        #expect(gravatar.requests.map(\.path).sorted() == [Self.path(Self.jane), Self.path("john.smith@example.com")].sorted())
        #expect(gravatar.requests.allSatisfy { $0.headers["user-agent"] == "Oatcake" && $0.headers["cookie"] == nil && $0.headers["referer"] == nil && $0.body.isEmpty })

        // Asked again straight away, and for the 30 days after: nothing is sent.
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints) == ["Jane Doe": photo])
        home.wait(30 * 86_400 - 60)
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints) == ["Jane Doe": photo])
        #expect(gravatar.requests.count == 2 && cache.photos(voiceprints: home.voiceprints) == ["Jane Doe": photo])

        // After 30 days both are asked about again, the photo and the miss. The cookie Gravatar set isn't sent back.
        home.wait(120)
        janeHasPhoto.value = false
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints).isEmpty)
        #expect(gravatar.requests.count == 4 && gravatar.requests.allSatisfy { $0.headers["cookie"] == nil })
        // The photo they've since taken down goes from here too.
        #expect(home.kept() == ["checked.json"] && cache.entries()[Self.janeHash]?.photo == false)
    }

    /// An answer that isn't a small picture from Gravatar itself is refused: nothing of it is kept.
    @Test func refusesWhatIsNotAPhoto() async throws {
        let home = try Home(["Jane Doe": "page@example.com", "Jane Smith": "notapicture@example.com", "Joe Bloggs": "large@example.com",
                             "John Smith": "elsewhere@example.com", "Richard Roe": "moved@example.com"])
        defer { home.remove() }
        let png = try Self.png()
        let elsewhere = try await StandIn { _ in .init(headers: ["Content-Type": "image/png"], body: png) }
        let own = Locked("")
        let gravatar = try await StandIn { request in
            switch request.path {
            // A web page, whatever it's made of.
            case Self.path("page@example.com"): .init(headers: ["Content-Type": "text/html"], body: png)
            // Called a picture, but it can't be drawn.
            case Self.path("notapicture@example.com"): .init(headers: ["Content-Type": "image/png"], body: Data("<html>Sign in</html>".utf8))
            // A picture with over a megabyte after it.
            case Self.path("large@example.com"): .init(headers: ["Content-Type": "image/png"], body: png + Data(count: 1_200_000))
            // Sent on to another server: not followed.
            case Self.path("elsewhere@example.com"): .init(status: 302, headers: ["Location": elsewhere.address + "/avatar/x"])
            // Sent on within Gravatar itself: followed.
            case Self.path("moved@example.com"): .init(status: 302, headers: ["Location": own.value + "/photos/moved"])
            case "/photos/moved": .init(headers: ["Content-Type": "image/png"], body: png)
            default: .init(status: 500)
            }
        }
        own.value = gravatar.address
        let cache = home.cache(asking: gravatar)

        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints) == ["Richard Roe": home.avatars.appendingPathComponent(Gravatar.hash("moved@example.com"))])
        #expect(home.kept() == [Gravatar.hash("moved@example.com"), "checked.json"].sorted())
        #expect(elsewhere.requests.isEmpty && gravatar.requests.count == 6)
        // Not a miss to remember for a month, and not asked again in a loop: once more a day later.
        #expect(cache.entries().values.filter { $0.photo == nil && $0.retryAt != nil }.count == 4)
        home.wait(86_400 - 60)
        await cache.refresh(Self.photosOn, voiceprints: home.voiceprints)
        #expect(gravatar.requests.count == 6)
        home.wait(120)
        await cache.refresh(Self.photosOn, voiceprints: home.voiceprints)
        #expect(gravatar.requests.count == 10 && elsewhere.requests.isEmpty && home.kept().count == 2)
    }

    /// Offline, or no answer: nothing changes, and it's tried again an hour later.
    @Test func aFailureIsTriedAgainLater() async throws {
        let home = try Home(["Jane Doe": Self.jane])
        defer { home.remove() }
        let png = try Self.png()
        let gravatar = try await StandIn { _ in .init(headers: ["Content-Type": "image/png"], body: png) }
        // Nothing listens at port 1.
        let offline = home.cache(at: "http://127.0.0.1:1")
        #expect(await offline.refresh(Self.photosOn, voiceprints: home.voiceprints).isEmpty)
        #expect(offline.entries()[Self.janeHash]?.photo == nil && home.kept() == ["checked.json"])

        let online = home.cache(asking: gravatar)
        home.wait(3_540)
        #expect(await online.refresh(Self.photosOn, voiceprints: home.voiceprints).isEmpty && gravatar.requests.isEmpty)
        home.wait(120)
        #expect(await online.refresh(Self.photosOn, voiceprints: home.voiceprints).keys.sorted() == ["Jane Doe"])
        // A photo that's kept stays while Gravatar can't be reached, 30 days on.
        home.wait(31 * 86_400)
        #expect(await offline.refresh(Self.photosOn, voiceprints: home.voiceprints).keys.sorted() == ["Jane Doe"])
        #expect(gravatar.requests.count == 1 && home.kept() == [Self.janeHash, "checked.json"])
        // Anywhere but https (or this Mac, for these tests) isn't asked at all.
        #expect(await GravatarSession(base: URL(string: "http://gravatar.com")!).photo(hash: Self.janeHash) == .refused)
    }

    /// With the switch off nothing is asked, and turning it off deletes what was fetched.
    @Test func nothingIsAskedWhileTheSwitchIsOff() async throws {
        let home = try Home(["Jane Doe": Self.jane])
        defer { home.remove() }
        let png = try Self.png()
        let gravatar = try await StandIn { _ in .init(headers: ["Content-Type": "image/png"], body: png) }
        let cache = home.cache(asking: gravatar)
        #expect(!Config.defaults().gravatarPhotos)

        #expect(await cache.refresh(Config.defaults(), voiceprints: home.voiceprints).isEmpty)
        #expect(gravatar.requests.isEmpty && !FileManager.default.fileExists(atPath: home.avatars.path))

        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints).count == 1)
        #expect(gravatar.requests.count == 1 && home.kept() == [Self.janeHash, "checked.json"])
        #expect(await cache.refresh(Config.defaults(), voiceprints: home.voiceprints).isEmpty)
        #expect(gravatar.requests.count == 1 && !FileManager.default.fileExists(atPath: home.avatars.path))
        // Nobody with an address: nothing is asked and no folder is made.
        try removeVoiceEmail("Jane Doe", file: home.voiceprints)
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints).isEmpty)
        #expect(gravatar.requests.count == 1 && !FileManager.default.fileExists(atPath: home.avatars.path))
    }

    /// A photo belongs to an address somebody has: Remove Email, a newer address and Forget each take
    /// it away, and renaming someone takes it with them.
    @Test func thePhotoGoesWithTheAddress() async throws {
        let home = try Home(["Jane Doe": Self.jane, "John Smith": "john.smith@example.com", "Richard Roe": "richard.roe@example.com"])
        defer { home.remove() }
        let png = try Self.png()
        let gravatar = try await StandIn { _ in .init(headers: ["Content-Type": "image/png"], body: png) }
        let cache = home.cache(asking: gravatar)
        let hash = Gravatar.hash
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints).count == 3)
        #expect(home.kept() == [Self.janeHash, hash("john.smith@example.com"), hash("richard.roe@example.com"), "checked.json"].sorted())

        try removeVoiceEmail("Jane Doe", file: home.voiceprints)
        try addVoiceEmails(["John Smith": "john@example.org"], file: home.voiceprints)
        try forgetVoice("Richard Roe", file: home.voiceprints)
        let after = await cache.refresh(Self.photosOn, voiceprints: home.voiceprints)
        #expect(after == ["John Smith": home.avatars.appendingPathComponent(hash("john@example.org"))])
        #expect(home.kept() == [hash("john@example.org"), "checked.json"].sorted() && Array(cache.entries().keys) == [hash("john@example.org")])
        // Only the new address was asked about.
        #expect(gravatar.requests.count == 4 && gravatar.requests.last?.path == Self.path("john@example.org"))

        try renameVoice("John Smith", to: "Joe Bloggs", file: home.voiceprints)
        #expect(await cache.refresh(Self.photosOn, voiceprints: home.voiceprints).keys.sorted() == ["Joe Bloggs"])
        #expect(gravatar.requests.count == 4)
    }
}
