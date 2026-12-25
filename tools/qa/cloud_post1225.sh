#!/usr/bin/env bash
# Lane play-1225: the lines of the v0.3.3 post by their real controls, and the small windows, in one run.
# cloudtest --committed --display --fetch-depth 0 --timeout 170 --setup "<SGL>" --artifacts "shots/**" -- "BASE_SHA=<v0.3.2> bash tools/qa/cloud_post1225.sh"
# PARTS (default all): panels s5 s6 v33. Judge by "POST1225 DONE", the "P25 DONE" lines and errors=0, then the pictures.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
P=$S/p25
PARTS=${PARTS:-panels s5 s6 v33}
mkdir -p "$P"
timeout 900 "$G" --headless --path . --import >/dev/null 2>&1
timeout 120 "$G" --headless --path . --check-only -s tools/qa/panels1225.gd >"$P/parse.log" 2>&1
if grep -qE "Parse Error|SCRIPT ERROR|Failed to load" "$P/parse.log"; then grep -E -A2 "Parse Error|SCRIPT ERROR|Failed" "$P/parse.log" | head; echo "POST1225 PARSE BAD"; exit 1; fi
panels() { # tree new|old size
	local l=$P/$2-$3.log
	timeout 400 xvfb-run -a -s "-screen 0 1920x1080x24" "$G" --path "$1" --resolution $3 --rendering-driver opengl3 \
		-s tools/qa/panels1225.gd --no-title -- --out="$P" --tag=$2_$3 2>&1 | head -c 20000000 >"$l"
	echo "##### panels $2 $3 errors=$(grep -acE 'SCRIPT ERROR|Parse Error|Error calling' "$l")"
	grep -aE "^P25|SCRIPT ERROR|Parse Error|Error calling" "$l" | cut -c1-420 | head -40
}
case " $PARTS " in *" panels "*)
	for R in 1280x720 844x390 393x852 320x568; do panels "$PWD" new $R; done
	if git worktree add -q ../old032 "$BASE_SHA"; then
		cp tools/qa/panels1225.gd ../old032/tools/qa/
		timeout 900 "$G" --headless --path ../old032 --import >/dev/null 2>&1
		for R in 1280x720 844x390; do panels "$PWD/../old032" old $R; done
	else echo "POST1225 NO OLD TREE"; fi ;;
esac
part() { echo "##### $1"; shift; timeout 2400 "$@" 2>&1 | tail -n 70 | cut -c1-330; }
case " $PARTS " in *" s5 "*) part small5 bash tools/qa/cloud_small5_shots.sh ;; esac
case " $PARTS " in *" s6 "*) part small6 bash tools/qa/cloud_small6_shots.sh "844x390:desk 844x390:army 844x390:news 393x852:desk 393x852:army 393x852:news 320x568:desk 320x568:army 320x568:news" ;; esac
case " $PARTS " in *" v33 "*) part v33 env BASE_SHA="$BASE_SHA" bash tools/qa/cloud_v033_shots.sh ;; esac
echo "POST1225 DONE"
