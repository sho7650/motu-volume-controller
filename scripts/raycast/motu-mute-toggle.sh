#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title MOTU Toggle Mute
# @raycast.mode silent

# Optional parameters:
# @raycast.icon 🔇
# @raycast.packageName MOTU Volume
# @raycast.description MOTU UltraLite-mk5 の Main Out（motu-vol toggle-mute）。判定は MOTU Volume が行う。

# motu-vol の場所：環境変数 MOTU_VOL、/Applications、このリポジトリの dist の順に探す。
cli="${MOTU_VOL:-}"
for candidate in "/Applications/MOTUVolume.app/Contents/MacOS/motu-vol" \
    "$(cd "$(dirname "$0")/../.." && pwd)/dist/MOTUVolume.app/Contents/MacOS/motu-vol"; do
    [[ -z "$cli" && -x "$candidate" ]] && cli="$candidate"
done
[[ -x "$cli" ]] || { echo "motu-vol が見つかりません"; exit 1; }

# 「ok -47 dB muted=false」を「-47 dB」に、「error <種類> <理由>」を理由だけにして表示する。
reply="$("$cli" toggle-mute 2>&1)"
status=$?
case "$reply" in
    "ok "*" muted=true") echo "${reply#ok }" | sed 's/ muted=true/（ミュート中）/' ;;
    "ok "*) echo "${reply#ok }" | sed 's/ muted=false//' ;;
    error\ *) echo "$reply" | sed -E 's/^error ([a-z-]+ )?//' ;;
    *) echo "$reply" ;;
esac
exit $status
