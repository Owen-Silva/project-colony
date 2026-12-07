#!/usr/bin/env bash
# Animated sprite strips + anim.json for the landing page, on cloud (headless Godot; the art is CPU-drawn).
# cloudtest --committed --timeout 15 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "anim_out/**" -- "bash tools/sprites_anim/cloud.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
OUT=anim_out
rm -rf $OUT
$G --headless --path . --import >/dev/null 2>&1 || true
$G --headless --path . -s tools/sprites_anim/export.gd -- --out=$OUT 2>&1 | grep -E "ANIM|PLACE|EMBLEM|ERROR|SCRIPT" | head -60
rc=${PIPESTATUS[0]}
ls -la $OUT $OUT/1x
exit $rc
