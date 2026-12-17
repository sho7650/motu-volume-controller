# ADR-0006: SwiftPM でビルドし、.app はスクリプトで組み立てる

- 状態：Accepted（2026-12-15 利用者承認。起案 2026-12-15。2026-12-16 署名を Developer ID に改訂、利用者承認）
- 関連：[設計書 §12](../design/phase3-design.md)

## 背景

メニューバー常駐（Dock に出さない）と URL スキームの登録には、Info.plist を持つ .app が要る。SwiftPM だけでは .app を作れない。仕様は、Codex・Claude のどちらでもビルドできること、Homebrew を使わないことを求めている。

## 決定

- コードはすべて SwiftPM のパッケージに置く（MOTUProtocol、MOTUControl、MOTUVolumeApp、motu-vol）。
- `scripts/make-app.sh` が `swift build -c release` の結果と Info.plist（LSUIElement、CFBundleURLTypes）から .app を組み立てる。
- 署名は Developer ID Application の証明書（チーム `<チーム ID>`）で行い、Hardened Runtime を有効にする。権限は App ID（`<チーム ID>.<バンドル ID>`）・チーム ID・Keychain のアクセスグループ（`<チーム ID>.<バンドル ID>`）だけ。Developer ID のプロビジョニングプロファイルを `Contents/embedded.provisionprofile` に入れる（ADR-0005 の data protection keychain のため）。
- プロファイルはリポジトリに入れない。置き場所はスクリプトに環境変数か、リポジトリに入れない設定ファイルで渡す。
- Xcode のプロジェクトは置かない。公証はしない。配布は自分の Mac だけ。

## 採らなかった案

| 案 | 採らなかった理由 |
|---|---|
| Xcode のプロジェクト | プロジェクトファイルの差分が読みにくく、エージェントの編集に向かない |
| XcodeGen などの生成ツール | 追加のインストールが要る（Homebrew は使わない） |

## 結果

- 悪い点：証明書の更新（期限 2027-02-01）のたびに、プロファイルの作り直しが要る。`SMAppService` によるログイン時の起動は Phase 4 で確かめる。
- 改訂の経緯（2026-12-16）：当初はアドホック署名の予定だったが、ADR-0005 の data protection keychain に権限とプロファイルが要るため、Developer ID の署名に変えた。
