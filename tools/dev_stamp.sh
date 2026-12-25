#!/usr/bin/env bash
# Lane dev-channel: stamp THIS checkout's project.godot (a cloud runner's copy, never the repo's) for a dev build:
#   application/config/version = "<config/version>-dev.<7-char sha>", colony/dev/build_date = "<UTC yyyy-mm-dd>".
# The sha: $DEV_SHA when set; in a cloudtest snapshot (.cloudtest-job/ present) the snapshot commit's parent (= the
# pushed lane head; read from the raw commit, so a shallow clone works); else HEAD. Prints "DEV STAMP <version> <date>".
# STAMP_BASE=<word> replaces the version number in front ("space-test" -> "space-test-dev.<sha>": the space test build
# must not call itself by a released version).
# Sourced or run from the repo root: bash tools/dev_stamp.sh
set -u
SHA="${DEV_SHA:-}"
if [ -z "$SHA" ] && [ -d .cloudtest-job ]; then
	SHA=$(git cat-file -p HEAD 2>/dev/null | awk '/^parent /{print $2; exit}')
fi
[ -n "$SHA" ] || SHA=$(git rev-parse HEAD 2>/dev/null)
SHA=$(echo "$SHA" | tr 'A-F' 'a-f' | cut -c1-7)
if ! echo "$SHA" | grep -qE '^[0-9a-f]{7}$'; then
	echo "DEV STAMP BAD (no build sha: '$SHA')"
	exit 1
fi
BASE=$(grep -m1 '^config/version=' project.godot | sed 's/^config\/version="\([^"]*\)".*/\1/')
BASE=${BASE%%-dev*}
[ -n "$BASE" ] || BASE="0.0.0"
BASE="${STAMP_BASE:-$BASE}"
VER="$BASE-dev.$SHA"
DATE=$(date -u +%Y-%m-%d)
sed -i "s/^config\/version=.*/config\/version=\"$VER\"/" project.godot
if ! grep -q '^\[colony\]' project.godot; then
	printf '\n[colony]\n\ndev/build_date="%s"\n' "$DATE" >>project.godot
fi
grep -q '^config/version="'"$VER"'"' project.godot || { echo "DEV STAMP BAD (version line not written)"; exit 1; }
echo "DEV STAMP $VER $DATE"
