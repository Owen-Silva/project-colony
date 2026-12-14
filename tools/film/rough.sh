#!/usr/bin/env bash
# Film only ("The Last Ship" rough cut). Renders every segment of film/rough_cut.txt (the one timing table) with Godot
# Movie Maker under xvfb (opengl3, 1920x1080, 30 fps), trims each to exactly round(len*30) frames, joins them into
# film_out/rough_cut.mp4 and pulls the table's stills to film_out/stills/S<scene>_<n>.png.
# Logs: film_out/logs/<seg>.log. Prints "FILM:" lines; the last one is "FILM OK" or "FILM BAD".
# Usage (cloud): bash tools/film/rough.sh            (optionally a list of segment ids to render only those)
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
TABLE=film/rough_cut.txt
ONLY=" ${*:-} "
export COLONY_PREWARM=0
# Movie Maker records at the project's viewport size, so the runner gets a throwaway override.cfg (never committed)
printf '[display]\n\nwindow/size/viewport_width=1920\nwindow/size/viewport_height=1080\n' > override.cfg
mkdir -p film_out/stills film_out/logs
[ -f film_out/import.log ] || timeout 600 $G --headless --path . --import >film_out/import.log 2>&1
echo "FILM: import rc=$? ($(grep -c "ERROR" film_out/import.log) error lines)"

# --- the table: ids, kinds, scenes, starts, lengths, stills; the starts must be contiguous
ROWS=$(grep -vE '^\s*(#|$)' "$TABLE")
echo "$ROWS" | awk 'BEGIN{e=0; bad=0} {if ((($4 - e) > 0.001) || ((e - $4) > 0.001)) {print "FILM: table gap at " $1 ": start " $4 " != " e; bad=1} e = $4 + $5} END{printf "FILM: table total %.1f s\n", e; exit bad}'
BAD=$?
BAD_WHY=""
[ "$BAD" != "0" ] && BAD_WHY="table"
TOTAL_ERR=0
declare -A NSTILL
LIST=/tmp/rough_list.txt
: > "$LIST"
i=0
while read -r ID KIND SCENE START LEN STILLS <&3; do
	i=$((i + 1))
	NEED=$(awk -v l="$LEN" 'BEGIN{printf "%d", l * 30 + 0.5}')
	SEGMP4=/tmp/rough_seg_$(printf %02d $i).mp4
	echo "file '$SEGMP4'" >> "$LIST"
	if [ "$ONLY" != "  " ] && [[ "$ONLY" != *" $ID "* ]]; then
		continue
	fi
	case $KIND in
		A) SC=res://film/shot_a.tscn; ARGS=() ;;
		B) SC=res://film/shot_b.tscn; ARGS=() ;;
		*) SC=res://film/rough_$KIND.tscn; ARGS=(-- "seg=$ID") ;;
	esac
	FR=/tmp/rough_$ID
	rm -rf "$FR"; mkdir -p "$FR"
	LOG=film_out/logs/$ID.log
	T0=$(date +%s)
	timeout 2400 xvfb-run -a -s "-screen 0 2560x1600x24" $G --path . --rendering-driver opengl3 \
		--resolution 1920x1080 --fixed-fps 30 --write-movie "$FR/f.png" "$SC" "${ARGS[@]}" >"$LOG" 2>&1 </dev/null
	RC=$?
	T1=$(date +%s)
	# a segment that boots the real game prints SHOT_SKIP=<frames>: those frames (boot, warm-up) are dropped
	SKIP=$(grep -m1 -oE "^SHOT_SKIP=[0-9]+" "$LOG" | cut -d= -f2)
	if [ -n "$SKIP" ] && [ "$SKIP" -gt 0 ]; then ls "$FR"/*.png 2>/dev/null | sort | head -n "$SKIP" | xargs -r rm -f; fi
	N=$(ls "$FR"/*.png 2>/dev/null | wc -l)
	SE=$(grep -c "SCRIPT ERROR" "$LOG")
	HE=$(grep -c "SHADER ERROR" "$LOG")
	TOTAL_ERR=$((TOTAL_ERR + SE + HE))
	echo "FILM: seg $ID kind=$KIND scene=$SCENE rc=$RC frames=$N need=$NEED skipped=${SKIP:-0} render_s=$((T1 - T0)) script_errors=$SE shader_errors=$HE"
	grep -E "^ROUGH:" "$LOG" | head -4
	grep -m 6 -A3 -E "SCRIPT ERROR|SHADER ERROR|^ERROR" "$LOG"
	if [ "$N" -lt 1 ]; then
		BAD=1; BAD_WHY="$BAD_WHY $ID:no-frames"
		ffmpeg -nostdin -loglevel error -y -f lavfi -i "color=c=red:s=1920x1080:r=30" -frames:v "$NEED" -c:v libx264 -preset medium \
			-crf 18 -pix_fmt yuv420p "$SEGMP4"
		continue
	fi
	PAD=""
	if [ "$N" -lt "$NEED" ]; then
		if [ $((NEED - N)) -gt 3 ]; then BAD=1; BAD_WHY="$BAD_WHY $ID:short($N<$NEED)"; fi
		echo "FILM: seg $ID short by $((NEED - N)) frames: last frame held"
		PAD="-vf tpad=stop_mode=clone:stop=$((NEED - N))"
	fi
	ffmpeg -nostdin -loglevel error -y -framerate 30 -pattern_type glob -i "$FR/*.png" $PAD -frames:v "$NEED" -c:v libx264 \
		-preset medium -crf 18 -tune animation -pix_fmt yuv420p -r 30 "$SEGMP4"
	echo "FILM: seg $ID mp4 rc=$? bytes=$(stat -c %s "$SEGMP4" 2>/dev/null)"
	# stills: segment-local seconds from the table -> S<scene>_<n>.png
	if [ -n "${STILLS:-}" ]; then
		for s in ${STILLS//,/ }; do
			n=$(awk -v s="$s" 'BEGIN{printf "%d", s * 30 + 0.5}')
			F=$(ls "$FR"/*.png | sort | sed -n "$((n + 1))p")
			k=$(( ${NSTILL[$SCENE]:-0} + 1 ))
			NSTILL[$SCENE]=$k
			if [ -n "$F" ]; then cp "$F" "film_out/stills/S${SCENE}_$k.png"; echo "FILM: still S${SCENE}_$k = $ID @ ${s}s"; fi
		done
	fi
	rm -rf "$FR"
done 3<<< "$ROWS"

if [ "$ONLY" = "  " ]; then
	ffmpeg -nostdin -loglevel error -y -f concat -safe 0 -i "$LIST" -c copy -movflags +faststart film_out/rough_cut.mp4
	echo "FILM: rough_cut.mp4 rc=$? bytes=$(stat -c %s film_out/rough_cut.mp4 2>/dev/null)"
	DUR=$(ffprobe -v error -show_entries format=duration -of csv=p=0 film_out/rough_cut.mp4 2>/dev/null)
	NF=$(ffprobe -v error -count_packets -select_streams v:0 -show_entries stream=nb_read_packets -of csv=p=0 film_out/rough_cut.mp4 2>/dev/null)
	echo "FILM: rough_cut duration=${DUR:-?} frames=${NF:-?}"
	[ -s film_out/rough_cut.mp4 ] || { BAD=1; BAD_WHY="$BAD_WHY no-mp4"; }
fi
echo "FILM: stills=$(ls film_out/stills/*.png 2>/dev/null | wc -l) errors(script+shader)=$TOTAL_ERR"
if [ "$BAD" = "0" ] && [ "$TOTAL_ERR" = "0" ]; then echo "FILM OK"; else echo "FILM BAD:$BAD_WHY errors=$TOTAL_ERR"; fi
