import AutauCore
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
var engine = Renderer.Engine.worldlineR
if let index = arguments.firstIndex(of: "--r11"), index + 1 < arguments.count {
    let folder = URL(fileURLWithPath: arguments[index + 1])
    arguments.removeSubrange(index...index + 1)
    #if canImport(Darwin)
    let library = "libonnxruntime.dylib"
    #else
    let library = "libonnxruntime.so"
    #endif
    let network = OnnxNetwork(runtime: .library(folder.appendingPathComponent(library)), model: folder.appendingPathComponent("model.onnx"))
    do {
        try network.load()
        engine = .worldlineR11(HarmonicSeparator(network: network))
    } catch {
        fail("\(error)")
    }
}
if let index = arguments.firstIndex(of: "--classic"), index + 1 < arguments.count {
    guard let wavtool = Renderer.Wavtool(rawValue: arguments[index + 1]) else { fail("no such wavtool: \(arguments[index + 1])") }
    arguments.removeSubrange(index...index + 1)
    engine = .classic(wavtool: wavtool)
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
        usage: autau-cli render [--aliases] [--r11 <folder> | --classic <wavtool>] <voicebank folder> <file.ust|file.mid> <output.wav>
                   --aliases: take lyrics as aliases of the voicebank, without fitting kana to it
                   --r11: use WORLDLINE-R1.1, with what tools/fetch-hnsep.sh put into the folder
                   --classic: use CLASSIC, with convergence, coalesce or simple
               autau-cli make-test-data <folder>
                   write synthetic voicebanks and songs
        """, code: 2)
}
