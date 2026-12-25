# autau

UTAU 音源を Logic Pro で歌わせる Audio Unit を目指す、開発初期のプロジェクトです。合成エンジンと音源まわりの処理は [OpenUtau](https://github.com/openutau/OpenUtau) を元にしています。

今できるのは、UST や MIDI ファイルのメロディを読み込み、歌詞を入れて、UTAU 音源で鳴らすところまでです。Audio Unit は macOS の自動テストで Apple の検証ツール `auval` に合格していますが、**Logic Pro での動作はまだ確認していません。** 音符を編集する画面もまだありません。設計と進み具合は [docs/design.md](docs/design.md) にあります。

## Audio Unit

macOS 13 以降と Swift 6（Xcode のコマンドラインツール）が必要です。次のコマンドで組み立てて、自分のアカウントのプラグインフォルダに入れます。

```
tools/build-component.sh --install
auval -v aumu utau Astj
```

ソフトウェア音源の「astj」の中に「autau」として現れます。音源フォルダと、UST か MIDI ファイルを選ぶと、Logic の再生位置に合わせて歌います。テンポは曲のファイルに書かれたものを使うので、Logic のテンポを同じにしてください。

## コマンドラインツール

macOS と Linux で動きます。

```
swift run -c release autau-cli render <音源フォルダ> <曲.ust または 曲.mid> <出力.wav>
```

日本語の歌詞（かな・ローマ字）は、音源に合わせて連続音（`a か`）、CVVC（`a k` + `か`）、単独音のエイリアスに変換します。音源の `presamp.ini` にも対応しています。はじめからエイリアスで書かれた UST はそのまま歌います。変換を止めたいときは `--aliases` を付けます。

手元に音源がなくても、機械で作ったテスト用の音源と曲で試せます。

```
swift run -c release autau-cli make-test-data /tmp/autau-test
swift run -c release autau-cli render /tmp/autau-test/voicebank /tmp/autau-test/plain.ust /tmp/plain.wav
```

## テスト

```
swift test -c release -Xswiftc -enable-testing
```

OpenUtau の計算結果（`Tests/AutauCoreTests/Reference`）と比較します。OpenUtau を手元に置けば、波形の 1 サンプルずつの比較もできます。手順は [tools/reference](tools/reference/README.md) にあります。

## ライセンス

[MIT](LICENSE)。取り込んでいる他のソフトウェアの表示は [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) にあります。音源は含みません。UTAU 音源を使うときは、それぞれの利用規約に従ってください。
