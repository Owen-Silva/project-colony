#!/usr/bin/env bash
# Lane brick-first, cloud: the same scripted towns on Windows and Linux must end in the same state hash.
# Compare the "XP seed=N day=.. hash=.." lines of the two runs; judge each by "XP GATE OK|BAD".
#   SEEDS="4 36" DAYS=60 bash tools/qa/cloud_brick_first_xplat.sh
set -u
mkdir -p works_out ../godot_dl
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
case "$(uname -s)" in
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=../godot_dl/Godot_v4.7.2-stable_win64_console.exe ;;
	*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=../godot_dl/Godot_v4.7.2-stable_linux.x86_64 ;;
esac
curl -sSL -o ../godot_dl/g.zip "$REL/$ZIP"
python3 -m zipfile -e ../godot_dl/g.zip ../godot_dl || python -m zipfile -e ../godot_dl/g.zip ../godot_dl
[ -f "$G" ] || { echo "XP GATE BAD $OSN no engine"; exit 1; }
chmod +x "$G" 2>/dev/null
G=$(cd "$(dirname "$G")" && pwd)/$(basename "$G")
echo "os=$OSN $(git rev-parse --short=9 HEAD)"
bash tools/godot_import.sh "$G" . works_out/import.log || { echo "XP GATE BAD import"; exit 1; }
bad=0
for s in ${SEEDS:-4 36}; do
	"$G" --headless --path . -s tools/qa/idle_works.gd -- --mode=town --seed="$s" --probe=1 --days="${DAYS:-60}" --wall=9000 > "works_out/xp_$s.log" 2>&1 &
done
wait
for s in ${SEEDS:-4 36}; do
	f=works_out/xp_$s.log
	h=$(grep -aoE "^HASH .*" "$f" | tr -d '\r')
	n=$(grep -aEc "SCRIPT ERROR|Parse Error|Error calling" "$f")
	echo "XP os=$OSN $h errors=$n"
	[ -n "$h" ] && [ "$n" = 0 ] || bad=1
done
echo "XP GATE $([ $bad = 0 ] && echo OK || echo BAD)"
