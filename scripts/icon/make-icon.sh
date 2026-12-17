#!/bin/bash
# アイコンを描き直して scripts/icon/AppIcon.icns を作る（絵を変えたときだけ実行する）。
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swift draw-icon.swift "$work/1024.png" 1024
set_dir="$work/AppIcon.iconset"
mkdir "$set_dir"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$work/1024.png" --out "$set_dir/icon_${size}x${size}.png" > /dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$work/1024.png" --out "$set_dir/icon_${size}x${size}@2x.png" > /dev/null
done
iconutil -c icns "$set_dir" -o AppIcon.icns
echo "完了: scripts/icon/AppIcon.icns"
