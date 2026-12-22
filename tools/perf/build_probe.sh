#!/usr/bin/env bash
# Lane prewarm4: what the cold first Build open costs, one variant per Godot process (tools/perf/spike_soak.gd with
# SPIKE_PROBE=2; the variants are listed there), every shader disk cache wiped before each process so each one is
# cold (a second process in a job is otherwise warm). The world loads behind the prewarm cover as in the game
# (PREWARM=0: without it), then the probe opens Build, leaves, opens it again, and quits.
#   cloudtest --committed --timeout 60 --setup "<tools/qa/cloud_soak.sh's setup>" --artifacts "qa_out/**" -- \
#     "VARS='ctl hold2 instant' WORLD=s7 bash tools/perf/build_probe.sh"
# Read the "PROBE <world> <var>:press1" lines (the cold open; press2 = the same open warm) and the TRACE lines (the
# first frames after each open, i=0 = the press frame, at= its start in ms after the press). A variant named "perf" or
# "<var>+perf" installs perf and prints a system-wide comm/dso profile of a 1.5 s window around each open (cold =
# press1, warm = press2) and a timeline of it: "PT <cold|warm> <ms after the press> R= llvmpipe raster threads in JIT
# code, r= them elsewhere | m= Godot's main thread: g= Godot, L= libLLVM (shader JIT compile), G= libgallium (GL
# driver / GLSL compiler), k= kernel, o= other | w= Godot's other threads | x= other processes", samples per 20 ms bin at
# 999 Hz per CPU (a busy thread = ~20 a bin). "<var>+late" = the opens 270 frames later (tools/perf/spike_soak.gd).
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
VARS=${VARS:-ctl hold2 instant z112 bhold112 nopreview noui noterr noobj nocol noworld perf}
WORLD=${WORLD:-s7}
PREWARM=${PREWARM:-1}
OUT=qa_out/probe
mkdir -p "$OUT"
MADE_OVR=0
if [ ! -f override.cfg ]; then   # as tools/qa/cloud_soak.sh (script backtraces), so the timings compare
	printf '[debug]\n\nsettings/gdscript/always_track_call_stacks=true\n' > override.cfg
	MADE_OVR=1
fi
wipe() {
	for d in "$HOME/.cache" "$HOME/.local/share/godot" ./.godot; do
		[ -d "$d" ] || continue
		find "$d" -maxdepth 6 -type d -iname '*shader*cache*' -prune -print 2>/dev/null | while read -r x; do
			echo "  wipe $x ($(du -sk "$x" 2>/dev/null | cut -f1) KB)"
			rm -rf "$x"
		done
	done
}
echo "== import"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
echo "import exit $?"
case " $VARS " in *perf*)
	sudo apt-get install -y -qq linux-tools-common "linux-tools-$(uname -r)" >/dev/null 2>&1 \
		|| sudo apt-get install -y -qq linux-tools-common linux-tools-generic >/dev/null 2>&1
	sudo sysctl -q -w kernel.perf_event_paranoid=-1 kernel.kptr_restrict=0
	echo "perf: $(sudo -n perf --version 2>&1 | head -1)";;
esac
if [ "${WORLD:0:2}" = "sb" ]; then ARGS=(--seed="${WORLD:2}" --sandbox=1); else ARGS=(--seed="${WORLD:1}" --sandbox=0); fi
EV=(SPIKE_PROBE=2)
[ "$PREWARM" = "0" ] && EV+=(COLONY_PREWARM=0)
for V in $VARS; do
	wipe | tr '\n' ' '; echo
	L="$OUT/${WORLD}_$V.log"
	T0=$(date +%s)
	env "${EV[@]}" SPIKE_VAR="$V" timeout 600 xvfb-run -a -s "-screen 0 1280x720x24" $G --path . --rendering-driver opengl3 \
		--resolution 1280x720 -s tools/perf/spike_soak.gd -- --mode=game --days=2 --tpf=60 --tour=0 --keeper=1 --prof=1 \
		--real=40 --out="$OUT" --spike=250 "${ARGS[@]}" >"$L" 2>&1
	RC=$?
	echo "== $WORLD $V rc=$RC $(( $(date +%s) - T0 ))s script_errors=$(grep -c -E '^(SCRIPT ERROR|USER SCRIPT ERROR|Parse Error)' "$L")"
	grep -E "^(PROBE|TRACE|PRESS|PERFSTART|LOAD|PREWARM|SCRIPT ERROR|Parse Error)" "$L" | cut -c1-300
	grep -E "^(WORLDKIDS|HIDE|SKIP|RW|WARMV|INV |INVC|NEWKIND|NEWCLASS|SWATCH)" "$L" | cut -c1-1200
	case "$V" in *perf*)
		for w in cold warm; do
			P=press1; [ "$w" = "warm" ] && P=press2
			PL=$(grep -E "^PRESS .*:$P " "$L" | head -1)
			UP=$(echo "$PL" | sed -n 's/.* up=\([0-9.]*\).*/\1/p')
			GP=$(echo "$PL" | sed -n 's/.* gpid=\([0-9]*\).*/\1/p')
			echo "-- perf $w ($P up=$UP gpid=$GP): $(tail -2 "$OUT/perf_$w.log" 2>/dev/null | tr '\n' ' ')"
			sudo -n perf report -i "$OUT/perf_$w.data" --sort comm,dso -n --stdio --percent-limit 1 2>/dev/null \
				| grep -v '^$' | grep '^ ' | head -14 | cut -c1-120
			[ -n "$UP" ] || continue
			sudo -n perf script -i "$OUT/perf_$w.data" -F comm,tid,time,ip,dso 2>/dev/null | awk -v t0="$UP" -v w="$w" -v gp="$GP" '
			{ t = ""
			  for (i = 1; i <= NF; i++) if ($i ~ /^[0-9]+[.][0-9]+:$/) { t = substr($i, 1, length($i) - 1); tid = $(i - 1); break }
			  if (t == "") next
			  b = int(((t - t0) * 1000.0 + 1000.0) / 20.0) - 50
			  if (b < -5 || b > 40) next
			  d = ""; if (match($0, /[(][^()]*[)][ ]*$/)) d = substr($0, RSTART, RLENGTH)
			  if ($1 ~ /^llvmpipe/) k = (d ~ /JIT|perf-/) ? "R" : "r"
			  else if (tid == gp) { if (d ~ /LLVM/) k = "L"; else if (d ~ /gallium/) k = "G"; else if (d ~ /Godot/) k = "g"; else if (d ~ /kernel/) k = "k"; else k = "o" }
			  else if ($1 ~ /^Godot/) k = "w"
			  else k = "x"
			  n[b, k]++ }
			END { for (b = -5; b <= 40; b++) printf "PT %s %+5d R=%d r=%d | g=%d L=%d G=%d k=%d o=%d | w=%d x=%d\n", w, b * 20, n[b, "R"], n[b, "r"], n[b, "g"], n[b, "L"], n[b, "G"], n[b, "k"], n[b, "o"], n[b, "w"], n[b, "x"] }'
		done;;
	esac
done
[ "$MADE_OVR" = "1" ] && rm -f override.cfg
echo "== probe done"
