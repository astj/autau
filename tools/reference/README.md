# 正解データの生成

テスト用の曲を OpenUtau 本体に合成させ、途中の値（音符の配置、音素のタイミング、ピッチ曲線、合成への引数）と波形を書き出します。autau のテストはこれと比較します。各フレーズの波形は WORLDLINE-R が `phraseNNN.f32`、Classic（worldline + simple）が `classicNNN.f32`、Classic（worldline + convergence）が `convergenceNNN.f32`、Classic（worldline + coalesce）が `coalesceNNN.f32` です。

.NET 10 SDK と、OpenUtau のソース（確認済みのコミットは `edd6c4a`）が必要です。

```
git clone https://github.com/openutau/OpenUtau /path/to/OpenUtau
tools/reference/run.sh /path/to/OpenUtau /tmp/autau-reference
AUTAU_REFERENCE=/tmp/autau-reference swift test -c release -Xswiftc -enable-testing
```

WORLDLINE-R1.1 も比べるときは、分離モデルと ONNX Runtime を取得して、両方に渡します。

```
tools/fetch-hnsep.sh /tmp/hnsep
tools/reference/run.sh /path/to/OpenUtau /tmp/autau-reference /tmp/hnsep
AUTAU_REFERENCE=/tmp/autau-reference AUTAU_HNSEP=/tmp/hnsep swift test -c release -Xswiftc -enable-testing
```

Hifisampler も比べるときは、代わりに `tools/fetch-hifisampler.sh` を使います（R1.1 に要るものも入ります）。ボコーダーは非営利限定です。長くかかるので（4 コアで約 9 分）、`--filter` で分けて動かせます。

```
tools/fetch-hifisampler.sh /tmp/hifisampler
tools/reference/run.sh /path/to/OpenUtau /tmp/autau-reference /tmp/hifisampler
AUTAU_REFERENCE=/tmp/autau-reference AUTAU_HIFISAMPLER=/tmp/hifisampler swift test -c release -Xswiftc -enable-testing --filter AutauHifiTests
```

`AUTAU_REFERENCE` がないときのテストは、`Tests/AutauCoreTests/Reference` に入れてある 6 曲分の値を使います。Classic の音量は `classic.json` にまとめています。波形の代わりに 10 ミリ秒ごとの音量を比べます。テスト用の音源や曲を変えたら、`tools/reference/update-bundled.py /tmp/autau-reference` で更新してください。

出力のアセンブリ名が `OpenUtau.Test` なのは、OpenUtau.Core がその名前にだけ内部 API を公開しているためです。
