#!/usr/bin/env bash
# SPACE + v0.3.2: a town that never uses space is the same town as in BASE (v0.3.2), to the bit.
#   replay: every recorded stream of BASE (tools/fixtures/lockstep_xplat*.json) on both trees, the hash every EVERY ticks
#   probe:  tools/firm_probe.gd (a signed citizens town, DAYS days) on both trees, seeds SEEDS, every printed line
# Two things this tree adds to the hash and to nothing else are taken out first, in this copy only: the crew's open posts
# and skipped commons (host_colony.canonical), and the stump the hero was told to dig (sim). WHOLE=1 leaves them in.
# Also says whether BASE's own recorded hashes hold on BASE ("own recording same|old").
# cloudtest --committed --fetch-depth 0 --timeout 170 --artifacts "same_out/*.log" --setup "$SH" -- "BASE=<sha> bash tools/qa/cloud_space_same_032.sh"
# Judge by "SAME032 GATE OK|BAD".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:?the sha of v0.3.2}
SEEDS=${SEEDS:-1 2} DAYS=${DAYS:-24} EVERY=${EVERY:-600}
OUT=$PWD/same_out
mkdir -p "$OUT"
git worktree add -q /tmp/samebase "$BASE" || { echo "SAME032 GATE BAD no base"; exit 1; }
[ -n "${WHOLE:-}" ] || python3 - <<'P' || { echo "SAME032 GATE BAD the hash rows were not found"; exit 1; }
def cut(f, pairs):
    s = open(f, encoding="utf-8").read()
    for a, b in pairs:
        assert s.count(a) == 1, (f, a, s.count(a))
        s = s.replace(a, b)
    open(f, "w", encoding="utf-8").write(s)
cut("sim/citizens/host_colony.gd", [('\t\tout.append(["posts", _posts_rows()])\n', "\t\tpass\n"),
    ('\t\tout.append(["commons_skip", _commons_skip])\n', "\t\tpass\n")])
cut("sim/sim.gd", [('if h.dig >= 0:\n\t\ta.append(["dig", h.dig])', 'if false:\n\t\ta.append(["dig", h.dig])'),
    ('([["dig", hero_dig]] if hero_dig >= 0 else [])', "([])")])
print("LEFT OUT OF THE HASH IN THIS COPY ONLY: posts, commons_skip, dig")
P
bash tools/godot_import.sh "$G" . "$OUT/import_new.log" || { echo "SAME032 GATE BAD import"; exit 1; }
bash tools/godot_import.sh "$G" /tmp/samebase "$OUT/import_old.log" || { echo "SAME032 GATE BAD import base"; exit 1; }
# The probe's town is the Developed city, which has a launch pad since lane space-test: BASE's own start on both trees, so both
# sides begin with the same town and no space in it.
for f in tools/firm_probe.gd tools/lockstep_replay.gd sim/dev_city.gd; do cp "/tmp/samebase/$f" "$f"; done
one() { # <side> <replay|probe> <fixture name or seed>
	local d=.
	[ "$1" = old ] && d=/tmp/samebase
	if [ "$2" = replay ]; then
		timeout 9000 "$G" --headless --path "$d" -s tools/lockstep_replay.gd -- --fixture="/tmp/samebase/tools/fixtures/$3.json" --every="$EVERY" 2>&1
	else
		timeout 9000 "$G" --headless --path "$d" -s tools/firm_probe.gd -- --seed="$3" --days="$DAYS" 2>&1
	fi | awk '{print; fflush()} /Parse Error/ {exit}' | head -c 20000000 >"$OUT/${1}_$2_$3.log"
}
export -f one
export G OUT DAYS EVERY
FIX=$(cd /tmp/samebase/tools/fixtures && ls lockstep_xplat*.json | sed 's/\.json$//')
{ for f in $FIX; do for side in old new; do echo "$side replay $f"; done; done
  for s in $SEEDS; do for side in old new; do echo "$side probe $s"; done; done; } | xargs -P "$(nproc)" -L 1 bash -c 'one "$@"' _
bad=0
judge() { # <kind> <name> <lines to compare> <the line that says it ended>
	local side n="$1_$2"
	for side in old new; do
		grep -aqE "$4" "$OUT/${side}_$n.log" || { echo "$n $side did not finish"; tail -n 3 "$OUT/${side}_$n.log" | cut -c1-300; bad=1; }
		grep -am 3 -E "SCRIPT ERROR|Parse Error|Error calling" "$OUT/${side}_$n.log" && bad=1
		grep -aE "$3" "$OUT/${side}_$n.log" | sed -E 's/ ms=[0-9.]+//' >"$OUT/${side}_$n.lines"
	done
	if [ -s "$OUT/new_$n.lines" ] && cmp -s "$OUT/old_$n.lines" "$OUT/new_$n.lines"; then echo "$n: $(wc -l <"$OUT/new_$n.lines") lines, all the same"
	else echo "$n DIFFERS, first at:"; diff "$OUT/old_$n.lines" "$OUT/new_$n.lines" | head -6 | cut -c1-300; bad=1; fi
}
for f in $FIX; do
	judge replay "$f" "^XPLAT (tick|end)" "^XPLAT end"
	for side in old new; do echo "  $side own recording: $(grep -a '^XPLAT recorder_match' "$OUT/${side}_replay_$f.log" | cut -c1-120)"; done
done
for s in $SEEDS; do grep -ahE "^PROBE start" "$OUT"/{old,new}_probe_"$s".log; judge probe "$s" "^(PROBE|TOWN|FIRM|SCAN|UP|BANK) " "^PROBE END .*hash="; done
echo "SAME032 GATE $([ $bad = 0 ] && echo OK || echo BAD)"
[ $bad = 0 ]
