#!/usr/bin/env bash
# Dress rehearsal of the friends server (lane srv-rehearse, 2026-12-22): SIX friends on one headless server from the
# first minute, on one world that gets as old as the runner's time allows, over one or more game versions in a row.
#   PHASES="v0.2.10:150 HEAD:150" bash tools/qa/cloud_server_rehearse.sh      (ref:minutes, one after the other)
# Every phase runs that version's own game, server and scripted friend (tools/qa/server_soak.gd, speed 3) on the SAME
# user data: the second phase opens the world the first one saved, and the same six friends come back to it with the
# keys the older version gave them. The world, the keys and the invite code never leave the runner.
#   p0 = the owner (admin, speed 3, stops the server at the end of a phase), p1..p5 = friends, all in within 75 s.
#   Every CHURN seconds (600) one friend closes the game and opens it again 30 s later: the join time at every age.
#   PvP militia from 30% of a phase, outposts from 10%, ships / planes / freight (p0, p1) from 5%.
# Every 20 s: memory and CPU time of each process, the save folder. Judge: tools/qa/server_rehearse_judge.py, which
# prints the tables by world age and one last line, "REHEARSE OK ..." or "REHEARSE BAD <why> ...".
# cloudtest --committed --timeout <minutes+40> --artifacts "soak_out/**" -- "PHASES='HEAD:300' bash tools/qa/cloud_server_rehearse.sh"
set -u
PHASES=${PHASES:-HEAD:20}
CHURN=${CHURN:-600}
HERE=$PWD
OUT=$HERE/soak_out
P=41791
rm -rf "$OUT"; mkdir -p "$OUT"
GD=$HERE/../godot_dl
mkdir -p "$GD"
G=$GD/Godot_v4.7.2-stable_linux.x86_64
UD="$HOME/.local/share/godot/app_userdata/Project Colony"
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip || { echo "REHEARSE BAD godot download failed"; exit 1; }
	unzip -q -o "$GD/g.zip" -d "$GD"; chmod +x "$G"
fi
echo "REHEARSE PC cpus=$(nproc) mem_mb=$(free -m | awk '/Mem:/{print $2}') cpu='$(sed -n 's/^model name[^:]*: //p' /proc/cpuinfo | head -1)' phases='$PHASES' churn=$CHURN"

tree() {   # ref -> its folder, imported once
	if [ "$1" = HEAD ]; then echo "$HERE"; else echo "$HERE/../rehearse-$1"; fi
}
for ph in $PHASES; do
	ref=${ph%%:*}; T=$(tree "$ref")
	if [ "$ref" != HEAD ] && [ ! -d "$T" ]; then
		git fetch -q --depth 1 origin "refs/tags/$ref:refs/tags/$ref" 2>&1 | tail -2
		git worktree add -q --detach "$T" "$ref" 2>&1 | tail -2
	fi
	[ -f "$T/project.godot" ] || { echo "REHEARSE BAD no tree for $ref"; exit 1; }
	[ -f "$T/.imported" ] || { bash tools/godot_import.sh "$G" "$T" "$OUT/import-$ref.log" || { echo "REHEARSE BAD import of $ref"; exit 1; }; touch "$T/.imported"; }
done

T0=$(date +%s)
now() { echo $(( $(date +%s) - T0 )); }
ev() { echo "$(now),$1" >>"$OUT/events.csv"; echo "REHEARSE JOB t=$(now) $1"; }
echo "t,event" >"$OUT/events.csv"
echo "t,phase,proc,pid,rss_kb,cpu_ticks" >"$OUT/metrics.csv"
echo "t,phase,save_bytes,files,world_json" >"$OUT/saves.csv"
echo "phase,ref,start,end,server_exit,server_starts" >"$OUT/phases.csv"

ID=""; SRV=0; SRVN=0; CODE=""; PHN=0; T=""
start_server() {
	SRVN=$((SRVN + 1)); STARTS=$((STARTS + 1))
	local L="$OUT/server-$PHN-$SRVN.log" t; t=$(date +%s)
	(cd "$T" && exec "$G" --headless --path . -- --server "$ID" --port=$P --name=Owner --civ=Owners) >"$L" 2>&1 &
	SRV=$!
	for _ in $(seq 1 480); do
		grep -aq "COLONY SERVER READY" "$L" && break
		kill -0 $SRV 2>/dev/null || break
		sleep 0.5
	done
	local rl c; rl=$(grep -a "COLONY SERVER READY" "$L" | tr -d '\r' | tail -1)
	c=$(echo "$rl" | sed -n 's/.* code=\([^ ]*\).*/\1/p')
	[ -n "$c" ] && CODE=$c
	ev "phase $PHN server start ready_after=$(( $(date +%s) - t ))s ready=$([ -n "$rl" ] && echo yes || echo NO)"
	[ -n "$rl" ]
}
declare -A PID RUNS BACK
launch() {   # role, extra args
	local r=$1 pa="" cd=""; shift
	RUNS[$r]=$(( ${RUNS[$r]:-0} + 1 ))
	[ "$r" != p0 ] && { pa="--profile=$(( ${r#p} + 1 ))"; cd="--code=$CODE"; }
	(cd "$T" && exec "$G" --headless --max-fps 60 --path . -s tools/qa/server_soak.gd -- --role=$r --port=$P --t0=$T0 --end_at=$PE \
		--out="$OUT" $pa $cd "$@") >"$OUT/$r-$PHN-${RUNS[$r]}.log" 2>&1 &
	PID[$r]=$!
	ev "phase $PHN launch $r run ${RUNS[$r]}"
}
alive() { [ -n "${PID[$1]:-}" ] && kill -0 "${PID[$1]}" 2>/dev/null; }

STARTS=0
for ph in $PHASES; do
	ref=${ph%%:*}; mins=${ph##*:}; T=$(tree "$ref"); PHN=$((PHN + 1)); SRVN=0; STARTS=0
	if [ -z "$ID" ]; then
		(cd "$T" && timeout 900 "$G" --headless --path . -s tools/qa/navy_soak_world.gd -- --create="Rehearsal") >"$OUT/create.log" 2>&1
		ID=$(grep -a "^CHECK WORLD " "$OUT/create.log" | tr -d '\r' | awk '{print $3}')
		[ -n "$ID" ] || { tail -20 "$OUT/create.log"; echo "REHEARSE BAD could not create the world"; exit 1; }
	fi
	PS=$(now); E=$((mins * 60)); PE=$((PS + E))
	at() { echo $((PS + E * $1 / 100)); }
	ev "phase $PHN $ref begins, $mins min"
	start_server || { tail -30 "$OUT/server-$PHN-$SRVN.log" | sed -E 's/code=[^ ]*/code=<code>/'; echo "REHEARSE BAD phase $PHN: no READY line"; exit 1; }
	A="--army_at=$(at 30)"; O="--outpost_at=$(at 10)"; N="--navy_at=$(at 5)"
	launch p0 $A $O $N
	next=1; churn_at=$((PS + CHURN)); who=1; last=-100; lastp=0; SRV_END=999; BACK=()
	while :; do
		t=$(now)
		[ $next -le 5 ] && [ "$t" -ge $((PS + next * 15)) ] && { x=""; [ $next = 1 ] && x=$N; launch p$next $A $O $x; next=$((next + 1)); }
		# one friend closes the game and comes back 30 s later (SIGTERM = the window is gone, the socket closes)
		if [ "$t" -ge $churn_at ] && [ "$t" -lt $((PE - 120)) ]; then
			alive p$who && { kill "${PID[p$who]}"; ev "phase $PHN p$who closes the game"; }
			BACK[p$who]=$((t + 30)); who=$((who % 5 + 1)); churn_at=$((churn_at + CHURN))
		fi
		for r in p1 p2 p3 p4 p5; do
			[ -n "${BACK[$r]:-}" ] && [ "$t" -ge "${BACK[$r]}" ] && { unset "BACK[$r]"; x=""; [ $r = p1 ] && x=$N; launch $r $A $x; }
		done
		if ! kill -0 $SRV 2>/dev/null; then
			wait $SRV 2>/dev/null; se=$?; ev "phase $PHN server exited code=$se"
			if [ "$t" -lt $((PE - 30)) ]; then sleep 2; start_server || { SRV_END=998; break; }
			else SRV_END=$se; break; fi
		fi
		if [ $((t - last)) -ge 20 ]; then
			last=$t
			for r in srv p0 p1 p2 p3 p4 p5; do
				if [ $r = srv ]; then pp=$SRV; else pp=${PID[$r]:-}; fi
				[ -n "$pp" ] && [ -r /proc/$pp/status ] || continue
				echo "$t,$PHN,$r,$pp,$(awk '/VmRSS/{print $2}' /proc/$pp/status 2>/dev/null),$(awk '{print $14+$15}' /proc/$pp/stat 2>/dev/null)" >>"$OUT/metrics.csv"
			done
			sb=$(find "$UD/worlds/$ID" -path "*/backups" -prune -o -type f -printf '%s\n' 2>/dev/null | awk '{s+=$1;n++} END{print s+0","n+0}')
			echo "$t,$PHN,$sb,$(stat -c %s "$UD/worlds/$ID/world.json" 2>/dev/null || echo 0)" >>"$OUT/saves.csv"
		fi
		if [ $((t - lastp)) -ge 600 ]; then
			lastp=$t; echo "REHEARSE SAMPLE t=$t $(grep -ah "^SOAK win role=p0" "$OUT"/p0-$PHN-*.log 2>/dev/null | tail -1 | tr -d '\r' | cut -c1-230)"
		fi
		[ "$t" -gt $((PE + 300)) ] && { ev "phase $PHN server still up 300 s after the end"; kill $SRV; break; }
		sleep 2
	done
	for _ in $(seq 1 30); do
		left=0; for r in p0 p1 p2 p3 p4 p5; do alive $r && left=1; done
		[ $left = 0 ] && break; sleep 2
	done
	for r in p0 p1 p2 p3 p4 p5; do alive $r && { ev "phase $PHN $r still running: closed"; kill "${PID[$r]}"; }; done
	echo "$PHN,$ref,$PS,$(now),$SRV_END,$STARTS" >>"$OUT/phases.csv"
	ev "phase $PHN $ref ends server_exit=$SRV_END starts=$STARTS"
done
echo "REHEARSE FILES backups=$(ls "$UD/worlds/$ID/backups" 2>/dev/null | wc -l) backups_kb=$(du -sk "$UD/worlds/$ID/backups" 2>/dev/null | cut -f1)"
sed -i -E 's/code=[^ ]*/code=<code>/' "$OUT"/server-*.log
[ -n "$CODE" ] && sed -i "s/$CODE/<code>/g" "$OUT"/*.log "$OUT"/*.csv
python3 tools/qa/server_rehearse_judge.py "$OUT"; rc=$?
# the friends' logs are big (a checkpoint line every second): keep the summary lines, drop the raw hashes
for f in "$OUT"/p?-*.log; do grep -av "^SOAK cp " "$f" >"$f.t"; mv "$f.t" "$f"; done
exit $rc
