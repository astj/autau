#!/usr/bin/env python3
"""Copies the values of the named songs, without audio, into the test target.

usage: update-bundled.py <output folder of run.sh>
"""
import json
import pathlib
import sys

target = pathlib.Path(__file__).resolve().parents[2] / "Tests/AutauCoreTests/Reference"
for song in ["plain", "expressive", "vcv", "version2", "kana-vcv", "kana-cvvc"]:
    dump = json.loads((pathlib.Path(sys.argv[1]) / "ref" / song / "dump.json").read_text(encoding="utf-8"))
    if song != "plain":  # The voicebank is the same in all.
        dump["otos"] = []
        dump["subbanks"] = []
    for phrase in dump["phrases"]:
        phrase["pitches"] = [round(pitch, 2) for pitch in phrase["pitches"]]
    text = json.dumps(dump, ensure_ascii=False, separators=(",", ":"))
    (target / f"{song}.json").write_text(text + "\n", encoding="utf-8")
