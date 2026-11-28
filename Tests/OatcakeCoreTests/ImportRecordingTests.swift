import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct ImportRecordingTests {
    /// A folder for a test's files, with the recordings folder imports go into.
    private func workspace() throws -> (tmp: URL, recordings: URL) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        return (tmp, tmp.appendingPathComponent("recordings"))
    }

    /// A made-up audio file: a tone at half of full scale on each channel given a pitch, silence on
    /// one given none. A .wav is written as 16-bit PCM, an .m4a as AAC.
    private func tone(_ file: URL, seconds: Double, rate: Double = 44_100, left: Double? = 440, right: Double? = 440) throws {
        let aac = file.pathExtension == "m4a"
        var settings: [String: Any] = [AVFormatIDKey: aac ? kAudioFormatMPEG4AAC : kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2]
        if !aac { settings.merge([AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]) { $1 } }
        let writer = try AVAudioFile(forWriting: file, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = Int(seconds * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        for (channel, hz) in [left, right].enumerated() {
            let samples = try #require(buffer.floatChannelData?[channel])
            for i in 0..<frames { samples[i] = hz.map { Float(0.5 * sin(2 * .pi * $0 * Double(i) / rate)) } ?? 0 }
        }
        try writer.write(from: buffer)
        writer.close()
    }

    /// A one-second movie with a picture and no sound.
    private func silentMovie(_ file: URL) async throws {
        let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.jpeg, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64,
        ])
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0...10 {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &made)
            let pixels = try #require(made)
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            try #require(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed)
    }

    /// The picture of one file and the sound of another, as one movie.
    private func movie(_ file: URL, picture: URL, sound: URL) async throws {
        let movie = AVMutableComposition()
        for (source, kind) in [(picture, AVMediaType.video), (sound, .audio)] {
            let asset = AVURLAsset(url: source)
            let from = try #require(try await asset.loadTracks(withMediaType: kind).first)
            let to = try #require(movie.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid))
            try to.insertTimeRange(CMTimeRange(start: .zero, duration: try await asset.load(.duration)), of: from, at: .zero)
        }
        let export = try #require(AVAssetExportSession(asset: movie, presetName: AVAssetExportPresetPassthrough))
        try await export.export(to: file, as: .mov)
    }

    /// A track as the recorder would have written it: 16-bit samples.
    private func samples(_ track: URL) throws -> [Int16] {
        try Data(contentsOf: track).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
    }

    /// How many times the samples cross zero going up: once for each cycle of a tone.
    private func cycles(_ samples: [Int16]) -> Int {
        zip(samples, samples.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
    }

    /// What's in the recordings folder, when it's there at all.
    private func contents(_ recordings: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: recordings.path)) ?? []
    }

    /// A stereo file at another rate comes out as the recorder's own format, with both channels in it.
    @Test func stereoBecomesTheCallAudio() async throws {
        let (tmp, recordings) = try workspace()
        defer { try? FileManager.default.removeItem(at: tmp) }
        // A tone on one side only, each side in turn: mixing keeps both, where taking the first channel would lose one.
        for (name, left, right) in [("Left.wav", 440.0 as Double?, nil as Double?), ("Right.wav", nil, 440)] {
            let file = tmp.appendingPathComponent(name)
            try tone(file, seconds: 3, left: left, right: right)
            let rec = try await importRecording(file, recordings: recordings)
            let heard = try samples(rec.dir.appendingPathComponent("system.pcm"))
            // Three seconds at 16 kHz, and still 440 cycles a second: converted, not played faster or slower.
            #expect(abs(heard.count - 3 * sampleRate) <= 160)
            #expect(abs(cycles(heard) - 3 * 440) <= 5)
            // Half scale on one channel of two is a quarter scale once mixed: there, and not doubled.
            let peak = heard.map { abs(Int($0)) }.max() ?? 0
            #expect(peak > 6_000 && peak < 20_000)
            // The microphone track is there, with nothing in it.
            #expect(try Data(contentsOf: rec.dir.appendingPathComponent("mic.pcm")).isEmpty)
        }
        // A compressed file is decoded the same way.
        let aac = tmp.appendingPathComponent("Compressed.m4a")
        try tone(aac, seconds: 3)
        let rec = try await importRecording(aac, recordings: recordings)
        let heard = try samples(rec.dir.appendingPathComponent("system.pcm"))
        #expect(abs(heard.count - 3 * sampleRate) <= 3_200 && abs(cycles(heard) - 3 * 440) <= 90)
        #expect(Set(contents(recordings)).count == 3)
    }

    /// The folder an import makes is a finished recording, ready to analyse, that says it was imported.
    @Test func readsBackAsAFinishedRecording() async throws {
        let (tmp, recordings) = try workspace()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let file = tmp.appendingPathComponent("Weekly sync.wav")
        try tone(file, seconds: 2)
        let made = try #require(parseISO("2026-03-04T09:30:00Z")), changed = try #require(parseISO("2026-03-05T11:00:00Z"))
        try FileManager.default.setAttributes([.creationDate: made, .modificationDate: changed], ofItemAtPath: file.path)
        let before = try Data(contentsOf: file)
        // Progress is said as it goes, never backwards, and ends at the whole of it.
        let said = Locked<[Double]>([])
        let importedAt = try #require(parseISO("2026-11-28T10:00:00.250Z"))

        let returned = try await importRecording(file, folder: "Clients", recordings: recordings, now: importedAt, progress: { said.value.append($0) })
        #expect(said.value.first == 0 && said.value.last == 1 && said.value == said.value.sorted() && said.value.count <= 102)

        let listed = Recordings.list(recordings: recordings)
        let rec = try #require(listed.first)
        #expect(listed.count == 1 && rec == returned)
        // Named for when it was imported, in the form every recording's ID has.
        #expect(rec.id == "2026-11-28T10-00-00-250Z" && (try? Recordings.dir(rec.id, recordings: recordings)) == rec.dir)
        #expect(rec.state == .recorded && rec.imported == true && rec.title == "Weekly sync" && rec.folder == "Clients")
        // It started when the file was made, and ran for as long as the file does.
        #expect(rec.startedAt == made && abs((rec.endedAt ?? made).timeIntervalSince(made) - 2) < 0.02)
        #expect(Recordings.hasAudio(rec) && abs(Recordings.audioSeconds(rec) - 2) < 0.02)
        #expect(try PcmFile(rec.dir.appendingPathComponent("mic.pcm")).count == 0)

        // Not a recorder that died: it waits to be analysed as it is, with nothing guessed about it,
        // so Who's who has no warning to give.
        let meta = try readJSON(RecorderMeta.self, rec.dir.appendingPathComponent("meta.json"))
        #expect(Recordings.waiting(except: [], recordings: recordings) == [rec])
        Recordings.finishInterrupted(rec)
        #expect(try readJSON(RecorderMeta.self, rec.dir.appendingPathComponent("meta.json")) == meta)
        #expect(meta.interrupted == nil && meta.micOffset == 0 && meta.systemOffset == 0 && warnings(meta).isEmpty)
        #expect(Set(contents(rec.dir)) == ["call.json", "meta.json", "mic.pcm", "system.pcm"])

        // The file that was picked is as it was, where it was.
        #expect(try Data(contentsOf: file) == before)
        #expect(try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == changed)

        // Keep call audio: the one file to listen to is made from the call audio alone.
        let kept = tmp.appendingPathComponent("audio.m4a")
        try exportAudio(recording: rec.dir, to: kept)
        let audio = try AVAudioFile(forReading: kept)
        #expect(abs(Double(audio.length) / audio.fileFormat.sampleRate - 2) < 0.1)

        // Imported again in the same instant, it's a second recording, not the first one over again.
        let again = try await importRecording(file, recordings: recordings, now: importedAt)
        #expect(again.id == "2026-11-28T10-00-00-251Z" && Recordings.list(recordings: recordings).count == 2)
    }

    /// The title is the file's name without its extension, whatever else is in the name; a name that's nothing else still gives one.
    @Test func titles() {
        #expect(importedTitle(of: URL(fileURLWithPath: "/tmp/Weekly sync.m4a")) == "Weekly sync")
        #expect(importedTitle(of: URL(fileURLWithPath: "/tmp/2026-03-04 Jane Doe 1.1.mov")) == "2026-03-04 Jane Doe 1.1")
        #expect(importedTitle(of: URL(fileURLWithPath: "/tmp/ .wav")) == "Imported recording")
    }

    /// The sound of a video is imported; its picture is passed over.
    @Test func aVideoGivesItsSound() async throws {
        let (tmp, recordings) = try workspace()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let picture = tmp.appendingPathComponent("picture.mov"), sound = tmp.appendingPathComponent("sound.wav")
        try await silentMovie(picture)
        try tone(sound, seconds: 1)
        let file = tmp.appendingPathComponent("Town hall.mov")
        try await movie(file, picture: picture, sound: sound)

        let rec = try await importRecording(file, recordings: recordings)
        let heard = try samples(rec.dir.appendingPathComponent("system.pcm"))
        #expect(rec.title == "Town hall" && abs(heard.count - sampleRate) <= 160 && abs(cycles(heard) - 440) <= 5)
    }

    /// What can't be imported is refused in plain words, and leaves nothing in the recordings folder.
    @Test func refusals() async throws {
        let (tmp, recordings) = try workspace()
        defer { try? FileManager.default.removeItem(at: tmp) }

        // A video with no sound.
        let silent = tmp.appendingPathComponent("Screen.mov")
        try await silentMovie(silent)
        await #expect(throws: OatcakeError("“Screen.mov” has no sound in it, so there’s nothing to transcribe.")) {
            try await importRecording(silent, recordings: recordings)
        }
        // Not audio at all, whatever it's called; and a file that isn't there.
        let unreadable = OatcakeError("Oatcake couldn’t read “Notes.m4a”. It may be damaged, or not an audio or video file that macOS can play.")
        let text = tmp.appendingPathComponent("Notes.m4a")
        try Data("Not audio: the minutes of a meeting.".utf8).write(to: text)
        await #expect(throws: unreadable) { try await importRecording(text, recordings: recordings) }
        await #expect(throws: unreadable) { try await importRecording(tmp.appendingPathComponent("Gone/Notes.m4a"), recordings: recordings) }

        // Longer than the longest allowed (two seconds against one, standing in for a day against eight hours).
        let long = tmp.appendingPathComponent("All day.wav")
        try tone(long, seconds: 2)
        await #expect(throws: OatcakeError("“All day.wav” is longer than 0 hours, the most Oatcake imports as one meeting. Split it into shorter files and import each one.")) {
            try await importRecording(long, recordings: recordings, longest: 1)
        }
        #expect(longestImport == 8 * 3600)
        // No room: two seconds need 64,000 bytes, and the margin a recording stops at on top.
        let asked = Locked<[URL]>([])
        let error = await #expect(throws: OatcakeError.self) {
            try await importRecording(long, recordings: recordings, freeSpace: { asked.value.append($0); return RecorderWatch.minimumFreeSpace + 63_000 })
        }
        #expect(error?.message.hasPrefix("There isn’t room on this Mac to import “All day.wav”: it needs about ") == true)
        #expect(asked.value == [recordings])
        // Nothing was made for any of them, not even the recordings folder.
        #expect(!FileManager.default.fileExists(atPath: recordings.path))
        // The first half of a file, cut off: refused too, with nothing left of the attempt.
        let whole = tmp.appendingPathComponent("Whole.m4a"), cut = tmp.appendingPathComponent("Cut.m4a")
        try tone(whole, seconds: 4)
        let bytes = try Data(contentsOf: whole)
        try bytes.prefix(bytes.count / 2).write(to: cut)
        await #expect(throws: OatcakeError.self) { try await importRecording(cut, recordings: recordings) }
        #expect(contents(recordings).isEmpty)
        // With just enough room, it comes in.
        _ = try await importRecording(long, recordings: recordings, freeSpace: { _ in RecorderWatch.minimumFreeSpace + 65_000 })
        #expect(contents(recordings).count == 1)
        // The space is asked of the disk the recordings folder will be on, before the folder is there.
        #expect((freeSpace(at: tmp.appendingPathComponent("not/made/yet")) ?? 0) > 0)
    }

    /// An import that Oatcake quit in the middle of is never listed as a recording, and is cleared away.
    @Test func unfinishedImportsAreClearedAway() async throws {
        let (tmp, recordings) = try workspace()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let file = tmp.appendingPathComponent("Weekly sync.wav")
        try tone(file, seconds: 1)
        let rec = try await importRecording(file, recordings: recordings)
        // As far as an import gets before it's put in place: everything a recording has, under a name that says it isn't one yet.
        let unfinished = recordings.appendingPathComponent(".import-1a2b3c4d")
        try FileManager.default.copyItem(at: rec.dir, to: unfinished)

        #expect(Recordings.list(recordings: recordings) == [rec] && Recordings.waiting(except: [], recordings: recordings) == [rec])
        Recordings.clearUnfinishedImports(recordings: recordings)
        #expect(contents(recordings) == [rec.id])
    }

    /// You're listed in a meeting made from a file only when one of its voices was named or merged as you.
    @Test func youAreOnlyInItWhenAVoiceIsYours() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-import-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        config.keepAudio = true
        func recording(_ id: String, imported: Bool?) throws -> Recording {
            let dir = tmp.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let analysis = Analysis(title: "Weekly sync", startedAt: "2026-03-04T09:30:00.000Z", endedAt: "2026-03-04T10:00:00.000Z",
                                    lines: [Line(speaker: "A", start: 1, end: 3, text: "Morning."), Line(speaker: "B", start: 4, end: 6, text: "Hi.")],
                                    speakers: [SpeakerInfo(id: "A", seconds: 2, embedding: nil, suggestion: nil, quotes: []),
                                               SpeakerInfo(id: "B", seconds: 2, embedding: nil, suggestion: nil, quotes: [])],
                                    echoLinesRemoved: 0, me: Analysis.Me(seconds: 0, quotes: []), warnings: [], embeddingModel: voiceprintModel)
            try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
            return Recording(id: id, dir: dir, title: "Weekly sync", folder: "", startedAt: Date(), state: .processed, imported: imported)
        }
        let prints = tmp.appendingPathComponent("voiceprints.json")
        func participants(_ rec: Recording, _ decisions: [String: Decision]) throws -> [String]? {
            let path = try saveMeeting(config, rec, decisions: decisions, folder: rec.id, voiceprints: prints)
            return try Meetings(root: config.meetingsRoot).read(path).meta.participants
        }
        let jane: [String: Decision] = ["A": .name("Jane Doe"), "B": .name("")]
        #expect(try participants(recording("2026-11-28T10-00-00-000Z", imported: true), jane) == ["Jane Doe", "Voice 2"])
        #expect(try participants(recording("2026-11-28T10-00-01-000Z", imported: true), ["A": .name("Jane Doe"), "B": .merge(into: me)]) == ["Jane Doe", "John Doe"])
        // A call you recorded has you in it whether or not your microphone heard you.
        #expect(try participants(recording("2026-11-28T10-00-02-000Z", imported: nil), jane) == ["John Doe", "Jane Doe", "Voice 2"])
    }
}
