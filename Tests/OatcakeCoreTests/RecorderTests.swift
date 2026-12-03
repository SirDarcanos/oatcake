import Foundation
@testable import OatcakeCore
import Testing

/// The recorder's decisions (RecorderContract), without its audio devices.
@Suite struct RecorderTests {
    /// A track's file, in memory.
    private final class Memory: TrackOutput {
        var data = Data()
        var closed = false
        var full = false
        func write(_ more: Data) throws {
            if full { throw CocoaError(.fileWriteOutOfSpace) }
            data.append(more)
        }
        func close() { closed = true }
        var samples: [Int16] { data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) } }
    }

    private func append(_ track: TrackWriter, _ samples: [Int16], at time: Date) {
        samples.withUnsafeBufferPointer { track.append($0, at: time) }
    }

    /// The time a source change took is filled with silence, so the track stays lined up with the
    /// clock (and the other track); without a change, buffers follow one another as they come.
    @Test func trackGapsArePadded() throws {
        let file = Memory()
        let track = TrackWriter(output: file)
        let start = Date(timeIntervalSince1970: 1_000)
        let second = [Int16](repeating: 100, count: 16_000)
        append(track, second, at: start)
        #expect(track.firstBufferAt == start && track.elapsed == 1)
        // A late buffer with no change of source is written straight after: a moment's jitter isn't a gap.
        append(track, [Int16](repeating: 200, count: 1_600), at: start.addingTimeInterval(1.5))
        #expect(file.samples.count == 17_600)

        // The microphone changed (or the call audio stalled and was started again) and five seconds went by.
        track.markGap()
        append(track, [Int16](repeating: 300, count: 1_600), at: start.addingTimeInterval(6))
        // Its first buffer ends six seconds after the first one did: 96,000 samples in, silence before it.
        #expect(file.samples.count == 96_000 && track.elapsed == 6)
        #expect(file.samples[17_600..<94_400].allSatisfy { $0 == 0 } && file.samples[94_400...].allSatisfy { $0 == 300 })
        #expect(track.lastBufferAt == start.addingTimeInterval(6))
        // The gap is filled once.
        append(track, [Int16](repeating: 400, count: 1_600), at: start.addingTimeInterval(9))
        #expect(file.samples.count == 97_600)

        // The loudest sample since the last look, from 0 to 1; Int16.min doesn't overflow.
        append(track, [0, Int16.min, 5], at: start.addingTimeInterval(9.1))
        #expect(track.takePeak() == 1 && track.takePeak() == 0)
    }

    /// A track that can't be written stops taking buffers and says why; one that's closed drops what's still on its way.
    @Test func trackFailsAndCloses() {
        let file = Memory()
        let track = TrackWriter(output: file)
        let now = Date()
        append(track, [1, 2, 3], at: now)
        file.full = true
        append(track, [4, 5, 6], at: now)
        #expect(track.failure != nil && file.samples == [1, 2, 3])
        file.full = false
        append(track, [7], at: now)
        #expect(file.samples == [1, 2, 3])

        let other = Memory()
        let closing = TrackWriter(output: other)
        closing.close()
        append(closing, [1, 2], at: now)
        #expect(other.closed && other.data.isEmpty && closing.failure == nil)
    }

    /// While the recording is paused a track throws away what arrives, and the pause takes no time in
    /// it: what's heard after Resume follows straight on, and gaps are still filled by the right amount.
    @Test func pausedAudioIsLeftOut() {
        let file = Memory()
        let track = TrackWriter(output: file)
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        func second(_ value: Int16) -> [Int16] { [Int16](repeating: value, count: 16_000) }
        append(track, second(1), at: at(1))
        append(track, second(2), at: at(2))
        #expect(track.takePeak() > 0 && track.pauses.isEmpty)

        track.pause(at: at(2.5))
        append(track, second(9), at: at(3))
        append(track, second(9), at: at(60))
        // Nothing of it is kept, not even how loud it was; it still shows that the capture is alive.
        #expect(file.samples.count == 32_000 && track.takePeak() == 0 && track.lastBufferAt == at(60))
        // Where it was paused: two seconds into the track. Pausing again while paused changes nothing.
        track.pause(at: at(61))
        #expect(track.pauses == [2])

        // A minute later it carries on. The first buffer to arrive ends half a second after Resume, so
        // its first half was heard while paused: only the second half is kept, straight after the
        // track's first two seconds. The buffer after it is kept whole.
        track.resume(at: at(62.5))
        track.resume(at: at(62.7))
        append(track, [Int16](repeating: 9, count: 8_000) + [Int16](repeating: 3, count: 8_000), at: at(63))
        append(track, second(4), at: at(64))
        #expect(file.samples.count == 56_000 && track.elapsed == 3.5)
        #expect(file.samples[32_000..<40_000].allSatisfy { $0 == 3 } && file.samples[40_000...].allSatisfy { $0 == 4 } && !file.samples.contains(9))
        // Where the track starts is told by the recording's clock, which a pause after it doesn't move.
        #expect(track.firstBufferAt == at(1))

        // A change of microphone after the pause: the silence is what the recording's clock says went
        // by (the track ends nine seconds after its first buffer did), without the minute it was paused.
        track.markGap()
        append(track, second(5), at: at(70))
        #expect(file.samples.count == 144_000 && file.samples[56_000..<128_000].allSatisfy { $0 == 0 })

        // Paused again a second after its last audio, and slow to come back after Resume (two seconds
        // before its next second of audio starts): the three seconds it missed while recording are
        // silence, the nine it was paused for are nothing.
        track.pause(at: at(71))
        track.resume(at: at(80))
        // One that arrives at the moment of resuming is all from the pause, and none of it is kept.
        append(track, second(9), at: at(80))
        append(track, second(6), at: at(83))
        #expect(track.pauses == [2, 9])
        #expect(file.samples.count == 208_000 && file.samples[144_000..<192_000].allSatisfy { $0 == 0 } && file.samples[192_000...].allSatisfy { $0 == 6 })
    }

    /// Both tracks are paused and resumed at the same moments, so they stay lined up: also when one
    /// only gets its first audio after the pause, and when the recording is paused before any at all.
    @Test func tracksStayLinedUpAcrossAPause() {
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        let half = [Int16](repeating: 7, count: 8_000)
        /// Where a track has got to in the call: where it starts, as meta.json will say, and what's in it.
        func reached(_ track: TrackWriter) -> Double? { track.firstBufferAt.map { $0.timeIntervalSince(start) + track.elapsed } }

        let system = TrackWriter(output: Memory()), mic = TrackWriter(output: Memory())
        append(system, half, at: at(0.5))
        append(system, half, at: at(1))
        // Paused for half a minute before the microphone (a headset that's slow to start) has given anything.
        for track in [system, mic] { track.pause(at: at(1)) }
        append(system, half, at: at(1.5))
        for track in [system, mic] { track.resume(at: at(31)) }
        append(system, half, at: at(31.5))
        append(mic, half, at: at(31.5))
        // The microphone starts a second and a half into the recording, not thirty-one and a half.
        #expect(mic.firstBufferAt == at(1.5) && mic.pauses.isEmpty && system.pauses == [1])
        #expect(reached(mic) == 2 && reached(system) == 2)

        // Paused from the very start to the end: nothing in the track, no start, and nothing to keep apart.
        let never = Memory()
        let unheard = TrackWriter(output: never)
        unheard.pause(at: at(0))
        append(unheard, half, at: at(5))
        unheard.close()
        #expect(never.data.isEmpty && unheard.firstBufferAt == nil && unheard.pauses.isEmpty && unheard.elapsed == 0)
    }

    /// The recording's times start with the first audio on either track, however long the recorder
    /// waited for it (on macOS's permission questions): the other track's offset is only how much
    /// later it started, and the clock reads 0 until then.
    @Test func timesStartWithTheFirstAudio() {
        let launched = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { launched.addingTimeInterval(s) }
        let half = [Int16](repeating: 7, count: 8_000)
        var clock = RecordingClock()

        // Launched, and waiting on the permission question for 81 minutes: no start yet, and no time recorded.
        let system = TrackWriter(output: Memory()), mic = TrackWriter(output: Memory())
        let waiting = RecordingStart(mic: mic, system: system)
        #expect(waiting.startedAt == nil && waiting.micOffset == nil && waiting.systemOffset == nil)
        #expect(waiting.elapsed(by: clock, at: at(4_860)) == 0)

        // The call audio arrives first: it starts at 0, and the clock with it.
        append(system, half, at: at(4_894))
        let callOnly = RecordingStart(mic: mic, system: system)
        #expect(callOnly.startedAt == at(4_894) && callOnly.systemOffset == 0 && callOnly.micOffset == nil)
        #expect(callOnly.elapsed(by: clock, at: at(4_894.5)) == 0.5)
        // The microphone a quarter of a second later: that's all that's kept between them.
        append(mic, half, at: at(4_894.25))
        let both = RecordingStart(mic: mic, system: system)
        #expect(both.startedAt == at(4_894) && both.systemOffset == 0 && both.micOffset == 0.25)
        #expect(both.elapsed(by: clock, at: at(4_920)) == 26)
        // A pause after that takes no time on the clock, as before.
        clock.pause(at: at(4_920))
        clock.resume(at: at(4_980))
        #expect(both.elapsed(by: clock, at: at(4_990)) == 36)

        // The microphone first, and the call audio after a pause that came before it had any: its
        // offset is by the recording's clock, which doesn't count the pause, as its track doesn't.
        var later = RecordingClock()
        let call = TrackWriter(output: Memory()), you = TrackWriter(output: Memory())
        append(you, half, at: at(10))
        for track in [call, you] { track.pause(at: at(11)) }
        later.pause(at: at(11))
        for track in [call, you] { track.resume(at: at(71)) }
        later.resume(at: at(71))
        append(call, half, at: at(72))
        let paused = RecordingStart(mic: you, system: call)
        #expect(paused.startedAt == at(10) && paused.micOffset == 0 && paused.systemOffset == 2)
        #expect(paused.elapsed(by: later, at: at(80)) == 10)

        // Paused before either track had any audio: the start is when it arrived by the Mac's clock,
        // and the clock counts from there, without the pause.
        var first = RecordingClock()
        let quiet = TrackWriter(output: Memory()), still = TrackWriter(output: Memory())
        for track in [quiet, still] { track.pause(at: at(5)) }
        first.pause(at: at(5))
        for track in [quiet, still] { track.resume(at: at(65)) }
        first.resume(at: at(65))
        append(quiet, half, at: at(66))
        let afterPause = RecordingStart(mic: still, system: quiet)
        #expect(afterPause.startedAt == at(66) && afterPause.systemOffset == 0 && afterPause.micOffset == nil)
        #expect(afterPause.elapsed(by: first, at: at(70)) == 4)
    }

    /// The recording's clock stands still while it's paused, and never runs backwards.
    @Test func recordingClockStopsWhilePaused() {
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        var clock = RecordingClock()
        #expect(!clock.isPaused && clock.elapsed(since: start, at: at(10)) == 10)
        clock.pause(at: at(10))
        clock.pause(at: at(15))
        #expect(clock.isPaused && clock.elapsed(since: start, at: at(300)) == 10 && clock.time(at(300)) == at(10))
        clock.resume(at: at(310))
        clock.resume(at: at(320))
        #expect(!clock.isPaused && clock.elapsed(since: start, at: at(330)) == 30)
        // Paused the moment it starts, and stopped while still paused: no time at all, not less than none.
        var whole = RecordingClock()
        whole.pause(at: start)
        #expect(whole.elapsed(since: start, at: at(600)) == 0)
        // The Mac's clock put back during a pause: the pause counts for nothing, not for less.
        var putBack = RecordingClock()
        putBack.pause(at: at(10))
        putBack.resume(at: at(5))
        #expect(putBack.elapsed(since: start, at: at(20)) == 20 && putBack.elapsed(since: start, at: start.addingTimeInterval(-5)) == 0)
    }

    /// A capture is started again when it isn't running, when its device or format has changed, and
    /// when two seconds go by without audio (three are allowed after it starts).
    @Test func capturesAreRestarted() {
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        #expect(CaptureCheck.needsRestart(running: false, changed: false, startedAt: start, lastBuffer: nil, now: at(0)))
        #expect(CaptureCheck.needsRestart(running: true, changed: true, startedAt: start, lastBuffer: at(1), now: at(1)))
        // No audio yet: a slow device gets three seconds, and two more.
        #expect(!CaptureCheck.needsRestart(running: true, changed: false, startedAt: start, lastBuffer: nil, now: at(4.5)))
        #expect(CaptureCheck.needsRestart(running: true, changed: false, startedAt: start, lastBuffer: nil, now: at(5.5)))
        // Audio arriving keeps it going; audio that stops for more than two seconds (the lid closed) restarts it.
        #expect(!CaptureCheck.needsRestart(running: true, changed: false, startedAt: start, lastBuffer: at(60), now: at(61.9)))
        #expect(CaptureCheck.needsRestart(running: true, changed: false, startedAt: start, lastBuffer: at(60), now: at(360)))
    }

    /// The recording stops by itself when its folder goes, when a track can't be written, before the
    /// disk is full, and after Oatcake has been gone for ten minutes.
    @Test func recorderStopsByItself() {
        let start = Date(timeIntervalSince1970: 1_000)
        func seen(folder: Bool = true, failure: String? = nil, owner: Bool = true, free: Int64? = 50_000_000_000) -> RecorderSurroundings {
            RecorderSurroundings(folderExists: folder, writeFailure: failure, ownerIsRunning: owner, freeSpace: free)
        }
        var watch = RecorderWatch()
        #expect(watch.look(at: seen(), now: start) == .carryOn)
        // No way of telling the free space isn't a reason to stop.
        #expect(watch.look(at: seen(free: nil), now: start) == .carryOn)
        #expect(watch.look(at: seen(free: RecorderWatch.minimumFreeSpace - 1), now: start) == .finish(.diskAlmostFull))
        #expect(watch.look(at: seen(failure: "The disk is full."), now: start) == .finish(.cantWrite("The disk is full.")))
        // Cancelled or discarded: whatever else is true, there's nothing to finish.
        #expect(watch.look(at: seen(folder: false, failure: "The disk is full.", owner: false), now: start) == .abandon)

        // Oatcake goes: ten minutes' grace, which starts again if it comes back.
        #expect(watch.look(at: seen(owner: false), now: start) == .carryOn)
        #expect(watch.look(at: seen(owner: false), now: start.addingTimeInterval(599)) == .carryOn)
        #expect(watch.look(at: seen(owner: true), now: start.addingTimeInterval(599.5)) == .carryOn)
        #expect(watch.look(at: seen(owner: false), now: start.addingTimeInterval(600)) == .carryOn)
        #expect(watch.look(at: seen(owner: false), now: start.addingTimeInterval(1_199)) == .carryOn)
        #expect(watch.look(at: seen(owner: false), now: start.addingTimeInterval(1_200)) == .finish(.oatcakeGone))
    }
}
