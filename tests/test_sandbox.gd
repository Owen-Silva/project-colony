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

# --- Lane cit-sbx: the Developed town as households, /gift, /law -------------------------------------------------

const DC = preload("res://sim/citizens/defs_cit.gd")

## A citizens sandbox world (Sim.citizens_new_worlds on at creation only), Chill, Developed town.
static func _cit_town(seed: int, start: String = Sandbox.START_TOWN):
	Sim.citizens_new_worlds = true
	var s = Sim.new(); s.new_game(seed)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, start)
	return s

static func _last_event(s) -> String:
	return String(s.events[-1]) if not s.events.is_empty() else ""

func test_sandbox_citizens_town(t) -> void:
	var s = _cit_town(SEED)
	var c = s.colony
	var cit = c.cit
	t.check(cit != null and c.cit_host != null and c.cit_host.landed, "citizens on and landed at world creation")
	var hids: PackedInt32Array = cit.household_ids()
	t.check(hids.size() == Sandbox.TOWN_FAMILIES.size(), "households: %d" % hids.size())
	t.check(c.agents.size() == Sandbox.TOWN_COLONISTS, "people: %d" % c.agents.size())
	var priv := 0
	var pub := 0
	for b in c.buildings:
		var own := int(b.get("own", 0))
		t.check(b.done, "%s finished" % b.kind)
		if DC.is_private(String(b.kind)):
			priv += 1
			t.check(own > 0 and hids.has(own), "private %s #%d owned by a live household (%d)" % [b.kind, b.id, own])
		else:
			pub += 1
			t.check(own == 0, "public %s #%d has no owner (%d)" % [b.kind, b.id, own])
	t.check(priv >= 18 and pub >= 6, "private %d, public %d" % [priv, pub])
	var housed := 0
	var members := 0
	for h in hids:
		var card: Dictionary = cit.card(h)
		if int(card.get("home", 0)) > 0:
			housed += 1
		members += int(card.adults) + int(card.children) + int(card.elders)
	t.check(housed == hids.size(), "every family has its own home: %d / %d" % [housed, hids.size()])
	t.check(members == c.agents.size(), "every person is in a family: %d / %d" % [members, c.agents.size()])
	for a in c.agents:
		t.check(int(a.get("hh", 0)) > 0 and int(a.get("sh", 0)) > 0, "#%d has a family and a home" % a.id)
	var staffed := 0
	for b in c.buildings:
		staffed += int(b.workers)
	t.check(staffed >= 20, "families staff their workplaces: %d" % staffed)
	t.check(c.econ == null, "pre-charter: no economy yet")
	t.check(cit.check_ledger() == "", "ledger at tick 0: '%s'" % cit.check_ledger())
	var fam_food := 0
	for h in hids:
		fam_food += cit.held(h, Defs.Res.FOOD)
	t.check(fam_food > 0 and cit.public_stock(Defs.Res.FOOD) > 0, "families own food (%d), the public too (%d)" % [fam_food, cit.public_stock(Defs.Res.FOOD)])
	# Five game minutes with the ledger checked every sim second, then five more: nobody misses a meal or dies.
	var bad := ""
	var hunger_max := 0
	for i in 10 * 60 * Defs.TICK_RATE:
		s.step()
		if i % Defs.TICK_RATE == 0:
			hunger_max = maxi(hunger_max, int(c.hunger))
			if bad == "" and cit.check_ledger() != "":
				bad = "tick %d: %s" % [s.tick, cit.check_ledger()]
		if i == 5 * 60 * Defs.TICK_RATE - 1:
			t.check(bad == "", "ledger holds for 5 game minutes: %s" % bad)
	t.check(bad == "", "ledger holds for 10 game minutes: %s" % bad)
	var st: Dictionary = cit.stats()
	t.check(int(st.get("deaths", 0)) == 0 and c.agents.size() >= Sandbox.TOWN_COLONISTS, "nobody dies in 10 minutes: deaths %d, pop %d" % [int(st.get("deaths", 0)), c.agents.size()])
	t.check(hunger_max == 0, "nobody misses a meal in 10 minutes (colony hunger max %d)" % hunger_max)
	t.check(int(st.get("reviews", 0)) > 0, "families review their situation: %s" % st)
	t.check(c.econ == null, "still pre-charter after 10 minutes")

func test_sandbox_citizens_town_deterministic(t) -> void:
	var a = _cit_town(SEED + 3)
	var b = _cit_town(SEED + 3)
	t.check(a.state_hash() == b.state_hash(), "same seed, same citizens town at tick 0")
	_run(a, 60 * Defs.TICK_RATE)
	_run(b, 60 * Defs.TICK_RATE)
	t.check(a.state_hash() == b.state_hash(), "same seed, same citizens town a minute later")
	# The world keeps citizens through a save (the flag is off again by now).
	var v = Sim.new(); v.from_dict(JSON.parse_string(JSON.stringify(a.to_dict())))
	t.check(v.colony.cit != null and v.colony.sandbox and v.colony.cit.household_ids().size() == Sandbox.TOWN_FAMILIES.size(), "save / load keeps the families")
	t.check(v.colony.cit.check_ledger() == "", "ledger after load: %s" % v.colony.cit.check_ledger())
	_run(v, 60)
	_run(a, 60)
	t.check(v.state_hash() == a.state_hash(), "loaded town runs on identically")

func test_sandbox_citizens_flag_off_unchanged(t) -> void:
	# Citizens off: the town is the chartered one (as on main), with no families and no owners.
	var s = Sim.new(); s.new_game(SEED)
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	t.check(s.colony.cit == null and s.colony.econ != null and s.colony.econ.chartered(), "flag off: no citizens, chartered")
	for b in s.colony.buildings:
		t.check(int(b.get("own", 0)) == 0, "flag off: %s has no owner" % b.kind)
	# Empty start with citizens off: the old colony, as on main.
	var e = Sim.new(); e.new_game(SEED)
	Sandbox.setup_new(e, Sandbox.START_EMPTY)
	_run(e, 2)
	t.check(e.colony.cit == null and e.colony.cit_host == null and e.colony.agents.size() == Defs.START_COLONISTS, "flag off, empty sandbox: old colony (%d people)" % e.colony.agents.size())

## Lane sbx-cit: an Empty sandbox with citizens on lands the way a citizens Survival world does (the landing party as
## households on the first step), not the old colony.
func test_sandbox_citizens_empty_lands_households(t) -> void:
	var e = _cit_town(SEED, Sandbox.START_EMPTY)
	var c = e.colony
	t.check(c.cit != null and c.cit_host != null and not c.cit_host.landed and c.agents.is_empty(), "before the first step: citizens on, nobody landed yet (%d people)" % c.agents.size())
	_run(e, 2)
	t.check(c.cit != null and c.cit_host != null and c.cit_host.landed, "empty sandbox: citizens kept and landed")
	t.check(c.sandbox and c.instant_build, "still a sandbox world")
	# The same landing party as a citizens Survival world on the same seed and difficulty.
	Sim.citizens_new_worlds = true
	var v = Sim.new(); v.new_game(SEED)
	Sim.citizens_new_worlds = false
	v.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	_run(v, 2)
	var p: Dictionary = DC.party(Defs.Difficulty.CHILL)
	var hids: PackedInt32Array = c.cit.household_ids()
	t.check(c.agents.size() == int(p["people"]) and c.agents.size() == v.colony.agents.size(), "landing party: %d people (survival %d, party %d)" % [c.agents.size(), v.colony.agents.size(), int(p["people"])])
	t.check(hids.size() > 0 and hids.size() == v.colony.cit.household_ids().size(), "households: %d (survival %d)" % [hids.size(), v.colony.cit.household_ids().size()])
	for a in c.agents:
		t.check(int(a.get("hh", 0)) > 0 and hids.has(int(a.hh)), "#%d belongs to a family" % a.id)
	t.check(c.cit_host.crate_store == v.colony.cit_host.crate_store, "the party's crate (%d)" % c.cit_host.crate_store)
	t.check(c.cit.check_ledger() == "", "ledger after the landing: %s" % c.cit.check_ledger())
	t.check(c.stock[Defs.Res.LOGS] >= Sandbox.STOCK and c.cit.public_stock(Defs.Res.LOGS) >= Sandbox.STOCK, "sandbox stock is public (%d)" % c.cit.public_stock(Defs.Res.LOGS))
	# Two game minutes: the ledger holds and nobody dies; deterministic; a save keeps the families.
	var bad := ""
	for i in 2 * 60 * Defs.TICK_RATE:
		e.step()
		if bad == "" and i % Defs.TICK_RATE == 0 and c.cit.check_ledger() != "":
			bad = "tick %d: %s" % [e.tick, c.cit.check_ledger()]
	t.check(bad == "", "ledger holds for 2 game minutes: %s" % bad)
	t.check(int(c.cit.stats().get("deaths", 0)) == 0, "nobody dies: %s" % c.cit.stats())
	var f = _cit_town(SEED, Sandbox.START_EMPTY)
	_run(f, 2 + 2 * 60 * Defs.TICK_RATE)
	t.check(f.state_hash() == e.state_hash(), "same seed, same empty citizens sandbox")
	var w = Sim.new(); w.from_dict(JSON.parse_string(JSON.stringify(e.to_dict())))
	t.check(w.colony.cit != null and w.colony.sandbox and w.colony.cit.household_ids().size() == hids.size(), "save / load keeps the families")
	_run(w, 60)
	_run(e, 60)
	t.check(w.state_hash() == e.state_hash(), "loaded world runs on identically")

## Lane sbx-cit: /gift puts goods into the families' private stocks (split evenly, remainder to the lowest ids);
## /give stays the public stockpile. Sandbox citizens worlds only.
func test_sandbox_gift(t) -> void:
	var s = _cit_town(SEED)
	var c = s.colony
	var r: Dictionary = Console.parse("/gift coal 250", s.tick, s.seed)
	t.check(r.cmd != null and r.cmd.type == "cheat" and r.cmd.name == "gift" and r.cmd.args == ["coal", 250], "/gift parses to a cheat: %s" % r)
	t.check(String(r.reply).contains("families"), "console reply names the families: %s" % r.reply)
	var hids: PackedInt32Array = c.cit.household_ids()
	var own0: Array = []
	for h in hids:
		own0.append(c.cit.held(h, Defs.Res.COAL))
	var pub0: int = c.cit.public_stock(Defs.Res.COAL)
	var st0: int = c.stock[Defs.Res.COAL]
	s.enqueue(r.cmd); s.step()
	var each: int = 250 / hids.size()
	var extra: int = 250 % hids.size()
	var sum := 0
	for i in hids.size():
		var d: int = c.cit.held(hids[i], Defs.Res.COAL) - int(own0[i])
		sum += d
		t.check(d == each + (1 if i < extra else 0), "household %d got %d coal (want %d)" % [hids[i], d, each + (1 if i < extra else 0)])
	t.check(sum == 250, "families got all 250 coal (%d)" % sum)
	t.check(c.cit.public_stock(Defs.Res.COAL) == pub0, "public coal unchanged: %d -> %d" % [pub0, c.cit.public_stock(Defs.Res.COAL)])
	t.check(c.stock[Defs.Res.COAL] == st0 + 250, "stock %d -> %d" % [st0, c.stock[Defs.Res.COAL]])
	t.check(_last_event(s).begins_with("Gave %d families 250" % hids.size()), "reply: %s" % _last_event(s))
	t.check(c.cit.check_ledger() == "", "ledger after /gift: %s" % c.cit.check_ledger())
	# /give still fills the public stockpile, not the families.
	var fam_parts := 0
	for h in hids:
		fam_parts += c.cit.held(h, Defs.Res.PARTS)
	var pub_parts: int = c.cit.public_stock(Defs.Res.PARTS)
	_cheat(s, "give", ["parts", 40])
	var fam_parts1 := 0
	for h in hids:
		fam_parts1 += c.cit.held(h, Defs.Res.PARTS)
	t.check(fam_parts1 == fam_parts and c.cit.public_stock(Defs.Res.PARTS) >= pub_parts + 40, "/give: public %d -> %d, families %d -> %d" % [pub_parts, c.cit.public_stock(Defs.Res.PARTS), fam_parts, fam_parts1])
	r = Console.parse("/gift food", s.tick, s.seed)
	t.check(r.cmd != null and r.cmd.args == ["food", Sandbox.GIFT_DEFAULT], "/gift food defaults to %d" % Sandbox.GIFT_DEFAULT)
	for bad in ["/gift", "/gift gold", "/gift food 0", "/gift food 100000", "/gift food x", "/gift food 5 6"]:
		t.check(Console.parse(bad, 0, 0).error, "%s is refused by the console" % bad)
	t.check(Console.help_text().contains("/gift <resource> [1-99999] (families' own stocks") and Console.help_text().contains("/give <resource> <1-9999> (public stockpile)"), "help says where each goes")
	# The sim refuses bad args too (a command that skipped the console).
	_cheat(s, "gift", ["gold", 5])
	t.check(_last_event(s).begins_with("Usage: /gift"), "sim: unknown resource = usage (%s)" % _last_event(s))
	# Empty citizens sandbox: refused before the landing (no families yet), works after it.
	var e = _cit_town(SEED, Sandbox.START_EMPTY)
	e.enqueue(Commands.cheat(e.tick, "gift", ["coal", 10]))
	e.step()
	t.check(_last_event(e).contains("no families yet"), "before the landing: %s" % _last_event(e))
	_cheat(e, "gift", ["coal", 10])
	var got_e := 0
	for h in e.colony.cit.household_ids():
		got_e += e.colony.cit.held(h, Defs.Res.COAL)
	t.check(got_e == 10 and e.colony.cit.check_ledger() == "", "empty citizens sandbox: families got %d coal" % got_e)
	# Survival world: refused, nothing given.
	var v = Sim.new(); v.new_game(SEED)
	_run(v, 2)
	var logs0: int = v.colony.stock[Defs.Res.LOGS]
	_cheat(v, "gift", ["logs", 50])
	t.check(v.colony.stock[Defs.Res.LOGS] <= logs0 and _last_event(v).contains("sandbox command"), "survival: /gift refused (%s)" % _last_event(v))
	# Citizens survival world: refused too (sandbox only).
	Sim.citizens_new_worlds = true
	var cs = Sim.new(); cs.new_game(SEED)
	Sim.citizens_new_worlds = false
	_run(cs, 2)
	var coal_cs: int = cs.colony.stock[Defs.Res.COAL]
	_cheat(cs, "gift", ["coal", 50])
	t.check(cs.colony.stock[Defs.Res.COAL] <= coal_cs and _last_event(cs).contains("sandbox command"), "citizens survival: /gift refused (%s)" % _last_event(cs))
	# Flag-off sandbox: refused with a clear message (no families), nothing given.
	var w = Sim.new(); w.new_game(SEED)
	Sandbox.setup_new(w, Sandbox.START_EMPTY)
	_run(w, 2)
	var parts0: int = w.colony.stock[Defs.Res.PARTS]
	_cheat(w, "gift", ["parts", 40])
	t.check(w.colony.stock[Defs.Res.PARTS] == parts0 and _last_event(w).contains("citizens worlds") and _last_event(w).contains("/give"), "flag-off sandbox: /gift refused (%s)" % _last_event(w))

func test_sandbox_law(t) -> void:
	var s = _cit_town(SEED)
	var c = s.colony
	var r: Dictionary = Console.parse("/law levy 20", s.tick, s.seed)
	t.check(r.cmd != null and r.cmd.name == "law" and r.cmd.args == ["levy", "20"], "/law parses to a cheat: %s" % r)
	s.enqueue(r.cmd); s.step()
	t.check(int(c.cit.law("levy")) == 2000, "levy 20 %% = 2000 bp (%s); reply %s" % [c.cit.law("levy"), _last_event(s)])
	s.enqueue(Console.parse("/law rations equal", s.tick, s.seed).cmd); s.step()
	t.check(str(c.cit.law("rations")) == "equal", "rations equal (%s)" % c.cit.law("rations"))
	s.enqueue(Console.parse("/law shelter_grant off", s.tick, s.seed).cmd); s.step()
	t.check(int(c.cit.law("shelter_grant")) == 0, "shelter grant off")
	s.enqueue(Console.parse("/law work_day long", s.tick, s.seed).cmd); s.step()
	t.check(str(c.cit.law("work_day")) == "long", "work day long")
	# Wrong name: both the console and the sim list the law names.
	var bad: Dictionary = Console.parse("/law taxes 5", s.tick, s.seed)
	t.check(bad.error and String(bad.reply).contains("rations, levy, shelter_grant, work_day, night_work"), "console lists the laws: %s" % bad.reply)
	_cheat(s, "law", ["taxes", "5"])
	t.check(_last_event(s).contains("Unknown law 'taxes'") and _last_event(s).contains("night_work"), "sim lists the laws: %s" % _last_event(s))
	# Bad values are refused by gov.gd and change nothing.
	_cheat(s, "law", ["levy", "90"])
	t.check(int(c.cit.law("levy")) == 2000 and _last_event(s).begins_with("Levy is 0 to"), "levy 90 refused: %s" % _last_event(s))
	_cheat(s, "law", ["rations", "lots"])
	t.check(str(c.cit.law("rations")) == "equal" and _last_event(s).begins_with("Rations are"), "rations lots refused: %s" % _last_event(s))
	t.check(Console.parse("/law levy", 0, 0).error and Console.parse("/law", 0, 0).error, "/law without a value = usage")
	# Saved and deterministic.
	var v = Sim.new(); v.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(int(v.colony.cit.law("levy")) == 2000 and str(v.colony.cit.law("work_day")) == "long", "laws survive save / load")
	var a = _cit_town(SEED + 1)
	var b = _cit_town(SEED + 1)
	for x in [a, b]:
		_cheat(x, "law", ["levy", "30"])
		_run(x, 300)
	t.check(a.state_hash() == b.state_hash() and int(a.colony.cit.law("levy")) == 3000, "same law, same hash")
	# Citizens off: refused.
	var w = Sim.new(); w.new_game(SEED)
	Sandbox.setup_new(w, Sandbox.START_TOWN)
	_cheat(w, "law", ["levy", "10"])
	t.check(_last_event(w).begins_with("Laws are for citizens worlds"), "flag off: /law refused (%s)" % _last_event(w))
	t.check(not Console.parse("/citizens on", 0, 0).error and Console.parse("/citizens maybe", 0, 0).error, "/citizens parses")
