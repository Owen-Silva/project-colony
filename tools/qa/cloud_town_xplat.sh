#!/usr/bin/env bash
# The scripted town (tools/qa/bricks_town.gd, or TOOL=coal_way_town) of this tree on Windows (Git Bash) or Linux. Its HASH lines must
# equal those of the same ARGS on the other system. Judge by "TOWNX OK|BAD <system>" and by comparing the HASH lines.
#   SEEDS="1 2" ARGS="--days=40 --raise=3 --rock=1 --outpost=1" bash tools/qa/cloud_town_xplat.sh
# cloudtest --committed --os windows --timeout 170 --artifacts "town_out/*.log" -- "bash tools/qa/cloud_town_xplat.sh"
set -u
mkdir -p town_out ../godot_dl
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
case "$(uname -s)" in
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=../godot_dl/Godot_v4.7.2-stable_win64_console.exe ;;
	*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=../godot_dl/Godot_v4.7.2-stable_linux.x86_64 ;;
esac
curl -sSL -o ../godot_dl/g.zip "$REL/$ZIP"
python3 -m zipfile -e ../godot_dl/g.zip ../godot_dl || python -m zipfile -e ../godot_dl/g.zip ../godot_dl
[ -f "$G" ] || { echo "TOWNX BAD $OSN (Godot was not unpacked)"; exit 1; }
chmod +x "$G" 2>/dev/null
"$G" --headless --path . --import >town_out/import.log 2>&1
for s in ${SEEDS:-1 2}; do
	timeout 9000 "$G" --headless --path . -s "tools/qa/${TOOL:-bricks_town}.gd" -- --seed="$s" --wall=8700 \
		${ARGS:---days=40 --raise=3 --rock=1 --outpost=1} 2>&1 | head -c 20000000 >"town_out/${OSN}_$s.log" &
done
wait
bad=0
for s in ${SEEDS:-1 2}; do
	f=town_out/${OSN}_$s.log
	grep -aE "^(NOTE|HASH|TOWN3) " "$f" | tr -d '\r' | cut -c1-600 | sed "s/^/$OSN /"
	grep -aqE "^HASH " "$f" || bad=1
	grep -am 5 -E "SCRIPT ERROR|Parse Error|Error calling" "$f" && bad=1
done
echo "TOWNX $([ $bad = 0 ] && echo OK || echo BAD) $OSN"
