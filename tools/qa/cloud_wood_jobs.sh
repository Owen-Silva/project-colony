#!/usr/bin/env bash
# Lane v031-join, cloud: does the first woodcutter's log reserve (Citizens._woodcutter_waits) cost a town its hires or
# a full family its house? Runs tests/test_citizens_jobs_balance.gd (nobody steers, and with a woodcutter placed at
# 60 s) and tests/test_cit_grow.gd on many seeds, with the reserve off, on, and as in SED_ALT. The tree is patched in place
# (a throwaway runner): seeds and the rule come from the environment. READ-ONLY for the game. Judge by the WOODJOBS lines
# and "WOOD JOBS runs=N of N script errors: 0".
# Lane store-sells: mode "old" = the town store sells families nothing (Citizens._store_sale taken out), any other name
# = as built ("on on2" = the same town twice: "SAME" at the end compares every day's hash). WHATS=play: a player places
# a building every day (CITPLAY = when each stood). WDAYS = game days a town runs (10). CITDEBT = every loan, payment,
# write-off and wedding of a family that owes the town store, every building done, and every morning a site gets no loan
# only because of the open debt (tick, family, value; tools/qa/store_debts.py reads them). SALES=n: the store serves at most
# n sites a tick (Citizens.store_sales), CITSPAN = a tick that left some for the next one. GODOT_BIN = the engine (Windows: the console exe).
set -u
G=${GODOT_BIN:-$PWD/Godot_v4.7.2-stable_linux.x86_64}
OUT=$PWD/woodjobs_out
mkdir -p "$OUT"
python3 - <<'E' || exit 1
def cut(p, a, b):
    s = open(p, encoding="utf-8").read()   # a Windows checkout has CRLF
    assert s.count(a) == 1, (p, a, s.count(a))
    open(p, "w", encoding="utf-8", newline="").write(s.replace(a, b))
cut("sim/citizens/citizens.gd", "func _woodcutter_waits(n: int) -> bool:\n",
    "static var _wmode := OS.get_environment(\"WMODE\")\nfunc _woodcutter_waits(n: int) -> bool:\n"
    "\tif _wmode == \"off\" or (_wmode.begins_with(\"t\") and _tick >= int(_wmode.substr(1)) * 1800):\n\t\treturn false\n")
cut("sim/citizens/citizens.gd", "func _store_sale(d: PackedInt64Array) -> String:\n",
    "func _store_sale(d: PackedInt64Array) -> String:\n\tif _wmode == \"old\":\n\t\treturn \"\"\n")
cut("sim/citizens/citizens.gd", "\t\tfor e in lacks:\n\t\t\tvar r: int = int(e[0])\n\t\t\tvar n: int = mini(int(e[1]), mini(int(spare[r])",
    "\t\tprint(\"CITSALE day %d f%d lacks %s worth %d spare logs %d store logs %d\" % [_tick / 18000, hid, str(lacks), worth, int(spare[0]), int(pub[0])])\n"
    "\t\tfor e in lacks:\n\t\t\tvar r: int = int(e[0])\n\t\t\tvar n: int = mini(int(e[1]), mini(int(spare[r])")
import os
if os.environ.get("SALES"):
    cut("sim/citizens/citizens.gd", "var store_sales := DC.STORE_SALES_PER_TICK", "var store_sales := %d" % int(os.environ["SALES"]))
    cut("sim/citizens/citizens.gd", "\t\t_mk_sale = [d, spare, sold, lent, asks, lend]\n",
        "\t\t_mk_sale = [d, spare, sold, lent, asks, lend]\n\t\tprint(\"CITSPAN day %d tick %d\" % [_tick / 18000, _tick])\n")
p = "tests/test_citizens_jobs_balance.gd"
cut("sim/citizens/citizens.gd", "\t\thh.debt[hid] += v\n", "\t\thh.debt[hid] += v\n\t\tprint(\"CITDEBT %d f%d lent %d %s site %d left %s\" % [_tick, hid, v, hh.plan_kind[hid], hh.plan_site[hid], str(site_lacks(hh.plan_site[hid])).replace(\" \", \"\")])\n")
cut("sim/citizens/citizens.gd", "\thh.debt[hid] -= paid\n", "\thh.debt[hid] -= paid\n\tprint(\"CITDEBT %d f%d paid %d\" % [_tick, hid, paid])\n")
cut("sim/citizens/citizens.gd", "\t\t\thh.debt[heir] += hh.debt[hid]\n", "\t\t\thh.debt[heir] += hh.debt[hid]\n\t\t\tprint(\"CITDEBT %d f%d wed %d f%d\" % [_tick, hid, hh.debt[hid], heir])\n")
# a workshop site that lacks something the store could spare this morning, and gets no loan only because of the open debt
cut("sim/citizens/citizens.gd", "\tif units == 0 and loaned == 0:\n",
    "\tfor hid in _mk_ids:\n\t\tif spare.is_empty() or not hh.is_alive(hid) or hh.plan_site[hid] <= 0 or hh.debt[hid] == 0 or not DC.is_business(hh.plan_kind[hid]) \\\n"
    "\t\t\t\tor (hh.plan_state[hid] != DC.Plan.SUPPLYING and hh.plan_state[hid] != DC.Plan.BUILDING):\n\t\t\tcontinue\n"
    "\t\tvar can := []\n\t\tvar lk: Array = site_lacks(hh.plan_site[hid])\n\t\tfor e in lk:\n\t\t\tif spare[int(e[0])] > 0:\n\t\t\t\tcan.append([e[0], mini(int(e[1]), spare[int(e[0])])])\n"
    "\t\tif not can.is_empty():\n\t\t\tprint(\"CITDEBT %d f%d blocked %d site %d lacks %s can %s\" % [_tick, hid, hh.debt[hid], hh.plan_site[hid], str(lk).replace(\" \", \"\"), str(can).replace(\" \", \"\")])\n"
    "\tif units == 0 and loaned == 0:\n")
cut("sim/citizens/citizens.gd", "\tvar kind: String = str(b.get(\"kind\", \"\"))\n\tif kind == \"campfire\" and not _campfires.has(bid):\n",
    "\tvar kind: String = str(b.get(\"kind\", \"\"))\n\tprint(\"CITDEBT %d f%d done 0 site %d\" % [_tick, int(b.get(\"own\", 0)), bid])\n\tif kind == \"campfire\" and not _campfires.has(bid):\n")
cut("sim/citizens/citizens.gd", "\tif rest > 0:\n", "\tif rest > 0:\n\t\tprint(\"CITDEBT %d f%d off %d\" % [_tick, hid, rest])\n")
one = "static var SEEDS := [int(OS.get_environment(\"WSEED\"))]\nconst FLOOR := 1\n"   # one town a run
cut(p, "const SEEDS := [12, 13, 14, 15, 16, 17, 18, 19]\nconst FLOOR := 2\n", one)
cut(p, "const DAYS := 10\n", "static var DAYS := maxi(10, int(OS.get_environment(\"WDAYS\")))\n")
cut(p, "\tfor i in n:\n", "\tfor i in n:\n\t\tif i == 1800 and OS.get_environment(\"WPLACE\") == \"1\":\n"
    "\t\t\tvar wp: Vector2i = load(\"res://sim/sandbox.gd\")._spot(s, \"woodcutter\", c.home)\n"
    "\t\t\tif wp.x >= 0:\n\t\t\t\ts.enqueue(load(\"res://sim/commands.gd\").place(s.tick, \"woodcutter\", wp.x, wp.y))\n"
    "\t\tif OS.get_environment(\"WPLACE\") == \"2\":\n\t\t\t_play(s, c, i)\n")
cut(p, "\tvar cit = c.cit\n", "\t_day_row(s, c, DAYS)\n\tvar cit = c.cit\n")
cut(p, "\t\t\tby_day.append(int(c.cit.stats().get(\"hires\", 0)))\n",
    "\t\t\tby_day.append(int(c.cit.stats().get(\"hires\", 0)))\n\t\t\t_day_row(s, c, i / Defs.DAY_TICKS)\n")
open(p, "a", encoding="utf-8", newline="").write('''
## One line a day: the town's logs, its woodcutter, the families without a home and what every open family site lacks.
func _day_row(s, c, day: int) -> void:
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
	var st: Dictionary = cit.stats()
	print("CITDAY %d pub_logs %d woodcutter %s homeless %d food %d%s | people %d families %d deaths %d houses %d hires %d sold %d hash %d store %s lent %d paid %d off %d" % [
		day, int(cit.pub[Defs.Res.LOGS]), wood, homeless, int(c.stock[Defs.Res.FOOD]), sites, cit.host.cit_agent_ids().size(),
		hh.count(), int(st.get("deaths", 0)), int(hh.housing.n_spec) if hh.housing != null else 0, int(st.get("hires", 0)),
		int(st.get("store_sold", 0)), s.state_hash(), str(Array(cit.pub)),
		int(st.get("store_lent", 0)), int(st.get("store_repaid", 0)), int(st.get("store_written_off", 0))])

## A player's first days: [tick, kind]. Prints when each stands (the first public one of its kind more than before).
const PLAY := [[1800, "woodcutter"], [9000, "storage"], [18000, "farm"], [36000, "quarry"], [54000, "sawmill"], [72000, "house"],
	[90000, "storage"], [108000, "house"]]
var _open := []                       # [kind, placed tick, how many stood then]
func _stand(c, kind: String) -> int:
	var n := 0
	for bid in c.cit.host.cit_building_ids():
		var at: Dictionary = c.cit.host.cit_building_pos(bid)
		if str(at.get("kind", "")) == kind and bool(at.get("done", false)) and int(c.cit.host.cit_building(bid).get("own", 0)) == 0:
			n += 1
	return n
func _play(s, c, i: int) -> void:
	for row in PLAY:
		if int(row[0]) == i:
			var wp: Vector2i = load("res://sim/sandbox.gd")._spot(s, row[1], c.home)
			if wp.x >= 0:
				s.enqueue(load("res://sim/commands.gd").place(s.tick, row[1], wp.x, wp.y))
				_open.append([row[1], i, _stand(c, row[1])])
	if i % 100 == 0:
		for o in _open.duplicate():
			if _stand(c, o[0]) > int(o[2]):
				print("CITPLAY %s placed %d stood after %d" % [o[0], o[1], i - int(o[1])])
				_open.erase(o)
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
	WSEED="$1" WMODE="$2" WPLACE="$(case "$3" in hire1) echo 1 ;; play) echo 2 ;; *) echo 0 ;; esac)" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$only XDG_DATA_HOME="$OUT/home_$1_$2_$3" \
		timeout 2400 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 1000000 >"$OUT/$3_$1_$2.log"
	sed -nE "s/^(CITJOBSBAL seed|CITGROW|CITDAY|CITSALE|CITPLAY|CITDEBT|CITSPAN)/WOODJOBS $3 seed=$1 mode=$2 | \1/p" "$OUT/$3_$1_$2.log" | cut -c1-900
}
export -f one
N=$(jobs_list | wc -l)
jobs_list | xargs -P "$(nproc)" -L 1 bash -c 'one "$@"' _ >"$OUT/rows_raw.txt"
sort "$OUT/rows_raw.txt" >"$OUT/rows.txt"
grep -vE 'CITDAY|CITSALE|CITPLAY|CITDEBT|CITSPAN' "$OUT/rows.txt" | cut -c1-300
grep -h -A3 -E "SCRIPT ERROR|Parse Error|Error calling" "$OUT"/*_*_*.log | head -20
rm -rf "$OUT"/home_*
for f in "$OUT"/*_on2.log; do
	[ -f "$f" ] || continue
	a=$(grep -oE '^CITDAY [0-9]+ |hash [0-9]+' "$f"); b=$(grep -oE '^CITDAY [0-9]+ |hash [0-9]+' "${f%2.log}.log")
	[ -n "$a" ] && [ "$a" = "$b" ] && echo "SAME yes $(basename "$f") days $(grep -c hash <<<"$a") sum $(tr -d '\r' <<<"$a" | cksum | cut -d' ' -f1)" || echo "SAME NO $(basename "$f")"
done
[ -z "${SALES:-}" ] || echo "SPAN SALES=$SALES ticks that left some for the next: $(cat "$OUT"/*_*_*.log | grep -c '^CITSPAN')"
echo "WOOD JOBS runs=$(cat "$OUT"/*_*_*.log | grep -cE '[0-9]+ passed') of $N script errors: $(cat "$OUT"/*_*_*.log | grep -cE 'SCRIPT ERROR|Parse Error|Error calling')"
