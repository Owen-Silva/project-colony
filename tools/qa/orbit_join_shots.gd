extends SceneTree
## Lane orbit-join: pictures of the joined orbit, for the eye. The pad with each kind of ship on it (nothing, half built,
## taking fuel, ready; day and night), the launcher in a town, the travel map and the flight with each kind's own icon,
## the question boxes, and a real drop: pressed on the orbit screen, watched down to the soldiers standing there.
## Screens with fights and orders: tools/qa/orbit_view_qa.gd.
##   Godot --path . --resolution 1280x720 -s tools/qa/orbit_join_shots.gd --no-title -- --out=shots
## Prints "JOINQA ..." lines and "JOINQA GATE OK|BAD". Runs in the cloud: tools/qa/cloud_orbit_join_shots.sh.

const QA = preload("res://tools/qa/qa_lib.gd")
const Rig = preload("res://tools/qa/space_rig.gd")
const Frame = preload("res://tests/test_orbit_frame.gd")
const Away = preload("res://tests/test_orbit_away.gd")
const NC = preload("res://tests/test_no_colony_player.gd")
const SS = preload("res://tests/test_space_ship.gd")
const Commands = preload("res://sim/commands.gd")
const Ships = preload("res://sim/space/ship.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Pad = preload("res://sim/space/pad.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Walls = preload("res://sim/army/walls.gd")
const AD = preload("res://sim/army/army_defs.gd")
const SpaceView = preload("res://game/space_view.gd")
const SpaceUi = preload("res://game/space_ui.gd")
const MeView = preload("res://game/me_view.gd")
const Defs = preload("res://sim/defs.gd")

const KINDS := ["transport", "fighter", "platform"]

var qa
var main
var uni
var ui
var to := 0
var spot := Vector2i.ZERO                       # the town's corner
var pad: Dictionary = {}
var out := "shots"
var passes := 0
var fails := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QA.new(self, out)
	qa.main = main
	_run.call_deferred()

func check(what: String, ok: bool, detail := "") -> bool:
	passes += int(ok)
	fails += int(not ok)
	print("JOINQA %s %s %s" % ["PASS" if ok else "FAIL", what, detail])
	return ok

func _end() -> void:
	print("JOINQA summary: %d pass, %d fail" % [passes, fails])
	print("JOINQA GATE OK" if fails == 0 and passes > 0 else "JOINQA GATE BAD")
	quit(0 if fails == 0 else 1)

func _run() -> void:
	await qa.frames(10)
	if not check("game running", await qa.until(func(): return main.sim != null and main.hud_colony != null and main.space_ui != null, 30.0)):
		_end()
		return
	await qa.wait(2.0)
	uni = main.uni
	ui = main.space_ui
	var s = main.sim
	s.paused = true
	var town := Rig.town(s)
	if not check("a town with a pad", not town.is_empty()):
		_end()
		return
	pad = town.pad
	spot = town.spot
	main.set_hand("")
	s.add_player("Kai", "", 1)
	to = uni.target()
	# Early, so a run that stops later (the drop runs without a frame between) can still be replayed with this world.
	print("JOINQA note world seed %d, planet %d" % [uni.home.seed, to])
	check("the pictures are ready", await qa.until(func(): return SpaceView.ready(), 30.0))
	await _bare(true)
	await qa.wait(7.0)                                   # the first news is over
	await _pads()
	await _launcher()
	await _bare(false)
	await _questions()
	await _icons()
	await _drop()
	_end()

# --- The town --------------------------------------------------------------------------------------------------------

## Nothing lies over the ship in a picture: no goal cards (half of a phone), no name over the hero's head, and the pointer
## stands on the grass, so the pad has no frame.
func _bare(on: bool) -> void:
	var goals = main.get_node_or_null(^"GoalCards")
	if goals != null:
		goals.visible = not on
	var names = main.colony_view._names if main.get("colony_view") != null else null
	if check("the name plates can be hidden", names != null):
		names.visible = not on
	if on:
		await qa.point(Vector2(root.size.x * 0.5, root.size.y * 0.8))

func _pads() -> void:
	var s = main.sim
	Rig.stand(s, 0, spot + Vector2i(7, 5))              # the hero stands high, so the whole ship is on the screen
	pad.erase("rk")
	Rig.light(s, false)
	main._set_zoom(1.0)
	await qa.wait(1.5)
	await qa.shot("pad_0_nothing")
	for k in 3:
		for at in [["1_half_built", 1, 5], ["2_takes_fuel", Pad.FUEL_STEP, 6], ["3_ready", Pad.STEPS.size(), 0]]:
			pad["rk"] = {"s": at[1], "n": at[2], "k": k}
			await qa.wait(1.2)
			await qa.shot("pad_%s_%s" % [KINDS[k], at[0]])
			if int(at[1]) == Pad.FUEL_STEP:             # the hoses, near
				main._set_zoom(2.0)
				await qa.wait(1.0)
				await qa.shot("pad_%s_2_near" % KINDS[k])
				main._set_zoom(1.0)
		Rig.light(s, true)
		await qa.wait(1.2)
		await qa.shot("pad_%s_4_ready_night" % KINDS[k])
		Rig.light(s, false)
	# the panel of the pad with a fighter on it
	pad["rk"] = {"s": Pad.STEPS.size(), "n": 0, "k": Ships.Kind.FIGHTER}
	main.select_building(int(pad.id))
	await qa.wait(1.0)
	await qa.shot("pad_panel_fighter")
	main.select_building(-1)
	main.hud_colony.panel.visible = false

## The first free place for a piece of the wall tool on the rings around `near`.
func _put(kind: int, near: Vector2i) -> Vector2i:
	var s = main.sim
	for ring in range(0, 14):
		for dy in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dy)) != ring:
					continue
				var at := Vector2i(posmod(near.x + dx, Defs.WORLD_W), near.y + dy)
				if s.colony.walls.place(at.x, at.y, kind, AD.player_faction(0), 0) == "":
					s._walls_view()
					if Walls.is_gun(kind):
						s.defences.add_turret(at.x, at.y, 0, s.tick)
					return at
	return Vector2i(-1, -1)

func _launcher() -> void:
	var s = main.sim
	for y in range(spot.y + 7, spot.y + 24):             # open ground: the town may lie in a wood, and trees hide it all
		for x in range(spot.x - 8, spot.x + 22):
			if s.world.tile(x, y) in [Defs.Terrain.FOREST, Defs.Terrain.BUSH, Defs.Terrain.BOULDER]:
				s.world.set_tile(posmod(x, Defs.WORLD_W), y, Defs.Terrain.GRASS)
	var gun := _put(Walls.SKY_LAUNCHER, spot + Vector2i(4, 9))
	var post := _put(Walls.RADAR, spot + Vector2i(7, 9))
	check("a launcher and a radar post stand in the town", gun.x >= 0 and post.x >= 0, "%s %s" % [gun, post])
	Rig.stand(s, 0, spot + Vector2i(6, 11))
	pad["rk"] = {"s": Pad.STEPS.size(), "n": 0, "k": Ships.Kind.PLATFORM}
	for night in [false, true]:
		Rig.light(s, night)
		main._set_zoom(1.0)
		await qa.wait(1.5)
		await qa.shot("launcher_town%s" % ("_night" if night else ""))
	Rig.light(s, false)
	main._set_zoom(2.0)
	await qa.wait(1.2)
	await qa.shot("launcher_town_near")
	main._set_zoom(1.0)

# --- The question boxes ------------------------------------------------------------------------------------------------

func _questions() -> void:
	var none := func() -> void: pass
	var name: String = uni.body_name(to)
	for q in [["question_quit", "2 players are in this world.", "Quitting saves and closes it for everyone.", "Save & Quit", "Cancel"],
			["question_server", "Your world is still running as a server",
				"Friends can keep playing in it after you quit. Stop it (it saves first), or keep it running?", "Stop it", "Keep it running"],
			["question_launch", SpaceUi.STAY % name, SpaceUi.STAY_WHY, "Launch anyway", "Not now"]]:
		main.mp_confirm.ask(q[1], q[2], q[3], q[4], none, none)
		await qa.wait(0.6)
		var least := 28.0 if root.size.x < 480 else 24.0
		for b: Button in [main.mp_confirm.yes_btn, main.mp_confirm.no_btn]:
			var r: Rect2 = QA.rect_of(b)
			check("%s: '%s' is big enough and on the screen" % [q[0], b.text], r.size.y >= least and Rect2(Vector2.ZERO, Vector2(root.size)).encloses(r), str(r))
		await qa.shot(q[0])
		main.mp_confirm._answer(false)
		await qa.frames(3)

# --- The icons ---------------------------------------------------------------------------------------------------------

func _icons() -> void:
	# one of each stands over the other planet, one of each is on its way
	var mine: Array = []
	for k in 3:
		var a: Dictionary = Frame._up(uni, 0, to, k)
		a["name"] = ["Blue Whale", "Sparrow", "Anvil"][k]
		var id: int = uni.fleet.add(0, k, uni.HOME, uni.tick)
		var r: Dictionary = uni.fleet.ship(id)
		r.merge({"name": ["Heron", "Kestrel", "Bastion"][k], "to": to, "ph": Ships.Ph.WAY, "t0": uni.tick - 1000 - 1200 * k, "t1": uni.tick + 4400 - 1200 * k}, true)
		mine.append(r)
	ui.open_map()
	await qa.wait(0.5)
	ui.space_map.open_system(0)
	await qa.wait(1.2)
	await qa.shot("map_kinds")
	ui.close()
	await qa.wait(0.4)
	var clear := func() -> bool: return not ui.flight.veil.visible
	for k in 3:
		uni.set_where(0, -int(mine[k].id))
		mine[k].t0 = uni.tick - 2700
		mine[k].t1 = uni.tick + 2700
		if check("the flight of the %s opens" % KINDS[k], await qa.until(func(): return ui.flight.is_open(), 15.0)):
			await qa.wait(0.8)
			check("the flight of the %s has faded in" % KINDS[k], await qa.until(clear, 30.0))   # slow pictures stretch the fade
			await qa.shot("flight_%s" % KINDS[k])
			ui.flight.close()
			await qa.wait(0.6)
			check("the town has faded in behind the card of the %s" % KINDS[k], await qa.until(clear, 30.0))
			await qa.shot("flight_card_%s" % KINDS[k])
		uni.set_where(0, uni.HOME)
		await qa.wait(0.6)
	for r in uni.fleet.rows.duplicate():
		uni.fleet.rows.erase(r)
	await qa.wait(0.4)

# --- The drop ----------------------------------------------------------------------------------------------------------

## The first tile where the game lets soldiers down to fight player 1: the middle row of the map first, then the rows
## north and south of it (in some worlds the middle has none). (-1, -1) = none. Says what the others were refused for.
func _open_ground(there) -> Vector2i:
	var why := {}
	var at := Vector2i(-1, -1)
	for dy in [0, -12, 12, -24, 24, -36, 36, -48, 48, -60, 60]:
		for dx in range(-40, 41, 4):
			var p: Vector2i = NC._land(there, Vector2i(Defs.WORLD_W / 2 + dx, Defs.WORLD_H / 2 + dy), 0)
			var no: String = Orbit.Drops.error(there, 0, p.x, p.y, 1)
			if no == "":
				at = p
				break
			why[no] = int(why.get(no, 0)) + 1
		if at.x >= 0:
			break
	print("JOINQA note open ground: %s, planet %d of world seed %d (its own %d), refused before it: %s" % [at, to, uni.home.seed, there.seed, why])
	return at

func _drop() -> void:
	var s = main.sim
	var there = uni.open_body(to)
	if not check("the planet is awake", there != null):
		return
	for w in uni.bodies.values():                       # a world where players may fight
		w.difficulty = Defs.Difficulty.CHILL
		w._set_difficulty(Defs.Difficulty.CHILL)
		Away._open(w)
	s.players[1].present = true
	var at := _open_ground(there)
	if not check("there is open ground", at.x >= 0, str(at)):
		return
	MeView.explore(there, 0).reveal_disc(there.world, at.x, at.y, 30)
	if there.players.size() == 1:
		there.add_absent("Kai", "", 1)
	if there.player(1) != null and there.player(1).colony == null:      # Kai's town, which I have seen: the places lie near it
		for near: Vector2i in uni.good_spots(to, 1):
			if Defs.tile_dist(near, at) > 60:
				Manifest._found(there, there.player(1), near)
				Away._open(there)
				MeView.explore(there, 0).reveal_disc(there.world, near.x, near.y, 40)
				break
	check("Kai has a town there", there.player(1) != null and there.player(1).colony != null)
	SS._grow(s, 0, 30)
	var sq: int = SS._squad(s, 0, 1, 8, -1, [0, 1])
	check("a squad of eight", sq >= 0, str(sq))
	var t: Dictionary = Frame._up(uni, 0, to, Ships.Kind.TRANSPORT)
	var f: Dictionary = Frame._up(uni, 0, to, Ships.Kind.FIGHTER)
	Frame._up(uni, 1, to, Ships.Kind.FIGHTER)["name"] = "Night Owl"
	t["name"] = "Blue Whale"
	f["name"] = "Sparrow"
	# the squad goes aboard as the game takes it: the ship stands on the pad for that moment
	pad["rk"] = {"s": Pad.STEPS.size(), "n": 0}
	uni.fleet.rows.erase(t)
	s.paused = false
	ui.send_home(Commands.space_load(0, int(pad.id), {"squads": [sq]}))
	var full := func() -> bool: return uni.fleet.rows.any(func(r): return int(r.pid) == 0 and Manifest.soldiers_in(r.load) == 8)
	if not check("eight soldiers are aboard", await qa.until(full, 6.0), str(uni.fleet.rows)):
		return
	s.paused = true
	for r: Dictionary in uni.fleet.rows:
		if int(r.pid) == 0 and int(r.ph) == Ships.Ph.LOADING:
			r.merge({"name": "Blue Whale", "to": to, "ph": Ships.Ph.ORBIT, "at": []}, true)
			t = r
	for r: Dictionary in [t, f]:
		r.merge({"stay": uni.tick, "task": Orbit.Task.ATTACK, "foe": 1}, true)
	uni.orbit.rows.append(Frame._row(to, 0, 1, 0, uni.tick + Orbit.ATTACK_MAX))
	ui.open_orbit(to)
	await qa.wait(0.8)
	await qa.shot("drop_1_orbit")
	var why: String = uni.orbit_why(0, Commands.orbit_drop(0, int(t.id), at.x, at.y))
	check("the game lets them down", why == "", why)
	var b = qa.node("OrbitDrop")
	if not check("the button is there", b != null and not b.disabled):
		return
	await qa.scroll_into_view(b)
	await qa.click(QA.center_of(b))
	var pk = ui.picker
	if not check("the ground opens", await qa.until(func(): return pk.is_open(), 8.0)):
		return
	await qa.until(func(): return not pk.looking(), 12.0)
	# the words about a place are worked out after the ground in view is drawn: on a slow machine later than half a second
	var t0 := Time.get_ticks_msec()
	await qa.until(func(): return not pk.lines.has(""), 20.0)
	print("JOINQA note words of %d places after %d ms: %s" % [pk.lines.size(), Time.get_ticks_msec() - t0, pk.lines])
	await qa.wait(0.5)
	var ground = qa.node("Ground")
	# the words of game/drop_search.gd line(): what the ground is, and how far from the town he has seen
	var words := RegEx.create_from_string("Open ground, \\d+ steps? [a-z-]+ of Kai's town\\.$")
	check("the first place is picked and open", not pk.ok_btn.disabled and words.search(pk.line_lbl.text) != null, pk.line_lbl.text)
	for d: Vector2 in [Vector2(0.5, 0.5), Vector2(0.4, 0.5), Vector2(0.6, 0.5), Vector2(0.5, 0.4), Vector2(0.5, 0.6), Vector2(0.3, 0.4), Vector2(0.7, 0.6)]:
		if not pk.ok_btn.disabled:
			break
		var r: Rect2 = QA.rect_of(ground)
		await qa.click(r.position + r.size * d)
		await qa.wait(0.4)
	at = pk.spot
	await qa.shot("drop_2_place")
	if not check("a place can be picked", not pk.ok_btn.disabled, pk.line_lbl.text):
		return
	s.paused = false
	await qa.click(QA.center_of(pk.ok_btn))
	check("they fall", await qa.until(func(): return not uni.orbit.falls.is_empty(), 4.0), "%s" % [uni.orbit.rows])
	await qa.wait(1.0)
	await qa.shot("drop_3_falling")
	check("they are down", await qa.until(func(): return uni.orbit.falls.is_empty(), 12.0))
	check("my eyes are with them", await qa.until(func(): return ui.here() == to and not ui.view.turning() and not ui.orbit.is_open(), 15.0), "%d, orbit open %s" % [ui.here(), ui.orbit.is_open()])
	await qa.wait(1.0)
	main.sim.paused = true
	Rig.light(main.sim, false)
	await qa.wait(1.0)
	await qa.shot("drop_4_down")
	var a = main.sim.army
	var down: Array = range(a.n).filter(func(i): return a.faction[i] == AD.player_faction(0) and a.state[i] != AD.St.FREE)
	if check("eight stand there", down.size() == 8, str(down.size())):
		main.squad_chips.set_selection([int(a.squad[down[0]])])
		await qa.wait(0.8)
		await qa.shot("drop_5_selected")
		main._set_zoom(2.0)
		await qa.wait(1.2)
		await qa.shot("drop_6_near")
