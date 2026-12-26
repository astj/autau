import CRenderKernel
import Foundation
import Testing
@testable import AutauCore

/// The largest difference between neighbouring samples, with silence before.
private func largestStep(_ samples: [Float]) -> Float {
    zip([0] + samples, samples).map { abs($0 - $1) }.max() ?? 0
}

private func upwardCrossings(_ samples: ArraySlice<Float>) -> Int {
    zip(samples, samples.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
}

private func render(_ kernel: RenderKernel, _ frames: Int, block: Int = 512, isPlaying: Bool = false, isOffline: Bool = false) -> [Float] {
    var output: [Float] = []
    while output.count < frames {
        var buffer = [Float](repeating: 0, count: min(block, frames - output.count))
        let beat = Double(output.count) / 22050
        buffer.withUnsafeMutableBufferPointer {
            kernel.process(ark_transport(is_playing: isPlaying, is_offline: isOffline, beat: beat, tempo: 120), into: $0)
        }
        output += buffer
    }
    return output
}

struct GuideToneTests {
    /// Above the steepest slope of the tone at 880 Hz, and far below a jump from or to its peak.
    private let bound: Float = 0.04

    @Test func soundsAtItsPitchWithoutASong() {
        let kernel = RenderKernel()
        kernel.setGuide(frequency: 440)
        let output = render(kernel, 44100)
        #expect(abs(upwardCrossings(output[...]) - 440) <= 1)
        let peak = output.map(abs).max()!
        #expect(peak > 0.12 && peak < 0.16)
        #expect(largestStep(output) < bound)
    }

    @Test func diesAwayWhenHeldAndEndsSoonAfterTheNoteOff() {
        let kernel = RenderKernel()
        #expect(render(kernel, 1000).allSatisfy { $0 == 0 })
        kernel.setGuide(frequency: 440)
        let held = render(kernel, 88200)
        #expect(held.suffix(4410).map(abs).max()! < 0.02)
        kernel.setGuide(frequency: 0)
        _ = render(kernel, 4410)
        #expect(render(kernel, 1000).allSatisfy { $0 == 0 })

        kernel.setGuide(frequency: 440)
        _ = render(kernel, 4410)
        kernel.setGuide(frequency: 0)
        let release = render(kernel, 4410)
        #expect(release.prefix(1000).contains { abs($0) > 0.05 })
        #expect(release.dropFirst(2700).allSatisfy { $0 == 0 })
        #expect(largestStep(held + release) < bound)
    }

    @Test(arguments: [1, 64, 700]) func changesDoNotClick(block: Int) {
        let kernel = RenderKernel()
        var output: [Float] = []
        // Start, another pitch, note off, the same pitch again during the release, and a restart between two blocks.
        for (frequencies, frames) in [([440.0], 2003), ([880], 2001), ([0], 701), ([880], 2000), ([0, 880], 2000), ([0], 4000)] {
            for frequency in frequencies { kernel.setGuide(frequency: frequency) }
            output += render(kernel, frames, block: block)
        }
        #expect(largestStep(output) < bound)
        #expect(output.last == 0)
    }

    @Test func theSameNoteAgainStartsAnew() {
        let kernel = RenderKernel()
        kernel.setGuide(frequency: 440)
        _ = render(kernel, 88200)
        // Still the same note.
        kernel.setGuide(frequency: 440)
        #expect(render(kernel, 2000).map(abs).max()! < 0.02)
        kernel.setGuide(frequency: 0)
        kernel.setGuide(frequency: 440)
        #expect(render(kernel, 2000).map(abs).max()! > 0.1)
    }

    @Test func notInABounce() {
        let kernel = RenderKernel()
        kernel.setGuide(frequency: 440)
        _ = render(kernel, 1000)
        #expect(render(kernel, 1000, isOffline: true).allSatisfy { $0 == 0 })
        #expect(render(kernel, 1000).allSatisfy { $0 == 0 })
    }

    @Test func addsToTheSongAndChangesNothingWithout() {
        func song(guide: [Double]) -> [Float] {
            let kernel = RenderKernel()
            let samples = (0..<20000).map { Float($0 % 100) / 200 }
            kernel.publish([(0, Clip(samples))], timeAxis: TimeAxis(tempos: [.init(position: 0, bpm: 120)]), sampleRate: 44100, startBeat: 0)
            for frequency in guide { kernel.setGuide(frequency: frequency) }
            return render(kernel, 10000, isPlaying: true)
        }
        let plain = song(guide: [])
        #expect(song(guide: [440, 0]).map(\.bitPattern) == plain.map(\.bitPattern))
        let alone = RenderKernel()
        alone.setGuide(frequency: 440)
        let tone = render(alone, 10000)
        let mixed = song(guide: [440])
        #expect(zip(mixed, zip(plain, tone)).allSatisfy { abs($0 - ($1.0 + $1.1)) < 1e-6 })
    }
}

/// A host at 1 kHz: 500 samples to a beat at 120 BPM.
private final class Transport {
    let kernel = RenderKernel()
    var host = ark_host()
    var isPlaying = true
    private let tempos: UnsafeMutableBufferPointer<ark_tempo>

    init(seconds: Double = 0, end: Double = .infinity, loopStart: Double = -1, tempos: [ark_tempo] = [ark_tempo(tick: 0, seconds: 0, seconds_per_tick: 0.5 / 480)]) {
        self.tempos = .allocate(capacity: tempos.count)
        _ = self.tempos.initialize(from: tempos)
        #expect(ark_host_play(&host, 1000, seconds, end, loopStart, 0, self.tempos.baseAddress, Int32(tempos.count)))
    }

    deinit { tempos.deallocate() }

    func play(_ frames: Int, block: Int, hasClicks: Bool = false) -> [Float] {
        var output: [Float] = []
        while output.count < frames {
            var buffer = [Float](repeating: 0, count: min(block, frames - output.count))
            buffer.withUnsafeMutableBufferPointer {
                isPlaying = ark_host_process(&host, kernel.pointer, isPlaying, hasClicks, $0.baseAddress, Int32($0.count))
            }
            output += buffer
        }
        return output
    }

    /// Samples that say where they are.
    func publishRamp() {
        kernel.publish([(0, Clip((0..<10000).map { Float($0) }))], timeAxis: TimeAxis(tempos: [.init(position: 0, bpm: 120)]), sampleRate: 1000, startBeat: 0)
    }
}

struct HostTests {
    @Test(arguments: [1, 7, 64, 1000]) func stopsAtTheEnd(block: Int) {
        let transport = Transport(end: 0.3)
        transport.publishRamp()
        let output = transport.play(400, block: block)
        #expect(!transport.isPlaying)
        #expect(transport.host.position == 300)
        #expect(output[299] == 299)
        // From the next sample on the kernel fades out, over 6 samples.
        #expect(output[303] < 303)
        #expect(output.dropFirst(307).allSatisfy { $0 == 0 })
        // The kernel says where the host is from the next block on.
        _ = transport.play(10, block: 10)
        #expect(abs(transport.kernel.status.seconds - 0.3) < 1e-9)
    }

    @Test(arguments: [1, 7, 64, 1000]) func loops(block: Int) {
        let transport = Transport(end: 0.3, loopStart: 0.1)
        transport.publishRamp()
        let output = transport.play(700, block: block)
        #expect(transport.isPlaying)
        #expect(output[299] == 299)
        // The fade from 300 on to 100 on begins at the sample of the end.
        #expect(output[300] == 300)
        #expect(output[310] == 110)
        #expect(output[499] == 299)
        #expect(output[699] == 299)
    }

    @Test func startingPastTheEndOfALoopBeginsAtItsStart() {
        let transport = Transport(seconds: 1, end: 0.3, loopStart: 0.1)
        _ = transport.play(10, block: 10)
        #expect(transport.host.position == 110)
    }

    @Test func aLoopTooShortStops() {
        for loopStart in [0.26, 0.3, 0.4] {
            let transport = Transport(end: 0.3, loopStart: loopStart)
            _ = transport.play(500, block: 64)
            #expect(!transport.isPlaying)
        }
    }

    @Test func refusesWhatCannotBePlayed() {
        var host = ark_host()
        var tempo = ark_tempo(tick: 0, seconds: 0, seconds_per_tick: 0)
        #expect(!ark_host_play(&host, 1000, 0, .infinity, -1, 0, &tempo, 1))
        tempo.seconds_per_tick = 0.001
        #expect(!ark_host_play(&host, 1000, .nan, .infinity, -1, 0, &tempo, 1))
        #expect(!ark_host_play(&host, 1000, 0, .infinity, -1, 0, &tempo, 0))
    }

    /// Where clicks start: they are silent in their first sample and sound from the next.
    private func starts(_ output: [Float]) -> [Int] {
        var starts: [Int] = []
        for i in output.indices.dropLast() where output[i] == 0 && output[i + 1] != 0 && i >= (starts.last ?? -100) + 40 {
            starts.append(i)
        }
        return starts
    }

    @Test(arguments: [1, 7, 500, 4096]) func clicksFollowTheTempo(block: Int) {
        // 120 BPM for 2 beats, then 60.
        let transport = Transport(seconds: -0.2, tempos: [ark_tempo(tick: 0, seconds: 0, seconds_per_tick: 0.5 / 480),
                                                          ark_tempo(tick: 960, seconds: 1, seconds_per_tick: 1.0 / 480)])
        let output = transport.play(5000, block: block, hasClicks: true)
        #expect(starts(output) == [200, 700, 1200, 2200, 3200, 4200])
        #expect(largestStep(output) <= 1.9 * 0.3 * 2 * .pi * 0.5)
        #expect(output.map(abs).max()! <= 0.3)
    }

    @Test func clicksAreShortAndAccentedOnEachBar() {
        var click = ark_click()
        for isAccented in [false, true] {
            var output = [Float](repeating: 0, count: 3000)
            ark_click_start(&click, isAccented)
            output.withUnsafeMutableBufferPointer { ark_click_add(&click, 44100, $0.baseAddress, Int32($0.count)) }
            #expect(largestStep(output) < 0.07)
            #expect(output.dropFirst(1324).allSatisfy { $0 == 0 })
            #expect(output.map(abs).max()! > 0.2 && output.map(abs).max()! <= 0.3)
            #expect(abs(upwardCrossings(output[0..<1100]) - (isAccented ? 37 : 25)) <= 1)
        }
    }

    @Test func clicksRingOutAndOnlySoundWhilePlaying() {
        let transport = Transport(end: 0.51)
        let output = transport.play(600, block: 64, hasClicks: true)
        #expect(!transport.isPlaying)
        #expect(output[505] != 0)
        #expect(output.dropFirst(531).allSatisfy { $0 == 0 })
        #expect(transport.play(2000, block: 64, hasClicks: true).allSatisfy { $0 == 0 })
    }
}
