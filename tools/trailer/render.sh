#!/usr/bin/env bash
# Lane trailer (cloud only): renders trailer shots with the real game under xvfb (opengl3 = llvmpipe) at a native
# 1920x1080 / 30 fps.
#   bash tools/trailer/render.sh video  "s1_coast" "s2_tree --seed=7"      -> trailer_out/<shot>.mp4 (with the game's sound)
#   bash tools/trailer/render.sh stills "s1_coast 0,75,149 --pick=1" ...   -> trailer_out/stills/<shot>[_tag]_<frame>.png
#   bash tools/trailer/render.sh captions                                  -> trailer_out/captions/*.png
#   bash tools/trailer/render.sh cut                                       -> every shot of shots.txt + trailer_out/cut.mp4
# Video and cut also write trailer_out/look/<shot>.jpg: one frame per half second, small, to watch a clip in one picture.
# A spec word "tag=x" keeps two takes of one shot apart. Prints "TRAILER:" lines, the last one "TRAILER OK" or "TRAILER BAD".
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
MODE=$1; shift
OUT=trailer_out
export COLONY_PREWARM=0
# Movie Maker records the project's viewport size (1280x720) whatever --resolution says: a throwaway override on the
# runner (never committed) makes it 1080p.
printf '[display]\n\nwindow/size/viewport_width=1920\nwindow/size/viewport_height=1080\n' > override.cfg
mkdir -p $OUT/stills $OUT/logs $OUT/look
timeout 900 $G --headless --path . --import >$OUT/logs/import.log 2>&1
echo "TRAILER: import rc=$?"
BAD=0; BROKEN=" "
# every script parses before anything is rendered (a typo in one shot shows in the first minute)
for f in tools/trailer/*.gd tools/trailer/shots/*.gd; do
	timeout 120 $G --headless --path . --check-only -s "$f" >/tmp/check.log 2>&1
	if grep -qE "Parse Error|Compile Error|SCRIPT ERROR" /tmp/check.log; then
		echo "TRAILER: PARSE $f"; grep -m 6 -A2 -E "Parse Error|Compile Error" /tmp/check.log | cut -c1-240; BAD=1; BROKEN="$BROKEN$(basename "$f" .gd) "
	fi
done
# the film clock: effects timed by the wall clock last as long as a player sees them (see filmclock.c)
gcc -shared -fPIC -O2 -o /tmp/filmclock.so tools/trailer/filmclock.c -ldl && echo "TRAILER: film clock built" || { echo "TRAILER: no film clock"; BAD=1; }
# run_godot <log> <args...>: a Godot that does not get through its quit is ended 90 s after the shot's END line.
run_godot() {
	local log=$1 pid end=0; shift
	timeout "${SHOT_TIMEOUT:-1500}" xvfb-run -a -s "-screen 0 2560x1600x24" env LD_PRELOAD=/tmp/filmclock.so $G --path . --rendering-driver opengl3 \
		--resolution 1920x1080 --fixed-fps 30 "$@" >"$log" 2>&1 &
	pid=$!
	while kill -0 $pid 2>/dev/null; do
		sleep 2
		grep -qE "^SHOT .* END " "$log" && end=$((end + 1))
		if [ $end = 45 ]; then echo "TRAILER: quit hangs, ended by the script"; kill $pid; fi
	done
	wait $pid
}
look_sheet() { ffmpeg -nostdin -loglevel error -y -i "$1" -vf "fps=2,scale=390:-2:flags=area,tile=4x${3:-3}" -frames:v 1 -q:v 3 "$2"; }
CUT=""
if [ "$MODE" = cut ]; then
	CUT=1; MODE=video
	mapfile -t LIST < <(grep -vE '^ *(#|$)' tools/trailer/shots.txt); set -- "${LIST[@]}"
	timeout 300 $G --headless --path . -s tools/trailer/captions.gd -- --out=$OUT/captions 2>&1 | grep -E "SCRIPT ERROR"
fi
if [ "$MODE" = scout ]; then
	timeout 2400 $G --headless --path . -s tools/trailer/scout.gd -- "$@" 2>&1 | grep -E "SCOUT|SCRIPT ERROR|Parse"
	MODE=captions                                                # the captions are free on the same runner
fi
if [ "$MODE" = captions ]; then
	timeout 300 $G --headless --path . -s tools/trailer/captions.gd -- --out=$OUT/captions
	echo "TRAILER: captions rc=$? files=$(ls $OUT/captions/*.png 2>/dev/null | wc -l)"
	[ "$BAD" = 0 ] && echo "TRAILER OK" || echo "TRAILER BAD"
	exit $BAD
fi
for SPEC in "$@"; do
	TAG=""; FRAMES=""; EXTRA=()
	set -- $SPEC
	S=$1; shift
	for w in "$@"; do case $w in tag=*) TAG="_${w#tag=}" ;; --*) EXTRA+=("$w") ;; *) FRAMES=$w ;; esac; done
	NAME=$S$TAG
	case "$BROKEN" in *" $S "*|*" shot_base "*|*" town_shot "*|*" town "*|*" shoot "*) echo "TRAILER: $NAME skipped, its script does not parse"; BAD=1; continue ;; esac
	LOG=$OUT/logs/$NAME.log
	T0=$(date +%s)
	if [ "$MODE" = stills ]; then
		TMP=$OUT/tmp_$NAME; mkdir -p "$TMP"
		run_godot "$LOG" -s tools/trailer/shoot.gd -- --no-title --shot=$S --stills=$FRAMES --out=$TMP "${EXTRA[@]}"
		RC=$?
		N=0
		for f in "$TMP"/*.png; do [ -f "$f" ] && mv "$f" "$OUT/stills/$NAME${f##*/$S}" && N=$((N + 1)); done
		rmdir "$TMP" 2>/dev/null
		NEED=$(echo "$FRAMES" | tr ',' '\n' | wc -l)
	else
		FR=/tmp/trailer_$NAME; rm -rf "$FR"; mkdir -p "$FR"
		run_godot "$LOG" --write-movie "$FR/f.png" -s tools/trailer/shoot.gd -- --no-title --shot=$S "${EXTRA[@]}"
		RC=$?
		SKIP=$(grep -m1 -oE "^SHOT_SKIP=[0-9]+" "$LOG" | cut -d= -f2); SKIP=${SKIP:-0}
		NEED=$(grep -m1 -oE "^SHOT_FRAMES=[0-9]+" "$LOG" | cut -d= -f2); NEED=${NEED:-9999}
		ls "$FR"/*.png | sort | head -n "$SKIP" | xargs -r rm -f
		ls "$FR"/*.png | sort | tail -n +$((NEED + 1)) | xargs -r rm -f
		N=$(ls "$FR"/*.png 2>/dev/null | wc -l)
		WAV=$(ls "$FR"/*.wav 2>/dev/null | head -1); AUD=()
		if [ -n "$WAV" ]; then
			AUD=(-ss "$(awk -v n="$SKIP" 'BEGIN{printf "%.4f", n / 30}')" -i "$WAV")
		fi
		ffmpeg -loglevel error -y -framerate 30 -pattern_type glob -i "$FR/*.png" "${AUD[@]}" -c:v libx264 -preset slow \
			-crf 14 -pix_fmt yuv420p -colorspace bt709 -color_primaries bt709 -color_trc bt709 -vf "scale=out_color_matrix=bt709:out_range=tv" \
			-c:a aac -b:a 192k -shortest -movflags +faststart "$OUT/$NAME.mp4"
		echo "TRAILER: $NAME.mp4 rc=$? $(ffprobe -v error -select_streams v -show_entries stream=width,height,r_frame_rate,pix_fmt,duration -of csv=p=0 "$OUT/$NAME.mp4") bytes=$(stat -c %s "$OUT/$NAME.mp4") wav=${WAV:+yes}"
		rm -rf "$FR"
		look_sheet "$OUT/$NAME.mp4" "$OUT/look/$NAME.jpg" $(( (N / 15 + 4) / 4 ))
		echo "TRAILER: $NAME sound $(ffmpeg -nostdin -i "$OUT/$NAME.mp4" -af volumedetect -vn -f null - 2>&1 | grep -oE "(mean|max)_volume: [-0-9.]+ dB" | tr '\n' ' ')"
	fi
	ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
	echo "TRAILER: $NAME rc=$RC frames=$N need=$NEED secs=$(( $(date +%s) - T0 )) script_errors=$ERRS"
	grep -E "^SHOT" "$LOG" | cut -c1-300
	grep -m 8 -A3 -E "SCRIPT ERROR|^ERROR|Parse Error" "$LOG" | cut -c1-240
	if [ "$N" -lt "$NEED" ] || [ "$ERRS" != 0 ]; then BAD=1; fi
done
if [ -n "$CUT" ]; then
	THREADS=4 bash tools/trailer/cut.sh $OUT $OUT/captions $OUT/cut.mp4 || BAD=1
	look_sheet $OUT/cut.mp4 $OUT/look/cut_%d.jpg 9 2>/dev/null || true
	mkdir -p $OUT/frames                                      # 12 evenly spread frames, for the page the cuts are shown on
	D=$(ffprobe -v error -show_entries format=duration -of csv=p=0 $OUT/cut.mp4)
	for k in 01 02 03 04 05 06 07 08 09 10 11 12; do
		ffmpeg -nostdin -loglevel error -y -ss "$(awk -v d="$D" -v k="$k" 'BEGIN{printf "%.3f", d * (k - 0.5) / 12}')" -i $OUT/cut.mp4 -frames:v 1 -vf "scale=960:-2:flags=lanczos" -q:v 2 $OUT/frames/$k.jpg
	done
	echo "TRAILER: cut.mp4 seconds=$D sound $(ffmpeg -nostdin -i $OUT/cut.mp4 -af volumedetect -vn -f null - 2>&1 | grep -oE "(mean|max)_volume: [-0-9.]+ dB" | tr '\n' ' ') frames=$(ls $OUT/frames | wc -l)"
fi
[ "$BAD" = 0 ] && echo "TRAILER OK" || { echo "TRAILER BAD"; exit 1; }
