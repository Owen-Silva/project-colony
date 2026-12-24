#!/usr/bin/env bash
# Lane net-left: the connection tests of this lane on the code as it is, then again without its repairs (they must fail),
# then the leak probe. RED=0: no second pass. Same setup line as tools/cloud_exit_leak.sh, --artifacts "unit_out/**".
set -u
bash tools/cloud_unit_files.sh test_net_left test_net_freed test_net_send test_net_rejoin 2>&1
grep -aq "Parse Error" unit_out/*.log && { echo "NET LEFT: a script does not load, nothing below would prove anything"; exit 1; }
grep -ah "STILL HERE" unit_out/test_net_freed.log | cut -c1-260 | head -120
if [ "${RED:-1}" = 1 ]; then
	cp net/session.gd leak_session.bak
	sed -i -e 's/ok = full > 0 or ws.get_ready_state() != WebSocketPeer.STATE_OPEN/ok = full > 0/' \
		-e 's/ or (st == WebSocketPeer.STATE_CLOSING and p.state != "closing")$//' \
		-e 's/if (gone or peer_late(p, now)) and p.state == "closing":/if false:/' \
		-e 's/^\t\t\tif gone:$/\t\t\tif gone or String(p.state) == "closing":/' net/session.gd
	echo "== RED (session.gd without the repairs: $(cmp net/session.gd leak_session.bak | wc -l) = changed)"
	mv unit_out unit_green
	bash tools/cloud_unit_files.sh test_net_left 2>&1
	mv unit_out unit_green/red; mv unit_green unit_out
	mv leak_session.bak net/session.gd
fi
[ "${LEAK:-1}" = 1 ] && RUNS=1 bash tools/cloud_exit_leak.sh 2>&1 && mv leak_out unit_out/
# SWEEP=1-30: where 6 players land on these seeds and how often "no site on a players' sea" happens (tools/landing_sweep.gd)
if [ -n "${SWEEP:-}" ]; then
	G=./Godot_v4.7.2-stable_linux.x86_64; a=${SWEEP%-*}; b=${SWEEP#*-}; n=$(( (b - a + 4) / 4 ))
	for i in 0 1 2 3; do
		f=$((a + i * n)); l=$((f + n - 1)); [ $l -gt $b ] && l=$b; [ $f -gt $b ] && continue
		timeout "${SWEEP_S:-1500}" $G --headless --path . -s tools/landing_sweep.gd -- --seeds=$f-$l --players=6 --modes=after >unit_out/sweep_$i.log 2>&1 &
	done
	wait
	echo "SWEEP seeds started: $(cat unit_out/sweep_*.log | grep -c '^SEEDT ') joins: $(cat unit_out/sweep_*.log | grep -c '^JOIN ')"
	cat unit_out/sweep_*.log | grep '^JOIN ' | grep -v 'mode=water' | cut -c1-330
	cat unit_out/sweep_*.log | grep '^JOIN ' | sed -E 's/.* (p[0-9]+) .*(mode=[a-z]*).*/\1 \2/' | sort | uniq -c
	cat unit_out/sweep_*.log | grep '^ROW .*R=128 ' | awk '{print $4, $6}' | sort | uniq -c
	cat unit_out/sweep_*.log | grep '^SWEEP '
fi
exit 0
