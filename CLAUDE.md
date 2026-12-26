# autau の開発メモ

UTAU 音源を Logic Pro で歌わせる Audio Unit。使い方は [README.md](README.md)、設計・決定の理由・進み具合は [docs/design.md](docs/design.md)。**作業の前に design.md を通しで読む。** Mac で始めるときは、その 9 章から。

## 進め方の決まり

- 開発は `main` に直接 commit / push してよい。捨てるかもしれない変更だけブランチに分ける。PR は頼まれたときだけ作る。
- GitHub Actions（`macos.yml`、手動起動）は、ここぞの時だけ使う。普段の確認は手元で済ませる。
- キリのいいところでコードレビューをかけ、指摘を直す。
- 会話と文書は日本語、コード中のコメントとコミットメッセージは英語。
- 決めたことや確かめたことは design.md に残す。「確認済み」「資料」「要実機確認」を区別して書く。
- OpenUtau の実装について気になった点や所見は、リポジトリ（文書、コメント、コミットメッセージ）ではなく、Claude のドキュメント「OpenUtau 確認メモ」に書く。リポジトリには、autau がどう動くかだけを書く。

## してはいけないこと

- **GPL のコードを入れない。** 特に OpenUtau の `cpp/worldline` にある `spline.h`（合成エンジンは [worldline-kit](https://github.com/astj/worldline-kit) にあり、そこで外してある）。このリポジトリは MIT で公開している。取り込んだコードは `THIRD_PARTY_NOTICES.md` に書く。
- **音源、他人の UST、それらから作った wav を commit しない。** 手元の音源で試した結果も同じ。テストには `AutauTestKit` が作る音源を使う。
- **壊れたファイルでホストを落とさない。** 読み込んだ数値は、使う前に範囲を確かめる。読み込む形式を増やしたら `DamagedFileTests` にも足す。
- **オーディオスレッド（`ark_process` と、描画の呼び出し）で、確保・ロック・Swift の実行をしない。** 例外はオフライン描画で合成を待つときだけ。
- **ロックを持ったままホストを呼ばない。** `Instrument.onChange` の先はホストのコードで、ここへ戻ってくることも、別のロックを待つこともある。

## 構成の決まり

- `AutauCore` は譜面・音源・合成・再生だけを持ち、Audio Unit にも画面にも依存させない。`Instrument` もホストと画面を知らない。
- `AutauHifi`（Apache 2.0 の `COuHifisampler` をリンクする薄い包み。それ自体に Apache のコードはない）には、ほかのターゲットを依存させない。使うのは CLI とテスト、組み込むと決めたアプリとプラグインだけ（`AUTAU_HIFI` のとき。design.md 11 章）。非営利限定のボコーダーは commit しない。
- `AutauEditor` は `Instrument` と編集画面。プラグインと iPad アプリ（`app/`）が同じ画面を開くので、どちらで動いているかで分けるのは `EditorPlayer` の有無だけにする。
- iPad の AUv3 は `AutauUnit` と `CAudioUnitV3`、拡張とホスト役は `app/`。Mac の v2 と種別・保存する状態を揃える（design.md 6 章）。
- Linux でビルドされないのは、`AutauEditor` の SwiftUI を使うファイル（`EditorModel`、`EditorView`、`EditorTools`、`PianoRollView`、`LaneView`、`VoiceView`）、`Sources/AutauPlugin/View.swift` と、それを呼ぶ `Factory.swift` の数行、`AutauUnit` と `CAudioUnitV3` の中身、`app/`。計算や判断はここに置かず、`PianoRollLayout` のように Linux でもテストできる側に置く。
- 合成方法を足すときは design.md の「合成方法の選択」。ONNX Runtime を使うのは `AutauOnnx` だけにし、`AutauCore` には入れない。拡張はメモリの上限が小さいので、増やす変更をしたら 10 章の「メモリ」のやり方で測る。
- 合成エンジン（C/C++）、フレーズの伸縮とクロスフェード（`CPhrase`）、分離モデルの前後の計算は worldline-kit、CLASSIC の wavtool と Hifisampler の計算は ou-classic-kit を直し、`Package.swift` の `revision` を上げる。手元で試すときは `swift package edit <パッケージ名> --path <フォルダ>`。
- 音は OpenUtau（WORLDLINE-R）に合わせる。変えるときは意図した違いとして design.md に書く。
- .NET の `Math.Round` は偶数丸めなので、移植では `.rounded(.toNearestOrEven)` を使う。
- Linux 用の `CAppleAudio` は Apple のヘッダの代わりの自前の宣言。必要になったものだけ足す。ヘッダの中身を写さない。
- 保存する形（`Instrument.Document`、`Score`）を変えるときは、前の版で保存したものが読めるようにする。読めなくなるなら `SavedState.currentVersion` を上げる。

## コマンド

```
swift build --build-tests -c release -Xswiftc -enable-testing
swift test --skip-build -c release -Xswiftc -enable-testing
```

- release で回す（debug では合成が遅い）。
- 合成・再生・C のコードを変えたら、`--sanitize address` と `--sanitize thread` でも回す。`--scratch-path` でビルド先を分けると同時に回せる。
- 読み込みを変えたら `AUTAU_DAMAGE=<件数>` を付けて、壊れたファイルのテストを増やす。
- 合成や音素化を変えたら、OpenUtau 本体とも比べる（[tools/reference](tools/reference/README.md)）。普段のテストは、リポジトリにある 6 曲分の値だけを見る。
- Mac で組み立てて確かめる: `tools/build-component.sh --install && auval -v aumu utau Astj && swift tools/check-view.swift`
- iPad アプリを組み立ててシミュレータで開く: `tools/run-ipad-app.sh <UDID> [-song plain]`（曲の名前は `SampleSongs`）。AUv3 はホスト役で開く: `tools/run-ipad-app.sh --host <UDID>`
- macOS の CI: `gh api -X POST repos/astj/autau/actions/workflows/macos.yml/dispatches -f ref=main`

## 画面の名前

パラメータや道具の名前は UTAU / OpenUtau のものをそのまま使う。わかりやすく言い換えない。説明はツールチップなどの補助情報で出す。合成に反映されない設定は画面に出さない。
