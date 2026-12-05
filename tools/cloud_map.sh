#!/usr/bin/env bash
# Map render check on cloud (cloudtest, Linux + xvfb + llvmpipe): the full test runner WINDOWED, so
# tests/test_map.gd's pixel test really renders (it SKIPs in headless), with the probe shots; then the
# same with the stage 1B bug put back (map view anchors) to prove the pixel test fails on it.
# cloudtest --display --timeout 15 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/cloud_map.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
U="$HOME/.local/share/godot/app_userdata/Project Colony"
mkdir -p shots
run() {
	rm -f "$U"/map_probe*.png
	$G --path . -s tests/run_tests.gd --resolution 1280x720 --rendering-driver opengl3 2>&1 \
		| grep -E "^(PASS|FAIL|SKIP)|passed,|  \[|MAPPROBE|map probe shots|SCRIPT ERROR" | tail -60
	cp "$U/map_probe.png" "shots/$1_map.png" 2>/dev/null
	cp "$U/map_probe_minimap.png" "shots/$1_minimap.png" 2>/dev/null
}
echo "== FIXED: full runner, windowed"
run after
echo "== BROKEN (stage 1B anchors put back): full runner, windowed"
sed -i 's/^\tset_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)/\tset_anchors_preset(Control.PRESET_FULL_RECT)/' game/map_view.gd
grep -n "^	set_anchors" game/map_view.gd
run before
ls -la shots
