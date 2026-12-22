extends RefCounted
## v0.2.10 hotfix (lane hot-navy): the Build dock lists the coastal gun, the AA gun and the radar post. In v0.2.8 and
## v0.2.9 no menu did (Defs.CATALOG_ORDER_ARMY stops at the barracks), so nobody could place one.

const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const BuildDock = preload("res://ui/build_dock.gd")

const NODE_OF := {"coastal_gun": "naval_yards", "aa_gun": "radar_aa", "radar_post": "radar_aa"}
const LOCK := {"coastal_gun": "Research Naval yards first", "aa_gun": "Research Radar and AA first",
	"radar_post": "Research Radar and AA first"}

func _game():
	var s = load("res://sim/sim.gd").new()
	s.new_game(4242)
	return s

## The picker's list has each of the three once, in the Defence group, placed with the army tool, at the rules' price;
## the landmine stays last.
func test_the_picker_lists_the_navy_defences(t) -> void:
	var seen := {}
	var last := ""
	for e in Contract.picker_catalog():
		last = String(e.id)
		if not NODE_OF.has(last):
			continue
		seen[last] = int(seen.get(last, 0)) + 1
		t.check(String(e.category) == Contract.DEFENCE and bool(e.get("defence", false)), "%s is in the Defence group" % last)
		t.check(String(e.tech) == NODE_OF[last], "%s waits for %s" % [last, e.tech])
		var n := 0
		for r in Defs.RES_COUNT:
			var want := int(Defs.BUILDINGS_ARMY[last].cost[r])
			t.check(int(e.cost.get(Defs.RES_IDS[r], 0)) == want, "%s costs %d %s" % [last, want, Defs.RES_IDS[r]])
			n += want
		t.check(n > 0, "%s has a price" % last)
	t.check(last == Contract.LANDMINE, "the landmine stays last (%s)" % last)
	for id in NODE_OF:
		t.check(int(seen.get(id, 0)) == 1, "%s is listed once (%d)" % [id, int(seen.get(id, 0))])

## Locked by its node's shown name before the research, open after it.
func test_the_lock_names_the_research(t) -> void:
	var s = _game()
	for id in NODE_OF:
		t.check(Contract.locked_text(s, id) == LOCK[id], "%s locked: '%s'" % [id, Contract.locked_text(s, id)])
	for n in ["naval_yards", "radar_aa"]:
		s.colony.tech.unlock(n)
	for id in NODE_OF:
		t.check(Contract.locked_text(s, id) == "", "%s open after its research: '%s'" % [id, Contract.locked_text(s, id)])

## The real Build dock has a row for each.
func scene_test_the_build_dock_has_the_rows(t) -> void:
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	var dock = BuildDock.new()
	sv.add_child(dock)
	for id in NODE_OF:
		t.check(dock.find_child("Row_" + id, true, false) != null, "the Build dock has a %s row" % id)
	sv.queue_free()
