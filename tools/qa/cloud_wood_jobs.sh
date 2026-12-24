#!/usr/bin/env bash
# Lane v031-join, cloud: does the first woodcutter's log reserve (Citizens._woodcutter_waits) cost a town its hires or
# a full family its house? Runs tests/test_citizens_jobs_balance.gd (nobody steers, and with a woodcutter placed at
# 60 s) and tests/test_cit_grow.gd on many seeds, with the reserve off, on, and as in SED_ALT. The tree is patched in place
# (a throwaway runner): seeds and the rule come from the environment. READ-ONLY for the game. Judge by the WOODJOBS lines
# and "WOOD JOBS runs=N of N script errors: 0".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/woodjobs_out
mkdir -p "$OUT"
python3 - <<'E' || exit 1
def cut(p, a, b):
    s = open(p, encoding="utf-8", newline="").read()
    assert s.count(a) == 1, (p, a, s.count(a))
    open(p, "w", encoding="utf-8", newline="").write(s.replace(a, b))
cut("sim/citizens/citizens.gd", "func _woodcutter_waits(n: int) -> bool:\n",
    "static var _wmode := OS.get_environment(\"WMODE\")\nfunc _woodcutter_waits(n: int) -> bool:\n"
    "\tif _wmode == \"off\" or (_wmode.begins_with(\"t\") and _tick >= int(_wmode.substr(1)) * 1800):\n\t\treturn false\n")
p = "tests/test_citizens_jobs_balance.gd"
one = "static var SEEDS := [int(OS.get_environment(\"WSEED\"))]\nconst FLOOR := 1\n"   # one town a run
cut(p, "const SEEDS := [12, 13, 14, 15, 16, 17, 18, 19]\nconst FLOOR := 2\n", one)
cut(p, "\tfor i in n:\n", "\tfor i in n:\n\t\tif i == 1800 and OS.get_environment(\"WPLACE\") == \"1\":\n"
    "\t\t\tvar wp: Vector2i = load(\"res://sim/sandbox.gd\")._spot(s, \"woodcutter\", c.home)\n"
    "\t\t\tif wp.x >= 0:\n\t\t\t\ts.enqueue(load(\"res://sim/commands.gd\").place(s.tick, \"woodcutter\", wp.x, wp.y))\n")
cut(p, "\t\t\tby_day.append(int(c.cit.stats().get(\"hires\", 0)))\n",
    "\t\t\tby_day.append(int(c.cit.stats().get(\"hires\", 0)))\n\t\t\t_day_row(c, i / Defs.DAY_TICKS)\n")
open(p, "a", encoding="utf-8", newline="").write('''
## One line a day: the town's logs, its woodcutter, the families without a home and what every open family site lacks.
func _day_row(c, day: int) -> void:
	var cit = c.cit
	var hh = cit.hh
	var wood := "none"
	for bid in cit.host.cit_building_ids():
		var at: Dictionary = cit.host.cit_building_pos(bid)
		if str(at.get("kind", "")) == "woodcutter":
			wood = "done" if bool(at.get("done", false)) else "site %s" % str(cit.host.cit_building(bid).get("need_res", []))
	var homeless := 0
	var sites := ""
	for hid in hh.ids():
		homeless += 1 if hh.home[hid] == 0 else 0
		if str(hh.plan_kind[hid]) != "":
			sites += " f%d:%s/%d lacks %s holds %d logs granted %d;" % [hid, hh.plan_kind[hid], hh.plan_state[hid],
				str(cit.site_lacks(hh.plan_site[hid])), hh.claim(hid, Defs.Res.LOGS), hh.granted[hid]]
	print("CITDAY %d pub_logs %d woodcutter %s homeless %d food %d%s" % [day, int(cit.pub[Defs.Res.LOGS]), wood, homeless,
		int(c.stock[Defs.Res.FOOD]), sites])
''')
cut("tests/test_cit_grow.gd", "const SEEDS := [2, 3, 4, 5, 6, 7]\nconst FLOOR := 3\n", one)
E
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
jobs_list() {
	for seed in ${SEEDS:-1 2 3 5 7 11 12 13}; do for mode in ${MODES:-off on t5}; do for what in ${WHATS:-hire0 hire1 grow}; do
		echo "$seed $mode $what"
	done; done; done
}
export G OUT
one() {
	local only=test_citizens_jobs_balance
	[ "$3" = grow ] && only=test_cit_grow
	WSEED="$1" WMODE="$2" WPLACE="$([ "$3" = hire1 ] && echo 1 || echo 0)" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$only XDG_DATA_HOME="$OUT/home_$1_$2_$3" \
		timeout 2400 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 1000000 >"$OUT/$3_$1_$2.log"
	sed -nE "s/^(CITJOBSBAL seed|CITGROW|CITDAY)/WOODJOBS $3 seed=$1 mode=$2 | \1/p" "$OUT/$3_$1_$2.log" | cut -c1-900
}
export -f one
N=$(jobs_list | wc -l)
jobs_list | xargs -P "$(nproc)" -L 1 bash -c 'one "$@"' _ >"$OUT/rows_raw.txt"
sort "$OUT/rows_raw.txt" >"$OUT/rows.txt"
grep -v CITDAY "$OUT/rows.txt" | cut -c1-300
grep -h -A3 -E "SCRIPT ERROR|Parse Error|Error calling" "$OUT"/*_*_*.log | head -20
rm -rf "$OUT"/home_*
echo "WOOD JOBS runs=$(cat "$OUT"/*_*_*.log | grep -cE '[0-9]+ passed') of $N script errors: $(cat "$OUT"/*_*_*.log | grep -cE 'SCRIPT ERROR|Parse Error|Error calling')"
