extends RefCounted
## Lane sandbox (sim/sandbox.gd): sandbox worlds (unlimited stock, every tech, every menu, instant build), the
## developed town with a chartered economy, survival worlds unchanged, saves, console commands, the create form.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Tech = preload("res://sim/tech.gd")
const Commands = preload("res://sim/commands.gd")
const Console = preload("res://ui/console.gd")
const MenuRegistry = preload("res://ui/menu_registry.gd")
const WorldStore = preload("res://game/world_store.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")

const SEED := 77

static func _all_tech(s) -> bool:
	for n in Tech.NODES:
		if not s.colony.tech.unlocked(String(n.id)):
			return false
	return true

static func _run(s, ticks: int) -> void:
	for i in ticks:
		s.step()

static func _cheat(s, name: String, args: Array = []) -> void:
	s.enqueue(Commands.cheat(s.tick, name, args))
	s.step()

## A free spot for kind near the crate (the sandbox's own spot search).
static func _spot(s, kind: String) -> Vector2i:
	return Sandbox._spot(s, kind, s.colony.home)

func test_sandbox_survival_unchanged(t) -> void:
	var s = Sim.new(); s.new_game(SEED)
	_run(s, 30 * 60)
	var c = s.colony
	t.check(not c.sandbox and c.econ == null, "survival: no sandbox, no economy")
	t.check(not c.to_dict().has("sandbox") and not c.to_dict().has("econ"), "survival save has no sandbox / econ keys")
	t.check(c.capacity() < Colony_cap(), "survival capacity is the real one: %d" % c.capacity())
	t.check(not c.tech.unlocked("mining") and not _all_tech(s), "survival tech still locked")
	var w0: int = c.stock[Defs.Res.LOGS]
	var got: int = c.withdraw(Defs.Res.LOGS, 5)
	_run(s, 31)
	t.check(got > 0 and c.stock[Defs.Res.LOGS] < Sandbox.STOCK, "survival stock spends (logs %d -> took %d)" % [w0, got])
	# Placing a site in survival does not finish it.
	var p := _spot(s, "house")
	s.enqueue(Commands.place(s.tick, "house", p.x, p.y))
	s.step()
	var b = c.buildings[c.buildings.size() - 1]
	t.check(b.kind == "house" and not b.done, "survival: a placed house is a site")
	# Same seed, same ticks: same hash (the sandbox hooks don't touch survival state).
	var s2 = Sim.new(); s2.new_game(SEED)
	_run(s2, 30 * 60)
	var s3 = Sim.new(); s3.new_game(SEED)
	_run(s3, 30 * 60)
	t.check(s2.state_hash() == s3.state_hash(), "survival deterministic")

static func Colony_cap() -> int:
	return preload("res://sim/colony.gd").SANDBOX_CAPACITY

func test_sandbox_unlimited_and_unlocked(t) -> void:
	var s = Sim.new(); s.new_game(SEED)
	Sandbox.setup_new(s, Sandbox.START_EMPTY)
	var c = s.colony
	t.check(c.sandbox and c.instant_build, "sandbox flags on")
	t.check(_all_tech(s), "every tech researched")
	for r in Defs.RES_COUNT:
		if int(c.stock[r]) < Sandbox.STOCK:
			t.check(false, "stock %s %d" % [Defs.RES_IDS[r], c.stock[r]])
			return
	t.check(c.capacity() == Colony_cap(), "storage never fills")
	var got: int = c.withdraw(Defs.Res.IRON, 4000)
	t.check(got == 4000 and c.stock[Defs.Res.IRON] == Sandbox.STOCK - 4000, "costs are still taken")
	_run(s, 31)
	t.check(c.stock[Defs.Res.IRON] >= Sandbox.STOCK, "stock back up within a second: %d" % c.stock[Defs.Res.IRON])
	_run(s, 30 * 120)
	var low := Sandbox.STOCK
	for r in Defs.RES_COUNT:
		low = mini(low, int(c.stock[r]))
	t.check(low >= Sandbox.STOCK - 200, "never runs low over 2 min: lowest %d" % low)
	t.check(c.population() >= Defs.START_COLONISTS, "people still alive: %d" % c.population())
	# Every stage 3 kind is placeable (no research lock).
	for e in Defs.catalog_s3():
		var p := _spot(s, String(e.id))
		if String(e.id) == "mine":
			continue      # needs a deposit tile, not a lock
		t.check(p.x >= 0, "%s placeable: %s" % [e.id, s.placement_error(String(e.id), p.x, p.y) if p.x >= 0 else "no spot"])

func test_sandbox_instant_build(t) -> void:
	var s = Sim.new(); s.new_game(SEED)
	Sandbox.setup_new(s, Sandbox.START_EMPTY)
	var c = s.colony
	var p := _spot(s, "warehouse")
	s.enqueue(Commands.place(s.tick, "warehouse", p.x, p.y))
	s.step()
	var b = c.buildings[c.buildings.size() - 1]
	t.check(b.kind == "warehouse" and b.done, "instant build on: the warehouse is finished at once")
	_cheat(s, "instant", ["off"])
	t.check(not c.instant_build, "/instant off")
	p = _spot(s, "house")
	s.enqueue(Commands.place(s.tick, "house", p.x, p.y))
	s.step()
	b = c.buildings[c.buildings.size() - 1]
	t.check(b.kind == "house" and not b.done, "instant build off: a site")
	_cheat(s, "instant", ["on"])
	t.check(c.instant_build, "/instant on")

func test_sandbox_save_load(t) -> void:
	var s = Sim.new(); s.new_game(SEED)
	Sandbox.setup_new(s, Sandbox.START_EMPTY, false)
	_cheat(s, "charter")
	_run(s, 60)
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	var s2 = Sim.new(); s2.from_dict(d)
	t.check(s2.colony.sandbox and not s2.colony.instant_build, "sandbox + instant off survive a save")
	t.check(s2.colony.econ != null and s2.colony.econ.chartered(), "chartered economy survives a save")
	t.check(s2.state_hash() == s.state_hash(), "same hash after load")
	_run(s, 800)
	_run(s2, 800)
	t.check(s2.state_hash() == s.state_hash(), "runs on identically after load (past an econ hour)")
	# A survival save round trip stays survival.
	var v = Sim.new(); v.new_game(SEED)
	var v2 = Sim.new(); v2.from_dict(JSON.parse_string(JSON.stringify(v.to_dict())))
	t.check(not v2.colony.sandbox and v2.colony.econ == null and v2.colony.instant_build, "survival save loads as survival")

func test_sandbox_developed_town(t) -> void:
	var s = Sim.new(); s.new_game(SEED)
	var t0 := Time.get_ticks_usec()
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("SANDBOX town build (seed %d): %.1f ms, %d buildings, %d colonists" % [SEED, ms, s.colony.buildings.size(), s.colony.population()])
	var c = s.colony
	var kinds := {}
	for b in c.buildings:
		kinds[b.kind] = int(kinds.get(b.kind, 0)) + 1
		if not b.done:
			t.check(false, "%s not finished" % b.kind)
	t.check(c.population() >= 30 and c.population() <= 40, "30-40 colonists: %d" % c.population())
	for k in ["storage", "house", "farm", "mill", "bakery", "woodcutter", "sawmill", "quarry", "mason"]:
		t.check(kinds.has(k), "town has a %s (%s)" % [k, kinds])
	t.check(c.housing_capacity() >= c.population(), "beds for everyone: %d / %d" % [c.housing_capacity(), c.population()])
	var staffed := 0
	for b in c.buildings:
		staffed += int(b.workers)
	t.check(staffed >= 20, "buildings staffed: %d" % staffed)
	t.check(c.econ != null and c.econ.chartered(), "economy chartered")
	var snap: Dictionary = c.econ.snapshot()
	t.check(bool(snap.get("chartered", false)) and int(snap.get("h", 0)) == Sandbox.ECON_WARMUP_HOURS, "live snapshot: h %s" % snap.get("h"))
	t.check(c.econ.check_invariants().is_empty(), "econ invariants: %s" % [c.econ.check_invariants()])
	# Deterministic for a seed.
	var s2 = Sim.new(); s2.new_game(SEED)
	Sandbox.setup_new(s2, Sandbox.START_TOWN)
	t.check(s2.state_hash() == s.state_hash(), "same seed, same town")
	# It lives on: a game minute with the economy ticking.
	_run(s, 30 * 60)
	t.check(c.econ.check_invariants().is_empty() and c.population() >= 30, "a minute later: invariants ok, pop %d" % c.population())
	t.check(int(c.econ.snapshot().get("h", 0)) >= Sandbox.ECON_WARMUP_HOURS + 2, "econ hours tick on: %s" % c.econ.snapshot().get("h"))

func test_sandbox_console_commands(t) -> void:
	var s = Sim.new(); s.new_game(SEED)
	var r: Dictionary = Console.parse("/sandbox on", s.tick, s.seed)
	t.check(r.cmd != null and r.cmd.type == "cheat" and r.cmd.name == "sandbox", "/sandbox on parses to a cheat: %s" % r)
	s.enqueue(r.cmd); s.step()
	t.check(s.colony.sandbox and _all_tech(s) and s.colony.stock[Defs.Res.PARTS] >= Sandbox.STOCK, "/sandbox on: rules on")
	r = Console.parse("/sandbox off", s.tick, s.seed)
	s.enqueue(r.cmd); s.step()
	t.check(not s.colony.sandbox, "/sandbox off")
	t.check(Console.parse("/sandbox maybe", 0, 0).error, "/sandbox bad arg = usage")
	var v = Sim.new(); v.new_game(SEED + 1)
	r = Console.parse("/unlockall", v.tick, v.seed)
	t.check(r.cmd != null and r.cmd.name == "unlockall", "/unlockall parses")
	v.enqueue(r.cmd); v.step()
	t.check(_all_tech(v) and v.colony.econ != null and v.colony.econ.chartered(), "/unlockall: every tech + the charter")
	t.check(not v.colony.sandbox, "/unlockall leaves survival rules on")
	t.check(Console.complete("/sand") == "/sandbox ", "tab completes /sandbox: %s" % Console.complete("/sand"))

func test_sandbox_menu_registry_override(t) -> void:
	var reg = MenuRegistry.new()
	reg.register("build", {"open": func(): pass, "close": func(): pass, "is_open": func(): return false})
	reg.register("trade", {"open": func(): pass, "unlocked": func(): return false, "hint": "Meet another civilization"})
	var on := [false]
	reg.sandbox = func(): return on[0]
	var eco := reg.slot_of("economy")
	var trade := reg.slot_of("trade")
	t.check(not reg.is_unlocked(eco) and reg.press(eco) == "locked", "survival: economy (no screen) locked")
	t.check(not reg.is_unlocked(trade), "survival: trade locked by its rule")
	on[0] = true
	var all := true
	for i in reg.entries.size():
		all = all and reg.is_unlocked(i)
	t.check(all, "sandbox: every slot unlocked")
	t.check(reg.press(eco) == "building" and reg.hint(eco) == MenuRegistry.HINT_BUILDING, "sandbox: a slot without a screen says it is being built")
	t.check(reg.press(trade) == "ran", "sandbox: trade opens whatever its rule says")

func scene_test_sandbox_create_form_and_world(t) -> void:
	var root: String = t.tmp_dir + "sandbox_worlds/"
	var m = TitleMenu.new()
	m.store = WorldStore.new(root)
	var p = UiPrefs.new()
	p.path = t.tmp_dir + "sandbox_prefs.cfg"
	m.prefs = p
	m.version_text = "test build"
	t.root.add_child(m)
	m.open()
	m.show_page("create")
	t.check(m.find_child("Type_Sandbox", true, false) != null and m.find_child("Start_Developedtown", true, false) != null, "World type + Start buttons")
	t.check(not m.find_child("SandboxOptions", true, false).visible, "sandbox options hidden for Survival")
	m.set_world_type("sandbox")
	t.check(m.find_child("SandboxOptions", true, false).visible and m.find_child("InstantBuild", true, false).button_pressed, "sandbox options shown, Instant build on")
	m.back()
	var id: String = m.create_from_form("Test Town", "77", Defs.Difficulty.CHILL, "", "sandbox", "town", true)
	var meta: Dictionary = m.store.world_meta(id)
	t.check(meta.get("world_type") == "sandbox" and meta.get("sandbox_start") == "town" and meta.get("instant_build") == true, "meta keys: %s" % meta)
	var id2: String = m.create_from_form("Plain", "78", Defs.Difficulty.CHILL)
	t.check(not m.store.world_meta(id2).has("world_type"), "survival worlds get no world_type key")
	m.show_page("worlds")
	var row = m._rows.get(id)
	var row2 = m._rows.get(id2)
	t.check(row != null and row.find_child("SandboxTag", true, false) != null, "Sandbox tag on the sandbox row")
	t.check(row2 != null and row2.find_child("SandboxTag", true, false) == null, "no tag on the survival row")
	m.get_parent().remove_child(m)
	m.free()

func scene_test_sandbox_main_new_world_and_menus(t) -> void:
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "sandbox_saves/"
	m.worlds_dir = t.tmp_dir + "sandbox_main_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var meta: Dictionary = m.world_store.create_world("Sandbox", SEED, Defs.Difficulty.CHILL, "")
	meta["world_type"] = "sandbox"
	meta["sandbox_start"] = "empty"
	meta["instant_build"] = true
	m.world_store.save_meta(meta)
	m._on_new_world(String(meta.id))
	t.check(m.sim.colony.sandbox and _all_tech(m.sim), "main: new sandbox world has the rules on")
	t.check(m.world_store.has_save(String(meta.id)), "saved at creation")
	var all := true
	for i in m.menus.entries.size():
		all = all and m.menus.is_unlocked(i)
	t.check(all, "main: no menu slot locked in a sandbox world")
	var eco: int = m.menus.slot_of("economy")
	m.press_menu(eco)
	t.check(m.menus.is_open(eco) or m.menu_bar.hint_box.visible, "economy slot opens its screen or says it is being built")
	m.menus.close_all()
	# Trade (slot 7) opens in a sandbox world even with nobody met yet (survival keeps it locked until a contact).
	var tr: int = m.menus.slot_of("trade")
	m.press_menu(tr)
	t.check(m.trade_screen == null or m.menus.is_open(tr), "sandbox: the Trade slot opens its screen")
	for i in 3:
		m._process(0.016)
	m.menus.close_all()
	# Load it back: still sandbox, still tagged.
	t.check(m.play_world(String(meta.id)) and m.sim.colony.sandbox, "reloaded sandbox world")
	t.check(String(m.world_store.world_meta(String(meta.id)).get("world_type", "")) == "sandbox", "meta keeps the tag")
	m.queue_free()
