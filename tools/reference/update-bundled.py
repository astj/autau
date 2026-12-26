#!/usr/bin/env python3
"""Copies the values of the named songs, without audio, into the test target.

usage: update-bundled.py <output folder of run.sh>
"""
import array
import json
import math
import pathlib
import sys

target = pathlib.Path(__file__).resolve().parents[2] / "Tests/AutauCoreTests/Reference"


def levels(path):
    samples = array.array("f", path.read_bytes())
    chunks = (samples[i:i + 441] for i in range(0, len(samples), 441))
    return [round(math.sqrt(sum(x * x for x in chunk) / len(chunk)), 5) for chunk in chunks]


classic = {'classic': {}, 'convergence': {}, 'coalesce': {}}
for song in ["plain", "expressive", "vcv", "version2", "kana-vcv", "kana-cvvc"]:
    folder = pathlib.Path(sys.argv[1]) / "ref" / song
    dump = json.loads((folder / "dump.json").read_text(encoding="utf-8"))
    if song != "plain":  # The voicebank is the same in all.
        dump["otos"] = []
        dump["subbanks"] = []
    for phrase in dump["phrases"]:
        phrase["pitches"] = [round(pitch, 2) for pitch in phrase["pitches"]]
    text = json.dumps(dump, ensure_ascii=False, separators=(",", ":"))
    (target / f"{song}.json").write_text(text + "\n", encoding="utf-8")
    for method, songs in classic.items():
        songs[song] = [levels(folder / f"{method}{i:03}.f32") for i in range(len(dump["phrases"]))]

(target / "classic.json").write_text(json.dumps(classic, separators=(",", ":")) + "\n", encoding="utf-8")
