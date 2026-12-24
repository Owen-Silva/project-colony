#!/usr/bin/env bash
# Lane orbit-0: tools/orbit_same_probe.gd on BASE and on this tree, three old games of 20,000 ticks: every hash and save must be
# the same; and BASE must refuse a save with a ship in orbit. Linux or Windows; the "digest" line is for comparing the two.
# Judge by "ORBIT SAME OK|BAD".
# cloudtest --committed [--os windows] --fetch-depth 0 --timeout 60 --artifacts "same_out/*.log" -- "bash tools/qa/cloud_orbit_same.sh"
set -u
BASE=${BASE:-91e4b4eb4}
TICKS=${TICKS:-20000}
mkdir -p same_out ../godot_dl
DL=$(cd ../godot_dl && pwd)
OUT=$PWD/same_out
OLD=$(cd .. && pwd)/orbit_base
case "$(uname -s)" in
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$DL/Godot_v4.7.2-stable_win64_console.exe ;;
	*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$DL/Godot_v4.7.2-stable_linux.x86_64 ;;
esac
no() { echo "ORBIT SAME BAD $OSN: $1"; exit 1; }
curl -sSL -o "$DL/g.zip" "https://github.com/godotengine/godot/releases/download/4.7.2-stable/$ZIP"
python3 -m zipfile -e "$DL/g.zip" "$DL" || python -m zipfile -e "$DL/g.zip" "$DL"
[ -f "$G" ] || no "Godot was not unpacked"
chmod +x "$G" 2>/dev/null
git worktree add -q "$OLD" "$BASE" || no "no base"
cp tools/orbit_same_probe.gd "$OLD/tools/"
run() { # <tree> <log> <args...>
	local d=$1 l=$2
	shift 2
	(cd "$d" && timeout 2400 "$G" --headless --path . -s tools/orbit_same_probe.gd -- "$@" 2>&1) |
		awk '{print; fflush()} /Parse Error/ {exit}' | head -c 20000000 | tr -d '\r' >"$OUT/$l.log"
}
for d in . "$OLD"; do (cd "$d" && timeout 900 "$G" --headless --path . --import 2>&1 | head -c 20000000 >"$OUT/import_$(basename "$PWD").log"); done
run . new --ticks="$TICKS" &
run "$OLD" old --ticks="$TICKS" &
wait
bad=0
for s in old new; do
	grep -aq "^ORBITSAME END" "$OUT/$s.log" || { echo "$s did not finish"; tail -5 "$OUT/$s.log" | cut -c1-300; bad=1; }
	grep -am 5 -E "SCRIPT ERROR|Parse Error|Error calling" "$OUT/$s.log" && bad=1
	grep -a "^SAME " "$OUT/$s.log" >"$OUT/$s.lines.log"
	echo "$s: $(wc -l <"$OUT/$s.lines.log") lines, digest $(sha256sum "$OUT/$s.lines.log" | cut -c1-24)"
	grep -aE "SAME [a-z]+ (reloaded|$TICKS )" "$OUT/$s.lines.log" | cut -c1-200
done
grep -a "^KEPT" "$OUT/new.log"
[ "$(wc -l <"$OUT/new.lines.log")" -ge 9 ] && cmp "$OUT/old.lines.log" "$OUT/new.lines.log" || { echo "old and new DIFFER"; bad=1; }
SAVE=$OUT/orbit_save.log
[ $OSN = windows ] && SAVE=$(cygpath -m "$SAVE")
run . write --write="$SAVE"
run . read_new --read="$SAVE"
run "$OLD" read_old --read="$SAVE"
grep -ah "^WROTE\|^READ" "$OUT"/write.log "$OUT"/read_new.log "$OUT"/read_old.log
grep -aq "^WROTE version 11" "$OUT/write.log" && grep -aq "^READ ''" "$OUT/read_new.log" && grep -aq "^READ 'unsupported save version 11" "$OUT/read_old.log" || bad=1
echo "ORBIT SAME $([ $bad = 0 ] && echo OK || echo BAD) $OSN"
[ $bad = 0 ]
