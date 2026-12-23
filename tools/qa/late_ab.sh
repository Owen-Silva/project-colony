#!/usr/bin/env bash
# lane late-fast: the late world before and after, on ONE runner (cloud only). The probe itself is lane/late-prof's.
# Base and tip each play the same long world (side by side); their saves must be the same (save_same.py: all but the clock). Then the base's saves
# are replayed by both, one after the other and twice in turn, plain (step time) and once with function times.
# Env: BASE PROBE (commits), LP_FAM LP_DAYS LP_WALL LP_SAMPLES WINS ("d15:9000 ...") . Needs full git history.
set -u
R=$PWD
PY=$(command -v python3 || command -v python)
"$PY" tools/qa/save_same.py --selftest || exit 1
G=$R/$(ls Godot_v4.7.2-stable_linux.x86_64)
BASE=${BASE:-4d501f9ce}; PROBE=${PROBE:-749cb8930}
O=$R/lp_out; mkdir -p "$O/base" "$O/tip"
W=$R/../lf_ab; rm -rf "$W"; mkdir -p "$W"
TIP=$(git rev-parse HEAD)
git cat-file -e "$PROBE^{commit}" 2>/dev/null || git fetch -q origin lane/late-prof
for v in base tip; do
	c=$TIP; [ $v = base ] && c=$BASE
	git worktree add -q --detach "$W/$v" "$c" || exit 1
	(cd "$W/$v" && git checkout -q "$PROBE" -- tools/qa/late_prof.gd tools/qa/late_prof_acc.gd tools/qa/late_prof_patch.py) || exit 1
	(cd "$W/$v" && bash tools/godot_import.sh "$G" . "$O/import_$v.log") || { echo "import failed: $v"; exit 1; }
	echo "$v = $(git rev-parse --short "$c")"
done
lscpu | grep -E "Model name|^CPU\(s\)"
run() { # <base|tip> <args...>
	local v=$1; shift
	(cd "$W/$v" && "$G" --headless --path . --script res://tools/qa/late_prof.gd -- "$@" 2>&1) | grep --line-buffered -aE "^LP |SCRIPT ERROR|Parse Error|^ERROR|^   at:" | sed -u "s/^/$v /" | awk '$2=="LP"||++e<=60{print; fflush()}' | tee -a "$O/all_$v.txt"
}
for v in base tip; do
	run $v mode=long out="$O/$v" fam=${LP_FAM:-40,35,30,25,20,15} days=${LP_DAYS:-31} wall=${LP_WALL:-200} samples=${LP_SAMPLES:-15,30} >/dev/null &
done
wait
grep -ahE "LP (day [0-9]+ \(|long run end|state_hash|sample d[0-9]+ counts)" "$O/all_base.txt" "$O/all_tip.txt" | cut -c1-330
bad=0; n=0
WINS=${WINS:-"d15:9000 d30:9000"}
for w in $WINS; do
	s=save_${w%:*}.json
	if [ ! -s "$O/base/$s" ] || [ ! -s "$O/tip/$s" ]; then echo "NO SAVE $s"; bad=$((bad + 1)); continue; fi
	n=$((n + 1))
	if why=$("$PY" "$R/tools/qa/save_same.py" "$O/base/$s" "$O/tip/$s" 2>&1); then echo "SAVE $s $why, $(stat -c%s "$O/base/$s") long"; else echo "SAVE $s $why"; bad=$((bad + 1)); fi
done
for round in 1 2; do
	for w in $WINS; do
		[ -s "$O/base/save_${w%:*}.json" ] || continue
		for v in base tip; do run $v mode=window save="$O/base/save_${w%:*}.json" ticks=${w#*:} wall=${LP_WWALL:-20} label=${w%:*} out="$O/$v" | grep -a "ticks, step:"; done
	done
done
for v in base tip; do (cd "$W/$v" && python3 tools/qa/late_prof_patch.py .) || { echo "patch failed: $v"; bad=$((bad + 1)); }; done
for w in $WINS; do
	[ -s "$O/base/save_${w%:*}.json" ] || continue
	for v in base tip; do
		run $v mode=window save="$O/base/save_${w%:*}.json" ticks=${w#*:} wall=$((${LP_WWALL:-20} * 2)) label=${w%:*} out="$O/$v" inst=1 >"$O/inst_${v}_${w%:*}.txt"
		grep -aE "LP table|ticks, step:| #0[1-9] | #1[0-9] |campfire_tiles|_capacity|\.capacity| _serve|_think_idle|idle_blds" "$O/inst_${v}_${w%:*}.txt" | sort -u | cut -c1-200
	done
done
# every checkpoint hash of the base (plain, probed, both rounds) equals the tip's
cat "$O/all_base.txt" "$O/all_tip.txt" | awk '$2=="LP" && $3=="hash" {k=$4" "$5; if (!(k in p)) p[k]=$6; else {n++; if (p[k]!=$6) bad++}; seen[$1]++}
	$2=="LP" && $3=="state_hash" {e[$1]=$5}
	END {printf "late_ab hashes: compared=%d differ=%d (base %d, tip %d), end of the long run base=%s tip=%s\n", n, bad+0, seen["base"], seen["tip"], e["base"], e["tip"]; exit (seen["base"]==0 || seen["base"]!=seen["tip"] || bad>0 || e["base"]=="" || e["base"]!=e["tip"])}' || bad=$((bad + 1))
grep -aE "SCRIPT ERROR|Parse Error" "$O"/all_*.txt | head -5
rm -f "$O"/*/save_*.json
echo "LATE AB: $([ $bad -eq 0 ] && [ $n -gt 0 ] && echo SAME || echo "BAD $bad")"
[ $bad -eq 0 ]
