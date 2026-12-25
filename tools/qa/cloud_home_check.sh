#!/usr/bin/env bash
# Lanes home-check and home-keep, cloud only: tools/qa/home_check.gd on this tree ("new") and on the base of lane
# home-keep ("old"). WHAT = play (the play town on SEEDS maps, three public buildings placed after signing), towns
# (bricks_town.gd's towns SEEDS), late (the play town on maps 1, 2 and 4 with three more public buildings after homes have
# grown, base against this tree, 75 days; judge by its table and the LATE line), range (the play town, DAYS days, on every
# commit in TREES, once with each set of ARGS "a;b;c"; a TREES entry base-commit or base+commit takes one out or adds it)
# or several. LATE="1:short 2:short 4:short" = the late buildings at once, in the first hour in which two family homes miss
# planks; a town without such an hour until day 60 is counted under no_such_hour, not as harm. OLDKEEP=floor when the old tree has the rule of lane reserve-cap already. EXTRA = arguments for every town.
# Parse check first (stops there), then a pair with the probe off and on (the HASH must be the same), then every town, four at a time. The logs are in home_out/; the SUM lines and the GATE line end this one.
# cloudtest --committed --fetch-depth 0 --timeout 170 --artifacts "home_out/*.log" --setup "$SH" -- "bash tools/qa/cloud_home_check.sh"
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OLD=${OLD:-bd015683bab7c3ec5d2c61e90768fa4a5e6cea68}
WALL=${WALL:-5400}
SEEDS=${SEEDS-1 2 3 4}
WHAT=${WHAT:-play towns}
OUT=$PWD/home_out
mkdir -p "$OUT"
parse() {   # tree
	local o
	o=$(timeout 180 "$G" --headless --path "$1" --check-only -s tools/qa/home_check.gd 2>&1)
	if echo "$o" | grep -qE "SCRIPT ERROR|Parse Error"; then echo "PARSE BAD $1"; echo "$o" | grep -A2 -E "SCRIPT ERROR|Parse Error" | head -12; return 1; fi
	echo "PARSE OK $1"
}
bash tools/godot_import.sh "$G" . "$OUT/import_new.log" || { echo "HOME GATE BAD import"; exit 1; }
parse . || { echo "HOME GATE BAD parse"; exit 1; }
git worktree add -q /tmp/homeold "$OLD" || { echo "HOME GATE BAD no old tree"; exit 1; }
cp tools/qa/bricks_town.gd tools/qa/home_check.gd /tmp/homeold/tools/qa/
bash tools/godot_import.sh "$G" /tmp/homeold "$OUT/import_old.log" || { echo "HOME GATE BAD import old"; exit 1; }
parse /tmp/homeold || { echo "HOME GATE BAD parse old"; exit 1; }
one() {   # log tree args...
	local log=$1 d=. keep=floor
	[ "$2" = old ] && d=/tmp/homeold keep=${OLDKEEP:-state}
	[[ "$2" == /* ]] && d=$2
	shift 2
	capped "$OUT/$log.log" $((WALL + 200)) "$G" --headless --path "$d" -s tools/qa/home_check.gd -- --tag="$log" --wall="$WALL" --keep=$keep ${EXTRA:-} "$@"
	echo "--- $log"
	grep -aE "^HC (SIGNED|SUM|LACK|COMPANY|SITE|SITES|FIRMSUM|PLACED|SHORT|BEFORE|LATE|HASH)|SCRIPT ERROR|Parse Error|Error calling" "$OUT/$log.log" | cut -c1-900 | head -40
}
slot() { while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n; done; }
for p in 0 1; do one "pair_$p" new --town=play --days=6 --sites=1 --late=3,4,5 --probe=$p & done
wait
h() { grep -a "^HC HASH" "$OUT/$1.log" | sed 's/.*tick=/tick=/'; }
bad=0
if [ -n "$(h pair_0)" ] && [ "$(h pair_0)" = "$(h pair_1)" ]; then echo "PROBE HASH SAME"; else echo "PROBE HASH DIFFERENT"; bad=1; fi
if [[ " $WHAT " == *" play "* ]]; then
	for side in new old; do
		slot; one "play_$side" $side --town=play --days=60 &
		slot; one "play_jobs_$side" $side --town=play --jobs=1 --days=60 &
		for sd in $SEEDS; do slot; one "sites${sd}_$side" $side --town=play --seed="$sd" --sites=1 --days=60 & done
	done
fi
if [[ " $WHAT " == *" range "* ]]; then
	i=0
	IFS=';' read -ra sets <<<"${ARGS:-};"
	for x in $TREES; do
		i=$((i + 1)); d=/tmp/tree$i; off=${x#*!}; [ "$off" = "$x" ] && off=""; x=${x%%!*}; y=${x#*[-+]}; [ "$y" = "$x" ] && y=""
		git worktree add -q "$d" "${x%%[-+]*}" || { bad=$((bad + 1)); continue; }
		for f in ${off//!/ }; do      # base!rule = that commit with this rule of citizens.gd switched off
			if [ "$f" = left ]; then      # base!left = it prints what a payer's sites leave of the goods he bought (lane firm-goods)
				sed -i 's/^\t\t\tif capex > 0 and py >= DE.ACC_FIRM:$/\t\t\tif x > 0:\n\t\t\t\tprint("HC LEFT h=%d py=%d kind=%s good=%d units=%d mills=%d" % [h, py, ps[0].kind, g, x, x * pr])\n&/' "$d/sim/econ/construction.gd"
				[ "$(grep -c "HC LEFT" "$d/sim/econ/construction.gd")" = 1 ] || { echo "TREE BAD $x!left"; bad=$((bad + 1)); }
				x+="_left"; continue
			fi
			if [ "$f" = sales ]; then     # base!sales = it prints what the state sells on the market, units and mills (lane firm-goods)
				sed -i 's/^\t\trecv\[j\] = out\[j\] \* p$/&\n\t\tif a[j] == DE.ACC_GOV and out[j] > 0:\n\t\t\tprint("HC SOLD good=%d units=%d mills=%d" % [g, out[j], recv[j]])/' "$d/sim/econ/market.gd"
				[ "$(grep -c "HC SOLD" "$d/sim/econ/market.gd")" = 1 ] || { echo "TREE BAD $x!sales"; bad=$((bad + 1)); }
				x+="_sales"; continue
			fi
			if [ "$f" = gone ]; then      # base!gone = the economy's hash every hour before its sites are worked, and every site given up (lane firm-goods)
				cn="$d/sim/econ/construction.gd"
				sed -i -e 's/^func work_hour(h: int) -> void:$/&\n\tprint("HC HOUR h=%d econ=%d" % [h, econ().state_hash()])/' \
					-e '/^func cancel(pid: int, cause: int) -> void:$/,/^\tp.end_h = e.h$/s/^\tp.end_h = e.h$/&\n\tprint("HC GONE h=%d pid=%d kind=%s owner=%d cause=%d idle=%d" % [e.h, pid, p.kind, p.owner, cause, int(e.h) - int(p.last_h)])/' "$cn"
				[ "$(grep -c "HC HOUR" "$cn")" = 1 ] && [ "$(grep -c "HC GONE" "$cn")" = 1 ] || { echo "TREE BAD $x!gone"; bad=$((bad + 1)); }
				x+="_gone"; continue
			fi
			if [ "$f" = waits ]; then     # base!waits = every company site day by day, its place in the line for goods, and what ended it (lane site-order)
				python3 tools/qa/trace_waits.py patch "$d" || { echo "TREE BAD $x!waits"; bad=$((bad + 1)); }
				x+="_waits"; continue
			fi
			if [ "$f" = grow ]; then      # base!grow = every day what a home could grow with, each full home asked, and every death (lane firm-goods)
				hg="$d/sim/citizens/home_growth.gd"; hc="$d/sim/citizens/host_colony.gd"
				sed -i -e 's/^\tvar big: PackedInt32Array = fams\[1\]$/&\n\tprint("HC GDAY day=%d people=%d big=%d running=%d stats=%s" % [int(c.host.cit_day()), people, big.size(), int(c.host.cit_upgrades_running()), str(c._stats).replace(" ", "")])/' \
					-e 's/^\tvar spare: Dictionary = offer\[1\]$/&\n\tprint("HC GOFFER day=%d room=%d money=%s steps=%s spare=%s store=%d above=%d" % [int(c.host.cit_day()), room, str(money), str(steps), str(spare), int(c.host.c.econ_stock(3)), int(c.host.c.econ.gov.office_above(c.host.c.econ, c.host.c, 3))])/' \
					-e 's/^\t\tif not steps.has(at):$/\t\tif at >= 0:\n\t\t\tprint("HC GHOME day=%d family=%d n=%d level=%d share=%d price=%d couple=%s" % [int(c.host.cit_day()), h, n, at, n * int(money[0]) \/ int(money[1]), int(steps[at][0]) if steps.has(at) else -1, _couple(c, h)])\n&/' "$hg"
				sed -i 's/^func died(a: Dictionary, cause: String) -> void:$/&\n\tprint("HC DIED day=%d id=%d age=%d cause=%s" % [int(sim.tick) \/ 18000, int(a.id), (int(sim.tick) - int(a.get("born", 0))) \/ 18000, cause])/' "$hc"
				[ "$(grep -c "HC G[A-Z]* day" "$hg")" = 3 ] && [ "$(grep -c "HC DIED" "$hc")" = 1 ] || { echo "TREE BAD $x!grow"; bad=$((bad + 1)); }
				x+="_grow"; continue
			fi
			case $f in _crew_refill) r='return' ;; _store_sale) r='return ""' ;; *) echo "TREE BAD rule $f"; bad=$((bad + 1)); continue ;; esac
			sed -i "s/^func $f(.*:\$/&\n\t$r/" "$d/sim/citizens/citizens.gd"
			echo "TREE $x!$f: $(git -C "$d" diff --shortstat -- sim) | $(grep -A1 "^func $f(" "$d/sim/citizens/citizens.gd" | tail -1)"
			x+="_no$f"
		done
		if [ -n "$y" ]; then          # base-commit = without that commit, base+commit = with it
			if [[ "$x" == *-* ]]; then git -C "$d" revert --no-commit "$y"; else git -C "$d" cherry-pick --no-commit "$y"; fi \
				|| { echo "TREE BAD $x"; bad=$((bad + 1)); continue; }
			echo "TREE $x: $(git -C "$d" diff --cached --shortstat -- sim)"
		fi
		cp tools/qa/bricks_town.gd tools/qa/home_check.gd "$d/tools/qa/" \
			&& bash tools/godot_import.sh "$G" "$d" "$OUT/import_$i.log" || { bad=$((bad + 1)); continue; }
		if ! parse "$d"; then            # an old tree may not know what today's town player reads: its own one then
			git -C "$d" checkout -q HEAD -- tools/qa/bricks_town.gd && echo "TREE $x: its own bricks_town.gd" && parse "$d" || { bad=$((bad + 1)); continue; }
		fi
		k=0
		for st in "${sets[@]}"; do
			slot; one "range${i}_${x}_$k" "$d" --town=play --days="${DAYS:-40}" $st &
			k=$((k + 1))
		done
	done
fi
if [[ " $WHAT " == *" towns "* ]]; then
	for sd in $SEEDS; do for side in new old; do slot; one "town${sd}_$side" $side --town=bricks --seed="$sd" --days=60 & done; done
fi
if [[ " $WHAT " == *" late "* ]]; then
	# The early three stay, so each town is the one of run 20261225-015836 until its first late building: homes grew there on
	# days 53-59 (map 1), 38 (map 2) and 49-58 (map 4).
	git diff --quiet "${CAND:-298f8ff0c006075ed46f100668f33a1ab2079e56}" HEAD -- . ':!tools' ':!.github' ':!.cloudtest-job' && echo "TREE = CANDIDATE outside tools/" || { echo "TREE DIFFERS FROM THE CANDIDATE"; bad=1; }
	for x in ${LATE:-1:54,56,58 2:39,41,43 4:50,53,57}; do for side in new old; do
		slot; one "late${x%%:*}_$side" $side --town=play --seed="${x%%:*}" --sites=1 --late="${x#*:}" --days="${DAYS:-75}" &
	done; done
fi
wait
n=0
echo "=== SUMS"
for f in "$OUT"/play*.log "$OUT"/sites*.log "$OUT"/town*.log "$OUT"/late*.log "$OUT"/range*.log; do
	[ -e "$f" ] || continue
	n=$((n + 1))
	grep -aq "^HC SUM" "$f" || { echo "NO SUM $f"; bad=$((bad + 1)); }
	e=$(grep -aEc "SCRIPT ERROR|Parse Error|Error calling" "$f"); [ "$e" = 0 ] || { echo "ERRORS $e $f"; bad=$((bad + 1)); }
	grep -aE "^HC (SUM|SITES|COMPANY|FIRMSUM)" "$f" | cut -c1-1400
	[[ "$f" == *_sales* ]] && awk -F'[ =]' -v n="${f##*/}" '/^HC SOLD/{u[$4]+=$6;m[$4]+=$8;U+=$6;M+=$8} END{o="HC SOLDSUM " n " units=" U+0 " mills=" M+0 " by_good=";for(g in u)o=o g ":" u[g] "u," m[g] "m;";print o}' "$f"
	[[ "$f" == *_left* ]] && python3 - "$f" <<'PY'
import re, sys
from collections import Counter
u, m, n = Counter(), Counter(), Counter()
for l in open(sys.argv[1], encoding="utf-8", errors="replace"):
    if l.startswith("HC LEFT"):
        d = dict(re.findall(r"(\w+)=(\S+)", l))
        k = (d["kind"] if int(d["py"]) != 0 else "STATE:" + d["kind"], int(d["good"]))
        u[k] += int(d["units"]); m[k] += int(d["mills"]); n[k] += 1
print("HC LEFTSUM %s times=%d units=%d mills=%d by_kind_good=%s" % (sys.argv[1].split("/")[-1], sum(n.values()), sum(u.values()), sum(m.values()),
    " ".join("%s/%d:%dx,%du,%dm" % (k[0], k[1], n[k], u[k], m[k]) for k in sorted(u))))
PY
done
for x in $(ls "$OUT"/range*_waits_*.log 2>/dev/null | sed 's/_[0-9]*\.log$//' | sort -u); do
	echo "=== WAITS ${x##*/}"; python3 tools/qa/trace_waits.py sum "$x"_[0-9]*.log || bad=$((bad + 1))
done
if [[ " $WHAT " == *" late "* ]]; then
	python3 - "$OUT" <<'PY' || bad=$((bad + 1))
import re, sys
def rows(m, side):
    t = open("%s/late%d_%s.log" % (sys.argv[1], m, side), encoding="utf-8", errors="replace").read()
    return [dict(re.findall(r"(\w+)=(\S+)", l), what=l.split()[4]) for l in re.findall(r"^HC LATE .*", t, re.M)]
n = harm = idle = none = 0
def nohour(m, side):
    t = open("%s/late%d_%s.log" % (sys.argv[1], m, side), encoding="utf-8", errors="replace").read()
    for l in re.findall(r"^HC SHORT .*", t, re.M):
        print("LATE map", m, side, l)
    return re.search(r"^HC SHORT \S+ none ", t, re.M) is not None
for m in (1, 2, 4):
    new, old = rows(m, "new"), rows(m, "old")
    if [nohour(m, "new"), nohour(m, "old")].count(True):
        none += 1; continue
    if len(new) != 3 or len(old) != 3:
        print("LATE map", m, "rows missing", len(new), len(old)); harm += 1; continue
    for a, b in zip(old, new):
        n += 1
        slow = float(b["days"]) - float(a["days"])
        bad = b["state"] != "done" or slow > 0.5
        harm += bad
        idle += b["exercised"] != "true"
        print("LATE map %d %s day %s | base %s %s days, goods in %s, waited %s | mine %s %s days, goods in %s, waited %s | slower by %.3f | homes grown before %s, goods to homes 5 days before %s, meanwhile %s | exercised %s%s" % (
            m, b["what"], b["placed"], a["state"], a["days"], a["goods_in"], a["waited"], b["state"], b["days"], b["goods_in"], b["waited"], slow,
            b["grown_before"], b["reached_5d"], b["reached_meanwhile"], b["exercised"], " HARM?" if bad else ""))
print("LATE buildings=%d harm=%d not_exercised=%d no_such_hour=%d" % (n, harm, idle, none))
sys.exit(1 if harm or n + 3 * none != 9 else 0)
PY
fi
echo "HOME GATE $([ $bad = 0 ] && echo OK || echo BAD) towns=$n bad=$bad"
[ $bad = 0 ]
