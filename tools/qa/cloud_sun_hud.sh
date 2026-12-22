#!/usr/bin/env bash
# Lane sun-l6, cloud (cloudtest --display): the sun + weather HUD in the running game at 1280x720 and 1920x1080, shots
# into shots/. "SUNHUD GATE OK|BAD" at the end (BAD = a FAIL row, a script error, or a run that never summarised).
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in 1280x720 1920x1080; do
	timeout 900 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/sun_hud_shots.gd --no-title --seed=424242 \
		-- --out=shots --tag=$R > sunhud_$R.log 2>&1
	echo "== $R exit $?"
	grep -A3 -E "SUNHUD|SCRIPT ERROR|Parse Error" sunhud_$R.log | head -150
	grep -q "SUNHUD SUMMARY res=$R fail=0 errors=0" sunhud_$R.log || bad=1
done
# flag off: the clock card must be the base's, texts and pixels (needs --fetch-depth 0 and BASE_SHA)
if [ -n "${BASE_SHA:-}" ]; then
	git worktree add -q /tmp/base "$BASE_SHA" && cp tools/qa/sun_hud_off.gd /tmp/base/tools/qa/
	$G --headless --path /tmp/base --import >/dev/null 2>&1
	for R in 1280x720 1920x1080; do
		for T in base head; do
			P=.; [ $T = base ] && P=/tmp/base
			timeout 300 $G --path $P --resolution $R --rendering-driver opengl3 -s tools/qa/sun_hud_off.gd --no-title --seed=424242 \
				-- --out=$PWD/shots/off_${T}_$R > off_${T}_$R.log 2>&1
			grep "^SUNOFF" off_${T}_$R.log > off_${T}_$R.txt
		done
		cat off_head_$R.txt
		if [ "$(wc -l < off_base_$R.txt)" = 4 ] && diff off_base_$R.txt off_head_$R.txt; then echo "SUNHUD OFF $R texts and size: same as base"; else echo "SUNHUD OFF $R BAD"; bad=1; fi
		for k in day dusk night storm; do
			cmp shots/off_base_${R}_$k.png shots/off_head_${R}_$k.png && echo "SUNHUD OFF $R $k pixels: same as base" || echo "SUNHUD OFF $R $k pixels differ"
		done
	done
fi
[ $bad = 0 ] && echo "SUNHUD GATE OK" || echo "SUNHUD GATE BAD"
