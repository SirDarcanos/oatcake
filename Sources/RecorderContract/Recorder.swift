// The recorder's decisions, kept apart from its audio devices so they can be tested: how a track is
// written and kept lined up with the other, where the recording's times start, when a capture is
// started again, and when the recording stops by itself. The recorder (Sources/OatcakeRecorder) is
// top-level code in an app of its own, which tests can't reach.

import Foundation

/// The programs' names, as their paths end: a process ID is only believed when it's one of these.
public enum ProgramName {
    public static let app = "Oatcake"
    public static let recorder = "oatcake-recorder"
}

/// Whether a process ID is a running copy of the program whose path ends with `name`: a pid file
/// outlives its process when that crashes, and macOS gives process IDs out again.
public func isRunning(_ pid: pid_t, program name: String) -> Bool {
    guard pid > 1 else { return false }
    var path = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
    return path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }.hasSuffix("/" + name)
}

// MARK: - Pausing

/**
 * The recording's own clock, which stands still while the recording is paused. Times in a recording
 * (where each track starts, how long it has run, where a gap is filled) are told by it, so a pause
 * takes no time in either track: what's said after it follows straight on from what was said before.
 */
public struct RecordingClock: Sendable {
    private var pausedFor: TimeInterval = 0
    private var pausedSince: Date?

    public init() {}

    public var isPaused: Bool { pausedSince != nil }

    public mutating func pause(at now: Date) {
        if pausedSince == nil { pausedSince = now }
    }

    public mutating func resume(at now: Date) {
        guard let since = pausedSince else { return }
        // Never less than nothing: the Mac's clock can be put back while a recording is paused.
        pausedFor += max(0, now.timeIntervalSince(since))
        pausedSince = nil
    }

    /// A moment by this clock: with the time spent paused before it taken off. While paused, it's the
    /// moment of pausing.
    public func time(_ now: Date) -> Date {
        (pausedSince.map { min($0, now) } ?? now).addingTimeInterval(-pausedFor)
    }

    /// Seconds recorded from `start` to `now`, without the time spent paused.
    public func elapsed(since start: Date, at now: Date) -> Double {
        max(0, time(now).timeIntervalSince(start))
    }
}

// MARK: - Tracks

/// Where a track's samples go: its file in the recorder, memory in a test.
public protocol TrackOutput: AnyObject {
    func write(_ data: Data) throws
    func close()
}

/**
 * One track, once its audio is 16 kHz mono PCM16. It's lined up with the other track by when its
 * first buffer arrived; after its source changes (another microphone, the call audio started again
 * after a stall) the time that took is filled with silence, so the two stay lined up. While the
 * recording is paused its buffers are thrown away, and the pause takes no time in the track: both
 * tracks are paused and resumed at the same moments, so they stay lined up across it too. Buffers
 * arrive on the audio device's thread; everything else is asked from the main one.
 */
public final class TrackWriter: @unchecked Sendable {
    private let output: TrackOutput
    private let lock = NSLock()
    private var samplesWritten = 0
    private var _firstBufferAt: Date?
    private var _firstArrivedAt: Date?
    private var _lastBufferAt: Date?
    private var gapPending = false
    private var peak: Float = 0
    private var closed = false
    private var _failure: String?
    private var clock = RecordingClock()
    private var _pauses: [Int] = []
    /// When the recording was last resumed, until the first buffer that ends after it has been taken.
    private var resumedAt: Date?

    public init(output: TrackOutput) { self.output = output }

    /// `now` is when the buffer arrived, which is when its last sample was heard.
    public func append(_ whole: UnsafeBufferPointer<Int16>, at now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        // A buffer that was already on its way when the recording finished, or after the disk filled.
        guard !closed, _failure == nil else { return }
        // Paused: nothing of it is kept, not its samples and not how loud it was. It only shows that
        // the capture is still alive, so that isn't started again for want of audio.
        guard !clock.isPaused else {
            _lastBufferAt = now
            return
        }
        // The first buffer after Resume was partly heard while paused: its last sample is from `now`,
        // so whatever of it is older than the moment of resuming is left out, like the rest of the pause.
        var samples = whole
        if let resumed = resumedAt {
            let since = Int((now.timeIntervalSince(resumed) * Double(recorderSampleRate)).rounded(.down))
            let early = min(whole.count, max(0, whole.count - since))
            guard early < whole.count else {
                _lastBufferAt = now
                return
            }
            samples = UnsafeBufferPointer(rebasing: whole[early...])
            resumedAt = nil
        }
        let count = samples.count
        var bufferPeak: Int16 = 0
        for v in samples {
            let level = v == Int16.min ? Int16.max : abs(v)
            if level > bufferPeak { bufferPeak = level }
        }
        let heard = clock.time(now)
        do {
            if let first = _firstBufferAt {
                let expected = Int(heard.timeIntervalSince(first) * Double(recorderSampleRate)) - count
                if gapPending, expected > samplesWritten {
                    try output.write(Data(count: (expected - samplesWritten) * 2))
                    samplesWritten = expected
                }
            } else {
                _firstBufferAt = heard
                _firstArrivedAt = now
            }
            gapPending = false
            _lastBufferAt = now
            try output.write(Data(buffer: samples))
            samplesWritten += count
            peak = max(peak, Float(bufferPeak) / Float(Int16.max))
        } catch {
            // Most likely a full disk. The recorder's next look sees this and finishes with what's there.
            _failure = error.localizedDescription
        }
    }

    /// Why this track could no longer be written, once it couldn't.
    public var failure: String? { lock.withLock { _failure } }
    /// When the first buffer that was kept arrived, by the recording's clock: time spent paused
    /// before it isn't counted.
    public var firstBufferAt: Date? { lock.withLock { _firstBufferAt } }
    /// When that buffer arrived by the Mac's clock: later than firstBufferAt by any time spent paused before it.
    public var firstArrivedAt: Date? { lock.withLock { _firstArrivedAt } }
    /// When the last buffer arrived, kept or not, by the Mac's clock.
    public var lastBufferAt: Date? { lock.withLock { _lastBufferAt } }
    /// Seconds of audio written so far.
    public var elapsed: Double { lock.withLock { Double(samplesWritten) / Double(recorderSampleRate) } }

    /// The source is changing: pad with silence before the next buffer.
    public func markGap() { lock.withLock { gapPending = true } }

    /// The recording is paused: buffers are thrown away until `resume`. Both tracks are given the
    /// same `now`, so the same stretch of time is left out of each.
    public func pause(at now: Date = Date()) {
        lock.withLock {
            guard !clock.isPaused else { return }
            clock.pause(at: now)
            resumedAt = nil
            // Not at the very start, where there's nothing before it to keep apart, nor twice in one place.
            if samplesWritten > 0, _pauses.last != samplesWritten { _pauses.append(samplesWritten) }
        }
    }

    /// The recording carries on. The track is lined up afresh by the recording's clock, as after a
    /// change of source: if its audio is slow to come back, that time is filled with silence.
    public func resume(at now: Date = Date()) {
        lock.withLock {
            guard clock.isPaused else { return }
            clock.resume(at: now)
            resumedAt = now
            gapPending = true
        }
    }

    /// Seconds into the track at which the recording was paused, earliest first.
    public var pauses: [Double] { lock.withLock { _pauses.map { Double($0) / Double(recorderSampleRate) } } }

    /// Peak level (0–1) since the last call.
    public func takePeak() -> Float {
        lock.withLock {
            defer { peak = 0 }
            return peak
        }
    }

    /// Nothing more is written: a buffer still on its way is dropped.
    public func close() {
        lock.withLock {
            closed = true
            output.close()
        }
    }
}

/**
 * Where a recording's times count from: the first audio to arrive on either track. The recorder can
 * wait a long while after it's launched before any does (on macOS's permission questions, the first
 * time), and that wait isn't part of the call: counted, it would start the call's clock that far on,
 * stamp every line of the transcript that late and open the saved audio with that much silence. So a
 * track's offset is only how much later than the other track it started, and one of them is 0.
 */
public struct RecordingStart: Equatable, Sendable {
    /// Seconds from the start to each track's first sample, once it has one.
    public let micOffset: Double?
    public let systemOffset: Double?
    /// When the first audio arrived, by the Mac's clock (meta.json's startedAt); nil until some has.
    public let startedAt: Date?
    /// The same moment by the recording's clock, which the tracks are lined up by and the elapsed time counts from.
    private let zero: Date?

    /// Where the two tracks have got to now.
    public init(mic: TrackWriter, system: TrackWriter) {
        // firstArrivedAt is set with firstBufferAt and never changes after, so it's there whenever that is.
        let firsts = [mic, system].map { track in track.firstBufferAt.flatMap { heard in track.firstArrivedAt.map { (heard: heard, arrived: $0) } } }
        let earliest = firsts.compactMap { $0 }.min { $0.heard < $1.heard }
        zero = earliest?.heard
        startedAt = earliest?.arrived
        let offsets = firsts.map { first in first.flatMap { f in earliest.map { f.heard.timeIntervalSince($0.heard) } } }
        micOffset = offsets[0]
        systemOffset = offsets[1]
    }

    /// Seconds recorded so far, by the recording's clock: none until the first audio has arrived.
    public func elapsed(by clock: RecordingClock, at now: Date) -> Double {
        zero.map { clock.elapsed(since: $0, at: now) } ?? 0
    }
}

/// When a capture is started again. The recorder looks once a second at each of its two.
public enum CaptureCheck {
    /// One that isn't running, whose device or format has changed, or that has had no audio for two
    /// seconds is started again. Three seconds are allowed after it starts: some devices, Bluetooth
    /// especially, take a moment to deliver their first audio.
    public static func needsRestart(running: Bool, changed: Bool, startedAt: Date, lastBuffer: Date?, now: Date) -> Bool {
        guard running else { return true }
        let lastSign = max(startedAt.addingTimeInterval(3), lastBuffer ?? .distantPast)
        return changed || now.timeIntervalSince(lastSign) > 2
    }
}

// MARK: - Stopping by itself

/// What the recorder sees in its once-a-second look around.
public struct RecorderSurroundings: Sendable {
    /// The recording's folder is still there: Oatcake makes it, and deletes it to cancel or discard.
    public var folderExists: Bool
    /// Why a track could no longer be written, once one couldn't.
    public var writeFailure: String?
    /// The Oatcake that owns the recording is running. True when there's no saying.
    public var ownerIsRunning: Bool
    /// Bytes free on the recording's disk; nil when that can't be told.
    public var freeSpace: Int64?

    public init(folderExists: Bool, writeFailure: String? = nil, ownerIsRunning: Bool, freeSpace: Int64?) {
        self.folderExists = folderExists
        self.writeFailure = writeFailure
        self.ownerIsRunning = ownerIsRunning
        self.freeSpace = freeSpace
    }
}

/**
 * Whether the recording goes on. It stops by itself when its folder is deleted, when a track can't
 * be written, before the disk is full (so there's still room for meta.json, and for what Oatcake
 * writes next), and when Oatcake has been gone for ten minutes (it may have crashed, to be opened
 * again in a moment; quitting stops the recorder itself).
 */
public struct RecorderWatch: Sendable {
    public enum Verdict: Equatable, Sendable {
        case carryOn
        /// The folder has gone: nothing is left to record into or to finish.
        case abandon
        case finish(Reason)
    }

    /// Why the recording stopped by itself.
    public enum Reason: Equatable, Sendable {
        case cantWrite(String)
        case diskAlmostFull
        case oatcakeGone
    }

    /// A recording stops with this much still free: room for meta.json and for what processing and
    /// saving the call write (its transcript, clips and analysis are small next to the tracks, which
    /// take about 230 MB an hour).
    public static let minimumFreeSpace: Int64 = 100_000_000
    private var ownerGoneSince: Date?

    public init() {}

    public mutating func look(at surroundings: RecorderSurroundings, now: Date = Date()) -> Verdict {
        guard surroundings.folderExists else { return .abandon }
        if let failure = surroundings.writeFailure { return .finish(.cantWrite(failure)) }
        if let free = surroundings.freeSpace, free < Self.minimumFreeSpace { return .finish(.diskAlmostFull) }
        guard !surroundings.ownerIsRunning else {
            ownerGoneSince = nil
            return .carryOn
        }
        let since = ownerGoneSince ?? now
        ownerGoneSince = since
        return now.timeIntervalSince(since) >= recorderOwnerGrace ? .finish(.oatcakeGone) : .carryOn
    }
}
