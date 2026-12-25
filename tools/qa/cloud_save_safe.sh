#!/usr/bin/env bash
# Lane save-safe, cloud only, Linux and Windows: the parse check of all scripts, the tests named in $1 (commas), and with
# $2 = names from tools/qa/save_safe_red.py (commas) the red proofs: the old line goes back and the test must FAIL.
# Judge by the last line: "SAVE SAFE OK|BAD os=<os> tests=<n of n> red=<n of n>".
#   cloudtest --committed --detach [--os windows] --timeout 40 -- "bash tools/qa/cloud_save_safe.sh test_save_safe p1,p2"
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=$PWD/../godot_dl; PY=python3
mkdir -p "$GD" suite_out
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; PY=python; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	*) echo "SAVE SAFE BAD: unknown OS"; exit 1 ;;
esac
curl -sSL -o "$GD/g.zip" "$REL/$ZIP" && (cd "$GD" && $PY -m zipfile -e g.zip . ) && chmod +x "$G"
[ -f "$G" ] || { echo "SAVE SAFE BAD: no engine"; exit 1; }
export G
if [ $OSN = linux ]; then
	bash tools/qa/cloud_left_parse.sh all || { echo "SAVE SAFE BAD os=$OSN: parse check"; exit 1; }
else   # (the other system checks every script; here only the ones this lane touches)
	bash tools/godot_import.sh "$G" . suite_out/import.log || exit 1
	for f in game/world_store.gd game/world_lock.gd game/server_backup.gd game/server_main.gd game/main.gd game/prewarm.gd tests/test_save_safe.gd; do
		o=$(timeout 120 "$G" --headless --path . --check-only -s "$f" 2>&1)
		if grep -qE 'SCRIPT ERROR|Parse Error' <<<"$o"; then
			echo "PARSE BAD $f $(grep -A2 -E 'SCRIPT ERROR|Parse Error' <<<"$o" | head -4 | tr '\n' ' ')"; echo "SAVE SAFE BAD os=$OSN: parse check"; exit 1
		fi
	done
	echo "PARSE CHECK of this lane's files: bad=0"
fi
ERRS='SCRIPT ERROR|Parse Error|Error calling method'
run() { COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$1 timeout -k 20 "$3" "$G" --headless --path . -s tests/run_tests.gd >"suite_out/$2.log" 2>&1; }
bad=0 n=0 ok=0
for T in ${1//,/ }; do
	n=$((n + 1)); run "$T" "$T" 900
	echo "== $T: $(grep -aE '[0-9]+ passed' "suite_out/$T.log" | tail -1) errors=$(grep -acE "$ERRS" "suite_out/$T.log")"
	grep -aE "^FAIL|$ERRS|^  \[|^save_safe" "suite_out/$T.log" | cut -c1-300 | head -40
	if grep -aqE "[1-9][0-9]* passed, 0 failed" "suite_out/$T.log" && ! grep -aqE "$ERRS" "suite_out/$T.log"; then ok=$((ok + 1)); else bad=1; fi
done
r=0 red=0
for R in $(echo "${2:-}" | tr ',' ' '); do
	r=$((r + 1))
	T=$($PY tools/qa/save_safe_red.py "$R" | tr -d '\r')
	if [ -z "$T" ]; then echo "RED PROOF $R: the old line did not go in"; bad=1; continue; fi
	run "$T" "red_$R" 400
	git checkout -q -- game
	e=$(grep -acE "$ERRS" "suite_out/red_$R.log")
	if grep -aqE '^FAIL' "suite_out/red_$R.log" && [ "$e" = 0 ]; then red=$((red + 1)); w=RED; else bad=1; w=GREEN; fi
	echo "$w $R: $(grep -aoE '^FAIL [^ ]*' "suite_out/red_$R.log" | sed 's/.*://' | tr '\n' ' ') errors=$e"
	grep -aE '^  \[' "suite_out/red_$R.log" | head -2 | cut -c1-260
done
echo "SAVE SAFE $([ $bad = 0 ] && echo OK || echo BAD) os=$OSN tests=$ok of $n red=$red of $r"
[ $bad = 0 ]
