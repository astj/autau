# autau 設計メモ

UTAU 音源を Logic Pro 上で歌わせる Audio Unit を作る。参照実装は [OpenUtau](https://github.com/openutau/OpenUtau)（MIT、調査時点 `edd6c4a`、2026-12-21）。

記述の確度は次の 3 つで区別する。

- **確認済み**: Linux の開発環境か macOS の CI で実際に動かした、またはソースを読んで確かめた
- **資料**: 公式文書や開発者フォーラムで読んだだけ
- **要実機確認**: Mac と Logic がないと分からない

## 1. 方針

1. **譜面はプラグインの中に持つ。** Logic の MIDI をリアルタイムに歌わせる方式は採らない（理由は 2 章）。
2. **合成エンジンは移植せず、C/C++ をそのまま使う。** OpenUtau の `cpp/worldline` と WORLD を SwiftPM のパッケージ [worldline-kit](https://github.com/astj/worldline-kit) にまとめ、依存として使う。
3. **それ以外（音源の読み込み、音素化、タイミング、ピッチ、フレーズ合成）は Swift で書き直す。** OS 非依存のパッケージにし、Linux で開発とテストを完結させる。
4. **AU の層は薄く保つ。** 本物のホストがないと試せないため、ここにロジックを置かない。
5. **本家を正解データの生成元にする。** 同じ入力を OpenUtau に与え、中間結果と波形を比較する。

## 2. なぜリアルタイム MIDI 音源にしないか

UTAU の合成は、鳴らす前に前後の音符が分かっていることを前提にしている。

- 子音は音符の頭より**前**に鳴り始める（先行発声）。note-on を受けてからでは間に合わない。
- 母音の伸縮量は音符の長さで決まるが、note-on の時点では長さが分からない。
- VCV/CVVC は、直前・直後の歌詞で使う音が変わる。
- 歌詞を MIDI で受け取る経路がない（AU に届くのは note や CC）。

そこで、譜面をプラグインが保持し、フレーズ単位で先に合成しておき、Logic の再生位置に合わせて流す。

譜面の入れ方の候補:

| 方法 | 内容 |
|---|---|
| MIDI ファイル読み込み | Logic から書き出したものを読む。テンポ変化も一緒に入る |
| UST / USTX 読み込み | 既存の UTAU / OpenUtau 資産 |
| 再生キャプチャ | Logic のリージョンを一度再生し、届いた note を譜面にする（要実機確認） |
| プラグイン内で編集 | ピアノロール。UI の工数が大きい |

### 他のバーチャルシンガー系の調査

公式ドキュメントを検索経由で調べた（資料。原文のサイトはこの環境から開けず、検索結果の要約と引用に基づく）。

| 製品 | 音符と歌詞を編集する場所 | DAW からの取り込み | テンポ同期 |
|---|---|---|---|
| [Synthesizer V 2](https://sv2.docs.dreamtonics.com/en/plugins) | プラグイン内（DAW のピアノロールではない） | MIDI ファイル | 単体では追従せず、ARA 併用で追従 |
| [Piapro Studio](https://piaprostudio.com/?page_id=28&lang=en) | プラグイン内のピアノロール | 未確認 | 再生・テンポ・拍子を自動同期。譜面は DAW のプロジェクトに保存 |
| [VOCALOID6](https://www.vocaloid.com/en/learn/ln6201/) | エディタ（AU 版あり。AU の窓でどこまで編集できるかは未確認） | MIDI ファイル（歌詞も変換） | ARA 用プラグイン併用 |
| [VoiSona Song](https://manual.voisona.com/en/song/pc/2b6e9bc7efb18046ab38c34fd1565998) | プラグインの編集画面 | MIDI / MusicXML | DAW に合わせるか自前かを選択 |
| [ACE Studio](https://docs.acestudio.ai/daw-integration/ace-bridge-2) | 別アプリ。プラグインは橋渡し役 | 再生中の MIDI を録音して送る | 再生開始時に取得、または ARA 併用 |
| [Emvoice One](https://musicradar.com/news/you-can-now-use-your-midi-keyboard-with-the-next-gen-emvoice-one-vocal-synth-plugin) | プラグイン内のピアノロール | 再生中の MIDI を取り込む | 未確認 |

ここから採る方針:

- **音符と歌詞はプラグイン内でセットで編集する。** 調べた範囲では主流で、DAW 側の MIDI に歌詞だけ付ける製品は見当たらなかった。
- **DAW からの入口は MIDI ファイルを先に、再生の取り込みは後に。** 後者も ACE Studio と Emvoice に前例がある。
- **ARA は当面使わない。** Logic では、VOCALOID6・VoiSona・ACE Studio がいずれも Apple Silicon で Rosetta 起動を案内している。
## 3. 構成

```
Logic Pro
  └ AU シェル（macOS 専用）   render callback / 状態の保存・復元 / 画面
      ├ CRenderKernel (C)     完成済み音声を再生位置に合わせて混ぜるだけ
      └ AutauCore (Swift)     Linux でも動く
          ├ Voicebank   character.txt/yaml, oto.ini, prefix.map, frq
          ├ Score       音符・歌詞・ピッチ・カーブ、テンポ、UST/USTX/MIDI の読み込み
          ├ Phonemizer  歌詞 → 音素（エイリアス）
          ├ Timing      先行発声・オーバーラップ・エンベロープ
          ├ Phrase      ピッチ曲線、フレーズ分割、キャッシュキー
          ├ Engine      フレーズ合成 → worldline-kit (C/C++)
          └ Playback    差分合成とキャッシュ、カーネルへの受け渡し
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
| 音素化 | `OpenUtau.Plugin.Builtin/JapanesePresampPhonemizer.cs`, `Classic/Presamp.cs` | 連続音・CVVC の専用版は本家でも旧版扱いなので使わない |

合成方式は **WORLDLINE-R（1.0）** から始める。R1.1 と R2 は音質面の後継だが、ONNX モデルが必要になる。

## 4. これまでに確かめたこと（確認済み）

「この環境」は、4 コアの Linux のクラウド環境を指す。

- **Swift**: 6.4.4 が動く。`download.swift.org` は許可されていないため、Docker Hub の公式 `swift` イメージから toolchain を取り出した（取得と展開に約 70 秒、展開後 3.5 GB）。
- **エンジン**: worldline + WORLD + libpyin を SwiftPM でビルドし、Swift から呼べた。元の `worldline.h` は C++ 用なので、C 用のヘッダを別に用意する。
- **品質の最小確認**: 220 Hz の人工音声を分析し、f0 を 1.5 倍にして再合成すると、測定値は 329.9 Hz（期待値 330 Hz）。実際の音源ではまだ試していない。
- **速度**: 10 秒の音声、1 スレッドで、f0 推定 0.15 秒、分析 0.95 秒、合成 0.54 秒。合計で実時間の約 6 倍。分析結果は音源ごとにキャッシュでき、並列化の余地もある。
- **Shift-JIS**: Linux の Foundation で、機種依存文字（①）も含めて読めた。
- **OpenUtau 本体**: apt の .NET 10 SDK でビルドでき、`OpenUtau.Plugins` 198 件、`Classic` 23 件、`Core.Render` 8 件、`Core` 直下 113 件のテストに失敗なし（外部サーバが必要な 1 件はスキップ）。正解データの生成に使える。

- **OpenUtau との一致**: 下の「M0/M1/M1.5 の結果」を参照。

### M0/M1/M1.5 の結果

機械で作ったテスト用音源（単独音 2 音高 + 連続音、CVVC、`presamp.ini` 付き CVVC）と 29 曲（手書き 6、乱数生成 23）で、OpenUtau 本体と比較した。

- 音源の読み込み、音符の配置、音素の選択とタイミング、合成への引数は、すべて一致。
- 波形の差は 16bit で 5 段階以下。無声子音の合成は誤差に敏感で、入力を丸め誤差ほど動かすだけで autau 自身の出力も同じくらい変わる。移植の違いではないと判断した。
- 自前のスプラインと GPL 版の差は、f0・tension の全域で相対誤差 4e-15 以下。
- AddressSanitizer / ThreadSanitizer で、autau 側のコードに指摘なし。

音素化は OpenUtau の presamp 方式（`JapanesePresampPhonemizer`）を移植した。連続音・CVVC・単独音を 1 つで扱える。OpenUtau と意図的に変えた点:

- UST の音量などの指定を、前後に付く子音（`a k`、`- s`）にも適用する。OpenUtau は音符本体にだけ適用し、子音は既定値のままになる
- `- s` の長さを決めるとき、直前の音符が「+」で伸びている分も数える

本物の UTAU 音源ではまだ試していない。手元環境に移ってから確認する。

M1 の時点で反映していないもの（最初の 2 つは OpenUtau の WORLDLINE-R も同じ）:

- UST の `PreUtterance` / `VoiceOverlap` / `Envelope`。oto.ini から計算し直した値を使う
- フラグ `g` / `B` / `H` と `Modulation`。使うのは `P` と `t` だけ。`g` は後で自前で対応したい
- wav 以外の音声ファイル
- 音源の voice color（`強` など）の選択。UST には指定がない
- ピッチやダイナミクスの曲線（UST にはなく、編集画面を作るときに必要になる）

### M2 の結果

**構成**: `RenderSession`（Swift）が譜面の変化を受け取り、音が変わったフレーズだけを裏で合成する。できた順に、変更不可の「曲の状態」として `CRenderKernel`（C）へ渡す。オーディオスレッドで動くのは `ark_process` だけで、確保・解放・ロックをしない。使い終わった状態は返却用の列に積み、解放は別のスレッドで行う。

- 位置を変えただけのフレーズ、取り消し（undo）で元に戻したフレーズは合成し直さない。再生位置から先を優先する。
- ホストの拍位置に追従する。シーク・ループ・停止・音声の差し替えでは 5 ms のクロスフェードを入れる。2 ms 未満のずれはホスト側の丸めとみなす。
- ホストと曲のテンポが違うことを検知し、状態として返す。
- オフラインバウンスでは `waitUntilFinished` で完了を待つ。描画スレッドから呼んでよいかは Mac で確認する。
- 音源の分析結果を最大 128 MB まで使い回す。音の高さや長さには依存しないので、同じエイリアスの音符で共有できる。

**速度**（この環境の 4 コア、機械で作った CVVC 音源、848 音符・約 4 分の曲、48 kHz）: 曲全体 4.7 秒、4 秒のフレーズの中の 1 音を直したとき 0.25 秒。音の種類が多い本物の音源では、初回はこれより遅くなる。

ホストを模したテストで、シーク・停止・編集を同時に行っても、最後は一括で合成した音と完全に一致する。合成結果のディスク保存はまだなく、プロジェクトを開くたびに合成し直す。

### AU の土台

`autau.component`（AUv2）を、Mac がなくても大部分を試せる形で作った。

- `CAudioUnit`（C）: ホストとの約束事。プロパティ、状態の保存、描画の呼び出しを扱い、曲や音源のことは知らない。Apple のヘッダの代わりに、Linux では `CAppleAudio` の自前の宣言を使う（macOS では本物を使う）。
- `AutauPlugin`（Swift）: `Instrument` が音源・曲・開始位置を持ち、`RenderSession` で鳴らす。画面（`View.swift`）は macOS でだけビルドされ、今は音源と曲（UST / MIDI）を選び、歌詞を流し込み、状態を見るだけ。
- `CAudioUnitHost`（C）: テスト用の模擬ホスト。`auval` のように、正しい使い方と間違った使い方の両方を試す。
- 保存する状態は、音源フォルダのパス、曲（音符・歌詞・テンポ）、開始位置。音源と合成した音声は含めない。音源が見つからなくても曲とパスは失わない。
- オフライン描画のときだけ、描画の呼び出しの中で合成の完了を待つ。
- Logic から届く MIDI ノートは受け取るだけで、音は出さない。
- 音源や UST が壊れていても、ホストを巻き込んで落ちてはならない。数値は読み込みと合成の前に常識的な範囲へ収め（`Score.limited`）、10 分を超えるフレーズは合成しない。`DamagedFileTests` が壊れたファイルを作って確かめる（`AUTAU_DAMAGE` で件数を増やせる）。
- `tools/build-component.sh --install` で組み立てて入れる。
- 画面は `Instrument` のポインタを独自のプロパティ（`kAutauProperty_Core`）で受け取る。画面とプラグインが同じプロセスにあることが前提。
- 閉じた後も画面や裏の処理が `Instrument` を持ち続けることがあるので、`aau_unit` のメモリは参照がなくなるまで残す。

**macOS の CI での結果**（macOS 26、Apple Silicon、Swift 6.3.3、コミット `057efc3`）: ビルドとテスト（90 件）、`auval` の全項目に合格し、`tools/check-view.swift` で画面も開けた。画面の画像は、その回の Artifacts の `check-view` にある。Logic では一度も動かしていない。

### 編集の土台と MIDI

- `ScoreEditing.swift` が編集操作（追加、削除、移動、長さ、歌詞の流し込み）、`Instrument` が元に戻す・やり直しを持つ。画面はこれを呼ぶだけにする。
- 歌詞は、1 音に 1 文字ずつ入れる（小さいかなは前に付け、句読点は捨て、ローマ字は空白まで続ける）。「ー」は前の音符を伸ばす `+` にする。
- `editScore` は 1 回の呼び出しが「元に戻す」1 回分になる。ドラッグ中は画面側で仮の表示をし、離したときに 1 回だけ呼ぶ。履歴は 200 回分で、保存しない。
- MIDI ファイルは、トラックごと（1 トラックならチャンネルごと）に 1 パートとして読む。和音は最高音だけ、重なりは後の音を優先する。歌詞イベントがあれば使い、なければ「あ」にする。

## 5. 分かっている落とし穴

- **`spline.h` は GPL v2+。** worldline の tension 計算（`model/effects.cpp`）1 か所だけで使われている。worldline-kit で自前の実装に置き換えた。エンジンを更新するときも、このファイルを持ち込まない。
- **WORLD の乱数はグローバル変数。** 並列に呼ぶとデータ競合になり、結果も再現しない。worldline-kit で `thread_local` に変えてある。
- **丸めの違い。** .NET の `Math.Round` は既定で偶数丸め、Swift の `rounded()` は四捨五入。`.toNearestOrEven` を使う。
- **ファイル名の NFC/NFD。** oto.ini の表記と実ファイル名の正規化が食い違うことがある。本家も個別に対処している。
- **「〜」の変換先。** Shift-JIS の波ダッシュは、環境により別の文字になりうる。macOS でも同じ結果になるか確認する。
- **外部 resampler は「いつか」。** 外部プロセスの起動とファイル受け渡しが前提で、AU から直接は動かしにくい。合成部をフレーズ単位の差し替え可能な部品にしておき、後から足せるようにする。

ライセンス: OpenUtau は MIT、WORLD / libpyin / libgvps は BSD 系で、著作権表示を同梱すればよい。音源は配布者ごとの規約があるので、リポジトリには入れない。

## 6. AU の形式

**AUv2（`.component`）を第一候補**とする。

- Xcode プロジェクトなしで、コマンドラインツールだけで組み立てられる見込み。
- AUv3 は必ず App Sandbox に入り、ユーザーが選んだフォルダをプロジェクト再読み込み時に開けなくなる問題が報告されている（資料: [Apple Developer Forums](https://developer.apple.com/forums/thread/679409)）。音源フォルダを読む本プラグインとは相性が悪い。
- ただし、Apple Silicon の Logic はプラグイン全般をサンドボックスで動かすという報告もある（資料: [JUCE Forum](https://forum.juce.com/t/auv2-and-auv3-compatibility/56300)）。AUv2 でどこまで読めるかは要実機確認。

テンポにも制約がある。AU が受け取れるのは**現在位置のテンポと拍だけ**で、曲全体のテンポ変化は分からない（資料: [FB25609451](https://developer.apple.com/forums/thread/858067)）。最初は、読み込んだ UST / MIDI に書かれたテンポ（途中の変化も含む）で合成し、Logic と食い違えば画面で警告する。

### Mac で最初に確かめること

AU の土台（4 章）を Logic に入れて、編集画面より先に次を調べる。結果次第で設計が変わる。

1. Swift を含む `.component` をコマンドラインだけで作り、`auval` と Logic に認識させられるか（`auval` までは CI で確認済み。残りは Logic）
2. `~/Library` 配下、任意のフォルダ、外付けディスクのファイルを読めるか
3. 再生位置・拍・テンポ・ループが正しく取れるか。停止中や途中からの再生ではどうか
4. リージョンの note が正しい拍で届くか（キャプチャ方式の可否）。今は届いた note を捨てているので、調べるには記録する処理を足す
5. オフラインバウンスを検知でき、合成完了まで待てるか
6. 状態の保存・復元と、SwiftUI の画面表示
7. **プラグインの画面で日本語入力ができるか。** VoiSona の FAQ によると、Apple Silicon の Logic ではプラグインに文字入力やショートカットが届かないことがある（資料: 上の表のリンク先）。歌詞編集の成否に関わる。駄目なら別ウィンドウや別アプリでの編集を検討する
8. 画面で曲や音源を変えたとき、Logic がプロジェクトを「変更あり」とみなすか。公式の決まりが見つからず、`ClassInfo` と `PresentPreset` の変更通知で代用している

### 配布

配布できる前提で進める。実現の障壁になるなら個人利用に切り替える。

- `build-component.sh` は `CODESIGN_IDENTITY` がなければ、その Mac 限りの署名をする。公証と、Intel Mac 用のビルドは用意していない。
- Developer ID で署名・公証し、Mac App Store を使わずに配る。App Store で配るには AUv3 が必要になるため、当面は目指さない。
- ソースコードは MIT で公開している。著作権表示は `THIRD_PARTY_NOTICES.md` にまとめる。

## 7. 進め方

| 段階 | 内容 | 場所 |
|---|---|---|
| M0（済） | パッケージの土台、エンジン組み込み（GPL 除去・乱数修正）、正解データ生成ツール | Linux |
| M1（済） | CLI で UST → wav。歌詞をそのまま音素として使い、OpenUtau と比較 | Linux |
| M1.5（済） | 音素化（単独音 → 連続音の変換、CVVC、presamp）を追加 | Linux |
| M2（済） | フレーズの差分合成、キャッシュ、再生位置に追従するプレイヤー（ホストを模擬してテスト） | Linux |
| M3a（済） | AU の土台。模擬ホストでテストし、macOS の CI で `auval` にかける | Linux + CI |
| M3b | 6 章の実機確認と、Logic での再生・保存・バウンス | **Mac** |
| M4 | 編集画面 | **Mac** |

CI: `.github/workflows/macos.yml` が macOS でビルドとテストをし、`auval` と画面の表示も確かめる。手動で起動したときだけ動く。普段のテストは手元で回す。

## 8. 機能スコープ

最終的には単独音・連続音・CVVC のすべてに対応する。最初の版は、不確実性が最も低い範囲に絞る。

**最初の版は「既存の UST を読み込んで、Logic で鳴らす」。** UST の歌詞には、音源のエイリアス（`あ` や `a か`）がそのまま書かれていることが多い。その場合は歌詞をそのまま音素として使えばよく、音素化の実装なしで単独音・連続音・CVVC のどれも鳴らせる。OpenUtau の `DefaultPhonemizer` も同じ動作をする。

| 区分 | 機能 |
|---|---|
| 最初の版 | UST の読み込み（音符・歌詞・ピッチベンド・ビブラート・エンベロープ・テンポ）、UTAU 音源、マルチピッチ (prefix.map)、WORLDLINE-R、開始小節の指定、譜面の表示と歌詞の修正、保存とバウンス。1 インスタンス 1 声 |
| 次 | 音素化（連続音、CVVC、presamp。済）、MIDI ファイルの読み込み（済。パートの選択はまだ）、プラグイン内での音符の追加・移動・長さ変更（操作は済、画面はまだ）、USTX の読み込み |
| その後 | ピッチ・ビブラート・各種カーブの編集、ボイスカラー、再生中の MIDI の取り込み、WORLDLINE-R1.1 / R2 |
| いつか | 外部 resampler / wavtool |
| やらない（異論があれば見直す） | DiffSinger などの AI 音源、日本語以外の音素化、UTAU プラグイン、Expression Graph やスクリプト、複数トラックとミキサー、音源の作成・oto 編集、Windows / Linux 版 |

「本家と同じ音」は、WORLDLINE-R 選択時の OpenUtau と聴感上同じであることを目標とし、波形のビット一致は求めない。

検討した代案: OpenUtau には DAW 連携 API（v1.3）があり、音声を受け取って流すだけの AU なら、はるかに小さく作れる。ただし OpenUtau を常に起動しておく必要があり、Logic 単体では完結しないため採らない。

## 9. Mac で始めるとき

ここまではすべて Linux のクラウド環境で作った。Logic と本物の UTAU 音源では、まだ一度も試していない。

1. `swift test -c release -Xswiftc -enable-testing` が通ることを見る。
2. `tools/build-component.sh --install` で入れ、`auval -v aumu utau Astj` を通す。
3. 本物の音源の前に、機械で作った音源で Logic を試す。`swift run -c release autau-cli make-test-data <フォルダ>` で音源と曲ができる。音が出ないときに、原因が Logic 側か音源側かを分けられる。`plain.ust` の「ゑ」は、わざと入れた歌えない音なので、1 件出るのが正しい。
4. 6 章の「Mac で最初に確かめること」を上から調べ、結果を 6 章に書く。編集画面（M4）の作り方は 2 と 7 の結果で変わるので、先に作り始めない。
5. 本物の音源で CLI から wav を作り、同じ UST を OpenUtau の WORLDLINE-R で鳴らしたものと聴き比べる。単独音・連続音・CVVC を 1 つずつ試す。見る点:
   - 音源が読めるか（文字コード、濁点や「〜」を含むファイル名）
   - 「歌えない音」が出ないか。CLI は `unknownAlias` として音符ごとに表示する
   - 初めて合成するときの待ち時間

うまくいかなかったときの案（どれも試していない）:

- 音源フォルダを読めない: 読める場所へ音源をコピーして使う、または合成を別のプロセスに分ける
- 歌詞を入力できない: 別ウィンドウか別アプリで編集する
- プロジェクトが「変更あり」にならない: ホストから見えるパラメータを 1 つ用意し、編集のたびに動かす

### 残っている作業

- M4 の編集画面: 譜面の表示、音符の追加・移動・長さ変更、音符ごとの歌詞の修正。操作の中身は `ScoreEditing.swift` にある
- MIDI ファイルのパートの選択（今は最初のパートだけ）。読み込んだときのお知らせが、失敗と同じ赤い字で出るのも直す
- USTX の読み込み
- 合成結果のディスク保存（今はプロジェクトを開くたびに合成し直す）。本物の音源で待ち時間が気になるなら優先する
- 4 章の「M1 の時点で反映していないもの」
