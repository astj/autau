# autau

UTAU 音源を Logic Pro で歌わせる Audio Unit を目指す、開発初期のプロジェクトです。合成エンジンと音源まわりの処理は [OpenUtau](https://github.com/openutau/OpenUtau) を元にしています。

今できるのは、ピアノロールでメロディを打ち込むか UST、USTX、MIDI ファイルから読み込み、歌詞を入れて、UTAU 音源で鳴らすところまでです。Logic を使わずに試せる iPad アプリもあります。Audio Unit は macOS の自動テストで Apple の検証ツール `auval` に合格していますが、**Logic Pro での動作はまだ確認していません。**設計と進み具合は [docs/design.md](docs/design.md) にあります。

## Audio Unit

macOS 13 以降と Swift 6（Xcode のコマンドラインツール）が必要です。次のコマンドで組み立てて、自分のアカウントのプラグインフォルダに入れます。

```
tools/build-component.sh --install
auval -v aumu utau Astj
```

ソフトウェア音源の「astj」の中に「autau」として現れます。音源フォルダと、UST・USTX・MIDI のどれかのファイルを選ぶと、Logic の再生位置に合わせて歌います。テンポは曲のファイルに書かれたものを使うので、Logic のテンポを同じにしてください。

## 合成方法

OpenUtau と同じ WORLDLINE-R と CLASSIC から選べます。CLASSIC では Wavtool も選べます。初期値は WORLDLINE-R です。プラグインや iPad アプリを組み立てる前に次のコマンドで分離モデルと ONNX Runtime を取得しておくと（約 180 MB）、WORLDLINE-R1.1 も選べます。

```
tools/fetch-hnsep.sh
```

R1.1 は、初めて使う音の準備に 1 つ 1 秒ほどかかります。iPad のプラグインでメモリが足りないと出たときは、アプリの音源の一覧で音源を長押しし、「WORLDLINE-R1.1 の準備」をしてください。

CLASSIC の Resampler に hifisampler も加えるには、代わりに次のコマンドを使います（R1.1 に要るものも入ります。合わせて約 280 MB）。合成には時間がかかります。

```
tools/fetch-hifisampler.sh
```

**hifisampler を組み込んだプラグインやアプリは、営利目的で使ったり配ったりできません。** 使っているボコーダーが非営利限定（CC BY-NC-SA 4.0）のためです。取得した後で外して組み立てるときは、`AUTAU_HIFI=no tools/build-component.sh` のようにします。

## iPad アプリ

曲を打ち込み、歌詞を入れ、鳴らし、保存して、wav に書き出せます。実機の iPad では、起動することだけを確かめてあります。Xcode が必要です。

```
tools/run-ipad-app.sh <シミュレータの UDID>
tools/run-ipad-app.sh --device <iPad の UDID>  # 実機。この Mac にあるプロファイルで署名する。AUv3 は含まない
```

音源は、zip ファイルか、`oto.ini` のあるフォルダのまま取り込めます。初めて開いたときは、機械で作ったテスト用の音源が入ります。

アプリを入れると、AUv3 のソフトウェア音源「autau」も入ります（試作）。アプリに取り込んだ音源と曲を、DAW の中から選べます。確かめたのは、シミュレータと下の簡単なホストだけです。

```
tools/run-ipad-app.sh --host <シミュレータの UDID>
```

## コマンドラインツール

macOS と Linux で動きます。

```
swift run -c release autau-cli render <音源フォルダ> <曲.ust または 曲.mid> <出力.wav>
```

日本語の歌詞（かな・ローマ字）は、音源に合わせて連続音（`a か`）、CVVC（`a k` + `か`）、単独音のエイリアスに変換します。音源の `presamp.ini` にも対応しています。はじめからエイリアスで書かれた UST はそのまま歌います。変換を止めたいときは `--aliases` を付けます。`--r11 app/Frameworks` を付けると、上のコマンドで取得したものを使って WORLDLINE-R1.1 で合成します。

手元に音源がなくても、機械で作ったテスト用の音源と曲で試せます。

```
swift run -c release autau-cli make-test-data /tmp/autau-test
swift run -c release autau-cli render /tmp/autau-test/voicebank /tmp/autau-test/plain.ust /tmp/plain.wav
```

Classic の hifisampler でも歌わせられます。モデルは非営利限定なので、リポジトリには入れていません。先に `tools/fetch-hifisampler.sh` で取得します。

```
swift run -c release autau-cli render --hifisampler app/Frameworks <音源フォルダ> <曲.ust> <出力.wav>
```

## テスト

```
swift test -c release -Xswiftc -enable-testing
```

OpenUtau の計算結果（`Tests/AutauCoreTests/Reference`）と比較します。OpenUtau を手元に置けば、波形の 1 サンプルずつの比較もできます。手順は [tools/reference](tools/reference/README.md) にあります。

## ライセンス

[MIT](LICENSE)。ただし Hifisampler を組み込むときにリンクする [ou-classic-kit](https://github.com/astj/ou-classic-kit) の `COuHifisampler` は Apache License 2.0 です。取り込んでいる他のソフトウェアの表示は [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) にあります。音源は含みません。UTAU 音源を使うときは、それぞれの利用規約に従ってください。
