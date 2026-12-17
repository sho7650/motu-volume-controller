# MOTU Volume

MOTU UltraLite-mk5 の **Main Out の音量**（前面の MAIN VOL ノブと同じ値）を、音声の経路に触れずに操作する macOS のメニューバーのアプリです。

メニューバー、Stream Deck、TourBox、Raycast、ターミナルから操作できます。

[English README](README.md)

> **非公式のアプリです。** MOTU, Inc. とは関係がなく、MOTU, Inc. の承認やサポートも受けていません。MOTU と UltraLite は MOTU, Inc. の商標です。公開されていないローカルの仕組みを使っているため、ファームウェアやソフトウェアの更新で動かなくなることがあります。

## できること

- **メニューバー**：システムの「サウンド」のような音量のスライダーとミュートのスイッチ。音量が変わると、どこで変えたか（本体のノブ・コントローラー・このアプリ）に関係なく、アイコンが一瞬 ↑/↓ になります。
- **音量の上限**：上限（初期値 −40 dB）より上には上げられません。
- **URL スキーム** `motuvol://`：Stream Deck・TourBox から操作します。ランダムなトークンが必須です。
- **CLI** `motu-vol` と **Raycast** のスクリプト：ローカルの Unix ドメインソケットでアプリに依頼します。
- **ログイン時の起動**（選んだときだけ）、日本語・英語の表示（システムの言語に合わせる）。

## 安全の考え方

スピーカーから大きな音が出ることを一番の危険と考え、慎重な作りにしています（[ADR-0003](docs/adr/0003-safety-model.md)）。

- 操作は 1 dB ずつの上げ下げだけで、「−30 dB にする」のような指定はできません。
- 起動・つなぎ直し・スリープからの復帰では書き込みません。保存した音量を書き戻すこともしません。
- 今の値が分からないとき、接続が切れているとき、想定と違う機器のときは書き込みません。
- 上げる操作には速さの制限があり、ノブなどで音量が変わった直後は断ります。
- 依頼は 1 つずつ順に処理します。古い依頼は捨て、書き込みは送り直しません。
- ミュート中に上げてもミュートは解除しません。音量が上限を超えているときは、ミュートを解除できません。
- 書き込みのたびに、もう 1 本の接続で値を読み直して反映を確かめます。

安全の規則は、入出力を持たない中核のモジュール（`MOTUControl`）にまとめ、テストで確かめています。テストは実機に接続しません。

## 必要なもの

- macOS 14 以降、Swift 6（Xcode 16 以降）
- USB で接続した MOTU UltraLite-mk5 と、MOTU のソフトウェア（`127.0.0.1:1281` で待ち受ける `MOTUWebSocketProxy` が含まれます）
- 動作を確かめた環境：ファームウェア 2.1.2、ドライバー 2.0.4
- アプリを組み立てるための Apple Developer のアカウント。本体のパスワードのハッシュと URL のトークンを data protection keychain に保存するため、Developer ID の署名とプロビジョニングプロファイルが必要です（[ADR-0005](docs/adr/0005-credential-storage.md)、[ADR-0006](docs/adr/0006-packaging.md)）。

## ビルド

```shell
swift build
swift test
```

署名したアプリを作る手順：

1. Apple Developer で App ID（`<チーム ID>.<バンドル ID>`）と、それ用の Developer ID のプロビジョニングプロファイルを作ります。
2. `scripts/signing.local.example` を `scripts/signing.local` にコピーし、自分の値に書き換えます。このファイルは Git に入りません。
3. `scripts/make-app.sh` を実行します。`dist/MOTUVolume.app` ができ、CLI は `Contents/MacOS/motu-vol` に入ります。

## 使い方

### 本体のパスワード

本体に Device Password を設定している場合は、メニューの「設定」→「パスワードを設定…」で入力します。保存するのは SHA-256 のハッシュだけで、Keychain（この Mac のみ・ロック解除中のみ・同期なし）に置きます。

### URL スキーム（Stream Deck・TourBox）

「設定」→「URL の設定…」でトークンを作り、ボタンごとに次のどれかを設定します。

```
motuvol://volume/up?steps=1&token=<トークン>
motuvol://volume/down?steps=1&token=<トークン>
motuvol://mute/on?token=<トークン>
motuvol://mute/off?token=<トークン>
motuvol://mute/toggle?token=<トークン>
```

- `steps` は、上げるときは 1、下げるときは 1〜3 です。
- Stream Deck では「システム」→「Website」を使います。「開く」はファイル用で、URL を渡しません。
- TourBox では「Open」に URL を設定します。

### CLI と Raycast

```shell
motu-vol status          # ok -48 dB muted=false
motu-vol down 2
motu-vol up
motu-vol toggle-mute
```

CLI は、起動中のアプリに `~/Library/Application Support/MOTU Volume/control.sock` で依頼します。フォルダーは `0700`、ソケットは `0600` で、接続してきた相手の利用者 ID も確かめます。

Raycast では、`scripts/raycast` を Script Commands のフォルダーとして追加します。スクリプトは CLI を `/Applications/MOTUVolume.app`、このリポジトリの `dist/` の順に探します。環境変数 `MOTU_VOL` で CLI の場所を指定することもできます。

### ログ

接続、準備状態の変化、スリープと復帰、書き込み（【書き込み】の印つき）をログに残します。

```shell
log show --last 1d --predicate 'subsystem == "<バンドル ID>" AND category == "session"'
```

## 構成

| パス | 内容 |
|---|---|
| `Sources/MOTUProtocol` | フレームの解読、パスワードの認証、書き込みの計画 |
| `Sources/MOTUControl` | 入出力を持たない中核：準備完了・上限・直列・頻度、URL と CLI の解釈、表示の文言 |
| `Sources/MOTUTransport` | WebSocket の接続、Keychain、本体の検出（Core Audio） |
| `Sources/MOTULocalControl` | CLI とアプリのあいだの Unix ドメインソケット |
| `Sources/MOTUVolumeApp` | メニューバーのアプリ |
| `Sources/motu-vol` | CLI |
| `Sources/motu-probe` | 調査と検証の道具 |
| `docs/` | 設計書、ADR、実機での検証の記録 |
| `scripts/` | アプリの組み立てと署名、アイコン、Raycast のスクリプト |

## 免責

ご自身の責任で使ってください。音量の上限は、スピーカーと耳にとって安全な値にしてください。このソフトウェアは「現状のまま」提供され、いかなる保証もありません。詳しくは [LICENSE](LICENSE) を見てください。

## ライセンス

[MIT](LICENSE)
