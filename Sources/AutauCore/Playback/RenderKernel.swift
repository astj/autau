import CRenderKernel
import Foundation

/// Finished audio at the sample rate of the host, at an address the audio thread can use.
final class Clip: @unchecked Sendable {
    let samples: UnsafeMutableBufferPointer<Float>

    init(_ samples: [Float]) {
        self.samples = .allocate(capacity: samples.count)
        _ = self.samples.initialize(from: samples)
    }

    deinit { samples.deallocate() }
}

/// Owns what the audio thread plays from. An audio unit's render block calls `ark_process` with `pointer`.
public final class RenderKernel: @unchecked Sendable {
    /// Valid as long as this object.
    public let pointer: OpaquePointer = ark_create()
    /// Held for handing over and taking back snapshots; the audio thread never waits for it.
    private let lock = NSLock()

    public init() {}

    deinit {
        while let snapshot = ark_take_last(pointer) {
            Self.release(snapshot)
        }
        ark_destroy(pointer)
    }

    public var status: ark_status { ark_get_status(pointer) }

    /// Sounds a tone at `frequency` hertz over the song until called with 0, for hearing a note while editing it.
    public func setGuide(frequency: Double) { ark_set_guide(pointer, frequency) }

    /// For the audio thread, and for tests. Audio units call `ark_process` themselves.
    public func process(_ transport: ark_transport, into output: UnsafeMutableBufferPointer<Float>) {
        withUnsafePointer(to: transport) { ark_process(pointer, $0, output.baseAddress!, Int32(output.count)) }
    }

    /// Makes `clips` what is played from the next block on. `start` is in samples from the start of the song.
    func publish(_ clips: [(start: Int, clip: Clip)], timeAxis: TimeAxis, sampleRate: Double, startBeat: Double) {
        let sorted = clips.sorted { $0.start < $1.start }
        let entries = sorted.map { ark_clip(samples: $0.clip.samples.baseAddress, count: Int64($0.clip.samples.count), start: Int64($0.start)) }
        let tempos = timeAxis.tempoStarts.map { ark_tempo(tick: Double($0.tick), seconds: $0.ms / 1000, seconds_per_tick: $0.msPerTick / 1000) }
        // The snapshot keeps the clips alive.
        let owner = Unmanaged.passRetained(ClipList(clips: sorted.map(\.clip)))
        let snapshot = ark_snapshot_create(entries, Int32(entries.count), tempos, Int32(tempos.count), sampleRate, startBeat, owner.toOpaque())
        lock.withLock {
            if let unused = ark_publish(pointer, snapshot) {
                Self.release(unused)
            }
            releaseRetired()
        }
    }

    /// Frees what the audio thread is done with. Publishing does so too; call it now and then when nothing changes.
    func collect() {
        lock.withLock { releaseRetired() }
    }

    private func releaseRetired() {
        while let snapshot = ark_collect(pointer) {
            Self.release(snapshot)
        }
    }

    private static func release(_ snapshot: OpaquePointer) {
        Unmanaged<ClipList>.fromOpaque(ark_snapshot_destroy(snapshot)).release()
    }

    private final class ClipList {
        let clips: [Clip]
        init(clips: [Clip]) { self.clips = clips }
    }
}
