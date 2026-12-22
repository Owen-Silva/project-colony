#!/usr/bin/env bash
# Lane trailer: join the rendered shots into the trailer (runs locally, only ffmpeg).
#   bash tools/trailer/cut.sh <clips dir> <captions dir> <out.mp4> [list file, default tools/trailer/cut.txt]
# The list, one clip a line:  <clip name without .mp4> <from s> <length s> [caption name | -] [fade in s] [fade out s]
#   [seconds the caption stays, 0 = the whole clip] [level: mean loudness in dB this clip is brought to]
# Sound: the game's own, as Movie Maker wrote it, each clip brought to its level (at most MAX_DB up). MUSIC=<game/audio/music file> lays one of the game's own
# tracks under it (MUSIC= empty turns it off).
set -e
renice -n 15 $$ >/dev/null 2>&1 || true
TH=${THREADS:-2}                                               # a small laptop: 2 threads, low priority
ffmpeg() { command nice -n 15 ffmpeg -threads $TH -filter_complex_threads $TH "$@"; }
CLIPS=$1; CAPS=$2; OUT=$3; LIST=${4:-tools/trailer/cut.txt}
CRF=${CRF:-17}; LEVEL=${LEVEL:--27}; MAX_DB=${MAX_DB:-30}; MUSIC=${MUSIC-}; MUSIC_DB=${MUSIC_DB:--4}
C709="-colorspace bt709 -color_primaries bt709 -color_trc bt709"
TMP=$(mktemp -d); : > "$TMP/join.txt"; n=0; at=0
while read -r clip from len cap fin fout stay level; do
	case "$clip" in ''|\#*) continue;; esac
	n=$((n+1)); f=$(printf '%02d.mkv' $n)
	v="[0:v]trim=start=$from:duration=$len,setpts=PTS-STARTPTS,fps=30"
	[ "${fin:-0}" != 0 ] && v="$v,fade=t=in:st=0:d=$fin"
	[ "${fout:-0}" != 0 ] && v="$v,fade=t=out:st=$(awk "BEGIN{print $len-$fout}"):d=$fout"
	mean=$(ffmpeg -nostdin -ss "$from" -t "$len" -i "$CLIPS/$clip.mp4" -vn -af volumedetect -f null - 2>&1 | sed -n 's/.*mean_volume: \([-0-9.]*\) dB.*/\1/p')
	gain=$(awk -v m="${mean:--91}" -v l="${level:-$LEVEL}" -v x="$MAX_DB" 'BEGIN{g=l-m; if(m<-80)g=0; if(g>x)g=x; printf "%.1f", g}')
	a="[0:a]atrim=start=$from:duration=$len,asetpts=PTS-STARTPTS,volume=${gain}dB,alimiter=limit=0.7:level=0,afade=t=in:d=0.08,afade=t=out:st=$(awk "BEGIN{print $len-0.08}"):d=0.08[a]"
	if [ -n "${cap:-}" ] && [ "$cap" != - ]; then
		e=$(awk "BEGIN{s=${stay:-0}; print (s>0 ? s : $len)-0.55}")
		ffmpeg -nostdin -v error -y -i "$CLIPS/$clip.mp4" -loop 1 -framerate 30 -t "$len" -i "$CAPS/$cap.png" -filter_complex \
			"$v[b];[1:v]format=rgba,fade=t=in:st=0.35:d=0.25:alpha=1,fade=t=out:st=$e:d=0.25:alpha=1[c];[b][c]overlay=0:0:format=auto,format=yuv420p[v];$a" \
			-map '[v]' -map '[a]' -c:v libx264 -threads $TH -preset fast -crf 8 -c:a pcm_s16le -t "$len" "$TMP/$f"
	else
		ffmpeg -nostdin -v error -y -i "$CLIPS/$clip.mp4" -filter_complex "$v,format=yuv420p[v];$a" -map '[v]' -map '[a]' \
			-c:v libx264 -threads $TH -preset fast -crf 8 -c:a pcm_s16le -t "$len" "$TMP/$f"
	fi
	echo "file '$f'" >> "$TMP/join.txt"
	echo "CUT $n $clip start=$at from=$from len=$len caption=${cap:--} sound=${mean:-none}dB gain=${gain}dB"
	at=$(awk "BEGIN{print $at+$len}")
done < "$LIST"
(cd "$TMP" && ffmpeg -nostdin -v error -y -f concat -safe 0 -i join.txt -c copy all.mkv)
D=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$TMP/all.mkv")
if [ -n "$MUSIC" ]; then
	ffmpeg -nostdin -v error -y -i "$TMP/all.mkv" -stream_loop -1 -i "$MUSIC" -filter_complex \
		"[1:a]volume=${MUSIC_DB}dB,afade=t=in:d=1.5,afade=t=out:st=$(awk "BEGIN{print $D-3}"):d=3[m];[0:a][m]amix=inputs=2:duration=first:normalize=0,alimiter=limit=0.9[a]" \
		-map 0:v -map '[a]' -c:v libx264 -threads $TH -preset slow -crf "$CRF" -pix_fmt yuv420p $C709 -c:a aac -b:a 192k -movflags +faststart -t "$D" "$TMP/final.mp4"
else
	ffmpeg -nostdin -v error -y -i "$TMP/all.mkv" -c:v libx264 -threads $TH -preset slow -crf "$CRF" -pix_fmt yuv420p $C709 -af alimiter=limit=0.9 \
		-c:a aac -b:a 192k -movflags +faststart "$TMP/final.mp4"
fi
mv -f "$TMP/final.mp4" "$OUT"                                 # whole or not at all: a page may be watching for it
rm -rf "$TMP"
echo "CUT DONE $OUT $(ffprobe -v error -select_streams v -show_entries stream=width,height,r_frame_rate,pix_fmt,nb_frames,duration -of csv=p=0 "$OUT")"
