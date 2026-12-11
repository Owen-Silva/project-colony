#!/usr/bin/env bash
# v021-offctl: bisect + probe for the CIT_JOBS off_control seed-11 drift (jobs-off world vs BASE d6920264).
#   SHAS="d6ab42ea 9a3574ec ..." bash tools/qa/offctl_bisect.sh
# 1. For each sha in SHAS: a fresh checkout runs its own tools/qa/cloud_cit_jobs.sh (SEEDS, UNIT=0); lines are
#    prefixed CONTROL_<sha>. Read: grep -E 'CONTROL_TREE|off_control|CIT_JOBS'.
# 2. This tree with CITJOBS_PARTS=1 (tools/cit_jobs_measure.gd prints per-part hashes a day), then per day the part
#    names that differ between D (this tree) and E (BASE): PARTSDIFF d=<day> <names> | PARTSDIFF d=<day> same.
set -u
SHAS=${SHAS:-}
SEEDS=${SEEDS:-11}
ABS=$PWD
for b in $SHAS; do
	d="$ABS/../bis_$b"
	rm -rf "$d"
	echo "CONTROL_TREE $b"
	if git clone -q https://github.com/Owen-Silva/project-colony.git "$d" && git -C "$d" checkout -q -f "$b"; then
		[ -x "$ABS/Godot_v4.7.2-stable_linux.x86_64" ] && cp "$ABS/Godot_v4.7.2-stable_linux.x86_64" "$d/"
		if [ ! -f "$d/tools/qa/cloud_cit_jobs.sh" ]; then   # a lane commit from before the soak: this tree's soak + tool
			mkdir -p "$d/tools/qa"
			cp tools/qa/cloud_cit_jobs.sh tools/qa/cit_jobs_check.gd "$d/tools/qa/"
			cp tools/cit_jobs_measure.gd "$d/tools/"
			echo "CONTROL_$b (soak, measure tool and checker copied from this tree)"
		fi
		(cd "$d" && SEEDS="$SEEDS" UNIT=0 bash tools/qa/cloud_cit_jobs.sh 2>&1 | sed "s/^/CONTROL_$b /")
	else
		echo "CONTROL_$b checkout FAILED"
	fi
	rm -rf "$d"
done
[ "${PROBE:-1}" = 1 ] || exit 0   # PROBE=0: control trees only
echo "PROBE_TREE $(git log --oneline -1 | cut -c1-80)"
CITJOBS_PARTS=1 SEEDS="$SEEDS" UNIT=0 bash tools/qa/cloud_cit_jobs.sh 2>&1 | sed "s/^/PROBE /"
for sd in $SEEDS; do
	for t in D E; do
		grep -E "^CITJOBS PARTS d=" "qa_out/${t}_s$sd.log" >"qa_out/${t}_s$sd.parts" 2>/dev/null
	done
	echo "PARTS seed $sd: D $(wc -l <"qa_out/D_s$sd.parts") lines, E $(wc -l <"qa_out/E_s$sd.parts") lines"
	# per day: names whose hash differs or that exist on one side only
	awk -v sd="$sd" '
		FNR == NR { split($3, a, "="); day = a[2]; for (i = 4; i <= NF; i++) { split($i, kv, "="); D[day, kv[1]] = kv[2]; DN[day] = DN[day] " " kv[1] } next }
		{ split($3, a, "="); day = a[2]; out = ""; seen_day[day] = 1
		  for (i = 4; i <= NF; i++) { split($i, kv, "="); E[day, kv[1]] = 1; if (!((day, kv[1]) in D)) out = out " " kv[1] "(E only)"; else if (D[day, kv[1]] != kv[2]) out = out " " kv[1] }
		  n = split(DN[day], dn, " "); for (j = 1; j <= n; j++) if (!((day, dn[j]) in E)) out = out " " dn[j] "(D only)"
		  print "PARTSDIFF seed=" sd " d=" day (out == "" ? " same" : out) }
	' "qa_out/D_s$sd.parts" "qa_out/E_s$sd.parts"
	# the army dict lines (a.*) around the first differing day, D then E
	for t in D E; do
		grep -E "^CITJOBS PARTS d=(19|20|21|22) " "qa_out/${t}_s$sd.parts" | sed -E 's/ (sa[0-9]+|d\.[a-z_]+)=-?[0-9]+//g' | sed "s/^/ARMY_$t /" | cut -c1-600
	done
done
