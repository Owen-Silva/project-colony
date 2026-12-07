#!/usr/bin/env bash
# Does Chromium upscale a small (art-scale) clip crisp with `video { image-rendering: pixelated; }`?
# Encodes frame.png (1280x720 = 2 px per art px of from_orbit) as a 2 s VP9 loop, screenshots the test page at
# 1440x900 (pixelated and auto), and saves the decoded frame, so the shots can be compared with an ideal nearest-
# neighbour and a smooth upscale of exactly what the browser decoded.
# cloudtest --committed --setup "sudo apt-get install -y -qq ffmpeg >/dev/null" --artifacts "clips_out/**" -- "bash tools/clips/pixtest/pixtest.sh"
set -u
D=tools/clips/pixtest
O=clips_out/check/pixtest
mkdir -p $O /tmp/pw
ffmpeg -hide_banner -loglevel error -y -loop 1 -framerate 30 -i $D/frame.png -t 2 -c:v libvpx-vp9 -crf 18 -b:v 0 -pix_fmt yuv420p $D/test.webm
ffmpeg -hide_banner -loglevel error -y -i $D/test.webm -frames:v 1 $O/decoded.png
(cd /tmp/pw && npm init -y >/dev/null && npm i --silent playwright@1 >/dev/null && npx playwright install --with-deps chromium >/dev/null 2>&1)
(cd $D && exec python3 -m http.server 8765 >/dev/null 2>&1) &
sleep 2
node $D/shot.cjs $O
ls -la $O
