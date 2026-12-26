import AutauCore
import AutauHifi
import AutauOnnx
import AutauTestKit
import Foundation

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var phonemizer: any Phonemizer = JapanesePhonemizer()
if let index = arguments.firstIndex(of: "--aliases") {
    arguments.remove(at: index)
    phonemizer = LyricPhonemizer()
}
/// The folder that comes after an option.
@MainActor func folder(after option: String) -> URL? {
    guard let index = arguments.firstIndex(of: option), index + 1 < arguments.count else { return nil }
    defer { arguments.removeSubrange(index...index + 1) }
    return URL(fileURLWithPath: arguments[index + 1])
}
func runtime(in folder: URL) -> OnnxRuntime {
    #if canImport(Darwin)
    .library(folder.appendingPathComponent("libonnxruntime.dylib"))
    #else
    .library(folder.appendingPathComponent("libonnxruntime.so"))
    #endif
}
func separator(in folder: URL) throws -> HarmonicSeparator {
    let network = OnnxNetwork(runtime: runtime(in: folder), model: folder.appendingPathComponent("model.onnx"))
    try network.load()
    return HarmonicSeparator(network: network)
}
var engine = Renderer.Engine.worldlineR
do {
    var wavtool: Renderer.Wavtool?
    if let index = arguments.firstIndex(of: "--classic"), index + 1 < arguments.count {
        wavtool = Renderer.Wavtool(rawValue: arguments[index + 1])
        if wavtool == nil { fail("no such wavtool: \(arguments[index + 1])") }
        arguments.removeSubrange(index...index + 1)
    }
    if let folder = folder(after: "--hifisampler") {
        let vocoder = OnnxVocoder(runtime: runtime(in: folder), model: folder.appendingPathComponent("vocoder.onnx"))
        try vocoder.load()
        engine = .classic(resampler: Hifisampler(vocoder: vocoder, separator: try separator(in: folder)), wavtool: wavtool ?? .usual)
    } else if let wavtool {
        engine = .classic(wavtool: wavtool)
    } else if let folder = folder(after: "--r11") {
        engine = .worldlineR11(try separator(in: folder))
    }
} catch {
    fail("\(error)")
}
switch (arguments.first, arguments.count) {
case ("render", 4):
    let paths = arguments.dropFirst().map { URL(fileURLWithPath: $0) }
    do {
        let clock = ContinuousClock()
        let start = clock.now
        let voicebank = try Voicebank(directory: paths[0])
        let song = try SongFile.load(contentsOf: paths[1])
        let score = song.parts[0]
        let (audio, problems) = try Renderer(voicebank: voicebank, phonemizer: phonemizer, engine: engine).render(score)
        let (file, reduction) = WaveFile(samples: audio).withoutClipping()
        try file.data().write(to: paths[2])
        if reduction > 0 { print("turned down by \(String(format: "%.1f", reduction)) dB to avoid clipping") }
        for omission in SongFile.Omission.allCases where song.omissions.contains(omission) {
            FileHandle.standardError.write(Data("left out: \(omission)\n".utf8))
        }
        for problem in problems {
            FileHandle.standardError.write(Data("note \(problem.noteIndex) (\(score.notes[problem.noteIndex].lyric)): \(problem.kind)\n".utf8))
        }
        let seconds = Double(audio.count) / Double(Renderer.sampleRate)
        print("\(voicebank.name): \(score.notes.count) notes, \(String(format: "%.1f", seconds)) s of audio in \(clock.now - start)")
    } catch {
        fail("\(error)")
    }
case ("make-test-data", 2):
    let directory = URL(fileURLWithPath: arguments.last!)
    do {
        for voicebank in SampleSong.Voicebank.allCases {
            try voicebank.write(to: directory.appendingPathComponent(voicebank.rawValue))
        }
        let songs = SampleSongs.all + SampleSongs.random
        for song in songs {
            try song.data.write(to: directory.appendingPathComponent(song.name + ".ust"))
        }
        // For tools/reference/run.sh.
        let list = songs.map { "\($0.name) \($0.voicebank.rawValue) \($0.isJapanese ? "japanese" : "aliases")\n" }.joined()
        try Data(list.utf8).write(to: directory.appendingPathComponent("songs.txt"))
    } catch {
        fail("\(error)")
    }
default:
    fail("""
        usage: autau-cli render [--aliases] [<engine>] <voicebank folder> <file.ust|file.ustx|file.mid> <output.wav>
                   --aliases: take lyrics as aliases of the voicebank, without fitting kana to it
                   The engine is WORLDLINE-R, or one of these:
                   --r11 <folder>: WORLDLINE-R1.1, with what tools/fetch-hnsep.sh put into the folder
                   --classic <wavtool>: CLASSIC, with convergence, coalesce or simple
                   --hifisampler <folder>: CLASSIC with this resampler, with what tools/fetch-hifisampler.sh put into
                   the folder; can be given together with --classic
               autau-cli make-test-data <folder>
                   write synthetic voicebanks and songs
        """, code: 2)
}
