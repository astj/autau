# autau 設計メモ（検討中）

UTAU 音源を Logic Pro 上で歌わせる Audio Unit を作る。参照実装は [OpenUtau](https://github.com/openutau/OpenUtau)（MIT、調査時点 `edd6c4a`、2026-12-21）。

記述の確度は次の 3 つで区別する。

- **確認済み**: この開発環境（Linux）で実際に動かした、またはソースを読んで確かめた
- **資料**: 公式文書や開発者フォーラムで読んだだけ
- **要実機確認**: Mac と Logic がないと分からない

## 1. 方針

1. **譜面はプラグインの中に持つ。** Logic の MIDI をリアルタイムに歌わせる方式は採らない（理由は 2 章）。
2. **合成エンジンは移植せず、C/C++ をそのまま使う。** OpenUtau の `cpp/worldline` と WORLD を SwiftPM の C++ ターゲットにする。
3. **それ以外（音源の読み込み、音素化、タイミング、ピッチ、フレーズ合成）は Swift で書き直す。** OS 非依存のパッケージにし、Linux で開発とテストを完結させる。
4. **AU の層は薄く保つ。** この環境ではコンパイルもできないため、ここにロジックを置かない。
5. **本家を正解データの生成元にする。** 同じ入力を OpenUtau に与え、中間結果と波形を比較する。

## 2. なぜリアルタイム MIDI 音源にしないか

UTAU の合成は、鳴らす前に前後の音符が分かっていることを前提にしている。

- 子音は音符の頭より**前**に鳴り始める（先行発声）。note-on を受けてからでは間に合わない。
- 母音の伸縮量は音符の長さで決まるが、note-on の時点では長さが分からない。
- VCV/CVVC は、直前・直後の歌詞で使う音が変わる。
- 歌詞を MIDI で受け取る経路がない（AU に届くのは note や CC）。

そこで、譜面をプラグインが保持し、フレーズ単位で先に合成しておき、Logic の再生位置に合わせて流す。Synthesizer V も、音符はプラグイン側のエディタで入力するか、DAW から書き出した MIDI を読み込むよう案内している（資料: [ドキュメント](https://sv2.docs.dreamtonics.com/en/ara-bridge)）。

譜面の入れ方の候補:

| 方法 | 内容 |
|---|---|
| MIDI ファイル読み込み | Logic から書き出したものを読む。テンポ変化も一緒に入る |
| UST / USTX 読み込み | 既存の UTAU / OpenUtau 資産 |
| 再生キャプチャ | Logic のリージョンを一度再生し、届いた note を譜面にする（要実機確認） |
| プラグイン内で編集 | ピアノロール。UI の工数が大きい |

## 3. 構成

```
Logic Pro
  └ AU シェル（macOS 専用）   render callback / 状態の保存・復元 / 画面
      ├ RenderKernel (C/C++)  完成済み音声を再生位置に合わせてコピーするだけ
      └ AutauCore (Swift)     Linux でも動く
          ├ Voicebank   character.txt/yaml, oto.ini, prefix.map, frq
          ├ Score       音符・歌詞・ピッチ・カーブ、テンポ、UST/USTX/MIDI の読み込み
          ├ Phonemizer  歌詞 → 音素（エイリアス）
          ├ Timing      先行発声・オーバーラップ・エンベロープ
          ├ Phrase      ピッチ曲線、フレーズ分割、キャッシュキー
          └ Synth       フレーズ合成 → CWorldline (C++) / CPyin (C)
  autau-cli                   譜面 + 音源 → wav（開発・回帰テスト用）
```

オーディオスレッドの決まり:

- 合成は裏のスレッドで行い、できた音声を不変データとして公開する。render callback はそれを読むだけで、確保・ロック・Swift の実行をしない。
- 合成が間に合っていない箇所は無音にする。ただしオフラインバウンス時は完了を待つ。
- エンジンは 44.1 kHz 固定。Logic のサンプルレートへは出力前に変換する。

### OpenUtau との対応

| 移植するもの | OpenUtau の場所 | 備考 |
|---|---|---|
| 音源の読み込み | `Classic/VoicebankLoader.cs`, `VoicebankConfig.cs`, `Frq.cs` | |
| 音素のタイミング | `WorkGraph/DocValidationPipeline.cs` の `ValidatePhonemes` | 約 300 行。音の自然さを左右する |
| ピッチ曲線 | `Render/RenderPhrase.cs` の `BuildNotePitches` | |
| 合成への引数 | `Classic/ResamplerItem.cs` | |
| フレーズ合成 | `Render/Worldline.cs` の `PhraseSynthV2` | 以前の C++ から C# に移っているので Swift 化が必要 |
| 分析・合成 | `cpp/worldline`, WORLD, libpyin | そのまま使う |
| 音素化 | `OpenUtau.Plugin.Builtin/Japanese*.cs`, `Classic/Presamp.cs` | VCV 116 行、CVVC 298 行、presamp 460 + 731 行 |

合成方式は **WORLDLINE-R（1.0）** から始める。R1.1 と R2 は音質面の後継だが、ONNX モデルが必要になる。

## 4. この環境で確かめたこと（確認済み）

- **Swift**: 6.4.4 が動く。`download.swift.org` は許可されていないため、Docker Hub の公式 `swift` イメージから toolchain を取り出した（取得と展開に約 70 秒、展開後 3.5 GB）。
- **エンジン**: worldline + WORLD + libpyin を SwiftPM でビルドし、Swift から呼べた。元の `worldline.h` は C++ 用なので、C 用のヘッダを別に用意する。
- **品質の最小確認**: 220 Hz の人工音声を分析し、f0 を 1.5 倍にして再合成すると、測定値は 329.9 Hz（期待値 330 Hz）。実際の音源ではまだ試していない。
- **速度**: 10 秒の音声、1 スレッドで、f0 推定 0.15 秒、分析 0.95 秒、合成 0.54 秒。合計で実時間の約 6 倍。分析結果は音源ごとにキャッシュでき、並列化の余地もある。
- **Shift-JIS**: Linux の Foundation で、機種依存文字（①）も含めて読めた。
- **OpenUtau 本体**: apt の .NET 10 SDK でビルドでき、`OpenUtau.Plugins` 198 件、`Classic` 23 件、`Core.Render` 8 件、`Core` 直下 113 件のテストに失敗なし（外部サーバが必要な 1 件はスキップ）。正解データの生成に使える。

試作コードはこのリポジトリに入れていない。

## 5. 分かっている落とし穴

- **`spline.h` は GPL v2+。** worldline の tension 計算（`model/effects.cpp`）1 か所だけで使われている。補間を自前で書いて置き換える。
- **WORLD の乱数はグローバル変数。** 並列に呼ぶとデータ競合になり、結果も再現しない。`thread_local` にするパッチを当てる。
- **丸めの違い。** .NET の `Math.Round` は既定で偶数丸め、Swift の `rounded()` は四捨五入。`.toNearestOrEven` を使う。
- **ファイル名の NFC/NFD。** oto.ini の表記と実ファイル名の正規化が食い違うことがある。本家も個別に対処している。
- **「〜」の変換先。** Shift-JIS の波ダッシュは、環境により別の文字になりうる。macOS でも同じ結果になるか確認する。
- **旧来の resampler (.exe) は対象外。** Windows 用の外部プログラムなので AU からは使わない。

ライセンス: OpenUtau は MIT、WORLD / libpyin / libgvps は BSD 系で、著作権表示を同梱すればよい。音源は配布者ごとの規約があるので、リポジトリには入れない。

## 6. AU の形式

**AUv2（`.component`）を第一候補**とする。

- Xcode プロジェクトなしで、コマンドラインツールだけで組み立てられる見込み。
- AUv3 は必ず App Sandbox に入り、ユーザーが選んだフォルダをプロジェクト再読み込み時に開けなくなる問題が報告されている（資料: [Apple Developer Forums](https://developer.apple.com/forums/thread/679409)）。音源フォルダを読む本プラグインとは相性が悪い。
- ただし、Apple Silicon の Logic はプラグイン全般をサンドボックスで動かすという報告もある（資料: [JUCE Forum](https://forum.juce.com/t/auv2-and-auv3-compatibility/56300)）。AUv2 でどこまで読めるかは要実機確認。

テンポにも制約がある。AU が受け取れるのは**現在位置のテンポと拍だけ**で、曲全体のテンポ変化は分からない（資料: [FB25609451](https://developer.apple.com/forums/thread/858067)）。最初は一定テンポか、MIDI ファイルから読んだテンポ変化で扱い、Logic と食い違えば画面で警告する。

### Mac で最初に確かめること

小さな AU（サイン波を鳴らすだけ）を 1 つ作り、本体より先に次を調べる。結果次第で設計が変わる。

1. Swift を含む `.component` をコマンドラインだけで作り、`auval` と Logic に認識させられるか
2. `~/Library` 配下、任意のフォルダ、外付けディスクのファイルを読めるか
3. 再生位置・拍・テンポ・ループが正しく取れるか。停止中や途中からの再生ではどうか
4. リージョンの note が正しい拍で届くか（キャプチャ方式の可否）
5. オフラインバウンスを検知でき、合成完了まで待てるか
6. 状態の保存・復元と、SwiftUI の画面表示

## 7. 進め方

| 段階 | 内容 | 場所 |
|---|---|---|
| M0 | パッケージの土台、エンジン組み込み（GPL 除去・乱数修正）、正解データ生成ツール | Linux |
| M1 | CLI で UST/USTX → wav。日本語の単独音と連続音で OpenUtau と比較 | Linux |
| S1 | 6 章の実機確認用 AU。M0 以降いつでもよく、早いほどよい | **Mac** |
| M2 | フレーズの差分合成、キャッシュ、再生位置に追従するプレイヤー（ホストを模擬してテスト） | Linux |
| M3 | AU に組み込み、Logic で再生・保存・バウンス | **Mac** |
| M4 | 編集画面 | **Mac** |

CI: リポジトリは private なので、Actions の利用枠を消費する。自動実行はせず、テストは手元で回す。macOS ビルドが必要なら手動起動のワークフローに限る。

## 8. 機能スコープ（たたき台・未合意）

| 区分 | 機能 |
|---|---|
| 最初の版 | UTAU 音源（単独音・連続音）、マルチピッチ (prefix.map)、WORLDLINE-R、ピッチベンド、ビブラート、音量などの基本パラメータ、MIDI / UST / USTX の読み込み、1 インスタンス 1 声、歌詞の編集、保存とバウンス |
| 次の版以降 | CVVC / presamp、ボイスカラー、gender・tension・breathiness などのカーブ、再生キャプチャ、本格的なピアノロール、曲中のテンポ変化 |
| やらない | DiffSinger / ENUNU / VOICEVOX / Vogen、WORLDLINE-R1.1 / R2、外部 resampler / wavtool、UTAU プラグイン、日本語以外の音素化、Expression Graph やスクリプト、複数トラックとミキサー、音源の作成・oto 編集、USTX の書き出し、Windows / Linux 版 |

「本家と同じ音」は、WORLDLINE-R 選択時の OpenUtau と聴感上同じであることを目標とし、波形のビット一致は求めない。

検討した代案: OpenUtau には DAW 連携 API（v1.3）があり、音声を受け取って流すだけの AU なら、はるかに小さく作れる。ただし OpenUtau を常に起動しておく必要があり、Logic 単体では完結しないため採らない。
