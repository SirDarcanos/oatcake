// Imports an audio or video file as a recording: its sound becomes the call audio of a recording's
// folder, beside an empty microphone track. From there it's a recording like any other: transcribed,
// split into voices and checked in Who's who. Nobody in a file is taken to be you, which is why its
// sound is the call audio (the only track whose voices are told apart) and not the microphone's.

import AVFoundation
import Foundation

/// The longest file taken in as one meeting.
public let longestImport: TimeInterval = 8 * 3600

/// The folder an import is made in until it's whole, in the recordings folder: `Recordings.list`
/// passes over it, so a file part-way through converting is never taken for a recording.
private let unfinishedImport = ".import-"

/// A file's name without its extension: the title its recording starts with.
public func importedTitle(of file: URL) -> String {
    let name = file.deletingPathExtension().lastPathComponent.trimmed
    return name.isEmpty ? "Imported recording" : name
}

/// Bytes free where `folder` is (or will be made). Counts the space macOS frees for a write that's
/// asked for, as the recorder does.
public func freeSpace(at folder: URL) -> Int64? {
    var url = folder
    // Resource values can only be read from something that's there.
    while !FileManager.default.exists(url), url.path != "/" { url = url.deletingLastPathComponent() }
    return (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
}

/**
 * Makes a recording from an audio or video file (anything macOS can read; of a video, only its
 * sound). The sound is mixed to mono at 16 kHz and written as the call audio, a piece at a time, so
 * a long file is never held in memory. The microphone track is there with nothing in it. The title
 * is the file's name and the start is when the file was made (or last changed, when that isn't
 * known). `folder` is where its meeting is to be saved, as for a recording that's started.
 *
 * Refused, with nothing left behind: a file with no sound in it, one that can't be read, one longer
 * than `longest`, and one there isn't room for (worked out from its length before anything is
 * written). The file itself is only read. `progress` is told how far it has got, from 0 to 1.
 */
public func importRecording(_ file: URL, folder: String = "", recordings: URL = Paths.recordings,
                            longest: TimeInterval = longestImport, freeSpace: (URL) -> Int64? = freeSpace(at:), now: Date = Date(),
                            progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Recording {
    let fm = FileManager.default
    let name = file.lastPathComponent
    let unreadable = OatcakeError("Oatcake couldn’t read “\(name)”. It may be damaged, or not an audio or video file that macOS can play.")
    let silent = OatcakeError("“\(name)” has no sound in it, so there’s nothing to transcribe.")

    // The exact length, not an estimate from the file's size: the room it needs is worked out from it.
    let asset = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    let tracks: [AVAssetTrack], seconds: Double
    do {
        tracks = try await asset.loadTracks(withMediaType: .audio)
        seconds = try await asset.load(.duration).seconds
    } catch {
        throw unreadable
    }
    guard !tracks.isEmpty else { throw silent }
    guard seconds.isFinite, seconds > 0 else { throw unreadable }
    guard seconds <= longest else {
        throw OatcakeError("“\(name)” is longer than \(Int(longest / 3600)) hours, the most Oatcake imports as one meeting. Split it into shorter files and import each one.")
    }
    // With the same margin a recording stops at, for what processing and saving it write afterwards.
    let needed = Int64(seconds * Double(sampleRate)) * 2 + RecorderWatch.minimumFreeSpace
    if let free = freeSpace(recordings), free < needed {
        let room = ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)
        throw OatcakeError("There isn’t room on this Mac to import “\(name)”: it needs about \(room) free. Make some space, then import it again.")
    }

    let dir = recordings.appendingPathComponent(unfinishedImport + UUID().uuidString.prefix(8), isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    do {
        // Reading the file waits on AVFoundation a piece at a time, for as long as the file takes. That
        // wait is made on a thread of its own: on one of the few threads Swift's tasks share, a long
        // import would hold up whatever else was waiting for one (with as many imports as threads,
        // everything).
        let source = Unchecked((asset: asset, tracks: tracks))
        let bytes = try await onItsOwnThread {
            try writeCallAudio(of: source.value.asset, tracks: source.value.tracks, to: dir, name: name, seconds: seconds,
                               unreadable: unreadable, silent: silent, progress: progress)
        }

        // Analysis reads both tracks, and takes one that's missing for damage, not for silence.
        guard fm.createFile(atPath: dir.appendingPathComponent(RecorderFile.micTrack).path, contents: nil) else {
            throw OatcakeError("Oatcake couldn’t make a recording from “\(name)”.")
        }
        let dates = try? file.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        // To the millisecond, as times are written: what's returned is the recording as it reads back.
        func written(_ date: Date) -> Date { parseISO(isoString(date)) ?? date }
        let startedAt = written(dates?.creationDate ?? dates?.contentModificationDate ?? now)
        let endedAt = written(startedAt.addingTimeInterval(Double(bytes / 2) / Double(sampleRate)))
        // Both tracks start with the recording. No `interrupted`: nothing here is a guess.
        try writeAtomic(dir.appendingPathComponent(RecorderFile.meta),
                        try encodeJSON(RecorderMeta(startedAt: isoString(startedAt), endedAt: isoString(endedAt), micOffset: 0, systemOffset: 0)))
        let title = importedTitle(of: file)
        try writeAtomic(dir.appendingPathComponent("call.json"),
                        try encodeJSON(CallInfo(title: title, folder: folder, startedAt: isoString(startedAt), imported: true)))

        // Named for when it was imported, as a recording is for when it started: two imports of files
        // made at the same moment are still two recordings.
        var stamp = now
        func place() -> (id: String, dir: URL) {
            let id = isoString(stamp).replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: ".", with: "-")
            return (id, recordings.appendingPathComponent(id, isDirectory: true))
        }
        while fm.exists(place().dir) { stamp = stamp.addingTimeInterval(0.001) }
        let (id, final) = place()
        try fm.moveItem(at: dir, to: final)
        return Recording(id: id, dir: final, title: title, folder: folder, startedAt: startedAt, endedAt: endedAt, state: .recorded, imported: true)
    } catch {
        try? fm.removeItem(at: dir)
        throw error
    }
}

/// Something handed to another thread that the compiler can't see is safe to hand over: here, an
/// asset and its tracks that only that thread goes on to use.
private struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// Runs work that blocks (a read that waits) away from the threads Swift's tasks share.
private func onItsOwnThread<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async { continuation.resume(with: Result { try work() }) }
    }
}

/// Writes the sound of `tracks` into `dir` as the call audio: mono, 16 kHz, 16-bit, a piece at a
/// time. Returns how many bytes that came to. It blocks while it reads, so it isn't called from a task.
private func writeCallAudio(of asset: AVURLAsset, tracks: [AVAssetTrack], to dir: URL, name: String, seconds: Double,
                            unreadable: OatcakeError, silent: OatcakeError, progress: @Sendable (Double) -> Void) throws -> Int {
    let fm = FileManager.default
    // Every audio track in the file, mixed into one: some screen recordings keep the microphone
    // and the computer's sound apart.
    let reader: AVAssetReader
    let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
    ])
    output.alwaysCopiesSampleData = false
    do { reader = try AVAssetReader(asset: asset) } catch { throw unreadable }
    guard reader.canAdd(output) else { throw unreadable }
    reader.add(output)
    guard reader.startReading() else { throw unreadable }

    let track = dir.appendingPathComponent(RecorderFile.systemTrack)
    guard fm.createFile(atPath: track.path, contents: nil) else { throw OatcakeError("Oatcake couldn’t make a recording from “\(name)”.") }
    let handle = try FileHandle(forWritingTo: track)
    defer { try? handle.close() }
    let expected = seconds * Double(sampleRate) * 2
    var bytes = 0
    var said = 0.0
    progress(0)
    while let buffer = output.copyNextSampleBuffer() {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
        var data = Data(count: CMBlockBufferGetDataLength(block))
        let copied = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
        guard copied == kCMBlockBufferNoErr else { throw unreadable }
        // Most likely the disk filling after all: something else was writing to it meanwhile.
        do { try handle.write(contentsOf: data) } catch {
            throw OatcakeError("Oatcake couldn’t finish importing “\(name)”: \(error.localizedDescription)")
        }
        bytes += data.count
        // A file that goes on past the length it gives could fill the disk.
        guard Double(bytes) <= expected + Double(sampleRate) * 2 * 60 else { throw unreadable }
        // A hundred times at most, however many pieces the file comes in.
        let fraction = min(1, Double(bytes) / expected)
        if fraction - said >= 0.01 {
            said = fraction
            progress(fraction)
        }
    }
    // Stopped part-way (a damaged file): half a meeting isn't passed off as the whole of it.
    guard reader.status == .completed else { throw unreadable }
    guard bytes >= 2 else { throw silent }
    try handle.close()
    progress(1)
    return bytes
}

extension Recordings {
    /// Whether a folder in the recordings folder is an import that isn't whole yet.
    static func isUnfinishedImport(_ name: String) -> Bool { name.hasPrefix(unfinishedImport) }

    /// Clears away what's left of a file that was being imported when Oatcake quit. Run at launch,
    /// when no import can be under way.
    public static func clearUnfinishedImports(recordings: URL = Paths.recordings) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: recordings.path)) ?? [] where isUnfinishedImport(name) {
            try? FileManager.default.removeItem(at: recordings.appendingPathComponent(name, isDirectory: true))
        }
    }
}
