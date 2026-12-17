#!/bin/bash
# MOTUVolume.app を組み立てて、Developer ID で署名する（ADR-0006）。
#
# 必要なもの（data protection keychain を使うため。ADR-0005・0006）:
#   - Developer ID Application の証明書
#   - その証明書を含む Developer ID のプロビジョニングプロファイル（App ID <チーム ID>.<バンドル ID>）
# 値は環境変数か scripts/signing.local（リポジトリに入れない。例は scripts/signing.local.example）に書く:
#   MOTU_TEAM_ID              チーム ID（10 文字）
#   MOTU_BUNDLE_ID            バンドル ID（App ID のチーム ID より後ろ）
#   MOTU_PROVISIONING_PROFILE プロファイルの場所
#   MOTU_SIGN_IDENTITY        署名に使う証明書（省略すると "Developer ID Application" で探す）
# 出力: dist/MOTUVolume.app
set -euo pipefail

cd "$(dirname "$0")/.."
readonly APP_NAME="MOTUVolume"
readonly CLI_NAME="motu-vol"

if [[ -f scripts/signing.local ]]; then
    # shellcheck disable=SC1091
    source scripts/signing.local
fi
: "${MOTU_TEAM_ID:?MOTU_TEAM_ID（チーム ID）を指定してください}"
: "${MOTU_BUNDLE_ID:?MOTU_BUNDLE_ID（バンドル ID）を指定してください}"
: "${MOTU_PROVISIONING_PROFILE:?MOTU_PROVISIONING_PROFILE（プロファイルの場所）を指定してください}"
readonly TEAM_ID="$MOTU_TEAM_ID"
readonly BUNDLE_ID="$MOTU_BUNDLE_ID"
readonly SIGN_IDENTITY="${MOTU_SIGN_IDENTITY:-Developer ID Application}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

echo "== プロファイルを確かめる"
security cms -D -i "$MOTU_PROVISIONING_PROFILE" > "$work/profile.plist"
profile_app_id="$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.application-identifier' "$work/profile.plist")"
profile_team="$(/usr/libexec/PlistBuddy -c 'Print :TeamIdentifier:0' "$work/profile.plist")"
if [[ "$profile_app_id" != "${TEAM_ID}.${BUNDLE_ID}" || "$profile_team" != "$TEAM_ID" ]]; then
    echo "プロファイルの App ID・チームが違います: $profile_app_id / $profile_team" >&2
    exit 1
fi

echo "== ビルド（release）"
swift build -c release --product "$APP_NAME"
swift build -c release --product "$CLI_NAME"
bin_dir="$(swift build -c release --show-bin-path)"

echo "== .app を組み立てる"
app="dist/${APP_NAME}.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp scripts/icon/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp "$bin_dir/$APP_NAME" "$app/Contents/MacOS/$APP_NAME"
# CLI（Raycast・ターミナル用）。アプリのソケットに依頼するだけで、本体へは直接つながない。
cp "$bin_dir/$CLI_NAME" "$app/Contents/MacOS/$CLI_NAME"
cp "$MOTU_PROVISIONING_PROFILE" "$app/Contents/embedded.provisionprofile"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>${BUNDLE_ID}</string>
	<key>CFBundleName</key>
	<string>MOTU Volume</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleExecutable</key>
	<string>${APP_NAME}</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>0.1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>CFBundleURLTypes</key>
	<array>
		<dict>
			<key>CFBundleURLName</key>
			<string>${BUNDLE_ID}.control</string>
			<key>CFBundleURLSchemes</key>
			<array>
				<string>motuvol</string>
			</array>
		</dict>
	</array>
</dict>
</plist>
PLIST

echo "== 権限の宣言を作る（App ID・チーム ID・Keychain のアクセスグループ）"
entitlements="$work/MOTUVolume.entitlements"
cat > "$entitlements" <<ENTITLEMENTS
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.application-identifier</key>
	<string>${TEAM_ID}.${BUNDLE_ID}</string>
	<key>com.apple.developer.team-identifier</key>
	<string>${TEAM_ID}</string>
	<key>keychain-access-groups</key>
	<array>
		<string>${TEAM_ID}.${BUNDLE_ID}</string>
	</array>
</dict>
</plist>
ENTITLEMENTS

echo "== 署名（Developer ID・Hardened Runtime）"
# 中の CLI を先に署名する（権限の宣言は付けない）。
codesign --force --options runtime --timestamp=none --identifier "${BUNDLE_ID}.${CLI_NAME}" --sign "$SIGN_IDENTITY" \
    "$app/Contents/MacOS/$CLI_NAME"
codesign --force --options runtime --timestamp=none --entitlements "$entitlements" --sign "$SIGN_IDENTITY" "$app"
codesign --verify --strict --verbose=1 "$app"
signed_team="$(codesign -dv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if [[ "$signed_team" != "$TEAM_ID" ]]; then
    echo "署名のチームが違います: $signed_team" >&2
    exit 1
fi
echo "完了: ${app}（チーム ${signed_team}）"
