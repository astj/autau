import AutauCore
import AutauTestKit
import Foundation

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let arguments = CommandLine.arguments.dropFirst()
switch (arguments.first, arguments.count) {
case ("render", 4):
    let paths = arguments.dropFirst().map { URL(fileURLWithPath: $0) }
    do {
        let clock = ContinuousClock()
        let start = clock.now
        let voicebank = try Voicebank(directory: paths[0])
        let score = try UST.load(contentsOf: paths[1])
        let (audio, problems) = try Renderer(voicebank: voicebank).render(score)
        try WaveFile(samples: audio).data().write(to: paths[2])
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
        try SyntheticVoicebank.write(to: directory.appendingPathComponent("voicebank"))
        for song in SampleSongs.all {
            try song.data.write(to: directory.appendingPathComponent(song.name + ".ust"))
        }
        for seed in 1...8 {
            try SampleSongs.random(seed: UInt64(seed)).write(to: directory.appendingPathComponent("random\(seed).ust"))
        }
    } catch {
        fail("\(error)")
    }
default:
    fail("""
        usage: autau-cli render <voicebank folder> <file.ust> <output.wav>
               autau-cli make-test-data <folder>    write a synthetic voicebank and songs
        """, code: 2)
}
