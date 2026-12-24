#!/usr/bin/env bash
# lane late-prof: cloud driver (never run on Owen's PC). Order: import, long run (saves at sample days), plain windows
# from those saves, then the checkout's sim/ is wrapped (late_prof_patch.py) and the same windows run with function
# times. The state hashes of the two must match. Env: LP_FAM LP_DAYS LP_WALL(min, long run) LP_SAMPLES
# LP_WINS ("tag:ticks ...") LP_WWALL(min, per window) LP_WEATHER (tag to replay with weather on, "" = none).
set -u
G=${G:-$(ls ./Godot_v4.7.2-stable_linux.x86_64 2>/dev/null)}
O=lp_out
mkdir -p $O
lscpu | grep -E "Model name|^CPU\(s\)|Thread|MHz"; free -m | head -2
bash tools/godot_import.sh "$G" . $O/import.log || exit 1
run() { "$G" --headless --path . --script res://tools/qa/late_prof.gd -- "$@" 2>&1 | grep --line-buffered -aE "^LP |SCRIPT ERROR|Parse Error|^ERROR|^   at:" | awk '/^LP /{print; fflush(); next} ++e<=60{print; fflush()}' | tee -a $O/all.txt; }
run mode=long out=$O fam=${LP_FAM:-40,35,30,25,20,15} days=${LP_DAYS:-32} wall=${LP_WALL:-150} samples=${LP_SAMPLES:-5,15,30}
WINS=${LP_WINS:-"d5:9000 d15:9000 last:18000"}
for w in $WINS; do
	[ -s $O/save_${w%:*}.json ] || continue
	run mode=window save=$O/save_${w%:*}.json ticks=${w#*:} wall=${LP_WWALL:-25} label=${w%:*} out=$O
done
W=${LP_WEATHER-last}
if [ -n "$W" ] && [ -s $O/save_$W.json ]; then
	run mode=window save=$O/save_$W.json ticks=9000 wall=${LP_WWALL:-25} label=${W}-weather weather=1 out=$O
fi
python3 tools/qa/late_prof_patch.py . || exit 1
for w in $WINS; do
	[ -s $O/save_${w%:*}.json ] || continue
	run mode=window save=$O/save_${w%:*}.json ticks=${w#*:} wall=$(( ${LP_WWALL:-25} * 2 )) label=${w%:*} out=$O inst=1
done
git checkout -q -- sim 2>/dev/null
# The verdict: every probed checkpoint hash equals the plain one.
awk '$1=="LP" && $2=="hash" {k=$3" "$4; if ($NF=="plain") p[k]=$5; else if (k in p) {n++; if (p[k]!=$5) bad++}}
	END {printf "late_prof DONE: hash checkpoints compared=%d differ=%d\n", n, bad+0; exit (n==0 || bad>0)}' $O/all.txt
rc=$?
exit $rc
