#!/usr/bin/env bash
# Lane trailer: one detached cloud render (push first). bash tools/trailer/cloud.sh <run name> <video|stills|captions> "<spec>"...
# Prints cloudtest's "RUN_DIR <dir>"; wait for all runs with one: cloudtest --wait <dir> <dir> ...
set -eu
NAME=$1; MODE=$2; shift 2
SGL='sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb ffmpeg >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip'
CMD="bash tools/trailer/render.sh $MODE"
for s in "$@"; do CMD="$CMD '$s'"; done
cloudtest --committed --detach --name "$NAME" --display --timeout "${CLOUD_MIN:-60}" --artifacts "trailer_out/**" --setup "$SGL" -- "$CMD"
