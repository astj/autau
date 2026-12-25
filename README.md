# autau

UTAU 音源を Logic Pro で歌わせる Audio Unit を目指す、開発初期のプロジェクトです。合成エンジンと音源まわりの処理は [OpenUtau](https://github.com/openutau/OpenUtau) を元にしています。

**プラグインはまだありません。** 今できるのは、UST と UTAU 音源から wav を書き出すコマンドラインツールだけです。設計と進み具合は [docs/design.md](docs/design.md) にあります。

## 使い方

Swift 6 が必要です。macOS 13 以降向けですが、今のところ Linux でだけ動作を確認しています。

```
swift run -c release autau-cli render <音源フォルダ> <曲.ust> <出力.wav>
```

歌詞はそのまま音源のエイリアスとして探します。単独音の UST を連続音の音源で歌わせるような変換は、まだできません。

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
