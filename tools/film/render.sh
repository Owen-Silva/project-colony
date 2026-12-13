#!/usr/bin/env bash
# Film only ("The Last Ship" look test). Renders film shots with Godot Movie Maker under xvfb (gl_compatibility /
# opengl3, llvmpipe on the runner) at 1920x1080 / 30 fps, then assembles with ffmpeg:
#   film_out/shot<S>.mp4 (H.264 yuv420p), film_out/look-test.webm (VP9, all shots in order), film_out/stills/<S>_n.png,
#   film_out/shot<S>.log (Godot output). Prints "FILM:" summary lines, the last one "FILM OK" or "FILM BAD".
# Usage (cloud): bash tools/film/render.sh A B
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
SHOTS=${*:-A B}
export COLONY_PREWARM=0
# Movie Maker records at the project's viewport size (1280x720) whatever --resolution says, so the runner gets a
# throwaway override.cfg (never committed) that makes the base viewport 1920x1080: frames come out native 1080p.
printf '[display]\n\nwindow/size/viewport_width=1920\nwindow/size/viewport_height=1080\n' > override.cfg
mkdir -p film_out/stills
[ -f film_out/import.log ] || timeout 600 $G --headless --path . --import >film_out/import.log 2>&1
echo "FILM: import rc=$? ($(grep -c "ERROR" film_out/import.log) error lines)"
BAD=0
MP4S=()
for S in $SHOTS; do
	s=$(echo "$S" | tr 'A-Z' 'a-z')
	case $S in
		A) STILLS="60 165 262" ;;
		B) STILLS="150 270 405 585 501" ;;   # B_4: on the sky (19.5 s); B_5: mid-dissolve (16.7 s)
		*) STILLS="30 120 210" ;;
	esac
	FR=/tmp/film_$s
	rm -rf "$FR"; mkdir -p "$FR"
	LOG=film_out/shot$S.log
	T0=$(date +%s.%N)
	timeout 1500 xvfb-run -a -s "-screen 0 2560x1600x24" $G --path . --rendering-driver opengl3 \
		--resolution 1920x1080 --fixed-fps 30 --write-movie "$FR/f.png" "res://film/shot_$s.tscn" >"$LOG" 2>&1
	RC=$?
	T1=$(date +%s.%N)
	# a shot that boots the real game first prints SHOT_SKIP=<frames>: those frames (boot, warm-up) are dropped
	SKIP=$(grep -m1 -oE "^SHOT_SKIP=[0-9]+" "$LOG" | cut -d= -f2)
	if [ -n "$SKIP" ] && [ "$SKIP" -gt 0 ]; then ls "$FR"/*.png 2>/dev/null | sort | head -n "$SKIP" | xargs -r rm -f; fi
	N=$(ls "$FR"/*.png 2>/dev/null | wc -l)
	SECS=$(awk -v a="$T0" -v b="$T1" 'BEGIN{printf "%.1f", b - a}')
	PER=$(awk -v s="$SECS" -v n="$N" 'BEGIN{printf "%.1f", s / (n / 30.0 + 0.0001)}')
	echo "FILM: shot $S rc=$RC frames=$N skipped=${SKIP:-0} render_s=$SECS render_s_per_film_s=$PER"
	grep -E "^SHOT_" "$LOG"
	ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
	echo "FILM: shot $S script_errors=$ERRS"
	grep -m 6 -A3 -E "SCRIPT ERROR|^ERROR" "$LOG"
	if [ "$N" -lt 30 ] || [ "$ERRS" != "0" ]; then BAD=1; continue; fi
	ffmpeg -loglevel error -y -framerate 30 -pattern_type glob -i "$FR/*.png" -c:v libx264 -preset slow -crf 14 \
		-tune animation -pix_fmt yuv420p -movflags +faststart "film_out/shot$S.mp4"
	echo "FILM: shot$S.mp4 rc=$? bytes=$(stat -c %s "film_out/shot$S.mp4" 2>/dev/null)"
	MP4S+=("film_out/shot$S.mp4")
	i=1
	for n in $STILLS; do
		F=$(ls "$FR"/*.png | sed -n "$((n + 1))p")
		[ -n "$F" ] && cp "$F" "film_out/stills/${S}_$i.png"
		i=$((i + 1))
	done
	rm -rf "$FR"
done
if [ ${#MP4S[@]} -gt 0 ]; then
	ARGS=(); FILT=""
	for i in "${!MP4S[@]}"; do ARGS+=(-i "${MP4S[$i]}"); FILT="$FILT[$i:v]"; done
	T0=$(date +%s)
	ffmpeg -loglevel error -y "${ARGS[@]}" -filter_complex "${FILT}concat=n=${#MP4S[@]}:v=1:a=0[v]" -map "[v]" \
		-c:v libvpx-vp9 -crf 30 -b:v 0 -row-mt 1 -deadline good -cpu-used 4 -pix_fmt yuv420p film_out/look-test.webm
	echo "FILM: look-test.webm rc=$? bytes=$(stat -c %s film_out/look-test.webm 2>/dev/null) secs=$(( $(date +%s) - T0 ))"
fi
ls -la film_out film_out/stills
if [ "$BAD" = "0" ]; then echo "FILM OK"; else echo "FILM BAD"; exit 1; fi
