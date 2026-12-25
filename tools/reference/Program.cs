// Renders a UST with OpenUtau's own code and dumps every intermediate value that autau has to reproduce.
// Only drives OpenUtau; nothing here is part of the plugin.
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using OpenUtau.Api;
using OpenUtau.Classic;
using OpenUtau.Core;
using OpenUtau.Core.Doc;
using OpenUtau.Core.Pipeline;
using OpenUtau.Core.Render;
using OpenUtau.Core.Util;
using OpenUtau.Core.WorkGraph;

if (args.Length != 3) {
    Console.Error.WriteLine("usage: reference <voicebank dir> <ust file> <output dir>");
    return 2;
}
Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
string bankDir = Path.GetFullPath(args[0]);
string ustFile = Path.GetFullPath(args[1]);
string outDir = Path.GetFullPath(args[2]);
Directory.CreateDirectory(outDir);
Directory.CreateDirectory(PathManager.Inst.CachePath);
Preferences.Default.NumRenderThreads = 1;
ToolsManager.Inst.Initialize();

var bank = new Voicebank { File = Path.Combine(bankDir, "character.txt"), BasePath = Path.GetDirectoryName(bankDir) };
var singer = new ClassicSinger(bank);
singer.EnsureLoaded();

var project = Ust.Load(new[] { ustFile });
var track = project.tracks[0];
track.Singer = singer;
var part = (OpenUtau.Core.Ustx.UVoicePart)project.parts[0];

var doc = MutableProjectBridge.FromMutable(project);
doc.TryGetVoicePart(part.Id, out var partDoc);
var trackDoc = doc.Tracks[0];
var layout = PartNoteLayout.Build(partDoc, doc.TimeAxis, SingerSnapshot.FromSinger(singer));

// One phoneme per note, as DefaultPhonemizer gives.
var phonemizer = new DefaultPhonemizer();
phonemizer.SetSinger(singer);
var hint = new System.Text.RegularExpressions.Regex(@"\[(.*)\]");
var raw = new List<RawPhonemeEntry>();
foreach (var entry in layout.Entries) {
    if (entry.OverlapError || entry.IsExtender) {
        continue;
    }
    var note = partDoc.Notes[entry.Index];
    var result = phonemizer.Process(new[] { new Phonemizer.Note {
        lyric = hint.Replace(note.Lyric, ""), tone = note.Tone, position = note.Position, duration = entry.ClampedDuration,
    } }, null, null, null, null, Array.Empty<Phonemizer.Note>());
    raw.Add(new RawPhonemeEntry { NoteId = note.Id, RawPosition = note.Position, RawPhoneme = result.phonemes[0].phoneme });
}
var phonemes = DocValidationPipeline.ValidatePhonemes(doc, trackDoc, partDoc, layout, singer, raw.ToArray());
var renderer = new WorldlineRenderer(10);
var source = PhraseSource.FromDoc(doc, trackDoc, partDoc, layout, phonemes, 0, singer, renderer);

var phrases = source?.BuildPhrases() ?? Array.Empty<RenderPhrase>();
var mix = Array.Empty<float>();
var phraseDumps = new List<object>();
for (int i = 0; i < phrases.Length; ++i) {
    var phrase = phrases[i];
    var items = phrase.phones.Select(p => new ResamplerItem(phrase, p)).ToArray();
    phrase.DeleteCacheFiles();
    // No cache file, or the samples would come back from 16-bit.
    foreach (var f in Directory.GetFiles(PathManager.Inst.CachePath, "wdl-*")) {
        File.Delete(f);
    }
    var rendered = renderer.Render(phrase, new Progress(1), 0, new CancellationTokenSource(), false);
    string file = $"phrase{i:D3}.f32";
    WriteFloats(Path.Combine(outDir, file), rendered.samples);
    int offset = (int)((rendered.positionMs - rendered.leadingMs) * 44100 / 1000);
    if (offset + rendered.samples.Length > mix.Length) {
        Array.Resize(ref mix, offset + rendered.samples.Length);
    }
    for (int j = 0; j < rendered.samples.Length; ++j) {
        if (offset + j >= 0) {
            mix[offset + j] += rendered.samples[j];
        }
    }
    phraseDumps.Add(new {
        phrase.position, phrase.duration, phrase.leading,
        phrase.positionMs, phrase.durationMs, phrase.leadingMs,
        phrase.pitches,
        // RMS of every 10 ms, small enough to keep where the samples are not.
        levels = rendered.samples.Chunk(441).Select(c => Math.Round(Math.Sqrt(c.Average(v => (double)v * v)), 5)),
        phones = phrase.phones.Select((p, k) => new {
            p.phoneme, p.position, p.duration, p.leading, p.positionMs, p.durationMs, p.tone,
            p.preutterMs, p.overlapMs, p.durCorrectionMs, p.adjustedTempo, p.volume, p.velocity, p.modulation,
            envelope = p.envelope.Select(v => new[] { v.X, v.Y }),
            flags = items[k].flags.Select(f => new { flag = f.Item1, value = f.Item2 }),
            file = Path.GetRelativePath(bankDir, items[k].inputFile),
            items[k].offset, items[k].consonant, items[k].cutoff, items[k].skipOver, items[k].durRequired,
        }),
        samples = file,
        offset,
    });
}
WriteFloats(Path.Combine(outDir, "mix.f32"), mix);

var dump = new {
    tempos = project.tempos.Select(t => new { t.position, t.bpm }),
    notes = partDoc.Notes.Select((n, i) => new {
        n.Position, layout.Entries[i].ClampedDuration, n.Tone, n.Lyric, n.Tuning,
        layout.Entries[i].OverlapError, layout.Entries[i].ExtendsIndex, layout.Entries[i].ExtendedDuration,
        layout.Entries[i].SnappedFirstPitchY,
        n.Pitch.SnapFirst,
        points = n.Pitch.Data.Select(p => new { p.X, p.Y, shape = p.Shape.ToString() }),
        vibrato = new[] { n.Vibrato.Length, n.Vibrato.Period, n.Vibrato.Depth, n.Vibrato.In, n.Vibrato.Out, n.Vibrato.Shift, n.Vibrato.Drift },
        expressions = n.PhonemeExpressions.Select(e => new { e.Abbr, e.Value }),
    }),
    phonemes = phonemes.Phonemes.Select(p => new {
        p.NoteIndex, p.Phoneme, p.Position, p.Duration, p.PositionMs, p.DurationMs,
        p.Preutter, p.Overlap, p.TailIntrude, p.TailOverlap, p.Error, p.Adjacent,
    }),
    otos = singer.Otos.Select(o => new {
        o.Alias, o.Phonetic, o.Set, file = Path.GetRelativePath(bankDir, o.File),
        o.Offset, o.Consonant, o.Cutoff, o.Preutter, o.Overlap,
    }),
    subbanks = singer.Subbanks.Select(s => new { s.Color, s.Prefix, s.Suffix, tones = s.toneSet }),
    bank = new { singer.Name, singer.Author, singer.Voice, singer.Web, singer.Version, singer.OtherInfo, bank.Image },
    phrases = phraseDumps,
};
File.WriteAllText(Path.Combine(outDir, "dump.json"), JsonSerializer.Serialize(dump, new JsonSerializerOptions {
    WriteIndented = false,
    PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
    NumberHandling = JsonNumberHandling.AllowNamedFloatingPointLiterals,
    Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
}));
Console.WriteLine($"{partDoc.Notes.Length} notes, {phonemes.Phonemes.Length} phonemes, {phrases.Length} phrases, {mix.Length} samples");
Environment.Exit(0);  // OpenUtau keeps foreground threads.
return 0;

static void WriteFloats(string path, float[] samples) {
    var bytes = new byte[samples.Length * 4];
    Buffer.BlockCopy(samples, 0, bytes, 0, bytes.Length);
    File.WriteAllBytes(path, bytes);
}
