// Renders a UST with OpenUtau's own code and dumps every intermediate value that autau has to reproduce.
// Only drives OpenUtau; nothing here is part of the plugin.
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using NAudio.Wave;
using OpenUtau.Api;
using OpenUtau.Classic;
using OpenUtau.Classic.Hifisampler;
using OpenUtau.Core.Analysis;
using OpenUtau.Core;
using OpenUtau.Core.Doc;
using OpenUtau.Core.Execution;
using OpenUtau.Core.Pipeline;
using OpenUtau.Core.Render;
using OpenUtau.Core.Util;
using OpenUtau.Core.WorkGraph;

if (args.Length != 5) {
    Console.Error.WriteLine("usage: reference <voicebank dir> <ust file> <output dir> japanese|aliases 10|11|hifisampler");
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
track.RendererSettings.resampler = WorldlineResampler.name;
track.RendererSettings.wavtool = SharpWavtool.nameSimple;
var part = (OpenUtau.Core.Ustx.UVoicePart)project.parts[0];

// In autau the values of a note apply to the consonants around it too, except for the velocity.
foreach (var note in part.notes) {
    foreach (var exp in note.phonemeExpressions.Where(e => e.index == 0 && e.abbr != "vel").ToArray()) {
        foreach (int index in exp.abbr == "norm" ? new[] { 1 } : new[] { 1, 2 }) {
            var copy = exp.Clone();
            copy.index = index;
            note.phonemeExpressions.Add(copy);
        }
    }
}

var doc = MutableProjectBridge.FromMutable(project);
doc.TryGetVoicePart(part.Id, out var partDoc);
var trackDoc = doc.Tracks[0];
var layout = PartNoteLayout.Build(partDoc, doc.TimeAxis, SingerSnapshot.FromSinger(singer));

// The steps between notes and phonemes are private.
object Private(string name, params object[] arguments) => typeof(DocValidationPipeline)
    .GetMethod(name, BindingFlags.NonPublic | BindingFlags.Static).Invoke(null, arguments);
var request = (PhonemizerRequest)Private("BuildPhonemizerRequest", doc, trackDoc, partDoc, layout, singer);
request.resolveTrackPhonemizer = () => args[3] == "japanese" ? new OpenUtau.Plugin.Builtin.JapanesePresampPhonemizer() : new DefaultPhonemizer();
// Debug builds insist on this thread.
var worker = new DedicatedThreadLane(WorkLaneId.DocWorker, "phonemizer");
var response = worker.RunAsync(() => PhonemizeWorkUnit.Shared.RunAsync(request).AsTask().Result).AsTask().Result;
var state = new PartPhonemeState();
Private("ApplyResponseToState", doc, trackDoc, partDoc, state, response);
var phonemes = DocValidationPipeline.ValidatePhonemes(doc, trackDoc, partDoc, layout, singer, state.RawPhonemes);
if (args[4] == "hifisampler") {
    WriteHifisampler();
    Environment.Exit(0);
}
var renderer = new WorldlineRenderer(int.Parse(args[4]));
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
        // What WORLDLINE-R1.1 starts its noise from. JSON has no numbers this large.
        seed = phrase.hash.ToString(),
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

var classic = new ClassicRenderer();
var classicSource = PhraseSource.FromDoc(doc, trackDoc, partDoc, layout, phonemes, 0, singer, classic);
var classicPhrases = classicSource?.BuildPhrases() ?? Array.Empty<RenderPhrase>();
for (int i = 0; i < classicPhrases.Length; ++i) {
    var phrase = classicPhrases[i];
    if (phrase.wavtool != SharpWavtool.nameSimple || phrase.phones.Any(p => p.resampler != WorldlineResampler.name)) {
        throw new InvalidOperationException("Expected worldline + simple");
    }
    var rendered = classic.Render(phrase, new Progress(1), 0, new CancellationTokenSource(), false);
    WriteFloats(Path.Combine(outDir, $"classic{i:D3}.f32"), rendered.samples);
    // Reuse the same 16-bit resamples to isolate the effect of phase compensation.
    var items = phrase.phones.Select(p => new ResamplerItem(phrase, p)).ToList();
    var aligned = new SharpWavtool(true).Concatenate(items, string.Empty, new CancellationTokenSource());
    WriteFloats(Path.Combine(outDir, $"convergence{i:D3}.f32"), aligned);
    var coalesced = new SharpWavtoolCoalesce().Concatenate(items, string.Empty, new CancellationTokenSource());
    WriteFloats(Path.Combine(outDir, $"coalesce{i:D3}.f32"), coalesced);
}

var dump = new {
    tempos = project.tempos.Select(t => new { t.position, t.bpm }),
    notes = partDoc.Notes.Select((n, i) => new {
        n.Position, layout.Entries[i].ClampedDuration, n.Tone, n.Lyric, n.Tuning,
        layout.Entries[i].OverlapError, layout.Entries[i].ExtendsIndex, layout.Entries[i].ExtendedDuration,
        layout.Entries[i].SnappedFirstPitchY,
        n.Pitch.SnapFirst,
        points = n.Pitch.Data.Select(p => new { p.X, p.Y, shape = p.Shape.ToString() }),
        vibrato = new[] { n.Vibrato.Length, n.Vibrato.Period, n.Vibrato.Depth, n.Vibrato.In, n.Vibrato.Out, n.Vibrato.Shift, n.Vibrato.Drift },
        expressions = n.PhonemeExpressions.Where(e => e.Index == 0).Select(e => new { e.Abbr, e.Value }),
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

// Writes what Hifisampler makes of each phoneme, with a voice that differs from note to note. ReferenceVoice in the tests
// of autau has the same ones.
void WriteHifisampler() {
    var voices = new (float gender, float tension, float breathiness, float voicing)[] {
        (0, 0, 0, 100), (30, 0, 0, 100), (0, 0, 50, 60), (0, 60, 0, 100), (-20, -40, -50, 90),
    };
    track.RendererSettings.resampler = HifisamplerResampler.name;
    doc = MutableProjectBridge.FromMutable(project);
    var source = PhraseSource.FromDoc(doc, doc.Tracks[0], partDoc, layout, phonemes, 0, singer, new ClassicRenderer());
    var remaining = new Queue<int>(phonemes.Phonemes.Where(p => !p.Error).Select(p => p.NoteIndex));
    var samples = new List<float>();
    var counts = new List<int[]>();
    foreach (var phrase in source?.BuildPhrases() ?? Array.Empty<RenderPhrase>()) {
        counts.Add(phrase.phones.Select(phone => {
            var item = new ResamplerItem(phrase, phone);
            var voice = voices[remaining.Dequeue() % voices.Length];
            float[] Curve(float value) => Enumerable.Repeat(value, item.pitches.Length).ToArray();
            item.gender = Curve(voice.gender);
            item.tension = Curve(voice.tension);
            item.breathiness = Curve(voice.breathiness);
            item.voicing = Curve(voice.voicing);
            var result = ResampleWithoutNoise(item);
            samples.AddRange(result);
            return result.Length;
        }).ToArray());
    }
    WriteFloats(Path.Combine(outDir, "resampled.f32"), samples.ToArray());
    File.WriteAllText(Path.Combine(outDir, "counts.json"), JsonSerializer.Serialize(counts));
    Console.WriteLine($"{counts.Sum(c => c.Length)} phonemes, {samples.Count} samples");
}

// The body of HifiSampler.Resample, but for the noise, which is another one each time.
static float[] ResampleWithoutNoise(ResamplerItem item) {
    var config = new HifiSamplerConfig();
    var vocoder = HifiVocoder.Instance;
    config.Validate(vocoder.Config);
    float[] wave;
    using (var stream = OpenUtau.Core.Format.Wave.OpenFile(item.inputFile)) {
        wave = OpenUtau.Core.Format.Wave.GetSamples(stream.ToSampleProvider().ToMono(1, 0));
    }
    var flags = new HifiFlags(item.flags);
    var timing = new HifiNoteTiming(config, HifiMelSpectrogram.FrameCount(wave.Length, config.OriginHopSize), item.velocity,
        item.offset, item.consonant, item.cutoff, item.durRequired, flags.Has("e"));
    var curves = timing.SourceCurves(item.tension, item.breathiness, item.voicing, item.gender, item.tone, item.pitches, item.tempo,
        config.OriginHopSize);
    var features = HifiFeatures.Generate(wave, curves, config, x => HnsepCache.Harmonic(item.inputFile, x, Hnsep.Instance.Harmonic),
        () => Worldline.SourceF0(item.inputFile, wave, Worldline.InitAnalysisConfig(config.SampleRate, HifiRdTension.Hop, 2048)));
    var mel = timing.RenderMel(features.Mel);
    var times = mel.Select((_, i) => i * timing.Thop).ToArray();
    var pitch = HifiNotePitch.Render(item.pitches, item.tone, item.tempo, timing.NewStart, times);
    var audio = vocoder.Synthesize(mel, pitch.Select(p => 440 * Math.Pow(2, (p - 69) / 12)).ToArray());
    int start = Math.Min(audio.Length, (int)(timing.NewStart * config.SampleRate));
    int end = Math.Clamp((int)(timing.NewEnd * config.SampleRate), start, audio.Length);
    double VoicedRatio() {
        var analysis = Worldline.InitAnalysisConfig(config.SampleRate, 441, 2048);
        return timing.VoicedRatio(Worldline.SourceF0(item.inputFile, wave, analysis), analysis.frame_ms / 1000, Worldline.ResamplerVoicedF0);
    }
    return HifiPostProcess.Apply(audio[start..end], features.Scale, flags, config, pitch, times, timing.NewStart, timing.NewEnd,
        timing.LengthReq, item.volume, item.growl, item.tempo, HifiArray.MaxAbs(wave), VoicedRatio);
}

static void WriteFloats(string path, float[] samples) {
    var bytes = new byte[samples.Length * 4];
    Buffer.BlockCopy(samples, 0, bytes, 0, bytes.Length);
    File.WriteAllBytes(path, bytes);
}
