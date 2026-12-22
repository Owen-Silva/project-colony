extends RefCounted
## v0.2.10 hotfix (lane hot-navy): the Build dock lists the coastal gun, the AA gun and the radar post. In v0.2.8 and
## v0.2.9 no menu did (Defs.CATALOG_ORDER_ARMY stops at the barracks), so nobody could place one.

const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const BuildDock = preload("res://ui/build_dock.gd")
const Commands = preload("res://sim/commands.gd")
const Walls = preload("res://sim/army/walls.gd")
const AC = preload("res://tests/test_army_commands_v021.gd")

const NODE_OF := {"coastal_gun": "naval_yards", "aa_gun": "radar_aa", "radar_post": "radar_aa",
	"concrete_wall": "fortification", "bunker": "fortification", "mg_nest": "fortification"}   # lane ui-left
const LOCK := {"coastal_gun": "Research Naval yards first", "aa_gun": "Research Radar and AA first",
	"radar_post": "Research Radar and AA first",
	"concrete_wall": "Research Fortification first", "bunker": "Research Fortification first",
	"mg_nest": "Research Fortification first"}

func _game():
	var s = load("res://sim/sim.gd").new()
	s.new_game(4242)
	return s

## The picker's list has each of them once, in the Defence group, placed with the army tool, at the rules' price;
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
	for n in ["naval_yards", "radar_aa", "fortification"]:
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

## Lane ui-left: the wall command the menu rows send puts down each of the three, at the row's price, and it does its
## job: the concrete wall stands stronger than a stone one, the bunker takes a garrison, the MG nest is a gun.
func test_the_fortification_rows_can_be_built(t) -> void:
	var s = AC._solo(4242)
	var c = s.colony
	var at: Vector2i = AC._free_block(s, c, 3, 1)
	t.check(at.x >= 0, "free ground")
	if at.x < 0:
		return
	var ids := ["concrete_wall", "bunker", "mg_nest"]
	t.check(AC._try(s, Commands.wall(0, at.x, at.y, at.x, at.y, "bunker")) != "" and c.walls.kind_at(at.x, at.y) < 0, "refused before the research")
	c.tech.unlock_all(true)
	for i in ids.size():
		var id: String = ids[i]
		var x := at.x + i
		var before: Array = AC._stock(c)
		var said: String = AC._try(s, Commands.wall(0, x, at.y, x, at.y, id))
		t.check(c.walls.kind_at(x, at.y) == Walls.kind_id(id), "%s stands (%s)" % [id, said])
		for r in Defs.RES_COUNT:
			t.check(int(before[r]) - int(c.stock[r]) == int(Defs.BUILDINGS_ARMY[id].cost[r]), "%s took its price in %s" % [id, Defs.RES_IDS[r]])
	t.check(c.walls.hpmax_at(at.x, at.y) > int(Walls.K_HP[Walls.kind_id("stone_wall")]), "the concrete wall is stronger than stone")
	t.check(s.defences.garrison_slots_at(at.x + 1, at.y) > 0 and s.defences.garrison_range_at(at.x + 1, at.y) > 0, "the bunker takes soldiers")
	t.check(s.defences.has_turret(at.x + 2, at.y), "the MG nest is a gun")
