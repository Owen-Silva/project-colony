extends "res://tools/qa/mp_real.gd"
## lane join-5b: a fight in a civ's town between two REAL networked games (tools/qa/cloud_mp_townfight.sh).
##   host : hosts a world with a civ in reach, declares war through lockstep, runs the day of notice at 3x, storms the town.
##   late : joins, has her hero at the town too, and opens every screen, one after the other, while they fight.
## What a player can't do in minutes (a grown civ, 160 soldiers, both heroes at the gate) is done by _do_hook() on BOTH
## machines at the same lockstep checkpoint, so it is the same change to the same world. Everything else is commands.
## Every checkpoint is printed ("TFCP role turn tick hash fight"); the shell compares them. A resync is a failure.

const Commands = preload("res://sim/commands.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Raids = preload("res://sim/army/raids.gd")
const TFight = preload("res://sim/civs/town_fight.gd")
const TT = preload("res://tests/test_town_fight.gd")
const TW = preload("res://tests/test_civ_war.gd")
const CW = preload("res://ui/diplo/civ_words.gd")
const SEEDS := [77, 4242, 9001, 5, 11]
const SOLDIERS := 160
const FIGHT_S := 240.0          # so long the fight is watched at most (the town may fall sooner)

var cid := -1
var sid := -1
var mine: Array = []
var _done_hooks := {}           # name -> turn it was done here
var _ls = null
var end_hash := ""
var views: Array = []

func _run() -> void:
	note("start townfight role=%s pid=%d version=%s display=%s" % [role, OS.get_process_id(), Session.game_version(), DisplayServer.get_name()])
	flag("pid_" + role, str(OS.get_process_id()))
	await until(func(): return main.title != null and main.title.visible, 30.0)
	await qa.wait(1.0)
	match role:
		"host": await _tf_host()
		"late": await _tf_late()
	_finish()

# --- both ---------------------------------------------------------------------------------------------------------

func _listen() -> void:
	if net() != null and net().ls != _ls:
		_ls = net().ls
		_ls.checkpoint.connect(_on_checkpoint)

func _on_checkpoint(u: int, tick: int, h: int) -> void:
	var s = main.sim
	print("TFCP %s %d %d %d %d" % [role, u, tick, h, int(sid >= 0 and s.town_fight.fighting(sid))])
	for nm: String in ["meet", "muster", "end"]:
		var from := read_flag("hook_" + nm)      # "" = not asked for (or not written out yet)
		if not _done_hooks.has(nm) and from != "" and u >= int(from):
			_done_hooks[nm] = u
			_do_hook(nm, s)
			print("TFHOOK %s %s at turn %d tick %d" % [role, nm, u, tick])

func _do_hook(nm: String, s) -> void:
	match nm:
		"meet":       # the second player knows the civs too: her desk shows the war
			for c in s.civs.civ_ids():
				s.players[1].trade.meet(s, c, "explored")
		"muster":
			var at := _gate_spot(s, 14)
			mine = TT._troops(s, SOLDIERS, at.x, at.y)
			var back := _gate_spot(s, 22)
			for p in s.players:
				s._enter_player(p)
				var spot := _free(s, back.x + p.pid * 2, back.y)
				s.hero_x = spot.x * DefsQ.SUB + DefsQ.SUB / 2
				s.hero_y = spot.y * DefsQ.SUB + DefsQ.SUB / 2
				s.prev_x = s.hero_x
				s.prev_y = s.hero_y
				s.hero_hp = DefsQ.HERO_HP
				s.hero_down = 0
				s.hero_guard = 18000
			s._leave_player()
		"end":
			end_hash = "%d %d" % [s.tick, s.state_hash()]

## The host sets the turn, far enough ahead that both read it in time; true once both have done it at that same turn.
func _hook(nm: String) -> bool:
	flag("hook_" + nm, str(net().ls.turn + 270))
	var ok := await until(func(): return _done_hooks.has(nm), 90.0)
	flag("did_%s_host" % nm, str(_done_hooks.get(nm, -1)))
	var theirs := await wait_flag("did_%s_late" % nm, 90.0)
	return check("'%s' done on both machines at the same turn" % nm, str(_done_hooks.get(nm, -1)), theirs,
		ok and theirs == str(_done_hooks.get(nm, -1)))

func _gate(s) -> Array:
	var lay: Dictionary = s.civs.layout(sid)
	var home: Vector2i = s.players[0].colony.home
	var gate: Array = lay.gates[0]
	for g in lay.gates:
		if TFight._dist(g[0], g[1], home.x, home.y) < TFight._dist(gate[0], gate[1], home.x, home.y):
			gate = g
	return gate

## n tiles outside the gate that is nearest to the host's colony.
func _gate_spot(s, n: int) -> Vector2i:
	var q: Array = s.civs.layout(sid).rect
	var g := _gate(s)
	var off := Vector2i(0, -1)
	if g[1] == q[1] + q[3] - 1:
		off = Vector2i(0, 1)
	elif g[1] != q[1]:
		off = Vector2i(signi(DefsQ.wrap_dx(g[0], q[0] + q[2] / 2)), 0)
	return _free(s, g[0] + off.x * n, g[1] + off.y * n)

func _free(s, x: int, y: int) -> Vector2i:
	for r in 40:
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) == r and s.world.passable(posmod(x + ox, DefsQ.WORLD_W), y + oy):
					return Vector2i(posmod(x + ox, DefsQ.WORLD_W), y + oy)
	return Vector2i(posmod(x, DefsQ.WORLD_W), y)

func _at_war(s) -> bool:
	return s.diplo != null and s.diplo.war(AD.player_faction(0), AD.Faction.CIV_FIRST + cid)

func _fighting() -> bool:
	return main.sim.town_fight.fighting(sid)

func _still(what: String) -> void:
	var n = net()
	check(what, "in the session, no resync, not stopped", "none" if n == null else "resyncs %d stopped '%s'" % [int(n.ls.resyncs), n.ls.stopped],
		n != null and int(n.ls.resyncs) == 0 and String(n.ls.stopped) == "")

func _close_screens() -> void:
	main.menus.close_all()
	main.econ_screen.close()
	main.army_screen.close()
	main.overview.close()
	if main.cit_ui.gov != null:
		main.cit_ui.gov.close()
	if main.cit_ui.people != null:
		main.cit_ui.people.close()
	if _desk_open():
		main.letters_ui.desk.close()
	main.deselect()

## The Diplomacy desk of a networked game is the one of the letters (main.open_diplomacy).
func _desk_open() -> bool:
	return main.letters_ui != null and main.letters_ui.desk != null and main.letters_ui.desk.is_open()

# --- host ---------------------------------------------------------------------------------------------------------

## The first seed with a civ that can be reached on foot (as tests/test_civ_war.gd _world).
func _seed_with_a_civ() -> int:
	for sd in SEEDS:
		var s = SimQ.new()
		s.new_game(sd)
		if _reach(s) >= 0:
			return sd
	return -1

func _reach(s) -> int:
	for c in s.civs.civ_ids():
		if s.civ_war._reachable(s, c, 0) and s.civs.life.alive(c) and s.civ_war._edge(s, c, 0).x >= 0:
			return c
	return -1

## Nobody else is here yet: the joiner gets this world with everything in it.
func _grow(s) -> void:
	for c in s.civs.civ_ids():
		s.players[0].trade.meet(s, c, "explored")
	for i in DefsQ.RES_COUNT:
		s.colony.stock[i] = maxi(4, s.colony.capacity() * 5 / 10 / DefsQ.RES_COUNT)
	TT._level(s, DefsQ.Difficulty.HARD)
	s.tick = Raids.PROTECTION_TICKS + 5 * DefsQ.DAY_TICKS
	s.civs.advance_to(s.tick, s.colony)
	s.raids.set_colony(0, s.colony.home.x, s.colony.home.y, 100, 0, 0, false)
	s.raids._next_event = 1 << 50
	s.day_time = DefsQ.NIGHT_START / 2
	TW._rich(s, cid)
	var life = s.civs.life.civ[cid]
	life.tech = maxi(int(life.tech), 2)
	life.peak = maxi(int(life.peak), 1500000)

func _tf_host() -> void:
	var sd := _seed_with_a_civ()
	check("a seed with a civ in reach", "a seed", str(sd), sd >= 0)
	if sd < 0:
		flag("end", "no seed")
		return
	host_seed = str(sd)
	var code := await _host_start()
	if code == "":
		return
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var s = main.sim
	cid = _reach(s)
	check("the hosted world has a civ in reach", "a civ", str(cid), cid >= 0)
	if cid < 0:
		flag("end", "no civ")
		return
	sid = s.civs.civs[cid].settlements[0]
	_grow(s)
	_listen()
	note("seed %d civ %d '%s' town %s" % [sd, cid, CW.name_of(s, cid), s.civs.sets[sid].name])
	flag("town", "%d %d" % [cid, sid])
	flag("code", code)
	flag("late_go")
	var lp := await wait_flag("late_in", 600.0)
	check("the second player is in", "pid 1", lp, lp == "1")
	if lp != "1":
		flag("end", "she never arrived")
		return
	await qa.wait(3.0)
	if not await _hook("meet"):
		flag("end", "hook")
		return
	s = main.sim
	s.enqueue(Commands.diplo_war(s.tick, cid))
	s.enqueue(Commands.set_speed(s.tick, 3))
	var ok := await until(func(): return main.sim.diplo != null and main.sim.diplo.decl.size() == 1 and main.sim.speed == 3, 20.0)
	check("war declared through lockstep, 3x", "one declaration", "speed %d" % main.sim.speed, ok)
	if not ok:
		flag("end", "not declared")
		return
	await qa.wait(1.0)
	main.open_diplomacy(cid)
	await shot("tf_declared")
	_close_screens()
	ok = await until(func(): return _at_war(main.sim), 1000.0)
	check("at war after the day of notice", "war", "tick %d" % main.sim.tick, ok)
	main.sim.enqueue(Commands.set_speed(main.sim.tick, 1))
	await qa.wait(2.0)
	if not ok or not await _hook("muster"):
		flag("end", "no fight")
		return
	ok = await until(_fighting, 30.0)
	check("the garrison comes out", "a fight", str(ok), ok)
	if not ok:
		flag("end", "no fight")
		return
	flag("fight_on")
	await qa.wait(4.0)
	await shot("tf_garrison")
	await _storm()
	await _still_and_end()

func _order(op: String, x: int, y: int, squads: Array) -> void:
	var s = main.sim
	s.enqueue(Commands.army_order(s.tick, squads.filter(func(q): return s.army.squads.is_live(q)), op, x, y))

func _storm() -> void:
	var s = main.sim
	var lay: Dictionary = s.civs.layout(sid)
	var gate := _gate(s)
	var mid: Array = TFight._plaza_mid(lay)
	var near: Array = []
	for b in lay.buildings:
		if b[0] == "house" and (near.is_empty() or TFight._house_dist(b, gate[0], gate[1]) < TFight._house_dist(near, gate[0], gate[1])):
			near = b
	for sq in mine:
		s.enqueue(CommandsArmy.squad_set(s.tick, sq, "stance", AD.Stance.AGGRESSIVE))
	var half := mine.size() / 2
	if not near.is_empty():
		_order("engage", near[1], near[2], mine.slice(0, half))
	_order("engage", mid[0], mid[1], mine.slice(half))
	var men0 := int(s.town_fight.rows[sid].men)
	var t0 := Time.get_ticks_msec()
	var last := t0
	var shots := 0
	var fell := false
	while Time.get_ticks_msec() - t0 < int(FIGHT_S * 1000.0):
		await qa.wait(1.0)
		s = main.sim
		if not s.town_fight.fighting(sid):
			break
		if int(s.town_fight.rows[sid].won) != 0:
			fell = true
			break
		if Time.get_ticks_msec() - last > 25000:
			last = Time.get_ticks_msec()
			_order("engage", mid[0], mid[1], mine)
			var r: Dictionary = s.town_fight.rows[sid]
			note("fight %d s: tick %d defenders %d attackers %d plaza %d s" % [(last - t0) / 1000, s.tick, int(r.men), _alive(s), s.town_fight.seconds_left(sid)])
			shots += 1
			if shots <= 3:
				await shot("tf_fight_%d" % shots)
	var men1 := int(s.town_fight.rows[sid].men) if s.town_fight.rows.has(sid) else 0
	note("the storm: %d s, defenders %d -> %d, attackers %d -> %d, fell %s" % [(Time.get_ticks_msec() - t0) / 1000, men0, men1, SOLDIERS, _alive(s), fell])
	check("a real fight: men fell", "fewer than %d and %d" % [men0, SOLDIERS], "%d and %d" % [men1, _alive(s)], men1 < men0 or _alive(s) < SOLDIERS)
	check("the fight lasted", ">= 20 s", "%d s" % ((Time.get_ticks_msec() - t0) / 1000), Time.get_ticks_msec() - t0 >= 20000)
	await shot("tf_after")

func _alive(s) -> int:
	var n := 0
	for sq in mine:
		if s.army.squads.is_live(sq):
			n += s.army.squads.members[sq].size()
	return n

func _still_and_end() -> void:
	flag("fight_over")
	await wait_flag("views_done", 300.0)
	if await _hook("end"):
		flag("end_hash_host", end_hash)
		var theirs := await wait_flag("end_hash_late", 60.0)
		check("both worlds end on the same whole hash", end_hash, theirs, theirs == end_hash and end_hash != "")
	_still("the host's session")
	flag("end", "done")
	await wait_flag("late_done", 60.0)

# --- the second player ---------------------------------------------------------------------------------------------

func _tf_late() -> void:
	var code := await wait_flag("code", 300.0)
	var tn := (await wait_flag("town", 10.0)).split(" ")
	cid = int(tn[0])
	sid = int(tn[1])
	if not await _join_new(code, "Lata"):
		flag("late_in", "no")
		return
	_listen()
	flag("late_in", str(my_pid()))
	for nm in ["meet", "muster"]:
		if not await until(func(): return _done_hooks.has(nm) or has_flag("end"), 1400.0) or not _done_hooks.has(nm):
			check("'%s' reached" % nm, "yes", "end '%s'" % read_flag("end"), false)
			return
		flag("did_%s_late" % nm, str(_done_hooks[nm]))
	await wait_flag("fight_on", 60.0)
	await until(_fighting, 20.0)
	check("she sees the same fight", "fighting", str(_fighting()), _fighting())
	await qa.wait(3.0)
	await shot("tf_watch")
	_views()
	var opened := {}
	var refused := {}
	var during := 0
	var rounds := 0
	while rounds == 0 or not has_flag("fight_over"):
		for v in views:
			_close_screens()
			(v[1] as Callable).call()
			await qa.frames(8)
			var up: bool = (v[2] as Callable).call()
			if up:
				opened[v[0]] = 1
			else:
				refused[v[0]] = 1
			during += int(up and _fighting())
			if rounds == 0 and up and v[0] in ["diplomacy", "overview", "econ market", "army " + String(main.army_screen.TABS[0])]:
				await shot("tf_" + String(v[0]).replace(" ", "_"))
			if rounds > 0 and has_flag("fight_over"):
				break
		rounds += 1
	_close_screens()
	var never := refused.keys().filter(func(k): return not opened.has(k))
	note("screens: %d rounds, %d of %d opened, %d openings during the fight, never open %s" % [rounds, opened.size(), views.size(), during, never])
	check("screens opened during the fight", ">= 20", str(during), during >= 20)
	await shot("tf_watch_end")
	flag("views_done")
	await until(func(): return _done_hooks.has("end") or has_flag("end"), 200.0)
	flag("did_end_late", str(_done_hooks.get("end", -1)))
	flag("end_hash_late", end_hash)
	_still("her session")
	flag("late_done", "done")

## Every screen, as [name, open, is_open] (as tools/qa/look_pure_client.gd), and one building of each kind she has.
func _views() -> void:
	views.append(["diplomacy", func(): main.open_diplomacy(cid), _desk_open])
	for i in main.menus.entries.size():
		var id := String(main.menus.entries[i].id)
		if id != "command" and id != "more":
			views.append([id, func(): main.menus.press(i), func(): return main.menus.is_open(i)])
	for pg in main.econ_screen.PAGES:
		var id := String(pg[0])
		views.append(["econ " + id, func(): main.open_econ(); main.econ_screen.show_page(id), func(): return main.econ_screen.is_open()])
	for i in main.army_screen.TABS.size():
		views.append(["army " + String(main.army_screen.TABS[i]), func(): main.army_screen.open(main.sim); main.army_screen.show_tab(i),
			func(): return main.army_screen.is_open()])
	if main.cit_ui.gov != null:
		for t in main.cit_ui.gov.TABS:
			views.append(["gov " + String(t[0]), func(): main.cit_ui.gov.open(); main.cit_ui.gov.show_tab(t[0]), func(): return main.cit_ui.gov.is_open()])
	if main.cit_ui.people != null:
		for sd in ["families", "notables"]:
			views.append(["people " + sd, func(): main.cit_ui.people.open(); main.cit_ui.people.show_side(sd), func(): return main.cit_ui.people.is_open()])
	views.append(["overview", func(): main.overview.open(main.sim), func(): return main.overview.is_open()])
	var kinds := {}
	for b in main.sim.players[my_pid()].colony.buildings:
		if not kinds.has(b.kind):
			kinds[b.kind] = true
			var bid := int(b.id)
			views.append(["building " + String(b.kind), func(): main.select_building(bid), func(): return main.selected_id == bid])
