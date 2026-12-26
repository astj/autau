# Hifisampler 実装の引き継ぎ

WORLDLINE-R1.1 担当セッション向け。Classic 側の基準は [astj/autau の 818bc3e](https://github.com/astj/autau/commit/818bc3e)（`feature/classic-renderer`）。参照した OpenUtau は [edd6c4a](https://github.com/openutau/OpenUtau/tree/edd6c4a)。以下は Classic の実装中に確認した範囲で、R1.1 側の変更は含まない。

## OpenUtau で確認したこと

- Hifisampler は Classic の内蔵 **resampler**。音素単位の波形を作り、接続は wavtool が受け持つ。`ToolsManager` は worldline と Hifisampler を登録し、`ClassicRenderer.RenderInternal` は両者をプロセス内で扱う。[ToolsManager.cs](https://github.com/openutau/OpenUtau/blob/edd6c4a/OpenUtau.Core/Classic/ToolsManager.cs)・[ClassicRenderer.cs](https://github.com/openutau/OpenUtau/blob/edd6c4a/OpenUtau.Core/Classic/ClassicRenderer.cs)
- 入口は [HifisamplerResampler.cs](https://github.com/openutau/OpenUtau/blob/edd6c4a/OpenUtau.Core/Classic/HifisamplerResampler.cs)。[HifiSampler.cs](https://github.com/openutau/OpenUtau/blob/edd6c4a/OpenUtau.Core/Classic/Hifisampler/HifiSampler.cs) の `HifiVocoder` は設定の `model` からパスを組み立て、`Onnx.getInferenceSession` で推論セッションを取得する。関連する DSP、特徴量、メルスペクトログラム、growl、tension、設定と LICENSE は [Hifisampler ディレクトリ](https://github.com/openutau/OpenUtau/tree/edd6c4a/OpenUtau.Core/Classic/Hifisampler) にある。
- [ResamplerItem.cs](https://github.com/openutau/OpenUtau/blob/edd6c4a/OpenUtau.Core/Classic/ResamplerItem.cs) は音素ごとの補正テンポを使い、5 tick ごとのピッチ偏差と、存在する tension・breathiness・voicing・gender のカーブを補間する。Hifisampler 用には growl も拾う。

## autau の接続箇所

1. [Renderer.swift](../Sources/AutauCore/Engine/Renderer.swift) の `Renderer.Engine` は WORLDLINE-R と Classic を選ぶ。現在、Classic の resampler は worldline 固定。`.classic` は simple、`.classic(wavtool: .convergence)` は位相補正あり。既存の呼び出しと既定値を保ちつつ、resampler と wavtool を独立に選べる形が候補。画面や選択の保存はアプリ側の担当。
2. [Phrase.swift](../Sources/AutauCore/Phrase/Phrase.swift) の `Phrase.Segment` に原音ファイル、切り出し、伸縮、音量等がある。`Phrase` の初期化時には音素、譜面、元のピッチ列、時間軸が揃う。`Phrase.sound` は差分合成のキーなので、新たに音を変える入力もハッシュに含める。
3. [Classic.swift](../Sources/AutauCore/Engine/Classic.swift) の `ClassicItem` は現在、wavtool 用の配置・エンベロープと、worldline 用のピッチ・声質を一緒に準備する。保存している `pitch` は **WORLD のフレーム位置に変換した Hz 列**。5 tick の偏差や別のフレーム間隔が必要なら、変換前の補間処理が共用候補。`Mt`・`Mb`・`Mv` は worldline 用の値として追加済み。連続カーブや growl はこのブランチの譜面にない。
4. `Renderer.render(_:)` は音素ごとに `resample` の結果をキャッシュしてから `mix` に渡す。現在の境界は 44.1 kHz モノラルの `[Float]`。worldline 側で本家の中間 WAV 相当の 16 bit 化を行う。`mix` と [PhaseWindow.swift](../Sources/AutauCore/Engine/PhaseWindow.swift) が simple / convergence の接続を担う。位相補正の状態はフレーズローカル。
5. [AnalysisCache.swift](../Sources/AutauCore/Engine/AnalysisCache.swift) の `RenderCache` は容量制限付き。Classic は Renderer ごとに音素波形とピッチ列で 32 MiB。現行の `ResampleKey` は worldline 固有。Hifi のモデル、設定、カーブなどが異なる波形を誤って再利用しないよう、キーかキャッシュの所有範囲で区別する。合成は複数スレッドから呼ばれ、同じキーの計算も並行し得る。

## R1.1 側で判断すること

ONNX Runtime の導入、モデル探索、推論セッションの管理は R1.1 側の仕組みとの共用候補。Hifi が必要とするモデルの入手・配布条件、具体的な入出力、前後処理、対応フラグと既定値、各 OS の制約、R1.1 との共用可否は未確認。現行 worldline と同じ正規化・量子化・フレーム間隔を使えるかも本家で確認が必要。

## 比較の入口

[tools/reference](../tools/reference/README.md) は OpenUtau 本体で人工音源を歌わせる。[Program.cs](../tools/reference/Program.cs) は現在 worldline と simple を指定し、同じ音素波形を convergence にも渡す。Hifi 用の出力は別名で追加すると既存の比較を維持できる。[ReferenceTests.swift](../Tests/AutauCoreTests/ReferenceTests.swift) と [ClassicTests.swift](../Tests/AutauCoreTests/ClassicTests.swift) が比較・キャッシュ検証の入口。開発時は Swift 6.4.4、.NET 10 を使用。

OpenUtau の標準 UST 読み込みでは、今回の検証で worldline の Mt・Mb・Mv が resampler に届かなかった。Hifi でも比較時には `ResamplerItem` に実際に届いた値を確認する。実音源と生成波形はリポジトリに含めない。
