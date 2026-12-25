extends "res://tools/qa/mp_real.gd"
## SPACE screens with two players (tools/qa/cloud_mp_space.sh), reusing mp_real.gd's real-UI helpers. The host gets a town
## with a ready rocket before his friend joins, so she gets it with his world; everything after that goes through commands.
## Both machines must stay in step the whole way: one reload ("Your world fell out of step") and the check fails.
##   host : loads, picks a place, flies there and back with real presses.
##   late : stands beside the pad: sees the launch and the landing in the world, and in the player list where he is.
##          Then she packs settlers and goods of HER town and launches too. That town is made while she is out for a moment
##          (she joins, leaves, joins again): a town made on one machine during the game would be a world out of step.
## Same MPQA CHECK / NOTE / SHOT lines as mp_real.gd.

const Rig = preload("res://tools/qa/space_rig.gd")
const Commands = preload("res://sim/commands.gd")
const FrameRec = preload("res://tools/qa/frame_rec.gd")
const LandProbe = preload("res://tools/qa/land_probe.gd")     # LAND_PROBE=1: what is in the longest picture of the first landing

const TARGET_MS := 100.0
var rec                               # the time of every frame (frame_rec.gd)
var quiet_ms := 0.0                   # the longest frame while nobody does anything, both games on this machine

func _run() -> void:
	note("start space role=%s version=%s display=%s" % [role, Session.game_version(), DisplayServer.get_name()])
	await until(func(): return main.title != null and main.title.visible, 30.0)
	await qa.wait(1.0)
	if role == "host":
		await _sp_host()
		flag("host_over")
	else:
		await _sp_late()
	_finish()

func _words(name: String) -> String:
	var n = qa.node(name)
	return String(n.text) if n != null else "<%s is not there>" % name

func _tap(name: String) -> bool:
	var b = qa.node(name)
	if not check("'%s' can be pressed" % name, "there, not grey", "<none>" if b == null else "'%s' %s" % [b.text, b.disabled], b != null and not b.disabled):
		return false
	if not Rect2(Vector2.ZERO, Vector2(root.size)).encloses(qa.rect_of(b)):
		await qa.scroll_into_view(b)
	await qa.click(b)
	await qa.wait(0.5)
	return true

func _ship(pid := 0) -> Dictionary:
	var l: Array = main.uni.ships(pid)
	return l[0] if not l.is_empty() else {}

func rec_on() -> void:
	if rec == null:
		rec = FrameRec.new(self, main)
	rec.start()

## Prints the frames since rec_on(). The check is the target itself, or half more than the quiet frame of a slow machine.
func rec_off(what: String) -> void:
	var r: Dictionary = rec.stop(what)
	note(r.line)
	if quiet_ms <= 0.0:
		quiet_ms = r.top
		return
	var most := maxf(TARGET_MS, quiet_ms * 1.5)
	check("no long frame: " + what, "at most %.0f ms (quiet %.0f)" % [most, quiet_ms], "%.0f of %d frames" % [r.top, r.n], r.n > 0 and r.top <= most)

## Nobody does anything, but a worker of each game makes the new planet, as in the first seconds of a launch.
func _busy(who: String) -> void:
	rec_on()
	for i in 2:
		var rd = main.uni.look_ahead(1)
		if rd == null:
			break
		await until(func(): return rd.done(), 20.0)
		rd.take()
	note(rec.stop("quiet town while a planet is made, " + who).line)

func shot(name: String) -> void:
	if rec != null and rec.on:
		rec.pause()
	await super.shot(name)
	if rec != null and rec.on:
		rec.pause(5)

func _until_tick(at: int, sec: float) -> bool:
	return await until(func(): return main.uni.tick >= at, sec)

func _phase(ph: int, sec: float, pid := 0) -> bool:
	return await until(func(): return int(_ship(pid).get("phase", -1)) == ph, sec)

## What the player list says beside this player.
func _place_of(pid: int) -> String:
	if not await open_players():
		return "<no list>"
	await qa.wait(1.2)
	var row = qa.node("Row_%d" % pid)
	var st = row.find_child("Status", true, false) if row != null else null
	if st == null:
		return "<no row>"
	return String(st.text) if st is Label else " ".join(texts_in(st))

func texts_in(n: Node) -> Array:
	var out: Array = []
	for l in n.find_children("*", "Label", true, false):
		out.append(String(l.text))
	return out

func _steady(who: String) -> void:
	var ls = net().ls if net() != null else null
	if ls == null:
		check("%s: both machines in step the whole way" % who, "a game with two players", "no connection", false)
		return
	check("%s: both machines in step the whole way" % who, "no reload, not stopped", "reloads %d, '%s', stopped '%s'" % [int(ls.resyncs), ls.out_of_step, ls.stopped],
		int(ls.resyncs) == 0 and ls.out_of_step == "" and ls.stopped == "")

func _sp_host() -> void:
	var code := await _host_start()
	if code == "":
		return
	var s = main.sim
	var t: Dictionary = Rig.town(s)          # before anybody can join: his friend gets it with his world
	if not check("room for a town", "a spot", str(t.keys()), not t.is_empty()):
		return
	Rig.light(s, false)
	main.set_hand("")
	flag("code", code)
	flag("late_go")
	var first := await wait_flag("late_out", 600.0)      # she was here and left again: now her town can be made
	if first != "":
		var she: int = first.to_int()
		check("my friend has left", "not here", str(main.sim.players[she].present), await until(func(): return not main.sim.players[she].present, 20.0))
		var hers: Dictionary = Rig.town(main.sim, she, 2)
		check("room for her town", "a spot", str(hers.keys()), not hers.is_empty())
		flag("late_town", "0" if hers.is_empty() else str(int(hers.pad.id)))
	var lp := await wait_flag("late_in", 600.0)
	if not check("the friend is in the world", "her number", lp, lp != ""):
		return
	await qa.wait(3.0)
	await clear_ui()
	var pad: Dictionary = t.pad
	var beside: Vector2i = t.spot + Vector2i(9, 5)
	main._enq(Commands.cheat(main.sim.tick, "tp", [beside.x, beside.y], int(lp)))
	main._enq(Commands.cheat(main.sim.tick, "time", ["noon"]))
	var there := await until(func():       # her hero of the running game: joining made new objects
		var h = main.sim.players[int(lp)].hero
		return absi(DefsQ.wrap_dx(int(h.x) / DefsQ.SUB, beside.x)) <= 4 and absi(int(h.y) / DefsQ.SUB - beside.y) <= 4, 20.0)
	var h = main.sim.players[int(lp)].hero
	check("my friend stands beside the pad", str(beside), str(Vector2i(int(h.x) / DefsQ.SUB, int(h.y) / DefsQ.SUB)), there)
	flag("town", "%d" % int(pad.id))
	await wait_flag("late_ready", 120.0)
	var said := await _place_of(int(lp))
	check("the list says my friend is Online", "Online", said, said.contains("Online"))
	await clear_ui()
	rec_on()
	await qa.wait(6.0)
	rec_off("quiet town")
	flag("quiet_done")
	await wait_flag("late_quiet", 60.0)
	await _busy("the host")
	main.select_building(int(pad.id))
	await qa.wait(0.6)
	if not await _tap("FlightLoad"):
		await shot("sp_no_panel")
		return
	await _tap("PackBase")
	await _tap("LoadShip")
	check("the ship is on the pad with my hero", "phase 0, hero", str(_ship()), await _phase(0, 10.0) and _ship().hero)
	await qa.wait(1.0)
	if main.space_ui.load_screen.is_open():
		await qa.tap(KEY_ESCAPE)
	main.select_building(int(pad.id))
	await qa.wait(0.6)
	await _tap("FlightWhere")
	await qa.click(main.space_ui.space_map.screen_pos(main.uni.target()))
	await qa.wait(0.4)
	rec_on()
	await _tap("TravelGo")
	await until(func(): return main.space_ui.picker.is_open(), 12.0)
	await until(func(): return not main.space_ui.picker.looking(), 12.0)
	await qa.wait(2.0)
	note(rec.stop("landing picker opening").line)
	await _tap("Place1")
	await _tap("LandHere")
	main.select_building(int(pad.id))
	await qa.wait(0.6)
	flag("launching")
	var probe = LandProbe.attach(main) if OS.get_environment("LAND_PROBE") == "1" else null
	rec_on()
	if not await _tap("FlightLaunch"):
		return
	if not check("the ship is on its way", "phase 1", str(_ship()), await _phase(1, 10.0)):
		return
	await qa.wait(2.0)
	await shot("sp_launch")
	await until(func(): return main.space_ui.flight.is_open(), 20.0)
	rec_off("launch")
	rec_on()
	await qa.wait(1.0)
	await shot("sp_flight")
	var to: int = main.uni.target()
	var end := int(_ship().end)
	await _until_tick(end - 270, 420.0)
	rec_off("flight there")
	main.autosave()                      # a save on one machine only, with the ship on its way: the hashes must stay the same
	await qa.wait(1.0)
	rec_on()
	if probe != null:
		probe.start(end)
	for at in [-75, 60, 120]:            # no picture near the landing itself: its frames are what is measured
		await _until_tick(end + at, 30.0)
		await shot("sp_down_%s%d" % ["m" if at < 0 else "p", absi(at)])
	check("my hero landed", "planet %d" % to, str(main.uni.where(0)), await until(func(): return main.uni.where(0) == to, 420.0))
	await qa.wait(5.0)
	rec_off("first landing")
	if probe != null:
		await probe.finish_window()
	await shot("sp_landed")
	check("the name top left is this planet's", main.uni.body_name(to), main.hud_survival.planet_label.text, main.hud_survival.planet_label.text == main.uni.body_name(to))
	_steady("host, over there")
	check("I see my new town", "planet %d" % to, str(main.space_ui.here()), main.space_ui.here() == to and main.my_colony() != null)
	await wait_flag("late_saw_there", 120.0)
	# --- and home again
	var sp = qa.world_point(_ship().at + Vector2i(0, -2))
	if sp != null:
		await qa.click(sp, MOUSE_BUTTON_RIGHT)
		await qa.wait(0.6)
	if not await _tap("FlightLoad"):
		await shot("sp_no_ship_card")
		return
	if not main.space_ui.load_screen.plan.hero:
		await _tap("HeroGoes")
	await _tap("LoadShip")
	check("my hero is aboard again", "below 0", str(main.uni.where(0)), await until(func(): return main.uni.where(0) < 0, 10.0))
	await qa.wait(1.0)
	if main.space_ui.load_screen.is_open():
		await qa.tap(KEY_ESCAPE)
		await qa.wait(0.4)
	if not main.space_ui.card.is_open():
		sp = qa.world_point(_ship().at + Vector2i(0, -2))
		if sp != null:
			await qa.click(sp, MOUSE_BUTTON_RIGHT)
			await qa.wait(0.6)
	rec_on()
	if not await _tap("FlightLaunch"):
		await shot("sp_no_launch_back")
		return
	await _phase(1, 10.0)
	flag("flying_home", str(int(_ship().get("end", 0))))
	end = int(_ship().get("end", 0))
	await until(func(): return main.space_ui.flight.is_open(), 20.0)
	rec_off("launch for home")
	rec_on()
	await _until_tick(end - 270, 420.0)
	rec_off("flight home")
	rec_on()
	check("my hero is home", "planet 0", str(main.uni.where(0)), await until(func(): return main.uni.where(0) == 0, 420.0))
	await qa.wait(4.0)
	rec_off("landing at home")
	await shot("sp_home")
	check("I see my town at home", "0", str(main.space_ui.here()), main.space_ui.here() == 0)
	_steady("host, home")
	var she: int = lp.to_int()
	check("I see my friend's ship leave too", "phase 1", "", await _phase(1, 400.0, she))
	flag("host_saw_her")
	await wait_flag("late_done", 90.0)
	_steady("host, at the end")

func _sp_late() -> void:
	var code := await wait_code(600.0)
	if code == "":
		return
	var r := await ui_join(code, 60.0)
	if r == "names":
		r = await names_continue("Lata")
	if not check("the friend plays", "playing", r, await until(func(): return main.playing, 90.0)):
		return
	await qa.wait(3.0)
	var pid := my_pid()
	await leave_game("the friend leaves for a moment")
	flag("late_out", str(pid))
	var my_pad := (await wait_flag("late_town", 120.0)).to_int()
	r = await ui_join(code, 60.0)
	if not check("she is back as the same player", "playing, %d" % pid, "%s, %d" % [r, my_pid()], await until(func(): return main.playing, 90.0) and my_pid() == pid):
		return
	await qa.wait(3.0)
	flag("late_in", str(my_pid()))
	var id := (await wait_flag("town", 200.0)).to_int()
	check("his town came with his world", "a pad with a rocket", "reloads %d" % int(net().ls.resyncs), await until(func():
		var b: Dictionary = main.sim.players[0].colony.building(id)
		return not b.is_empty() and b.has("rk"), 20.0))
	await qa.wait(3.0)
	await clear_ui()
	_steady("friend, beside the pad")
	check("no planet button for me", "hidden", str(main.space_ui.view.button.is_visible_in_tree()), not main.space_ui.view.button.is_visible_in_tree())
	await shot("sp_pad")
	flag("late_ready")
	await wait_flag("quiet_done", 200.0)
	rec_on()
	await qa.wait(6.0)
	rec_off("quiet town, the friend")
	flag("late_quiet")
	await _busy("the friend")
	await wait_flag("launching", 300.0)
	var probe = LandProbe.attach(main) if OS.get_environment("LAND_PROBE") == "1" else null
	rec_on()
	if not check("I see his ship leave", "phase 1", str(_ship()), await _phase(1, 60.0)):
		return
	var t0 := int(_ship().start)
	for at in [30, 75, 120]:
		await until(func(): return main.uni.tick - t0 >= at, 8.0)
		await shot("sp_launch_%d" % at)
	rec_off("his launch, seen by the friend")
	check("my hero and my view stay at home", "0 and 0", "%d and %d" % [main.uni.where(my_pid()), main.space_ui.here()], main.uni.where(my_pid()) == 0 and main.space_ui.here() == 0)
	check("no flight screen for me", "closed", str(main.space_ui.flight.is_open()), not main.space_ui.flight.is_open())
	var said := await _place_of(0)
	check("the list says he is on a ship", "On a ship", said, said.contains("On a ship"))
	await shot("sp_list_ship")
	await clear_ui()
	var to: int = main.uni.target()
	var landing := int(_ship().end)
	await _until_tick(landing - 270, 420.0)
	rec_on()
	if probe != null:
		probe.start(landing)
	if not check("he landed", "planet %d" % to, str(main.uni.where(0)), await until(func(): return main.uni.where(0) == to, 420.0)):
		return
	await qa.wait(5.0)
	rec_off("his first landing, seen by the friend")
	if probe != null:
		await probe.finish_window()
	said = await _place_of(0)
	check("the list names his planet", "On " + main.uni.body_name(to), said, said.contains("On " + main.uni.body_name(to)))
	await shot("sp_list_planet")
	await clear_ui()
	_steady("friend, he is there")
	flag("late_saw_there")
	var end := (await wait_flag("flying_home", 300.0)).to_int()
	if end <= 0:
		return
	await _until_tick(end - 270, 420.0)
	rec_on()
	for at in [-90, -50, 40, 120]:       # no picture near the landing itself: its frames are measured
		await until(func(): return main.uni.tick - end >= at, 420.0)
		await shot("sp_land_%s%d" % ["m" if at < 0 else "p", absi(at)])
	check("he is home", "0", str(main.uni.where(0)), await until(func(): return main.uni.where(0) == 0, 20.0))
	await qa.wait(1.5)
	rec_off("his landing at home, seen by the friend")
	said = await _place_of(0)
	check("the list says Online again", "Online", said, said.contains("Online"))
	_steady("friend, he is home")
	await clear_ui()
	await _her_ship(pid, my_pad)
	flag("late_done")

## The friend's own flight: settlers and goods out of HER town, never the host's.
func _her_ship(pid: int, pad: int) -> void:
	var mine = main.sim.players[pid].colony
	var ls = main.space_ui.load_screen
	main.select_building(pad)
	await qa.wait(0.6)
	if not await _tap("FlightLoad"):
		await shot("sp_her_no_panel")
		return
	var logs: int = ls.Manifest.free_goods(mine, DefsQ.Res.LOGS)
	check("the window shows my own logs", str(logs), str(ls._have(DefsQ.Res.LOGS, ls.aboard())), absi(ls._have(DefsQ.Res.LOGS, ls.aboard()) - logs) <= 5)
	await _tap("PackBase")
	await shot("sp_her_load")
	var want: Dictionary = ls.plan.duplicate(true)
	var had: int = mine.agents.size()
	var his: int = main.sim.players[0].colony.agents.size()
	await _tap("LoadShip")
	await _phase(0, 10.0, pid)
	var ship := _ship(pid)
	check("4 settlers of mine are aboard, with my hero", "4 and my hero", str(ship), int(want.people) == 4 and int(ship.get("people", 0)) == 4 and bool(ship.get("hero", false)))
	check("they left my town, not his", "%d and %d" % [had - 4, his], "%d and %d" % [mine.agents.size(), main.sim.players[0].colony.agents.size()],
		mine.agents.size() == had - 4 and main.sim.players[0].colony.agents.size() >= his)
	await qa.wait(1.0)
	if ls.is_open():
		await qa.tap(KEY_ESCAPE)
	main.select_building(pad)
	await qa.wait(0.6)
	await _tap("FlightWhere")
	await qa.click(main.space_ui.space_map.screen_pos(main.uni.target()))
	await qa.wait(0.4)
	await _tap("TravelGo")
	await until(func(): return main.space_ui.picker.is_open(), 12.0)
	await until(func(): return not main.space_ui.picker.looking(), 12.0)
	await qa.wait(1.0)
	await shot("sp_her_picker")
	await _tap("Place1")
	await _tap("LandHere")
	main.select_building(pad)
	await qa.wait(0.6)
	await _tap("FlightLaunch")
	check("my ship is on its way", "phase 1", str(_ship(pid)), await _phase(1, 10.0, pid))
	check("my own flight screen opens", "open", "", await until(func(): return main.space_ui.flight.is_open(), 30.0))
	await shot("sp_her_flight")
	await wait_flag("host_saw_her", 60.0)
	_steady("friend, on my own ship")
