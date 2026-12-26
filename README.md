# autau

UTAU 音源を Logic Pro で歌わせる Audio Unit です。開発中です。合成エンジンと音源まわりの処理は [OpenUtau](https://github.com/openutau/OpenUtau) を元にしています。

できること:

- ピアノロールでメロディと歌詞を打ち込む。または UST、USTX、MIDI ファイルを読み込む
- ピッチ（ピッチポイント、ピッチ描画）、ビブラート、音素の位置とエイリアス、表情カーブ（DYN、GENC など）、voice color を編集する
- 単独音、連続音、CVVC の UTAU 音源で歌わせる。合成方法は WORLDLINE-R、WORLDLINE-R1.1、CLASSIC から選ぶ

Logic を使わず、単独で動く iPad アプリもあります。

Logic Pro では、プラグインの画面を開き、音源を選んで歌わせるところまで確かめました。再生位置・テンポ・ループへの追従、バウンス、プロジェクトの保存と復元は、自動テストだけで、Logic ではまだ確かめていません。対応しているのは日本語の音源で、1 つのプラグインで歌うのは 1 声です。設計と進み具合は [docs/design.md](docs/design.md) にあります。

## Audio Unit

macOS 13 以降と Swift 6（Xcode のコマンドラインツール）が必要です。次のコマンドで組み立てて、自分のアカウントのプラグインフォルダに入れます。

```
tools/build-component.sh --install
auval -v aumu utau Astj
```

ソフトウェア音源の「astj」の中に「autau」として現れます。音源フォルダを選び、曲を打ち込むか読み込んで、Logic を再生すると歌います。Logic の MIDI リージョンや鍵盤では歌いません。

- 音源を選ぶと、macOS がフォルダへのアクセスを確認することがあります。許可すると読めます。
- テンポは autau の曲のものを使います。Logic のテンポと同じにしてください。違うと画面で知らせます。
- 歌詞は macOS 標準の日本語入力で入れられます。ATOK は、プラグインを動かす macOS の仕組みの制約で使えず、英字のまま入ります。その場合は、画面の設定で「ローマ字の歌詞をかなに変換」をオンにしてください。
- まだ合成できていない音符は灰色になり、その間は鳴りません。合成した音は保存しないので、プロジェクトを開くたびに合成し直します。

## 合成方法

音源のメニューの「レンダラー」で、OpenUtau と同じ WORLDLINE-R と CLASSIC から選べます。CLASSIC では Wavtool も選べます。初期値は WORLDLINE-R です。プラグインや iPad アプリを組み立てる前に次のコマンドで分離モデルと ONNX Runtime を取得しておくと（約 180 MB）、WORLDLINE-R1.1 も選べます。

```
tools/fetch-hnsep.sh
```

R1.1 は、初めて使う音の準備に 1 つ 1 秒ほどかかります。iPad のプラグインでメモリが足りないと出たときは、アプリの音源の一覧で音源を長押しし、「WORLDLINE-R1.1 の準備」をしてください。

CLASSIC の Resampler に hifisampler も加えるには、代わりに次のコマンドを使います（R1.1 に要るものも入ります。合わせて約 280 MB）。合成には時間がかかり、曲を読み込んですぐ再生すると、ほとんど鳴りません。

```
tools/fetch-hifisampler.sh
```

**hifisampler を組み込んだプラグインやアプリは、営利目的で使ったり配ったりできません。** 使っているボコーダーが非営利限定（CC BY-NC-SA 4.0）のためです。取得した後で外して組み立てるときは、`AUTAU_HIFI=no tools/build-component.sh` のようにします。

## iPad アプリ

プラグインと同じ画面で曲を編集し、単独で鳴らし、保存して、wav に書き出せます。主にシミュレータで確かめていて、実機でも起動します。できる範囲で保守しています。組み立てには Xcode が必要です。

```
tools/run-ipad-app.sh <シミュレータの UDID>
tools/run-ipad-app.sh --device <iPad の UDID>  # 実機。この Mac にあるプロファイルで署名する。AUv3 は含まない
```

音源は、zip ファイルか、`oto.ini` のあるフォルダのまま取り込めます。初めて開いたときは、機械で作ったテスト用の音源が入ります。

シミュレータでは、AUv3 のソフトウェア音源「autau」も一緒に入ります（試作）。アプリに取り込んだ音源と曲を、DAW の中から選べます。確かめたのは、シミュレータと下の簡単なホストだけです。

```
tools/run-ipad-app.sh --host <シミュレータの UDID>
```

## コマンドラインツール

macOS と Linux で動きます。

```
swift run -c release autau-cli render <音源フォルダ> <曲.ust、.ustx、.mid> <出力.wav>
```

日本語の歌詞（かな・ローマ字）は、音源に合わせて連続音（`a か`）、CVVC（`a k` + `か`）、単独音のエイリアスに変換します。音源の `presamp.ini` にも対応しています。はじめからエイリアスで書かれた UST はそのまま歌います。変換を止めたいときは `--aliases` を付けます。`--classic <convergence、coalesce、simple のどれか>` を付けると CLASSIC で、`--r11 app/Frameworks` を付けると、上のコマンドで取得したものを使って WORLDLINE-R1.1 で合成します。

手元に音源がなくても、機械で作ったテスト用の音源と曲で試せます。

```
swift run -c release autau-cli make-test-data /tmp/autau-test
swift run -c release autau-cli render /tmp/autau-test/voicebank /tmp/autau-test/plain.ust /tmp/plain.wav
```

CLASSIC の hifisampler でも歌わせられます。モデルは非営利限定なので、リポジトリには入れていません。先に `tools/fetch-hifisampler.sh` で取得します。

```
swift run -c release autau-cli render --hifisampler app/Frameworks <音源フォルダ> <曲.ust> <出力.wav>
```

## テスト

```
swift test -c release -Xswiftc -enable-testing
```

OpenUtau の計算結果（`Tests/AutauCoreTests/Reference`）と比較します。OpenUtau を手元に置けば、波形の 1 サンプルずつの比較もできます。手順は [tools/reference](tools/reference/README.md) にあります。

## ライセンス

[MIT](LICENSE)。ただし Hifisampler を組み込むときにリンクする [ou-render-kit](https://github.com/astj/ou-render-kit) の `COuHifisampler` は Apache License 2.0 です。取り込んでいる他のソフトウェアの表示は [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) にあります。音源は含みません。UTAU 音源を使うときは、それぞれの利用規約に従ってください。
