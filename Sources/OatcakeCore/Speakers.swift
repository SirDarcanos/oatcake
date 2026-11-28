import FluidAudio
import Foundation

public struct Turn: Sendable {
    public var start: Double
    public var end: Double
    public var speaker: String
}

/// Turns with less speech than this go to the closest voice with more.
private let minSpeakerSeconds = 5.0

/**
 * Splits the call audio into turns by voice, and gives each voice a fingerprint. Speaker IDs only
 * mean something within this call.
 *
 * FluidAudio's batch pipeline (pyannote segmentation, WeSpeaker fingerprints, VBx clustering).
 * On AMI meetings with known speakers it found the right number of people at 76–78% purity, where
 * the Electron version's sherpa-onnx pipeline with its own merge step found one too many at 59%.
 */
func diarize(_ samples: [Float], diarizer: OfflineDiarizerManager) async throws -> (turns: [Turn], prints: [String: [Float]]) {
    let result: DiarizationResult
    do {
        result = try await diarizer.process(audio: samples)
    } catch OfflineDiarizationError.noSpeechDetected {
        // The transcriber heard something the voice model doesn't count as speech (a quiet call,
        // background noise): the call audio is one voice, as when nobody else spoke.
        return ([], [:])
    }
    let turns = result.segments.map { Turn(start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds), speaker: $0.speakerId) }
    return foldSmallVoices(turns, prints: (result.speakerDatabase ?? [:]).mapValues(normalise))
}

/// A voice with only a few seconds of speech is usually a stray piece of someone else's: its turns go
/// to the voice with more that it sounds most like, and its fingerprint goes. When no voice has that
/// much, they're all kept.
func foldSmallVoices(_ turns: [Turn], prints: [String: [Float]]) -> (turns: [Turn], prints: [String: [Float]]) {
    var turns = turns
    var prints = prints
    let seconds = Dictionary(turns.map { ($0.speaker, $0.end - $0.start) }, uniquingKeysWith: +)
    let main = prints.filter { (seconds[$0.key] ?? 0) >= minSpeakerSeconds }
    guard !main.isEmpty else { return (turns, prints) }
    for (id, print) in prints where main[id] == nil {
        if let closest = main.max(by: { cosine(print, $0.value) < cosine(print, $1.value) }) {
            for i in turns.indices where turns[i].speaker == id { turns[i].speaker = closest.key }
        }
        prints.removeValue(forKey: id)
    }
    return (turns, prints)
}

func normalise(_ v: [Float]) -> [Float] {
    let norm = sqrt(v.reduce(0) { $0 + $1 * $1 })
    return norm > 0 ? v.map { $0 / norm } : v
}

func cosine(_ a: [Float], _ b: [Float]) -> Float {
    guard a.count == b.count else { return -1 }
    return zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
}

// MARK: - Voiceprints

// Several fingerprints per person (one per call, newest kept), because people sound different on
// Zoom, Meet and a laptop mic.

/// Fingerprints only match ones from the same model.
public let voiceprintModel = "wespeaker-v2"
/// How many fingerprints Oatcake keeps for one person: the newest, so a voice that changes is followed.
public let maxSamplesPerPerson = 10
// Measured on AMI ES2004a against ES2004c (same four people): the same person scored 0.85–0.95,
// different people 0.34 at most.
let matchThreshold: Float = 0.6
let matchMargin: Float = 0.1

/// The person a fingerprint is, from each person's best score: only when it clears the threshold and
/// beats the runner-up by the margin.
func bestMatch(_ scores: [String: Float]) -> (name: String, score: Float)? {
    let sorted = scores.sorted { $0.value > $1.value }
    guard let best = sorted.first, best.value >= matchThreshold else { return nil }
    if sorted.count > 1, best.value - sorted[1].value < matchMargin { return nil }
    return (best.key, best.value)
}

struct Voiceprints: Codable {
    struct Sample: Codable {
        var embedding: [Float]
        var call: String
        var at: String
    }
    struct Person: Codable {
        var samples: [Sample]
        /// Their address on a calendar invite, from a call where a voice was confirmed under the name
        /// the invite has for them (addVoiceEmails). Kept in this file and nowhere else: it's what
        /// Gravatar is asked about, scrambled, when Settings › People has photos turned on.
        var email: String?
    }

    var model: String
    var people: [String: Person]

    /// A file from another fingerprint model (the Electron version's CAM++) keeps its names, so
    /// they're still suggested in review, but not its fingerprints.
    static func load(_ file: URL = Paths.voiceprints) -> Voiceprints {
        guard let prints = tryJSON(Voiceprints.self, file) else { return Voiceprints(model: voiceprintModel, people: [:]) }
        if prints.model == voiceprintModel { return prints }
        return Voiceprints(model: voiceprintModel, people: prints.people.mapValues { Person(samples: [], email: $0.email) })
    }

    /// Best voice match, only when it clears the threshold and beats the runner-up by the margin.
    func match(_ embedding: [Float]) -> (name: String, score: Float)? { bestMatch(scores(embedding)) }

    /// Each person's best score against a fingerprint, for people with fingerprints.
    func scores(_ embedding: [Float]) -> [String: Float] {
        people.compactMapValues { person in person.samples.map { cosine(embedding, $0.embedding) }.max() }
    }
}

public func knownPeople(_ file: URL = Paths.voiceprints) -> [String] {
    Voiceprints.load(file).people.keys.sorted()
}

func addVoiceprints(_ entries: [(name: String, embedding: [Float])], call: String, file: URL = Paths.voiceprints) throws {
    // Nothing new: leave the file as it is (an Electron-era file keeps its old fingerprints on disk).
    guard !entries.isEmpty else { return }
    var prints = Voiceprints.load(file)
    for entry in entries {
        var person = prints.people[entry.name] ?? Voiceprints.Person(samples: [])
        // One fingerprint per call: saving the same recording again replaces its own.
        person.samples.removeAll { $0.call == call }
        person.samples.append(.init(embedding: entry.embedding, call: call, at: isoString(Date())))
        person.samples = Array(person.samples.suffix(maxSamplesPerPerson))
        prints.people[entry.name] = person
    }
    try prints.save(file)
}

extension Voiceprints {
    func save(_ file: URL = Paths.voiceprints) throws {
        // A file that's there and can't be read loaded as nobody: it's kept beside this one, not lost to it.
        if FileManager.default.exists(file), tryJSON(Voiceprints.self, file) == nil { keepUnreadable(file) }
        try writeAtomic(file, String(decoding: try JSONEncoder().encode(self), as: UTF8.self) + "\n")
    }
}

/// A person Oatcake knows by voice, for Settings › People.
public struct KnownVoice: Identifiable, Equatable, Sendable {
    public var name: String
    /// Calls their voice was saved from; 0 for a name kept from the Electron version, whose
    /// fingerprints no longer match.
    public var calls: Int
    public var lastSaved: Date?
    /// Their address from a calendar invite, if a call has given them one.
    public var email: String?
    public var id: String { name }
}

public func knownVoices(_ file: URL = Paths.voiceprints) -> [KnownVoice] {
    Voiceprints.load(file).people.map { name, person in
        KnownVoice(name: name, calls: person.samples.count, lastSaved: person.samples.compactMap { parseISO($0.at) }.max(), email: person.email)
    }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
}

/**
 * Renames a person's voice ("John" to "John Smith"). When someone already has the new name, the two
 * become one person with both sets of fingerprints (newest kept), rather than two people with the same
 * voice, which would stop either being recognised. Meetings already saved keep the name they had.
 * Their email address goes with them; someone they become one with keeps their own, if they have one.
 */
public func renameVoice(_ name: String, to newName: String, file: URL = Paths.voiceprints) throws {
    let clean = newName.trimmed
    guard !clean.isEmpty else { throw OatcakeError("Give them a name.") }
    var prints = Voiceprints.load(file)
    guard let person = prints.people.removeValue(forKey: name) else { throw OatcakeError("Oatcake doesn't know \(name)'s voice.") }
    var merged = prints.people[clean] ?? Voiceprints.Person(samples: [])
    // One fingerprint per call, as for any person: when both were saved from the same call, the one
    // already under the new name stays.
    let calls = Set(merged.samples.map(\.call))
    let joining = person.samples.filter { !calls.contains($0.call) }
    merged.samples = Array((merged.samples + joining).sorted { $0.at < $1.at }.suffix(maxSamplesPerPerson))
    merged.email = merged.email ?? person.email
    prints.people[clean] = merged
    try prints.save(file)
}

/// How many fingerprints two people would have once merged, before the newest are kept: one per call.
public func mergedFingerprints(_ name: String, into other: String, file: URL = Paths.voiceprints) -> Int {
    let people = Voiceprints.load(file).people
    return Set((people[name]?.samples ?? []).map(\.call) + (people[other]?.samples ?? []).map(\.call)).count
}

/**
 * Settings › People › Merge Into: two people Oatcake recognises are one, under `other`'s name, with
 * both sets of fingerprints (the newest kept, as renaming to a name that's there does). Both have to
 * still be known, so a name forgotten meanwhile isn't quietly renamed instead.
 */
public func mergeVoice(_ name: String, into other: String, file: URL = Paths.voiceprints) throws {
    guard name != other else { throw OatcakeError("Pick someone else to merge \(name) into.") }
    let people = Voiceprints.load(file).people
    guard people[other] != nil else { throw OatcakeError("Oatcake doesn't know \(other)'s voice any more.") }
    guard people[name] != nil else { throw OatcakeError("Oatcake doesn't know \(name)'s voice any more.") }
    try renameVoice(name, to: other, file: file)
}

/**
 * Rename speakers… in a saved meeting: the fingerprint saved from that call (`call`) under an old
 * name goes with the name, so the next call isn't recognised as the wrong person too. It stays
 * where it is only when the new name is the old one spelt out ("John" → "John Smith") and the old
 * name's fingerprints from other calls clearly match it (unattendedMatch), and it's dropped rather than moved when
 * the new name isn't one to remember ("Voice 2", you). A person left with no fingerprints is
 * forgotten. Two names can swap; someone who already has a fingerprint from this call keeps theirs.
 * Fingerprints from other calls are never moved.
 */
func moveCallVoiceprints(call: String, renames: [String: String], me: String, file: URL = Paths.voiceprints) throws {
    var prints = Voiceprints.load(file)
    var changed = false
    var moving: [(name: String, sample: Voiceprints.Sample)] = []
    // An address goes with its person when their name is only spelt out and nothing of them is left
    // under the old spelling. To any other new name it doesn't: that's someone else, and the address
    // was the old name's on the invite.
    var addresses: [String: String] = [:]
    for (old, new) in renames {
        guard var person = prints.people[old], let i = person.samples.firstIndex(where: { $0.call == call }) else { continue }
        let sample = person.samples[i]
        // Only a respelling of the same person ("John" → "John Smith") whose voice clearly matches
        // their other calls keeps it where it is. Any other new name is someone else, even when the
        // voice was close enough for review to suggest the old name: that's how a wrong name arrives.
        if respelling(old, new), person.samples.contains(where: { $0.call != call && cosine(sample.embedding, $0.embedding) >= Float(unattendedMatch) }) { continue }
        person.samples.remove(at: i)
        if person.samples.isEmpty, respelling(old, new), let email = person.email { addresses[new] = email }
        prints.people[old] = person.samples.isEmpty ? nil : person
        changed = true
        if worthRemembering(new, me: me) { moving.append((new, sample)) }
    }
    // Only once every old name has let go, so names that swap don't find each other's still there.
    for (name, sample) in moving {
        var person = prints.people[name] ?? Voiceprints.Person(samples: [])
        guard !person.samples.contains(where: { $0.call == call }) else { continue }
        person.samples = Array((person.samples + [sample]).sorted { $0.at < $1.at }.suffix(maxSamplesPerPerson))
        if person.email == nil { person.email = addresses[name] }
        prints.people[name] = person
    }
    if changed { try prints.save(file) }
}

/// One name runs into the other ("John" and "John Smith"), ignoring case and punctuation.
private func respelling(_ a: String, _ b: String) -> Bool {
    let x = loose(a), y = loose(b)
    return !x.isEmpty && !y.isEmpty && (x.hasPrefix(y) || y.hasPrefix(x))
}

/// A name to recognise a voice by: not "Voice 2", "Several people", "Call audio" or you.
private func worthRemembering(_ name: String, me: String) -> Bool {
    let clean = name.trimmed
    return !clean.isEmpty && clean != me.trimmed && !["Me", "Several people", "Call audio"].contains(clean)
        && clean.range(of: #"^Voice \d+$"#, options: .regularExpression) == nil
}

/// Forgets a person's voice: Oatcake no longer recognises them or suggests their name. Their email
/// address goes with the rest.
public func forgetVoice(_ name: String, file: URL = Paths.voiceprints) throws {
    var prints = Voiceprints.load(file)
    prints.people.removeValue(forKey: name)
    try prints.save(file)
}

// MARK: - Email addresses

/// An address from a calendar invite that's worth keeping: one "@" with something either side and no
/// spaces, trimmed. nil for anything else (a room with no address, a name where the address should be).
func inviteEmail(_ text: String?) -> String? {
    guard let email = text?.trimmed, email.utf8.count <= 254, !email.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
    let parts = email.split(separator: "@", omittingEmptySubsequences: false)
    return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty ? email : nil
}

/**
 * Gives people Oatcake recognises their address from a call's invite: `emails` is by the name each
 * voice was confirmed under. Only someone already in the file gets one (a name with no voice saved
 * isn't a person here), and an address from an earlier call gives way to this one. Nothing to
 * change leaves the file as it is.
 */
func addVoiceEmails(_ emails: [String: String], file: URL = Paths.voiceprints) throws {
    guard !emails.isEmpty else { return }
    var prints = Voiceprints.load(file)
    var changed = false
    for (name, email) in emails where prints.people[name] != nil && prints.people[name]?.email != email {
        prints.people[name]?.email = email
        changed = true
    }
    if changed { try prints.save(file) }
}

/// Settings › People › Remove Email: the address goes and the person stays. A later call whose invite
/// lists them gives it back.
public func removeVoiceEmail(_ name: String, file: URL = Paths.voiceprints) throws {
    var prints = Voiceprints.load(file)
    guard prints.people[name]?.email != nil else { return }
    prints.people[name]?.email = nil
    try prints.save(file)
}
