#!/usr/bin/env bash
# Multiplayer stage 2 (lane mp-core-p): the MP-CORE proof. tools/mp_core_ab.gd runs UNCHANGED on base = a fresh clone
# of origin/main (the file is copied into it; main already has everything else it uses) and lane = this tree, side by
# side on one runner (same contention), case by case:
#   balance  the balance player (tests/test_balance.gd, Chill) on SEEDS, MINUTES game min, REPS reps, citizens CIT
#   town     the sandbox Developed town + two tests/lockstep_bot.gd bots, TOWN_SEEDS, TOWN_MINUTES, TOWN_REPS, CIT
#   saves    the committed save fixtures (tests/fixtures, tools/fixtures), BASE's mid-run saves from balance/town (both
#            sides load main's text; citizens-off ones also as v1 and v2 saves) and the lane's own mid-run saves
#            (compared with base's): state_hash after load, after a re-save round trip, after HOLD more ticks
#   n2cost   (N2=1) seed N2_SEED, N2_MINUTES game min, no input, one colony vs two (Sim.add_player; base: one only)
# Judge: "MPAB hash equal n/N (<case>)", "MPAB saves equal n/N", "script errors: N" and the last line
# "MPAB VERDICT ok|BAD" (BAD exits non-zero). Cost: "MPAB cost <case> cit=<c> base|lane: mean / p99 / worst" and the
# lane/base ratio of the mean; n2cost: "MPAB n2 ratio" (the gates are in net/MP_CONTRACT.md section 10; this script
# only prints the ratios, its verdict does not judge cost).
# cloudtest --committed --timeout 60 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_mp_core_ab.sh"
# Env (defaults sized for ~25 min on a 4-vCPU Linux runner): SEEDS=1-4 MINUTES=30 REPS=2 CIT=0,1 TOWN_SEEDS=11
# TOWN_MINUTES=20 TOWN_REPS=1 WARMUP=300 HOLD=600 VARIANTS=1 CASES=balance,town,saves N2=1 N2_SEED=11 N2_MINUTES=30
# BASE_REF=main: the base side's ref on origin, a branch or a FULL sha. Pin it to a sha (BASE_REF=<sha>) so a main
# that moves during a run of runs cannot move the base; the log prints "MPAB base sha <sha> (BASE_REF=...)".
# LANE_REF= (empty): the lane side is this tree. A ref here makes the lane side that ref instead (fetched like the
# base, with this tree's tools/mp_core_ab.gd copied in): BASE_REF=X LANE_REF=X is an A/A run (the harness's noise).
# Summary only (e.g. on local logs: *.log in DIR, sides read from the tag= of each line):
#   PY=python bash tools/cloud_mp_core_ab.sh --summary DIR
set -u
PY=${PY:-python3}
SEEDS=${SEEDS:-1-4}
MIN=${MINUTES:-30}
REPS=${REPS:-2}
CIT=${CIT:-0,1}
TOWN_SEEDS=${TOWN_SEEDS:-11}
TOWN_MIN=${TOWN_MINUTES:-20}
TOWN_REPS=${TOWN_REPS:-1}
WARMUP=${WARMUP:-300}
HOLD=${HOLD:-600}
VARIANTS=${VARIANTS:-1}
CASES=${CASES:-balance,town,saves}
N2=${N2:-1}
N2_SEED=${N2_SEED:-11}
N2_MIN=${N2_MINUTES:-30}
BASE_REF=${BASE_REF:-main}
LANE_REF=${LANE_REF:-}

summary() {
"$PY" - "$1" "$CASES" <<'PY'
import os, re, sys
out, cases = sys.argv[1], [c for c in sys.argv[2].split(",") if c]
runs = {"base": {}, "lane": {}}
saves = {"base": {}, "lane": {}}
n2 = []
slots = {}                                       # (side, case, cit) -> [[step mean, slot 0..6], ...] (Sim.prof on)
script_errors = 0
not_done = []
for fn in sorted(os.listdir(out)):
    if not fn.endswith(".log"):
        continue
    done = False
    for line in open(os.path.join(out, fn), errors="replace"):
        if "SCRIPT ERROR" in line:
            script_errors += 1
        if line.startswith("MPAB done"):
            done = True
        m = re.match(r"MPAB run tag=(\w+) case=(\w+) seed=(\d+) cit=(\d) rep=(\d+) hashes=(\S+) mean=([\d.]+) p99=(\d+) worst=(\d+)", line)
        if m and m.group(1) in runs:
            runs[m.group(1)][(m.group(2), int(m.group(3)), int(m.group(4)), int(m.group(5)))] = (m.group(6),
                float(m.group(7)), int(m.group(8)), int(m.group(9)))
        m = re.match(r"MPAB save tag=(\w+) name=(\S+) h=(\S+)", line)
        if m and m.group(1) in saves:
            saves[m.group(1)][m.group(2)] = m.group(3)
        m = re.match(r"MPAB n2 tag=(\w+) seed=(\d+) cit=(\d) n=(\d) step_mean=([\d.]+) step_p99=(\d+) slots=(\S+)", line)
        if m:
            row = (int(m.group(3)), int(m.group(4)), float(m.group(5)), int(m.group(6)), [float(x) for x in m.group(7).split(";")])
            if m.group(1) == "lane":
                n2.append(row)
            slots.setdefault((m.group(1), "n2cost", row[0]), []).append([row[2]] + row[4])
        m = re.match(r"MPAB slots tag=(\w+) case=(\w+) seed=\d+ cit=(\d) rep=\d+ step_mean=([\d.]+) slots=(\S+)", line)
        if m:
            slots.setdefault((m.group(1), m.group(2), int(m.group(3))), []).append([float(m.group(4))] + [float(x) for x in m.group(5).split(";")])
    if not done:
        not_done.append(fn)
bad = False
b, l = runs["base"], runs["lane"]
for case in ("balance", "town"):
    if case not in cases:
        continue
    keys = sorted(k for k in set(b) | set(l) if k[0] == case)
    eq = sum(1 for k in keys if k in b and k in l and b[k][0] == l[k][0])
    print("MPAB hash equal %d/%d (%s)" % (eq, len(keys), case))
    for k in keys:
        if not (k in b and k in l and b[k][0] == l[k][0]):
            print("MPAB diff %s seed=%d cit=%d rep=%d base=%s lane=%s" % (k[0], k[1], k[2], k[3],
                b[k][0] if k in b else "missing", l[k][0] if k in l else "missing"))
    if len(keys) == 0 or eq != len(keys):
        bad = True
    for cit in sorted(set(k[2] for k in keys)):
        both = [k for k in keys if k[2] == cit and k in b and k in l]
        if not both:
            continue
        mean = {}
        for side, d in (("base", b), ("lane", l)):
            rs = [d[k] for k in both]
            mean[side] = sum(r[1] for r in rs) / len(rs)
            print("MPAB cost %s cit=%d %s: mean %.2f us, p99 %.0f us, worst %.0f us (avg over %d runs)" % (case, cit, side,
                mean[side], sum(r[2] for r in rs) / len(rs), sum(r[3] for r in rs) / len(rs), len(rs)))
        print("MPAB cost %s cit=%d lane/base mean %.3f" % (case, cit, mean["lane"] / mean["base"] if mean["base"] else 0.0))
if "saves" in cases:
    sb, sl = saves["base"], saves["lane"]
    pairs = []                                   # (name, base h, lane h)
    for name in sorted(set(sb) | set(n for n in sl if not n.startswith("own:"))):
        pairs.append((name, sb.get(name), sl.get(name)))
    for name in sorted(n for n in sl if n.startswith("own:")):
        pairs.append((name, sb.get("gen:" + name[4:]), sl[name]))
    eq = sum(1 for p in pairs if p[1] is not None and p[1] == p[2])
    errs = sum(1 for d in (sb, sl) for h in d.values() if "ERR" in h)
    print("MPAB saves equal %d/%d (load errors %d)" % (eq, len(pairs), errs))
    for p in pairs:
        if p[1] is None or p[1] != p[2]:
            print("MPAB diff save %s base=%s lane=%s" % (p[0], p[1], p[2]))
    if len(pairs) == 0 or eq != len(pairs) or errs:
        bad = True
for cit in sorted(set(r[0] for r in n2)):
    one = [r for r in n2 if r[0] == cit and r[1] == 1]
    two = [r for r in n2 if r[0] == cit and r[1] == 2]
    if one and two:
        a, c = one[-1], two[-1]
        col = c[4][5] / a[4][5] if a[4][5] else 0.0
        print("MPAB n2 ratio cit=%d step mean N2/N1 %.3f (%.2f / %.2f us), colony slot 5 N2/N1 %.3f (%.2f / %.2f us), hero slot 2 %.2f / %.2f us" % (
            cit, c[2] / a[2] if a[2] else 0.0, c[2], a[2], col, c[4][5], a[4][5], c[4][2], a[4][2]))
# Per-slot means, base vs lane, where both sides ran with Sim.prof on (balance; n2cost n=1 on base = n2 n=1 lane).
names = ["cmds", "refresh", "hero", "clock", "creat", "colony", "rest"]
for (side, case, cit) in sorted(k for k in slots if k[0] == "base"):
    lk = ("lane", case, cit)
    if lk not in slots:
        continue
    def avg(rows):
        if case == "n2cost":
            rows = rows[:1]                      # n=1 is the first n2 line of each cit
        return [sum(r[i] for r in rows) / len(rows) for i in range(len(rows[0]))]
    a, c = avg(slots[(side, case, cit)]), avg(slots[lk])
    def fmt(v):
        cols = ["step %.2f" % v[0]] + ["%s %.2f" % (names[i] if i < len(names) else str(i), v[i + 1]) for i in range(len(v) - 1)]
        cols.append("untimed %.2f" % (v[0] - sum(v[1:])))
        return ", ".join(cols)
    print("MPAB slots %s cit=%d base: %s" % (case, cit, fmt(a)))
    print("MPAB slots %s cit=%d lane: %s" % (case, cit, fmt(c)))
    print("MPAB slots %s cit=%d lane-base: %s" % (case, cit, fmt([c[i] - a[i] for i in range(min(len(a), len(c)))])))
print("script errors: %d" % script_errors)
if not_done:
    print("MPAB logs without 'MPAB done' (crashed or cut short): %s" % " ".join(not_done))
if script_errors or not_done:
    bad = True
for side in ("base", "lane"):
    fn = os.path.join(out, side + ".sha")
    if os.path.exists(fn):
        print("MPAB %s sha %s" % (side, open(fn).read().strip()))
print("MPAB VERDICT %s" % ("BAD" if bad else "ok"))
sys.exit(1 if bad else 0)
PY
}

if [ "${1:-}" = "--summary" ]; then
	summary "$2"
	exit $?
fi

G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/mp_core_ab
rm -rf "$OUT"
mkdir -p "$OUT/saves_base" "$OUT/saves_lane"
git log --oneline -1
# One side's tree from origin: $1 = dir, $2 = ref (branch or full sha), fetched at depth 1, this tree's harness copied in.
fetch_side() {
	rm -rf "$1"
	mkdir -p "$1"
	(cd "$1" && git init -q && git remote add origin https://github.com/Owen-Silva/project-colony.git \
		&& git fetch -q --depth 1 origin "$2" && git checkout -q FETCH_HEAD) || { echo "MPAB fetch of $2 failed"; exit 2; }
	cp tools/mp_core_ab.gd "$1/tools/mp_core_ab.gd"
}
fetch_side ../main_src "$BASE_REF"
LANE_DIR=$PWD
if [ -n "$LANE_REF" ]; then
	fetch_side ../lane_src "$LANE_REF"
	LANE_DIR=$(cd ../lane_src && pwd)
fi
git -C ../main_src rev-parse HEAD >"$OUT/base.sha"
git -C "$LANE_DIR" rev-parse HEAD >"$OUT/lane.sha"
echo "MPAB base sha $(cat "$OUT/base.sha") (BASE_REF=$BASE_REF)"
echo "MPAB lane sha $(cat "$OUT/lane.sha") (LANE_REF=${LANE_REF:-this tree})"
(cd "$LANE_DIR" && $G --headless --path . --import >/dev/null 2>&1) &
(cd ../main_src && $G --headless --path . --import >/dev/null 2>&1) &
wait
COMMON="--warmup=$WARMUP --cit=$CIT"
# One case on both sides at once; $1 = case, the rest = per-side args with SIDE in place of base|lane.
both() {
	local c=$1; shift
	local t0=$SECONDS
	for side in base lane; do
		local dir=$LANE_DIR
		[ "$side" = "base" ] && dir=../main_src
		local args=()
		for a in "$@"; do args+=("${a//SIDE/$side}"); done
		(cd "$dir" && $G --headless --path . -s tools/mp_core_ab.gd -- --tag=$side --case=$c $COMMON "${args[@]}") \
			>"$OUT/${c}_$side.log" 2>&1 &
	done
	wait
	echo "MPAB case $c took $((SECONDS - t0)) s"
}
case ",$CASES," in *,balance,*)
	both balance --seeds="$SEEDS" --minutes="$MIN" --reps="$REPS" --savedir="$OUT/saves_SIDE" ;;
esac
case ",$CASES," in *,town,*)
	both town --town-seeds="$TOWN_SEEDS" --town-minutes="$TOWN_MIN" --town-reps="$TOWN_REPS" --savedir="$OUT/saves_SIDE" ;;
esac
FILES=$(ls -d "$PWD"/tests/fixtures/*.json "$PWD"/tools/fixtures/*.json 2>/dev/null | tr '\n' ',')
case ",$CASES," in *,saves,*)
	t0=$SECONDS
	(cd ../main_src && $G --headless --path . -s tools/mp_core_ab.gd -- --tag=base --case=saves --files="$FILES" \
		--gen="$OUT/saves_base" --own= --hold="$HOLD" --variants="$VARIANTS") >"$OUT/saves_base.log" 2>&1 &
	(cd "$LANE_DIR" && $G --headless --path . -s tools/mp_core_ab.gd -- --tag=lane --case=saves --files="$FILES" \
		--gen="$OUT/saves_base" --own="$OUT/saves_lane" --hold="$HOLD" --variants="$VARIANTS") >"$OUT/saves_lane.log" 2>&1 &
	wait
	echo "MPAB case saves took $((SECONDS - t0)) s" ;;
esac
if [ "$N2" = "1" ]; then
	both n2cost --n2-seed="$N2_SEED" --n2-minutes="$N2_MIN"   # base: n=1 only (the per-slot baseline)
	CASES="$CASES,n2cost"
fi
grep -h -E "SCRIPT ERROR" "$OUT"/*.log | head -5
grep -h -E "^MPAB (run|save|n2) " "$OUT"/*.log
summary "$OUT"
