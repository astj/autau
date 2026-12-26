import AutauCore
import COuHifisampler
import Foundation

/// The resampler Hifisampler: the mel spectrogram of the sample is stretched to the length of the note, and a neural
/// vocoder sings it at the note's pitch. COuHifisampler computes everything but the networks. Safe to use from several
/// threads, which take turns at the vocoder: it uses several cores itself, and a lot of memory.
public final class Hifisampler: Resampler {
    public enum Failure: Error {
        case cutoffBeforeOffset
        case offsetExceedsDuration
        case consonantExceedsCutoff
        case tooShortSample
        case tooLongNote
        /// `Mt`, `Mb` and `Mv` need the harmonics apart from the noise.
        case noSeparator
        /// The vocoder did not return what it should.
        case badWaveform
        /// Values that are not finite, or that contradict each other.
        case badItem
    }

    /// Of the vocoder.
    static let hopSize = 512

    private let vocoder: Vocoder
    let separator: HarmonicSeparator?
    private let addsNoise: Bool
    private let longestPiece: Int

    /// - Parameters:
    ///   - separator: for notes with `Mt`, or `Mb` and `Mv` that do not match. They fail without one.
    ///   - availableMemory: how many bytes the process may still use; nil without a limit.
    public convenience init(vocoder: any VocoderNetwork, separator: HarmonicSeparator? = nil,
                            availableMemory: @escaping @Sendable () -> Int? = ProcessMemory.available) {
        self.init(vocoder: vocoder, separator: separator, addsNoise: true, availableMemory: availableMemory)
    }

    /// - Parameters:
    ///   - addsNoise: false to compare with OpenUtau, which has other noise each time.
    ///   - longestPiece: how many frames to give the network at a time, no less than 48; longer notes are split.
    init(vocoder: any VocoderNetwork, separator: HarmonicSeparator?, addsNoise: Bool, longestPiece: Int = Vocoder.longestPiece,
         availableMemory: @escaping @Sendable () -> Int? = { nil }) {
        precondition(longestPiece >= 48)
        self.vocoder = Vocoder(network: vocoder, availableMemory: availableMemory)
        self.separator = separator
        self.addsNoise = addsNoise
        self.longestPiece = longestPiece
    }

    public func resample(_ item: ResamplerItem) throws -> [Float] {
        var note = OuHifisamplerNote()
        OuHifisamplerNoteInit(&note)
        (note.count, note.peak) = (Int32(clamping: item.samples.count), item.peak)
        (note.offset, note.consonant, note.cutoff, note.duration) = (item.offset, item.consonant, item.cutoff, item.length)
        (note.velocity, note.volume, note.normalize) = (Int32(clamping: item.velocity), Int32(clamping: item.volume), Int32(clamping: item.normalize))
        (note.gender, note.tension) = (Int32(clamping: item.gender), Int32(clamping: item.tension))
        (note.breathiness, note.voicing) = (Int32(clamping: item.breathiness), Int32(clamping: item.voicing))
        (note.tone, note.bendInterval) = (Int32(clamping: item.tone), item.bendInterval)
        if !addsNoise { note.seed = 0 }

        let bends = item.bends.map { Int32(clamping: $0) }
        let curves = [item.curves.gender, item.curves.tension, item.curves.breathiness, item.curves.voicing, item.curves.growl]
        let curveCount = curves.map(\.count).max() ?? 0
        guard curves.allSatisfy({ $0.isEmpty || $0.count == curveCount }) else { throw Failure.badItem }
        /// All of them one after the other, for one pointer to keep.
        let joined = curves.flatMap { $0 }
        let tensionF0 = item.tension == 0 && item.curves.tension.isEmpty ? [] : item.f0(hopSize: 256)
        let levelF0 = item.normalize == 0 ? [] : item.f0(hopSize: 441)
        var harmonic: [Float] = []

        /// Does what comes before the vocoder. The pointers of the note are only good during the call.
        func create(longestPiece: Int) throws -> OpaquePointer {
            note.longestPiece = Int32(clamping: longestPiece)
            return try item.samples.withUnsafeBufferPointer { samples in
                try harmonic.withUnsafeBufferPointer { voiced in
                    try bends.withUnsafeBufferPointer { bends in
                        try tensionF0.withUnsafeBufferPointer { tensionF0 in
                            try levelF0.withUnsafeBufferPointer { levelF0 in
                                note.samples = samples.baseAddress
                                note.harmonic = voiced.isEmpty ? nil : voiced.baseAddress
                                (note.bends, note.bendCount) = (bends.baseAddress, Int32(clamping: bends.count))
                                (note.tensionF0, note.tensionF0Count) = (tensionF0.baseAddress, Int32(clamping: tensionF0.count))
                                (note.levelF0, note.levelF0Count) = (levelF0.baseAddress, Int32(clamping: levelF0.count))
                                return try joined.withUnsafeBufferPointer { joined in
                                    var next = 0
                                    func pointer(_ curve: [Float]) -> UnsafePointer<Float>? {
                                        guard !curve.isEmpty, let start = joined.baseAddress else { return nil }
                                        defer { next += curve.count }
                                        return start + next
                                    }
                                    note.genderCurve = pointer(curves[0])
                                    note.tensionCurve = pointer(curves[1])
                                    note.breathinessCurve = pointer(curves[2])
                                    note.voicingCurve = pointer(curves[3])
                                    note.growlCurve = pointer(curves[4])
                                    note.curveCount = Int32(clamping: curveCount)
                                    var status: Int32 = 0
                                    if let sampler = OuHifisamplerCreate(&note, &status) { return sampler }
                                    throw Self.failure(status)
                                }
                            }
                        }
                    }
                }
            }
        }

        var sampler: OpaquePointer
        do {
            sampler = try create(longestPiece: longestPiece)
        } catch is NeedsHarmonic {
            // Only now, for a note that can be made.
            guard let separator else { throw Failure.noSeparator }
            harmonic = try item.harmonic(by: separator)
            guard harmonic.count == item.samples.count else { throw Failure.badItem }
            sampler = try create(longestPiece: longestPiece)
        }
        defer { OuHifisamplerFree(sampler) }
        do {
            try sing(sampler)
        } catch is ResamplerOutOfMemory where longestPiece > Vocoder.shortPiece
            && (OuHifisamplerPieceCount(sampler) > 1 || OuHifisamplerFrameCount(sampler, 0) > Vocoder.shortPiece) {
            let short = try create(longestPiece: Vocoder.shortPiece)
            OuHifisamplerFree(sampler)
            sampler = short
            try sing(sampler)
        }
        let count = Int(OuHifisamplerFinish(sampler))
        guard count >= 0 else { throw Failure.badWaveform }
        return Array(UnsafeBufferPointer(start: OuHifisamplerSamples(sampler), count: count))
    }

    /// Runs the vocoder for each piece.
    private func sing(_ sampler: OpaquePointer) throws {
        for piece in 0..<OuHifisamplerPieceCount(sampler) {
            let frames = Int(OuHifisamplerFrameCount(sampler, piece))
            let mel = Array(UnsafeBufferPointer(start: OuHifisamplerMel(sampler, piece), count: frames * 128))
            let f0 = Array(UnsafeBufferPointer(start: OuHifisamplerF0(sampler, piece), count: frames))
            let audio = try vocoder.waveform(mel: mel, f0: f0)
            guard OuHifisamplerAddWaveform(sampler, piece, audio, Int32(clamping: audio.count)) == 1 else { throw Failure.badWaveform }
        }
    }

    private struct NeedsHarmonic: Error {}

    private static func failure(_ status: Int32) -> any Error {
        switch OuHifisamplerStatus(rawValue: numericCast(status)) {
        case OU_HIFISAMPLER_CUTOFF_BEFORE_OFFSET: Failure.cutoffBeforeOffset
        case OU_HIFISAMPLER_OFFSET_EXCEEDS_DURATION: Failure.offsetExceedsDuration
        case OU_HIFISAMPLER_CONSONANT_EXCEEDS_CUTOFF: Failure.consonantExceedsCutoff
        case OU_HIFISAMPLER_TOO_SHORT_RECORDING: Failure.tooShortSample
        case OU_HIFISAMPLER_TOO_LONG_NOTE: Failure.tooLongNote
        case OU_HIFISAMPLER_NO_HARMONIC: NeedsHarmonic()
        case OU_HIFISAMPLER_NO_MEMORY: ResamplerOutOfMemory()
        default: Failure.badItem
        }
    }
}
