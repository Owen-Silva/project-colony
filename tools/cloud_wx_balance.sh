#!/usr/bin/env bash
# Lane sun-l7: the balance matrix of tools/wx_balance.gd, four runs at a time. Headless.
# env: SEEDS ("1 2 3 7")  DIFFS ("0 1 2" = Peaceful Chill Hard)  CFGS ("off sun wx both", more: drought snow storm, or only: spells)  ATS ("0"; landing places, see WXBAL_AT)  WXBAL_DAYS (20)
# Prints one "WXBAL {json}" line per run, then one "WXBAL TABLE" line per difficulty and cfg (all seeds together, each
# against off), then "WXBAL STARVE ..." for every run hungrier than its off twin, and
# "WXBAL DONE runs=N want=N script_errors=N".
# cloudtest --committed --timeout 120 --setup "<SH>" -- "bash tools/cloud_wx_balance.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . || { echo "WXBAL INVALID import failed"; exit 1; }
O=wxbal_out
mkdir -p $O
export G O
want=0
JOBS=""
for d in ${DIFFS:-0 1 2}; do
	for s in ${SEEDS:-1 2 3 7}; do
		for c in ${CFGS:-off sun wx both}; do
			for a in ${ATS:-0}; do
				JOBS+="$s $d $c $a"$'\n'
				want=$((want + 1))
			done
		done
	done
done
printf '%s' "$JOBS" | xargs -P 4 -L 1 bash -c 'WXBAL_SEED=$0 WXBAL_DIFF=$1 WXBAL_CFG=$2 WXBAL_AT=$3 XDG_DATA_HOME=$(mktemp -d) timeout 3000 "$G" --headless --path . -s tools/wx_balance.gd >"$O/s$0_d$1_$2_at$3.log" 2>&1; grep -a "^WXBAL" "$O/s$0_d$1_$2_at$3.log" || echo "WXBAL MISSING seed=$0 diff=$1 cfg=$2 at=$3"'
cat $O/*.log | grep -a '^WXBAL {' | sed 's/^WXBAL //' >$O/all.jsonl
python3 - "$O/all.jsonl" <<'P'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1])]
for r in rows: r["seed"] = (r["seed"], r["at"])   # one landing = one twin pair
at = {(r["diff"], r["seed"], r["cfg"]): r for r in rows}
def starve(r): return r["hungry_s"]   # no hunger death exists in the sim: missed meals are the signal
for d in ["Peaceful", "Chill", "Hard"]:
    seeds = sorted({r["seed"] for r in rows if r["diff"] == d and (d, r["seed"], "off") in at})
    for c in ["off", "sun", "wx", "both", "drought", "snow", "storm"]:
        rs = [at[d, s, c] for s in seeds if (d, s, c) in at]
        if not rs: continue
        of = [at[d, r["seed"], "off"] for r in rs]
        t = lambda k, q=rs: sum(r[k] for r in q)
        causes = {}
        for r in rs:
            for k, n in r["causes"].items(): causes[k] = causes.get(k, 0) + n
        food = lambda q: sum(sum(r["foods"]) / max(1, len(r["foods"])) for r in q) / len(q)
        print("WXBAL TABLE %s %s seeds=%d deaths=%d (off %d) causes=%s pop=%.1f (off %.1f) out=%+.1f%% food_mean=%.0f (off %.0f) food_min=%d hungry_s=%d (off %d) weather_shelter_s=%d storm_pct=%.1f slow_pct=%.1f drought_pct=%.1f" % (
            d, c, len(rs), t("deaths"), t("deaths", of), json.dumps(causes), t("pop") / len(rs), t("pop", of) / len(of),
            (t("out") / max(1, t("out", of)) - 1) * 100, food(rs), food(of), min(r["food_min"] for r in rs), t("hungry_s"), t("hungry_s", of),
            t("weather_s"), t("storm_pct") / len(rs), t("slow_pct") / len(rs), t("drought_pct") / len(rs)))
for r in rows:
    o = at.get((r["diff"], r["seed"], "off"))
    if r["cfg"] != "off" and o and o["pop"] > 0 and r["pop"] == 0:
        print("WXBAL WIPED %s seed=%s cfg=%s causes=%s days=%s (off pop %d)" % (r["diff"], r["seed"], r["cfg"], json.dumps(r["causes"]), r["death_days"][-8:], o["pop"]))
for r in rows:
    o = at.get((r["diff"], r["seed"], "off"))
    if r["cfg"] != "off" and o and starve(r) > starve(o):
        print("WXBAL STARVE %s seed=%s cfg=%s hungry %d s (off %d s)" % (r["diff"], r["seed"], r["cfg"], starve(r), starve(o)))
P
echo "WXBAL DONE runs=$(wc -l <$O/all.jsonl) want=$want script_errors=$(cat $O/*.log | grep -ac 'SCRIPT ERROR')"
grep -ah -m2 -A3 "SCRIPT ERROR" $O/*.log | head -12
