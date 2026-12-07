#!/usr/bin/env bash
# Landing-page footage on cloud (cloudtest, Linux + xvfb + llvmpipe). Godot runs with --fixed-fps 30, so the
# software renderer's speed never shows in the footage; frames are PNG, encoded here with ffmpeg.
# cloudtest --committed --display --timeout 60 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip ffmpeg python3-numpy >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "clips_out/**" -- "bash tools/clips/cloud_clips.sh samples"
#   samples                  8 frames across each home design's loop (clips_out/samples/)
#   home [id ...]            home clips per tools/clips/plan.txt (clips_out/clips/)
#   play [name ...]          gameplay clips per tools/clips/plan.txt
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
OUT=clips_out
mkdir -p $OUT/samples $OUT/clips
what=${1:-samples}; shift || true
IDS="valley_dawn night_camp from_orbit landing_day storm_ridge timelapse"

if [ "$what" = samples ]; then
	for id in ${*:-$IDS}; do
		timeout 600 $G --path . --resolution 1920x1080 --fixed-fps 30 --rendering-driver opengl3 \
			-s tools/clips/home_rec.gd -- --out=$OUT/samples --design=$id --mode=sample --n=8 2>&1 \
			| grep -E "CLIP|ERROR|SCRIPT" | head -20
	done
	ls -la $OUT/samples | head -60
	exit 0
fi

if [ "$what" = sprites ]; then            # the code-drawn ArtSet as transparent 1x PNGs (headless)
	$G --headless --path . -s tools/clips/sprites.gd -- --out=$OUT/samples/sprites 2>&1 | grep -E "CLIP|ERROR|SCRIPT" | head
	exit 0
fi

if [ "$what" = playprobe ]; then          # one still every 2 s over 40 s per gameplay clip (pick timing + framing)
	for clip in ${*:-day night map build}; do
		timeout 1500 $G --path . --resolution 1280x720 --fixed-fps 30 --rendering-driver opengl3 \
			-s tools/clips/play_rec.gd -- --no-title --seed=${SEED:-1} --out=$OUT/samples/probe --clip=$clip --start=2 --frames=1200 --every=60 2>&1 \
			| grep -E "CLIP|BENCH|ERROR|SCRIPT" | head -40
	done
	ls $OUT/samples/probe/*
	exit 0
fi

if [ "$what" = homeprobe ]; then          # homeprobe <id> <secs>: CRF probe (encode.py MODE=probe) on <secs> at 1x
	id=$1; secs=$2
	start=$(awk -v n="$id" '$1 == "home" && $2 == n {print $3}' tools/clips/plan.txt)
	timeout 3000 $G --path . --resolution 1920x1080 --fixed-fps 30 --rendering-driver opengl3 \
		-s tools/clips/home_rec.gd -- --out=$OUT/raw --design=$id --mode=record --start=${start:-0} --frames=$((secs * 30)) --speed=1 2>&1 \
		| grep -E "CLIP|ERROR|SCRIPT" | head -20
	MODE=probe PROJ_SECS=${PROJ_SECS:-$secs} python3 tools/clips/encode.py $OUT/raw/$id $OUT/clips/home-$id $secs 0 1 1
	ls -la $OUT/clips
	exit 0
fi

if [ "$what" = posters ]; then            # only each home clip's first output frame (= its poster), fast
	while read -r kind name start secs fade speed extra <&3; do
		[ "$kind" = home ] || continue
		F=$(python3 -c "print(round($fade * 30))")
		timeout 900 $G --path . --resolution 1920x1080 --fixed-fps 30 --rendering-driver opengl3 \
			-s tools/clips/home_rec.gd -- --out=$OUT/raw --design=$name --mode=record --start=$start --frames=$((F + 1)) --speed=$speed $extra 2>&1 \
			| grep -E "CLIP rec .* done|SCRIPT" | head -5
		ffmpeg -hide_banner -loglevel error -y -i $OUT/raw/$name/$(printf 'f%05d.png' $F) -q:v 1 -pix_fmt yuvj444p $OUT/clips/home-$name.jpg
		rm -rf $OUT/raw
	done 3< tools/clips/plan.txt
	ls -la $OUT/clips
	exit 0
fi

# plan.txt lines: kind name start seconds fade speed [extra args]
#   kind = home|play; fade = crossfade seconds (0 = seamless by period: one extra frame recorded to check)
while read -r kind name start secs fade speed extra <&3; do   # fd 3: Godot reads stdin and would eat the plan
	case "$kind" in home|play) ;; *) continue ;; esac
	[ "$kind" = "$what" ] || continue
	if [ $# -gt 0 ] && ! printf '%s\n' "$@" | grep -qx "$name"; then continue; fi
	FR=$(python3 -c "print(round(($secs + $fade) * 30) + (1 if float('$fade') == 0 else 0))")
	RAW=$OUT/raw
	rm -rf $RAW; mkdir -p $RAW
	t0=$(date +%s)
	if [ "$kind" = home ]; then
		timeout 3000 $G --path . --resolution 1920x1080 --fixed-fps 30 --rendering-driver opengl3 \
			-s tools/clips/home_rec.gd -- --out=$RAW --design=$name --mode=record --start=$start --frames=$FR --speed=$speed $extra 2>&1 \
			| grep -E "CLIP|ERROR|SCRIPT" | head -100
		SRC=$RAW/$name; BASE=home-$name; W=1920; H=1080; WEBM_MAX=${HOME_WEBM_MAX:-4000000}; MP4_MAX=${HOME_MP4_MAX:-6000000}
	else
		# --take=<s>: record a <s> s take, then loopfind.py picks the window whose end flows best into its start
		#   (--len=MIN:MAX frames; build: --endafter=A:B = the window ends A..B frames after "CLIP done_frame N")
		#   and the shortest cross-fade that hides the seam; SECONDS/FADE of the plan line are then replaced.
		TAKE=$(printf '%s\n' $extra | sed -n 's/^--take=//p')
		LEN=$(printf '%s\n' $extra | sed -n 's/^--len=//p')
		EA=$(printf '%s\n' $extra | sed -n 's/^--endafter=//p')
		REC=$FR; [ -n "$TAKE" ] && REC=$((TAKE * 30))
		timeout 3000 $G --path . --resolution 1280x720 --fixed-fps 30 --rendering-driver opengl3 \
			-s tools/clips/play_rec.gd -- --out=$RAW --clip=$name --start=$start --frames=$REC $extra 2>&1 \
			| grep -E "CLIP|ERROR|SCRIPT" | head -60 | tee $OUT/play_$name.txt
		SRC=$RAW/$name; BASE=play-$name; W=1280; H=720; WEBM_MAX=${PLAY_WEBM_MAX:-4000000}; MP4_MAX=${PLAY_MP4_MAX:-4000000}
		if [ -n "$TAKE" ] && [ -n "$LEN" ]; then
			ENDOPT=""
			if [ -n "$EA" ]; then
				DONE=$(grep -o "CLIP done_frame [0-9]*" $OUT/play_$name.txt | head -1 | awk '{print $3}')
				[ -z "$DONE" ] && { echo "CLIP $name: the site never finished in the take"; continue; }
				ENDOPT="--end=$((DONE + ${EA%:*})):$((DONE + ${EA#*:}))"
			fi
			python3 tools/clips/loopfind.py $SRC --len=$LEN --fmax=45 $ENDOPT | tee $OUT/loop_$name.txt
			read -r _ S0 L FD D T < <(grep '^WINDOW' $OUT/loop_$name.txt)
			[ -z "$S0" ] && { echo "CLIP $name: no loop window"; continue; }
			B=$S0; CNT=$L
			if [ "$FD" -gt 0 ]; then B=$((S0 - FD)); CNT=$((L + FD)); else CNT=$((L + 1)); fi
			echo "CLIP $name window: frames $S0..$((S0 + L - 1)) of $REC (L $L, fade $FD, src $B..$((B + CNT - 1)))"
			mkdir -p $RAW/cut
			for i in $(seq 0 $((CNT - 1))); do mv $SRC/$(printf 'f%05d.png' $((B + i))) $RAW/cut/$(printf 'f%05d.png' $i); done
			rm -rf $SRC; SRC=$RAW/cut
			secs=$(python3 -c "print($L / 30)"); fade=$(python3 -c "print($FD / 30)")
		fi
	fi
	echo "CLIP $BASE recorded in $(( $(date +%s) - t0 )) s: $(ls $SRC | wc -l) frames"
	python3 tools/clips/encode.py "$SRC" "$OUT/clips/$BASE" "$secs" "$fade" $WEBM_MAX $MP4_MAX
	rm -rf $RAW
done 3< tools/clips/plan.txt
ls -la $OUT/clips
