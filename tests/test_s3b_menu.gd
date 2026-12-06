extends RefCounted
## Lane s3b-menu: the build menu (inventory, E) lists stage 3 kinds + the road tool, locked ones dimmed with a
## lock mark, a "Research X first" tooltip and no drag; research unlocks them on the next open. Overview and
## the storage screen read stage 3 buildings and resources; the title says "stage 3 preview".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Contract = preload("res://ui/contract.gd")
const Inventory = preload("res://ui/inventory.gd")
const TitleMenu = preload("res://ui/title_menu.gd")

const Overview = preload("res://ui/overview.gd")
const StorageScreen = preload("res://ui/storage_screen.gd")
const HomeLoader = preload("res://ui/home/home_loader.gd")

static func _cheat(s, name: String, args: Array) -> void:
	s.enqueue(Contract.cheat(s.tick, name, args))
	s.step()

static func _sim():
	var s = Sim.new()
	s.new_game(4242)
	return s

func test_catalog_all_has_stage3_and_road(t) -> void:
	var ids := {}
	for e in Contract.catalog_all():
		ids[String(e.id)] = e
	for k in Defs.BUILD_ORDER_S3:
		t.check(ids.has(k), "catalog_all lists %s" % k)
		t.check(Contract.is_buildable(k), "%s is buildable" % k)
		t.check(not Contract.entry(k).is_empty(), "entry(%s)" % k)
	t.check(ids.has(Contract.ROAD) and Contract.is_buildable(Contract.ROAD), "road in the catalog")
	t.check(Contract.entry("shelter").get("name", "") == "Shelter", "entry still finds stage 1-2 kinds")
	t.check(Contract.entry("nope").is_empty() and not Contract.is_buildable("nope"), "unknown id")
	var inv = Inventory.new()
	for id in ids:
		t.check(inv.tiles.has(id), "inventory tile for %s" % id)
	var road: Texture2D = Inventory.icon(Contract.ROAD)
	t.check(road != null and road.get_width() == 16 and road.get_height() == 16, "road icon is 16x16")
	inv.free()

func test_no_sim_locks_stage3(t) -> void:
	var inv = Inventory.new()          # built with no sim: nothing researched
	t.check(inv.is_locked("mine") and inv.is_locked("smelter") and inv.is_locked(Contract.ROAD), "locked without research")
	t.check(not inv.is_locked("research_hut") and not inv.is_locked("shelter"), "research hut + stage 1-2 never locked")
	t.check(inv.quick_assign("mine") == -1 and inv.hotbar[0] == "", "quick assign refuses a locked item")
	inv.drop_on_slot(1, {"from": "catalog", "id": "smelter"})
	t.check(inv.hotbar[1] == "", "dropping a locked item does nothing")
	t.check(inv.quick_assign("research_hut") == 0, "research hut assignable")
	inv.free()

func scene_test_locked_items_unlock_after_research(t) -> void:
	var s = _sim()
	var inv = Inventory.new()
	t.root.add_child(inv)
	inv.open(s)
	for k in ["mine", "smelter", Contract.ROAD]:
		t.check(inv.is_locked(k), "%s locked before research" % k)
		t.check(inv._drag_catalog(Vector2.ZERO, k) == null, "%s not draggable while locked" % k)
		t.check(inv._lock_marks[k].visible and inv._tile_bodies[k].modulate.a < 0.9, "%s shows dimmed + lock mark" % k)
	t.check(not inv.is_locked("research_hut") and inv._drag_catalog(Vector2.ZERO, "research_hut") != null, "research hut draggable")
	t.check(not inv._lock_marks["research_hut"].visible, "no lock mark on the research hut")
	inv._hover("mine", inv.tiles["mine"])
	t.check(inv._tip_lock.visible and inv._tip_lock.text == "Research Mining first", "mine tooltip: '%s'" % inv._tip_lock.text)
	t.check(inv._tip_name.text == "Mine" and inv._tip_cost.text.begins_with("Cost: "), "tooltip keeps name + cost")
	inv._hover(Contract.ROAD, inv.tiles[Contract.ROAD])
	t.check(inv._tip_lock.text == "Research Roads first", "road tooltip: '%s'" % inv._tip_lock.text)
	t.check(inv._tip_cost.text.ends_with("a tile"), "road cost per tile: '%s'" % inv._tip_cost.text)
	inv._hover("shelter", inv.tiles["shelter"])
	t.check(not inv._tip_lock.visible, "no lock line on an unlocked item")
	inv.close()
	_cheat(s, "unlock_tech", ["mining"])
	t.check(s.colony.tech.unlocked("mining"), "unlock_tech mining landed")
	inv.open(s)
	t.check(not inv.is_locked("mine") and inv._drag_catalog(Vector2.ZERO, "mine") != null, "mine unlocked + draggable")
	t.check(not inv._lock_marks["mine"].visible and inv._tile_bodies["mine"].modulate == Color.WHITE, "mine tile normal again")
	t.check(inv.is_locked("smelter") and inv.is_locked(Contract.ROAD), "smelter + road still locked")
	inv.drop_on_slot(4, {"from": "catalog", "id": "mine"})
	t.check(inv.hotbar[4] == "mine", "mine goes on the hotbar: %s" % [inv.hotbar])
	# Research finishing while the screen is open shows on the next refresh (no reopen).
	_cheat(s, "unlock_tech", ["roads"])
	inv.refresh(s)
	t.check(not inv.is_locked(Contract.ROAD), "road unlocked by refresh after research")
	inv.close()
	t.root.remove_child(inv)
	inv.free()

## The real game: main's inventory, its hotbar and the E screen agree on locks.
func scene_test_main_inventory_locks(t) -> void:
	var m = t._new_main()
	m.open_inventory()
	t.check(m.inventory.is_open() and m.inventory.is_locked("smelter"), "main's inventory: smelter locked")
	m.inventory.drop_on_slot(6, {"from": "catalog", "id": "smelter"})
	t.check(String(m.hotbar[6]) != "smelter", "a locked item never reaches main's hotbar")
	m.inventory.close()
	_cheat(m.sim, "unlock_tech", ["smelting"])
	m.open_inventory()
	m.inventory.drop_on_slot(6, {"from": "catalog", "id": "smelter"})
	t.check(String(m.hotbar[6]) == "smelter", "unlocked smelter reaches main's hotbar: %s" % [m.hotbar])
	m.inventory.close()
	m.queue_free()

func scene_test_title_says_stage3(t) -> void:
	var tm = TitleMenu.new()
	t.check(tm.version_text == "stage 3 preview", "title version_text: %s" % tm.version_text)
	tm.free()
	for id in ["basic"] + HomeLoader.list_designs():
		var d = HomeLoader.load_design(id)
		t.check(d != null and "version_text" in d and d.version_text == "stage 3 preview", "%s design default version text" % id)
		if d != null:
			d.free()

func scene_test_overview_and_storage_with_stage3(t) -> void:
	var s = _sim()
	_cheat(s, "unlock_tech", ["all"])
	for g in [["coal", 7], ["iron_ore", 5], ["iron", 3], ["parts", 2]]:
		_cheat(s, "give", g)
	t.check(int(s.colony.stock[Defs.Res.COAL]) >= 7 and int(s.colony.stock[Defs.Res.PARTS]) >= 2, "s3 resources in stock")
	var c = s.colony
	var crate = c.buildings[0]
	var placed := 0
	for kind in ["research_hut", "smelter", "well", "power_pole", "machine_shop"]:
		var done := false
		for r in range(3, 20):
			for oy in range(-r, r + 1, 2):
				for ox in range(-r, r + 1, 2):
					if done or maxi(absi(ox), absi(oy)) != r:
						continue
					var id: int = c.place(kind, int(crate.x) + ox, int(crate.y) + oy)
					if id > 0:
						if kind != "machine_shop":
							c.debug_complete(id)
						placed += 1
						done = true
	t.check(placed >= 4, "placed %d stage 3 buildings" % placed)
	var counts: Dictionary = Overview.building_counts(c)
	t.check(counts.has("smelter") and counts["smelter"][3] == int(Defs.bdef("smelter").cap), "overview counts smelter workers cap: %s" % [counts.get("smelter")])
	var ov = Overview.new()
	t.root.add_child(ov)
	ov.open(s)
	ov.refresh(s)
	var names: Array = []
	for l in ov._bld_grid.get_children():
		if l is Label:
			names.append(l.text)
	t.check(names.has("Smelter") and names.has("Research hut"), "overview lists stage 3 names: %s" % [names])
	ov.close()
	t.root.remove_child(ov)
	ov.free()
	var ss = StorageScreen.new()
	t.root.add_child(ss)
	ss.open(s, int(crate.id))
	ss.refresh(s)
	t.check(ss.is_open(), "storage screen opens with s3 resources in stock")
	ss.close()
	t.root.remove_child(ss)
	ss.free()
	var inv = Inventory.new()
	inv.open(s)
	t.check(not inv.is_locked("machine_shop") and not inv.is_locked(Contract.ROAD), "all unlocked after unlock_tech all")
	inv.free()
