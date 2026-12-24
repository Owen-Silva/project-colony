#!/usr/bin/env bash
# The last two questions of line3-fix. Cloud only; nothing cut or printed here is ever committed.
# 1: test_second_carried_goods_are_saved is green as it is, and red when the diary's goods are not saved ("out") or when a
#    turn's orders do not end in the diary's look ("gather").
# 2: change_place hangs on what the test before it left painting: with the planets forgotten first (as committed) it is
#    green even when every painting is waited for; without that and with the waiting it is red.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1
bash tools/godot_import.sh "$G" . || exit 1
ROOT=$PWD
mkdir -p shots/last
cat > last_cut.py <<'P'
import io, sys
UI = "tests/test_space_orders_ui.gd"
CHECK = '\tt.check(Bake.painted(Bake.plan_for(ui.ground_of(to))) == null, "setup: the other planet'
RESET = "\tBake.reset()                          # the test before"
SHOW = '''\tvar zz = Bake.plan_for(ui.ground_of(to))
\tfor zp in [["on the screen", Bake._current], ["pending", Bake._pending]] + Bake._orphans.map(func(o): return ["left over", o]):
\t\tif zp[1] != null and zp[1].biomes == zz.biomes and zp[1].pal == zz.pal:
\t\t\tprint("WHERE the other planet: %s, painted: %s" % [zp[0], zp[1].task < 0 or WorkerThreadPool.is_group_task_completed(zp[1].task)])
\tprint("WHERE left over: %d" % Bake._orphans.size())
'''
WAIT = '''\tfor zo in Bake._orphans + ([] if Bake._pending == null else [Bake._pending]):
\t\twhile zo.task >= 0 and not WorkerThreadPool.is_group_task_completed(zo.task):
\t\t\tOS.delay_msec(5)
'''
def sub(f, old, new, nth=1, of=1):
    s = io.open(f, encoding="utf-8", newline="").read().replace("\r\n", "\n")
    if s.count(old) != of:
        sys.exit("%s: %d times" % (f, s.count(old)))
    parts = s.split(old)
    s = old.join(parts[:nth]) + new + old.join(parts[nth:])
    io.open(f, "w", encoding="utf-8", newline="").write(s)
k = sys.argv[1]
if k == "out":
    sub("sim/space/books.gd", "\t\tif not _out.is_empty():\n\t\t\td[\"out\"] = {}", "\t\tif false:\n\t\t\td[\"out\"] = {}")
elif k == "gather":
    sub("sim/space/universe.gd", "\tRest.gather(self)\n", "\tpass\n", 2, 2)
elif k.startswith("ui_"):
    if "noreset" in k:
        sub(UI, RESET, "\tpass # ")
    sub(UI, CHECK, (WAIT if "wait" in k else "") + SHOW + CHECK)
P
one() {
	local n=$1 k=${1%.*} file=$2 own=$3 d=/tmp/last_$1 log=$ROOT/shots/last/$1.log v
	mkdir -p "$d/home" && cp -r "$ROOT/." "$d/tree" && cd "$d/tree" || exit 1
	python3 "$ROOT/last_cut.py" "$k" || { echo "== $n: BAD (not cut)"; return; }
	XDG_DATA_HOME=$d/home COLONY_TEST_ONLY=$file timeout 900 "$G" --headless --path . -s tests/run_tests.gd > "$log" 2>&1
	v=$(grep -aoE "^(PASS|FAIL) .*$own" "$log" | head -1 | cut -c1-4)
	echo "== $n: ${v:-NOT RUN} $own | $(grep -aE '^[0-9]+ passed' "$log" | tail -1) | errors $(grep -acE 'SCRIPT ERROR|Parse Error|Error calling method' "$log") | $(grep -aE '^WHERE|^  \[.*'"$own" "$log" | sed -E 's/^  \[[^]]*\]//' | tr '\n' ';' | cut -c1-300)"
	cd "$ROOT" && rm -rf "$d"
}
echo "#### 1"
one none test_space_second test_second_carried_goods_are_saved
one out test_space_second test_second_carried_goods_are_saved
one gather test_space_second test_second_carried_goods_are_saved
one none.line3 test_space_line3 test_line3_the_crew_outlives_the_town
echo "#### 2"
for i in 1 2 3 4 5; do one none.ui$i test_space_orders_ui scene_test_space_change_place; done
for i in 1 2 3; do one ui_reset_wait.$i test_space_orders_ui scene_test_space_change_place; done
for i in 1 2 3; do one ui_noreset_wait.$i test_space_orders_ui scene_test_space_change_place; done
for i in 1 2 3; do one ui_noreset.$i test_space_orders_ui scene_test_space_change_place; done
echo "LAST DONE"
