#!/usr/bin/env bash
# Lane space-w2, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/space_map_qa.gd drives the space map
# with real clicks, wheel and keys at 1024x768, 1280x720 and 1920x1080, shots into shots/<res>/.
# Judge by "SPACEMAP GATE OK|BAD" per size and the closing "SPACEMAPQA GATE OK|BAD".
# cloudtest --committed --display --timeout 30 --artifacts "shots/**" --setup "<SGL>" -- "bash tools/qa/cloud_space_map.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
$G --headless --path . --import >/dev/null 2>&1
bad=0
for R in ${SPACEMAP_RES:-1024x768 1280x720 1920x1080}; do
	mkdir -p shots/$R
	echo "== $R space_map_qa"
	timeout 600 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/space_map_qa.gd \
		-- --out=shots/$R > space_map_$R.log 2>&1
	echo "exit $?"
	grep -aE "SPACEMAP|SCRIPT ERROR|Parse Error|Error calling method|ERROR:" space_map_$R.log | grep -av "SPACEMAP GATE" | head -120
	# the script counts only the errors after its own start: one from loading the files is only in the log
	n=$(grep -acE "SCRIPT ERROR|Parse Error|Error calling method" space_map_$R.log)
	own=$(grep -a "SPACEMAP GATE" space_map_$R.log | tail -1)
	case "$own" in *"GATE OK"*) ;; *) n="$n, not OK" ;; esac
	if [ "$n" = 0 ]; then echo "$own"; else bad=1; echo "SPACEMAP GATE BAD errors in the log: $n (the script itself said: ${own:-nothing})"; fi
done
echo "SPACEMAPQA GATE $([ $bad = 0 ] && echo OK || echo BAD)"
