import AVFoundation
import CryptoKit
import Foundation
import Network
@testable import OatcakeCore
import Testing

@Suite struct VoiceprintTests {
    @Test func renamesAndMerges() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("voiceprints-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let sample = { (call: String, at: String) in Voiceprints.Sample(embedding: [1, 0], call: call, at: at) }
        try Voiceprints(model: voiceprintModel, people: [
            "John": .init(samples: [sample("a", "2026-11-01T10:00:00.000Z"), sample("b", "2026-11-03T10:00:00.000Z")]),
            "John Smith": .init(samples: [sample("c", "2026-11-02T10:00:00.000Z")]),
            "Jane": .init(samples: [sample("c", "2026-11-02T11:00:00.000Z"), sample("d", "2026-11-04T10:00:00.000Z")]),
        ]).save(file)

        try renameVoice("John", to: "  John Smith ", file: file)
        let voices = knownVoices(file)
        #expect(voices.map(\.name) == ["Jane", "John Smith"])
        #expect(Voiceprints.load(file).people["John Smith"]?.samples.map(\.call) == ["a", "c", "b"])
        #expect(voices.last?.calls == 3)
        #expect(throws: OatcakeError.self) { try renameVoice("Nobody", to: "X", file: file) }
        #expect(throws: OatcakeError.self) { try renameVoice("Jane", to: " ", file: file) }

        // Merge Into: only between two people who are both still known.
        #expect(throws: OatcakeError.self) { try mergeVoice("Jane", into: "Jane", file: file) }
        #expect(throws: OatcakeError.self) { try mergeVoice("Jane", into: "Nobody", file: file) }
        #expect(throws: OatcakeError.self) { try mergeVoice("Nobody", into: "Jane", file: file) }
        #expect(knownVoices(file).map(\.name) == ["Jane", "John Smith"])
        // Both were saved from call c: one fingerprint for it, the one that was already John Smith's.
        #expect(mergedFingerprints("Jane", into: "John Smith", file: file) == 4)
        try mergeVoice("Jane", into: "John Smith", file: file)
        #expect(knownVoices(file).map(\.name) == ["John Smith"] && knownVoices(file).first?.calls == 4)
        let merged = Voiceprints.load(file).people["John Smith"]?.samples ?? []
        #expect(merged.map(\.call) == ["a", "c", "b", "d"] && merged.first { $0.call == "c" }?.at == "2026-11-02T10:00:00.000Z")

        try forgetVoice("John Smith", file: file)
        #expect(knownVoices(file).isEmpty)

        // A file that can't be read loads as nobody; it's kept beside the new one rather than lost to it.
        let kept = file.deletingPathExtension().appendingPathExtension("unreadable.json")
        defer { try? FileManager.default.removeItem(at: kept) }
        try "{ not what it should be".write(to: file, atomically: true, encoding: .utf8)
        try addVoiceprints([(name: "Jane", embedding: [0, 1])], call: "e", file: file)
        #expect(knownVoices(file).map(\.name) == ["Jane"] && readText(kept) == "{ not what it should be")
    }

    /// Rename People in a saved meeting moves that call's fingerprint to the new name. When the name
    /// is only spelt out and it was their one fingerprint, their address goes with it; when the new
    /// name is someone else, it doesn't.
    @Test func emailFollowsANameSpeltOut() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("voiceprints-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let sample = { (call: String) in Voiceprints.Sample(embedding: [1, 0], call: call, at: "2026-11-01T10:00:00.000Z") }
        try Voiceprints(model: voiceprintModel, people: [
            "Jane": .init(samples: [sample("a")], email: "jane.doe@example.com"),
            "Joe": .init(samples: [sample("a")], email: "joe.bloggs@example.com"),
        ]).save(file)
        try moveCallVoiceprints(call: "a", renames: ["Jane": "Jane Doe", "Joe": "Richard Roe"], me: "John Smith", file: file)
        let emails = Dictionary(uniqueKeysWithValues: knownVoices(file).map { ($0.name, $0.email) })
        #expect(emails == ["Jane Doe": "jane.doe@example.com", "Richard Roe": nil])
    }

    /// An email address stays with its person: through a rename, into someone who has none when two
    /// are merged, and away with them when they're forgotten. Remove Email takes only the address.
    @Test func emailsStayWithThePerson() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("voiceprints-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let sample = { (call: String) in Voiceprints.Sample(embedding: [1, 0], call: call, at: "2026-11-01T10:00:00.000Z") }
        try Voiceprints(model: voiceprintModel, people: [
            "Jane": .init(samples: [sample("a")], email: "jane.doe@example.com"),
            "John Smith": .init(samples: [sample("b")], email: "john.smith@example.com"),
            "Joe Bloggs": .init(samples: [sample("c")]),
            "Richard Roe": .init(samples: [sample("d")], email: "richard.roe@example.com"),
        ]).save(file)
        let emails = { Dictionary(uniqueKeysWithValues: knownVoices(file).map { ($0.name, $0.email) }) }

        try renameVoice("Jane", to: "Jane Doe", file: file)
        #expect(emails() == ["Jane Doe": "jane.doe@example.com", "John Smith": "john.smith@example.com", "Joe Bloggs": nil, "Richard Roe": "richard.roe@example.com"])
        // Merged into someone with an address of their own: theirs stays. Into someone with none: it comes along.
        try mergeVoice("Jane Doe", into: "John Smith", file: file)
        try mergeVoice("Richard Roe", into: "Joe Bloggs", file: file)
        #expect(emails() == ["John Smith": "john.smith@example.com", "Joe Bloggs": "richard.roe@example.com"])

        // Only someone Oatcake recognises is given an address, and a newer one takes the older one's place.
        try addVoiceEmails(["John Smith": "john@example.org", "Jane Smith": "jane.smith@example.com"], file: file)
        #expect(emails() == ["John Smith": "john@example.org", "Joe Bloggs": "richard.roe@example.com"])
        let before = readText(file)
        try addVoiceEmails(["John Smith": "john@example.org"], file: file)
        try addVoiceEmails([:], file: file)
        #expect(readText(file) == before)

        try removeVoiceEmail("John Smith", file: file)
        try removeVoiceEmail("Nobody", file: file)
        #expect(emails() == ["John Smith": nil, "Joe Bloggs": "richard.roe@example.com"])
        #expect(Set(Voiceprints.load(file).people["John Smith"]?.samples.map(\.call) ?? []) == ["a", "b"])
        try forgetVoice("Joe Bloggs", file: file)
        #expect(emails() == ["John Smith": nil] && !readText(file).contains("@"))

        // A file written before addresses were kept reads as it always did, and one from another
        // fingerprint model keeps its addresses with its names.
        try #"{"model":"wespeaker-v2","people":{"Jane Doe":{"samples":[]}}}"#.write(to: file, atomically: true, encoding: .utf8)
        #expect(knownVoices(file) == [KnownVoice(name: "Jane Doe", calls: 0, lastSaved: nil, email: nil)])
        try #"{"model":"campplus","people":{"Jane Doe":{"samples":[],"email":"jane.doe@example.com"}}}"#.write(to: file, atomically: true, encoding: .utf8)
        #expect(knownVoices(file).map(\.email) == ["jane.doe@example.com"])
    }

    /// A voice is recognised only when it's clearly one person: close enough, and clear of the next closest.
    @Test func matchesOnlyWhenSure() {
        // Made-up fingerprints of length one: the score is the cosine between them.
        let unit = { (degrees: Double) -> [Float] in [Float(cos(degrees * .pi / 180)), Float(sin(degrees * .pi / 180))] }
        let sample = { (v: [Float]) in Voiceprints.Sample(embedding: v, call: "c", at: "2026-11-01T10:00:00.000Z") }
        let prints = Voiceprints(model: voiceprintModel, people: ["Jane": .init(samples: [sample(unit(0)), sample(unit(90))]), "John": .init(samples: [sample(unit(180))])])
        // Each person's best sample counts.
        #expect(prints.match(unit(10))?.name == "Jane")
        #expect(prints.match(unit(80))?.name == "Jane")
        #expect(prints.match(unit(170))?.name == "John")
        // Below 0.6 (cosine of 60 degrees is 0.5): nobody.
        #expect(prints.match(unit(-60)) == nil)
        // Two people within 0.1 of each other: nobody, rather than a guess.
        let close = Voiceprints(model: voiceprintModel, people: ["Jane": .init(samples: [sample(unit(0))]), "John": .init(samples: [sample(unit(20))])])
        #expect(close.match(unit(10)) == nil)
        #expect(close.match(unit(-30))?.name == "Jane")
        #expect(Voiceprints(model: voiceprintModel, people: [:]).match(unit(0)) == nil)
    }

    /// Ten fingerprints a person at most (the newest), and one for each call.
    @Test func keepsTheNewestTenAndOneACall() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("voiceprints-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        for call in 1...12 { try addVoiceprints([(name: "Jane", embedding: [Float(call), 0])], call: "call-\(call)", file: file) }
        #expect(Voiceprints.load(file).people["Jane"]?.samples.map(\.call) == (3...12).map { "call-\($0)" })
        // Saving the same call again replaces its fingerprint rather than adding another.
        try addVoiceprints([(name: "Jane", embedding: [99, 0])], call: "call-7", file: file)
        let samples = try #require(Voiceprints.load(file).people["Jane"]?.samples)
        #expect(samples.count == 10 && samples.last?.call == "call-7" && samples.last?.embedding == [99, 0])
        #expect(knownPeople(file) == ["Jane"])
        // Nothing to add leaves the file as it is.
        let before = readText(file)
        try addVoiceprints([], call: "call-13", file: file)
        #expect(readText(file) == before)
    }
}
