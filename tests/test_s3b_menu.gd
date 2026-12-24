extends RefCounted
## Lane s3b-menu: the build menu (inventory, E) lists stage 3 kinds + the road tool, locked ones dimmed with a
## lock mark, a "Research X first" tooltip and no pick; research unlocks them on the next open. Overview and
## the storage screen read stage 3 buildings and resources; the title shows the real version ("v" + project.godot
## application/config/version, the one the updater compares against the latest release).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Contract = preload("res://ui/contract.gd")
const Inventory = preload("res://ui/inventory.gd")
const TitleMenu = preload("res://ui/title_menu.gd")

const Overview = preload("res://ui/overview.gd")
const StorageScreen = preload("res://ui/storage_screen.gd")
const HomeLoader = preload("res://ui/home/home_loader.gd")
const GameVersion = preload("res://ui/home/game_version.gd")
const Updater = preload("res://game/updater.gd")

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
	var got: Array = []
	inv.picked.connect(func(id: String): got.append(id))
	inv.pick("mine")
	inv.pick("smelter")
	t.check(got.is_empty(), "picking a locked item does nothing: %s" % [got])
	inv.pick("research_hut")
	t.check(got == ["research_hut"], "research hut pickable: %s" % [got])
	inv.free()

func _sort_tree(n: Node) -> void:
	for ch in n.get_children():
		_sort_tree(ch)
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)

## Lane nits-1224 (look-1223 #22): a locked tile says "Needs Civics", not a bare "Civics" over "Town Hall" (two names).
func scene_test_locked_tile_says_needs(t) -> void:
	const GameTheme = preload("res://ui/game_theme.gd")
	var keep: int = GameTheme.ui_scale
	for k: int in [2, 3]:
		GameTheme.ui_scale = k
		var s = _sim()
		var inv = Inventory.new()
		t.root.add_child(inv)
		inv.open(s)
		if inv._cit_tags.is_empty():       # citizens on: the crests stand on the tiles
			inv._make_cit_marks()
		GameTheme.rescale_tree(inv)
		for i in 3:
			_sort_tree(inv)
		for id in ["mine", "smelter", "machine_shop", "town_hall"]:
			var tile: Control = inv.tiles[id]
			var needs := tile.get_node_or_null("LockNeeds") as Label
			var why := tile.get_node_or_null("LockWhy") as Label
			t.check(needs != null and why != null and needs.text == "Needs" and why.text == Inventory.lock_word(id),
				"%s: the tags read Needs + the research" % id)
			if needs == null or why == null:
				continue
			t.check(needs.visible and why.visible, "%s: both tags show while it is locked" % id)
			var lock: Control = inv._lock_marks[id]
			var name_l: Control = inv._tile_bodies[id].get_child(1)
			var others: Array = [lock, why, name_l]
			t.check(inv._cit_tags.has(id) == Inventory.families_build(id), "%s: the crest is there for a family-built kind" % id)
			if inv._cit_tags.has(id):
				others.append(inv._cit_tags[id])
			for other: Control in others:
				t.check(not needs.get_global_rect().intersects(other.get_global_rect()), "scale %d %s: Needs %s stays off %s %s" % [k,
					id, needs.get_global_rect(), other.name, other.get_global_rect()])
			t.check(tile.get_global_rect().encloses(needs.get_global_rect()), "scale %d %s: Needs inside its tile" % [k, id])
			t.check(needs.global_position.y < why.global_position.y, "%s: Needs reads first" % id)
		var free_tile: Control = inv.tiles["shelter"]
		t.check(free_tile.get_node_or_null("LockNeeds") == null, "a building without research has no tag")
		inv.queue_free()
	GameTheme.ui_scale = keep

## Lane nits-2: a tag on a locked tile read "naval_yards": every reason carries the name on the research card.
func test_lock_reasons_use_the_research_name(t) -> void:
	const Tech = preload("res://sim/tech.gd")
	var names := {}
	for l: Array in [Tech.NODES, Tech.JOBS_NODES, Tech.TRANSPORT_NODES, Tech.NAVY_NODES, Tech.LEVELS_NODES, Tech.SPACE_NODES]:
		for d in l:
			names[String(d.id)] = String(d.name)
	var s = _sim()
	var seen := 0
	for e in Contract.catalog_all() + Contract.picker_catalog() + Contract.catalog_transport():
		var id := String(e.id)
		var n: String = Contract.unlock_node(null, id)
		if n != "":
			seen += 1
			t.check(names.has(n) and Inventory.lock_word(id) == names[n], "%s: the tag reads '%s', the card '%s'" % [id, Inventory.lock_word(id), names.get(n, "?")])
		var why: String = Contract.locked_text(s, id)
		t.check(not why.contains("_"), "%s: '%s'" % [id, why])
	t.check(seen > 10, "locked kinds were checked (%d)" % seen)
	for id in ["coastal_gun", "aa_gun", "radar_post"]:
		t.check(names.values().has(Inventory.lock_word(id)), "%s: tag '%s'" % [id, Inventory.lock_word(id)])
	var goals = load("res://sim/goals.gd")
	for id: String in names:
		t.check(Contract.tech_name(id) == names[id] and goals.tech_name(id) == names[id], "%s: '%s' and '%s'" % [id, Contract.tech_name(id), goals.tech_name(id)])
	# lane nits-2b: the same names on the level buttons and in the army's refusals
	const Levels = preload("res://sim/levels.gd")
	seen = 0
	for kind: String in Levels.FAMILY:
		for lv in range(Levels.min_level(kind), Levels.max_level(kind) + 1):
			var gates: Array = Levels.gate_techs(kind, lv)
			if gates.is_empty():
				continue
			seen += 1
			var bare: String = Levels.level_unlocked(null, kind, lv)
			t.check(bare == "research %s first" % names.get(gates[0], "?"), "%s level %d: '%s'" % [kind, lv, bare])
			var said: String = Levels.level_unlocked(s.colony, kind, lv)
			t.check(not said.contains("_"), "%s level %d in a colony: '%s'" % [kind, lv, said])
	t.check(seen > 10, "locked levels were checked (%d)" % seen)
	const Barracks = preload("res://sim/army/barracks.gd")
	var army = load("res://sim/colony_army.gd")
	seen = 0
	for row: Dictionary in Barracks.CLASSES:
		if row.tech == "" or s.colony.tech.unlocked(row.tech):
			continue
		seen += 1
		var no: String = army.retrain(s.colony, null, [1], row.id, 0)
		t.check(no == Barracks.E_TECH % names.get(row.tech, "?"), "%s: '%s'" % [row.id, no])
	t.check(seen > 0, "locked soldiers were checked (%d)" % seen)

func scene_test_locked_items_unlock_after_research(t) -> void:
	var s = _sim()
	var inv = Inventory.new()
	t.root.add_child(inv)
	inv.open(s)
	var got: Array = []
	inv.picked.connect(func(id: String): got.append(id))
	for k in ["mine", "smelter", Contract.ROAD]:
		t.check(inv.is_locked(k), "%s locked before research" % k)
		inv.pick(k)
		t.check(got.is_empty(), "%s not pickable while locked" % k)
		t.check(inv._lock_marks[k].visible and inv._tile_bodies[k].modulate.a < 0.9, "%s shows dimmed + lock mark" % k)
	inv.pick("research_hut")
	t.check(not inv.is_locked("research_hut") and got == ["research_hut"], "research hut pickable")
	got.clear()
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
	inv.pick("mine")
	t.check(not inv.is_locked("mine") and got == ["mine"], "mine unlocked + pickable: %s" % [got])
	t.check(not inv._lock_marks["mine"].visible and inv._tile_bodies["mine"].modulate == Color.WHITE, "mine tile normal again")
	for nm in ["LockNeeds", "LockWhy"]:
		var tag := inv.tiles["mine"].get_node_or_null(nm) as Control
		t.check(tag != null and not tag.visible, "%s is gone with the lock" % nm)
	t.check(inv.is_locked("smelter") and inv.is_locked(Contract.ROAD), "smelter + road still locked")
	# Research finishing while the screen is open shows on the next refresh (no reopen).
	_cheat(s, "unlock_tech", ["roads"])
	inv.refresh(s)
	t.check(not inv.is_locked(Contract.ROAD), "road unlocked by refresh after research")
	inv.close()
	t.root.remove_child(inv)
	inv.free()

## The real game: main's Build picker, its hand and the E screen agree on locks.
func scene_test_main_inventory_locks(t) -> void:
	var m = t._new_main()
	m.open_build()
	t.check(m.inventory.is_open() and m.inventory.is_locked("smelter"), "main's Build picker: smelter locked")
	m.inventory.pick("smelter")
	t.check(m.build_kind != "smelter" and not m.recent.has("smelter"), "a locked item never reaches main's hand")
	m.inventory.close()
	_cheat(m.sim, "unlock_tech", ["smelting"])
	m.open_build()
	m.inventory.pick("smelter")
	t.check(m.build_kind == "smelter" and not m.recent.has("smelter"), "unlocked smelter reaches main's hand (lane qol: not the off-hand): %s" % [m.build_kind])
	t.check(not m.inventory.is_open(), "picking did not close the Build picker")
	m.inventory.close()
	m.queue_free()

func scene_test_title_shows_project_version(t) -> void:
	var ver := String(ProjectSettings.get_setting("application/config/version", ""))
	var want := "v" + ver
	t.check(Updater.parse_version(ver).size() == 3, "project.godot version is X.Y.Z: '%s'" % ver)
	t.check(GameVersion.text() == want, "GameVersion.text() = %s (want %s)" % [GameVersion.text(), want])
	t.check(Updater.compare_versions(GameVersion.text(), ver) == 0, "shown version = the version the updater checks with")
	t.check(not GameVersion.text().to_lower().contains("stage"), "no hard-coded stage text left: %s" % GameVersion.text())
	var tm = TitleMenu.new()
	t.check(tm.version_text == want, "title version_text: %s" % tm.version_text)
	tm.free()
	for id in ["basic"] + HomeLoader.list_designs():
		var d = HomeLoader.load_design(id)
		t.check(d != null and "version_text" in d and d.version_text == want, "%s design default version text" % id)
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
