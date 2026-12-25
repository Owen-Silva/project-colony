#!/usr/bin/env bash
# Three questions about the space line, answered by printing, never by changing a rule. Cloud only.
# It walks through old commits, so run a copy: cp tools/qa/cloud_space_line3_why.sh ../why.sh && bash ../why.sh
# A: which commit made test_second_carried_goods_are_saved red, and which field of the loaded game differs first.
# B: why the digest of the 200 trips moved between 150368387 and this commit: the first order the two answer differently.
# C: test_space_orders_ui five times: how often is change_place red?
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$(git rev-parse HEAD)
OLD=150368387
for c in b1413f91de67d0cc566a1ce122287ea8b465f62c \
	7408905e8481c41303d4f87c770ef41ffbd2769e \
	2f95f523a4d0e858eaba88a7861b74619532d2fa \
	0021f482a2e841ff2a1cad1b0ae3f58b59942ec3 \
	835a9e338ed7d68cb3189782d52ef60635f8dbad \
	1503683876ba3b6f456d76c833d07ac0d124d02d; do
	git fetch -q --depth 1 origin $c || echo "NO FETCH $c"
done
. tools/qa/cloud_capped.sh
mkdir -p shots/why
at() { git checkout -q -f "$1" || { echo "NO CHECKOUT $1"; return 1; }; git log --oneline -1; bash tools/godot_import.sh "$G" . | tail -1; }
run() { COLONY_TEST_ONLY=$1 capped "$2" 900 "$G" --headless --path . -s tests/run_tests.gd; cp "$2" shots/why/; }

echo "#### A1 carried goods, commit by commit"
for c in b1413f91d 7408905e8 2f95f523a 0021f482a 835a9e338 $OLD; do
	at $c || continue
	run test_space_second why_a_$c.log
	echo "A1 $c: $(grep -aE '[0-9]+ passed' why_a_$c.log | tail -1); carried goods: $(grep -aE '(ok|PASS|FAIL).*carried_goods' why_a_$c.log | head -1 | cut -c1-120); errors $(grep -acE 'SCRIPT ERROR|Parse Error|Error calling method' why_a_$c.log)"
done

echo "#### A2 the first field that differs, at $HERE"
at "$HERE"
cat > tests/test_zz_why.gd <<'P'
extends RefCounted
const Defs = preload("res://sim/defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Rest = preload("res://sim/space/rest.gd")
const F = preload("res://tests/test_space_flights.gd")
const Z = preload("res://tests/test_space_rest.gd")
const PLANKS := Defs.Res.PLANKS

## The first path where a and b differ, "" = nowhere.
static func _diff(a, b, path := "") -> String:
	if a is Dictionary and b is Dictionary:
		var keys: Array = a.keys()
		for k in b:
			if not a.has(k):
				keys.append(k)
		for k in keys:
			if not a.has(k) or not b.has(k):
				return "%s.%s only on %s: %s" % [path, k, "u" if a.has(k) else "v", str(a.get(k, b.get(k))).left(160)]
			var d := _diff(a[k], b[k], "%s.%s" % [path, k])
			if d != "":
				return d
		return ""
	if a is Array and b is Array:
		if a.size() != b.size():
			return "%s sizes %d and %d" % [path, a.size(), b.size()]
		for i in a.size():
			var d := _diff(a[i], b[i], "%s[%d]" % [path, i])
			if d != "":
				return d
		return ""
	return "" if str(a) == str(b) else "%s: u %s, v %s" % [path, str(a).left(160), str(b).left(160)]

static func _look(what: String, u, v, to: int) -> void:
	print("WHY %s: hash %s" % [what, "equal" if F._hash(u) == F._hash(v) else "DIFFERS"])
	print("WHY   save: %s" % _diff(JSON.parse_string(JSON.stringify(u.to_dict())), JSON.parse_string(JSON.stringify(v.to_dict())), "save"))
	print("WHY   canonical: %s" % _diff(u.canonical(), v.canonical(), "space"))
	for id in u.ids:
		print("WHY   state_array of %d: %s" % [id, _diff(u.bodies[id].state_array(), v.bodies[id].state_array(), "state") if v.bodies.has(id) else "asleep on v"])
	print("WHY   not saved, Colony.moved: u %s, v %s; diary out: u %s, v %s" % [u.bodies[to].players[0].colony.moved, v.bodies[to].players[0].colony.moved,
		u.awake_rows[to].diary._out.get(0, []).slice(PLANKS, PLANKS + 1), v.awake_rows[to].diary._out.get(0, []).slice(PLANKS, PLANKS + 1)])

func test_why(t) -> void:
	for ended in [false, true]:
		var g := Z._away(true)
		var u = g[0]
		var to: int = g[1]
		Z._steps(u, 3)
		u.bodies[to].players[0].colony.deposit_goods(PLANKS, 7)
		if ended:
			u.apply_due()                # the end of a turn's orders
		var two := Z._reload(u)
		t.check(two[0] == "", "loads: %s" % two[0])
		var v = two[1]
		print("WHY ==== %s" % ("the turn ended before the save, as in the game" if ended else "as the test has it: goods put in by hand, saved at once"))
		_look("after the load", u, v, to)
		for w in [u, v]:
			w.bodies[to].players[0].colony.stock_take(PLANKS, 5)
		for i in 3:
			u.step()
			v.step()
			_look("after step %d" % (i + 1), u, v, to)
P
run test_zz_why why_a2.log
grep -aE "^WHY|passed|SCRIPT ERROR|Parse Error" why_a2.log | cut -c1-420
rm tests/test_zz_why.gd

echo "#### C test_space_orders_ui five times"
for i in 1 2 3 4 5; do
	run test_space_orders_ui why_c_$i.log
	echo "C $i: $(grep -aE '[0-9]+ passed' why_c_$i.log | tail -1) | $(grep -aE '^FAIL' why_c_$i.log | cut -c1-90 | tr '\n' ';') errors $(grep -acE 'SCRIPT ERROR|Parse Error' why_c_$i.log)"
	grep -aE "^  \[.*change_place" why_c_$i.log | cut -c1-300
done

echo "#### B the 200 trips"
cat > ../why_patch.py <<'P'
import sys
def put(path, old, new, need=True):
	s = open(path, encoding="utf-8").read()
	n = s.count(old)
	if n != 1:
		print("PATCH %s: %d times: %s" % (path, n, old.strip()[:70]))
		if need: sys.exit(1)
		return
	open(path, "w", encoding="utf-8", newline="\n").write(s.replace(old, new))
T = "tests/test_space_routes.gd"
put(T, "\t\t\t\tF._do(m, cmd.duplicate(true), pid)\n\t\t# On to", """\t\t\t\tF._do(m, cmd.duplicate(true), pid)
			print("P3 order round %d trips %d tick %d player %d type %s ship %s route %s -> space %d" % [rounds, trips, ms[0].tick, pid, cmd.get("type"), cmd.get("id", cmd.get("ship")), str(cmd.get("route")).left(150), ms[0].space_hash()])
		# On to""")
put(T, "\t\t\t\tdig = ShipTest._mix(dig, F._hash(h).hash())\n", """\t\t\t\tdig = ShipTest._mix(dig, F._hash(h).hash())
				print("P3 trip %d round %d ship %d dig %d" % [trips, rounds, int(r.id), dig])
""")
put(T, "\t\t\tvar got := RestTest._reload(h) ", """\t\t\tfor id in h.awake_rows:
				if h.bodies.has(id) and h.awake_rows[id].diary._day >= 0:
					print("P4 joiner in round %d, planet %d: not yet in the diary %s" % [rounds, id, h.bodies[id].players.map(func(q): return q.colony.moved if q.colony != null else {})])
			var got := RestTest._reload(h) """)
if sys.argv[1] == "new":
	R = "sim/space/routes.gd"
	put(R, "\t\t\treturn E_AWAY_TAKEN % ship_name(o)   # it chose", "\t\t\t_p3(u, pid, r, rt, o, \"stands\")\n\t\t\treturn E_AWAY_TAKEN % ship_name(o)   # it chose")
	put(R, "\t\t\treturn E_AWAY_TAKEN % ship_name(o)   # the other", "\t\t\t_p3(u, pid, r, rt, o, \"mirror\")\n\t\t\treturn E_AWAY_TAKEN % ship_name(o)   # the other")
	s = open(R, encoding="utf-8").read()
	s += """
## Printed: an order item 2 refuses, and whether the rules of 150368387 would have let it pass.
static func _p3(u, pid: int, r: Dictionary, rt: Dictionary, by: Dictionary, why: String) -> void:
	var old := false
	for o: Dictionary in u.fleet.rows:
		if int(o.pid) != pid or not on(o) or (not r.is_empty() and int(o.id) == int(r.id)):
			continue
		if int(o.route.a) == int(rt.a) or (int(rt.b) > 0 and int(o.route.b) == int(rt.b)):
			old = true
	print("P3 ITEM2 %s tick %d player %d ship %s far pad %d because of ship %d: %s" % [why, u.tick, pid, r.get("id", "new"), int(rt.b), int(by.id), "refused before too" if old else "ACCEPTED BEFORE"])
"""
	open(R, "w", encoding="utf-8", newline="\n").write(s)
P
trips() {   # <commit> <old|new>
	at "$1" || return
	python3 ../why_patch.py "$2" || { echo "B $2: PATCH FAILED"; return; }
	run test_space_routes why_b_$2.log
	echo "B $2: $(grep -aE '[0-9]+ passed' why_b_$2.log | tail -1); errors $(grep -acE 'SCRIPT ERROR|Parse Error|Error calling method' why_b_$2.log)"
	grep -aE "^SPACEROUTES (trips|seen)" why_b_$2.log | tail -2 | cut -c1-500
	grep -aE "^P3" why_b_$2.log > why_b_$2.txt; cp why_b_$2.txt shots/why/
	echo "B $2: joins looked at $(grep -acE '^P4' why_b_$2.log), with goods not yet in the diary $(grep -aE '^P4' why_b_$2.log | grep -acE '\{ *\"?[0-9]')"
	grep -aE '^P4' why_b_$2.log | head -3 | cut -c1-200
}
trips $OLD old
trips "$HERE" new
echo "B item 2, each order once: accepted before $(grep -a 'ITEM2' why_b_new.txt | sort -u | grep -ac 'ACCEPTED BEFORE'), refused before too $(grep -a 'ITEM2' why_b_new.txt | sort -u | grep -ac 'refused before too')"
echo "B first lines that differ (< $OLD, > here):"
diff why_b_old.txt why_b_new.txt | head -12 | cut -c1-420
echo "B first trips that differ:"
diff <(grep -a '^P3 trip' why_b_old.txt) <(grep -a '^P3 trip' why_b_new.txt) | head -6
echo "WHY DONE"
