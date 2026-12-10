extends RefCounted
## Lane MP-UI s1a: the HUDs, the inventory, the storage screen, the build dock and the selection panel read MY
## colony, hero and pack through ui/contract.gd (Contract.me). Two players with different stock and packs:
## me_override = 1 shows player 1's; me_override = -1 (no session) shows player 0's, i.e. today's compat reads.
## Every test resets Contract.me_override = -1 before it returns.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const StorageScreen = preload("res://ui/storage_screen.gd")
const Inventory = preload("res://ui/inventory.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const BuildDock = preload("res://ui/build_dock.gd")
const SelectionPanel = preload("res://ui/selection_panel.gd")
const PowerOverlay = preload("res://ui/power_overlay.gd")

const R = Defs.Res
const SEED := 4242

## Two players (as tests/test_mp_world.gd), player 0: 11 logs + 3 in the pack; player 1: 37 logs + 9 logs, 1 stone.
static func _duo(t):
	var s = Sim.new()
	s.new_game(SEED)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "a second player landed")
	if p == null:
		return null
	s.colony.stock[R.LOGS] = 11
	s.players[1].colony.stock[R.LOGS] = 37
	s.pack = {"logs": 3}
	s.players[1].hero.pack = {"logs": 9, "stone": 1}
	return s

static func _store_id(colony) -> int:
	for b in colony.buildings:
		if Contract.STORAGE_KINDS.has(String(b.kind)):
			return int(b.id)
	return int(colony.buildings[0].id) if not colony.buildings.is_empty() else 0

func test_mp_hud_contract_reads_follow_me(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	Contract.me_override = 1
	t.check(Contract.me(s) == 1, "me_override 1 -> me 1")
	t.check(Contract.colony(s) == s.players[1].colony and Contract.colony(s) != s.colony, "colony is player 1's")
	t.check(Contract.pack_total(s) == 10, "pack_total is player 1's 10: %d" % Contract.pack_total(s))
	t.check(BuildDock.can_afford(s, {"logs": 30}), "build dock: 30 logs affordable from player 1's 37")
	var sum1 := PowerOverlay.summary(s)
	Contract.me_override = -1
	t.check(Contract.me(s) == 0 and Contract.colony(s) == s.colony, "override off: player 0's colony (compat)")
	t.check(Contract.pack_total(s) == int(s.pack_total()) and Contract.pack_total(s) == 3, "override off: compat pack 3")
	t.check(not BuildDock.can_afford(s, {"logs": 30}), "build dock: 30 logs not affordable from player 0's 11")
	t.check(typeof(sum1) == TYPE_STRING and PowerOverlay.summary(s) is String, "power summary reads either colony")
	# the selection panel's activity reads MY orders: player 1's agents through player 1's orders
	Contract.me_override = 1
	var ok := true
	for a in s.players[1].colony.agents:
		ok = ok and SelectionPanel.ORDER.has(SelectionPanel.activity(s, a))
	t.check(ok, "selection activity for player 1's colonists")
	Contract.me_override = -1

func test_mp_hud_storage_shows_my_colony_and_pack(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	Contract.me_override = 1
	var c1 = s.players[1].colony
	var id := _store_id(c1)
	var scr = StorageScreen.new()
	var got: Array = []
	scr.command.connect(func(cmd: Dictionary): got.append(cmd))
	scr.open(s, id)
	var lim := int(s.pack_limit_for(1))
	t.check(scr.pack_head.text == "Pack  10/%d" % lim, "me 1: pack header is player 1's: %s" % scr.pack_head.text)
	t.check((scr.pack_count[R.LOGS] as Label).text == "9", "me 1: pack logs 9: %s" % (scr.pack_count[R.LOGS] as Label).text)
	t.check((scr.store_count[R.LOGS] as Label).text == "37", "me 1: storage logs 37: %s" % (scr.store_count[R.LOGS] as Label).text)
	t.check(scr.store_head.text == "Storage  %d/%d" % [int(c1.stock_total()), int(c1.capacity())], "me 1: storage head: %s" % scr.store_head.text)
	scr.deposit("stone", 5)      # player 0 has no stone in the pack: only MY pack lets this through, clamped to 1
	t.check(got.size() == 1 and int(got[0].n) == 1 and String(got[0].res) == "stone", "me 1: deposit clamps to MY pack: %s" % [got])
	Contract.me_override = -1
	got.clear()
	scr.open(s, _store_id(s.colony))
	t.check(scr.pack_head.text == "Pack  3/%d" % int(s.pack_limit()), "me 0: compat pack header: %s" % scr.pack_head.text)
	t.check((scr.pack_count[R.LOGS] as Label).text == "3", "me 0: pack logs 3")
	t.check((scr.store_count[R.LOGS] as Label).text == "11", "me 0: storage logs 11")
	scr.deposit("stone", 5)
	t.check(got.is_empty(), "me 0: no stone in the compat pack, nothing sent: %s" % [got])
	scr.free()

func test_mp_hud_single_player_equals_compat(t) -> void:
	Contract.me_override = -1
	var s = Sim.new()
	s.new_game(SEED)
	s.colony.stock[R.LOGS] = 23
	s.pack = {"logs": 4, "food": 2}
	t.check(Contract.me(s) == 0 and Contract.colony(s) == s.colony, "N=1: my colony is sim.colony")
	t.check(Contract.pack_total(s) == int(s.pack_total()) and Contract.pack(s) == s.pack, "N=1: pack == compat pack")
	t.check(Contract.hero_hp(s) == int(s.hero_hp) and Contract.defeated(s) == bool(s.game_over), "N=1: hero hp + defeated == compat")
	Contract.me_override = 1           # out of range in a one-player world: still player 0
	t.check(Contract.me(s) == 0 and Contract.colony(s) == s.colony, "N=1: an out-of-range override falls back to 0")
	Contract.me_override = -1
	var scr = StorageScreen.new()
	scr.open(s, _store_id(s.colony))
	t.check((scr.store_count[R.LOGS] as Label).text == "23" and (scr.pack_count[R.LOGS] as Label).text == "4", "N=1: storage == compat")
	scr.free()

func scene_test_mp_hud_inventory_and_survival_show_me(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var c1 = s.players[1].colony
	s.hero_hp = Defs.HERO_HP
	s.players[1].hero.hp = 17
	s.players[1].defeated = true
	Contract.me_override = 1
	var inv = Inventory.new()
	t.root.add_child(inv)
	inv.open(s)
	inv.refresh(s)
	t.check((inv._stock_labels[R.LOGS] as Label).text == "37", "me 1: inventory stock logs 37: %s" % (inv._stock_labels[R.LOGS] as Label).text)
	t.check(inv._cap_label.text == "%s / %s" % [Inventory.short_num(int(c1.stock_total())), Inventory.short_num(int(c1.capacity()))],
		"me 1: inventory capacity line: %s" % inv._cap_label.text)
	if inv._pack_box.visible:
		t.check((inv._pack_labels[R.LOGS] as Label).text == "9", "me 1: inventory pack logs 9: %s" % (inv._pack_labels[R.LOGS] as Label).text)
		t.check(inv._pack_head.text.begins_with("Pack  10/"), "me 1: inventory pack head: %s" % inv._pack_head.text)
	var hud = SurvivalHud.new()
	t.root.add_child(hud)
	hud.refresh(s)
	t.check(hud.hp_label.text.begins_with("Health 17/"), "me 1: health is player 1's hero: %s" % hud.hp_label.text)
	t.check(hud.game_over_panel.visible, "me 1: player 1's colony lost -> game over shown")
	Contract.me_override = -1
	inv.refresh(s)
	hud.refresh(s)
	t.check((inv._stock_labels[R.LOGS] as Label).text == "11", "me 0: inventory stock logs 11 (compat)")
	if inv._pack_box.visible:
		t.check((inv._pack_labels[R.LOGS] as Label).text == "3", "me 0: inventory pack logs 3 (compat)")
	t.check(hud.hp_label.text.begins_with("Health %d/" % Defs.HERO_HP), "me 0: compat health: %s" % hud.hp_label.text)
	t.check(not hud.game_over_panel.visible, "me 0: compat game_over false")
	inv.close()
	t.root.remove_child(inv)
	inv.queue_free()
	t.root.remove_child(hud)
	hud.queue_free()
