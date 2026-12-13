extends SceneTree
## Lane v021-sleepvote: the multiplayer night-skip vote through the real game. Cloud: bash tools/qa/cloud_sleepvote.sh.
## Normal hosting: host (Owen) + client (Mia) + joiner (Kai). Server mode: a headless server + sadmin (colony 0, the
## server's own key) + smia. The games share flags in --bus and wait for each other. The presses are the REAL Sleep
## button, the Z key and the Wake button; setup only (sandbox + a shelter by each hero, night) goes through commands.
##   1 Mia clicks Sleep          -> both see "Sleeping 1/2", Owen's Tab list shows a moon by Mia
##   2 Owen presses Z            -> 2/2: the fast night, the screen dims for both
##   3 Mia clicks Wake           -> cancelled for both, the count (1/2) shows again
##   4 Mia clicks Sleep again    -> asleep; Kai joins mid-skip -> cancelled, "Sleeping 2/3"; Kai leaves -> asleep again
##   5 dawn                      -> the marks clear, "Good morning."
##   6 night again, Owen presses Z, walks away -> his mark drops ("left the shelter.") for both
## Server: the server is not counted (1/2 with two players online), both press, dawn.

const Qa = preload("res://tools/qa/qa_lib.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const SleepVote = preload("res://sim/sleep_vote.gd")
const SIZE := Vector2i(1280, 720)

var main
var qa: Qa
var role := ""
var bus := ""
var failed := false
var _keep := false       # host / sadmin: hold the night still while a step runs (the fast night burns 900 ticks/s)

func _initialize() -> void:
	var out := "shots"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--role="):
			role = a.substr(7)
		elif a.begins_with("--bus="):
			bus = a.substr(6)
	qa = Qa.new(self, ProjectSettings.globalize_path("res://").path_join(out))
	load("res://sim/sim.gd").citizens_new_worlds = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa.main = main
	Engine.max_fps = 15
	_run.call_deferred()

func _run() -> void:
	await qa.wait(1.0)
	if role in ["host", "client"]:
		if await _join_two():
			await _normal()
		_write(role + "_done", "1")
		await _wait_flag("client_done" if role == "host" else "host_done", 120.0)
	elif role == "joiner":
		await _joiner()
	elif role in ["sadmin", "smia"]:
		if await _join_two():
			await _server()
		_write(role + "_done", "1")
		await _wait_flag("smia_done" if role == "sadmin" else "sadmin_done", 120.0)
	else:
		_check("role", false, "unknown role")
	print("SLEEPVOTE DONE " + role)
	quit(1 if failed else 0)

# --- flags, shots, checks -------------------------------------------------------------------------------------

func _write(tag: String, value: String) -> void:
	var f := FileAccess.open(bus.path_join(tag), FileAccess.WRITE)
	if f == null:
		_check(tag, false, "could not write flag")
		return
	f.store_string(value)
	f.close()

func _has_flag(tag: String) -> bool:
	return FileAccess.file_exists(bus.path_join(tag))

func _wait_flag(tag: String, sec: float) -> bool:
	if failed:
		return false
	var ok := await qa.until(func(): return _has_flag(tag), sec)
	_check("wait_" + tag, ok, "timed out waiting for " + tag)
	return ok

## Both sides of a step: say I am done with `step`, wait for the other one.
func _sync(step: String) -> bool:
	_write(role + "_" + step, "1")
	var other := {"host": "client", "client": "host", "sadmin": "smia", "smia": "sadmin"}
	return await _wait_flag(String(other.get(role, "")) + "_" + step, 120.0)

func _shot(name: String) -> void:
	await qa.frames(3)
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	var path := qa.out.path_join("sleepvote_%s_%s.png" % [name, role])
	_check("png_" + name, img != null and img.get_size() == SIZE and img.save_png(path) == OK, "expected 1280x720 " + path)

func _check(tag: String, ok: bool, why: String) -> void:
	if ok:
		print("SLEEPVOTE PASS %s_%s" % [role, tag])
	else:
		failed = true
		print("SLEEPVOTE FAIL %s_%s: %s" % [role, tag, why])

func _state() -> String:
	var s = main.sim
	return "card='%s' dark=%s sleeping=%s ready=%s counts=%s t=%d note='%s'" % [main.sleep.mp_text, main.sleep.mp_dark,
		s.sleeping, str(s.sleep_ready.keys()), str(SleepVote.counts(s)), s.day_time, s.sleep_note]

func _click(text: String) -> bool:
	var button := qa.button(text)
	if button == null:
		return false
	await qa.click(button)
	return true

## v0.2.1: the multiplayer page's buttons keep their old node names while their texts changed ("Join", "+ New world").
func _click_name(nm: String) -> bool:
	var button := qa.node(nm) as Button
	if button == null:
		return false
	await qa.click(button)
	return true

# --- joining ----------------------------------------------------------------------------------------------------

## + New world (NewWorldtoHost, host) or Join (JoinaFriend, everyone else), the names page if asked, then the game.
func _connect_world(pname: String) -> bool:
	if not await _click("Multiplayer"):
		return false
	if role == "host":
		if not await _click_name("NewWorldtoHost"):
			return false
		var world := qa.node("WorldName") as LineEdit
		if world == null:
			return false
		await qa.fill(world, "Night Hollow")
		if not await _click("Create New World"):
			return false
	else:
		var code := bus.path_join("code")
		if not await qa.until(func(): return FileAccess.file_exists(code) and FileAccess.get_file_as_string(code) != "", 180.0):
			return false
		var invite := qa.node("InviteCode") as LineEdit
		if invite == null:
			return false
		await qa.fill(invite, FileAccess.get_file_as_string(code).strip_edges())
		if not await _click_name("JoinaFriend"):
			return false
	if not await qa.until(func(): return main.title.current_page() == "names" or main.playing, 90.0):
		return false
	if not main.playing:
		await qa.frames(2)
		await qa.fill(qa.node("Username") as LineEdit, pname)
		if not await _click("Continue"):
			return false
	if not await qa.until(func(): return main.playing and main.net != null and main.net.role == ("host" if role == "host" else "client"), 120.0):
		return false
	if role == "host":
		_write("code", main.net.code)
	return true

func _join_two() -> bool:
	var names := {"host": "Owen", "client": "Mia", "sadmin": "Owner", "smia": "Mia"}
	var ok := await _connect_world(String(names.get(role, "Player")))
	if ok:
		ok = await qa.until(func(): return main.net != null and SleepVote.counts(main.sim)[1] == 2 \
		and main.hud.tab_list.session == main.net and not main.has_node("Prewarm"), 120.0)
	_check("join_world", ok, "no two-player game: page %s %s" % [main.title.current_page(), _state() if main.playing else ""])
	if ok:
		await qa.wait(1.0)
		if main.hud_survival.help.is_visible_in_tree():
			await qa.tap(KEY_ESCAPE)
		await qa.esc_clear()
	return ok

# --- setup (commands; never the vote itself) --------------------------------------------------------------------

func _me() -> int:
	return int(main.me)

func _other() -> int:
	var s = main.sim
	for p in s.players.size():
		if p != _me() and s.players[p].present:
			return p
	return -1

func _cheat(name: String, args: Array, pid := 0) -> void:
	main._enq(Commands.cheat(main.sim.tick, name, args, pid))

## The admin's night keeper: while _keep, set the clock back to early night (a cheat never touches the vote).
func _keeper() -> void:
	while _keep and not failed:
		if main.sim.is_night() and main.sim.day_time > Defs.NIGHT_START + 2400:
			_cheat("time", ["night"])
		await qa.wait(0.3)

## Sandbox (instant build) for both colonies and night: run by the admin (host / sadmin).
func _admin_setup() -> void:
	_cheat("sandbox", ["on"], _me())
	_cheat("sandbox", ["on"], _other())
	_cheat("time", ["night"])
	_keep = true
	_keeper()

## A shelter whose middle is within SHELTER_WARM_RADIUS of my hero, placed with the real place command.
func _place_shelter() -> bool:
	var s = main.sim
	var me := _me()
	var h: Vector2i = s.hero_tile_for(me)
	var size: Vector2i = Defs.bdef("shelter")["size"]
	for dy in range(-size.y - 2, 3):
		for dx in range(-size.x - 2, 3):
			var x := posmod(h.x + dx, Defs.WORLD_W)
			var y := h.y + dy
			var c := Vector2i(posmod(x + size.x / 2, Defs.WORLD_W), y + size.y / 2)
			if Defs.tile_dist(h, c) > Defs.SHELTER_WARM_RADIUS:
				continue
			if s.placement_error_for("shelter", x, y, me) == "":
				main._enq(Commands.place(s.tick, "shelter", x, y))
				return true
	return false

func _setup() -> bool:
	if role in ["host", "sadmin"]:
		_admin_setup()
	var s = main.sim
	var ok := await qa.until(func(): return s.player(_me()).colony.sandbox and s.is_night(), 30.0)
	_check("setup_sandbox_night", ok, _state())
	if not ok:
		return false
	ok = await _place_shelter()
	_check("shelter_spot", ok, "no shelter spot by the hero at %s" % [s.hero_tile_for(_me())])
	if ok:
		ok = await qa.until(func(): return SleepVote.can_sleep(main.sim, _me()), 20.0)
	_check("can_sleep", ok, "not by a done shelter at night: " + _state())
	await qa.esc_clear()
	if not ok:
		return false
	return await _sync("setup")

func _card_is(text: String, sec := 15.0) -> bool:
	return await qa.until(func(): return main.sleep.mp_text == text, sec)

# --- normal hosting ---------------------------------------------------------------------------------------------

func _normal() -> void:
	if not await _setup():
		return
	var s = main.sim
	# 1 Mia clicks the real Sleep button.
	if role == "client":
		var shown := await qa.until(func(): return qa.button("Sleep (Z)") != null, 10.0)
		_check("sleep_button_shown", shown, _state())
		if shown:
			await _click("Sleep (Z)")
	var ok := await _card_is("Sleeping 1/2")
	_check("count_1of2", ok and s.sleep_ready.has(_other() if role == "host" else _me()) and not s.sleeping, _state())
	if role == "client":
		_check("wake_offer", qa.button("Wake (Z)") != null, "expected Wake (Z) on my card")
	await _shot("1of2")
	if role == "host":
		_tab(true)
		await qa.wait(0.65)
		var moons: Array = main.hud.tab_list.find_children("Moon", "", true, false)
		_check("tab_moon", main.hud.tab_list.is_visible_in_tree() and moons.size() == 1, "moons %d" % moons.size())
		await _shot("tab")
		_tab(false)
		await qa.frames(2)
	if not await _sync("s1"):
		return
	# 2 Owen presses Z: everyone has pressed -> the fast night and the dim.
	if role == "host":
		await qa.tap(KEY_Z)
	ok = await qa.until(func(): return main.sleep.mp_dark and s.sleeping, 15.0)
	_check("asleep_2of2", ok and main.sleep.mp_text.begins_with("Sleeping 2/2") and s.turn_steps() == SleepVote.TURN_STEPS, _state())
	await qa.wait(1.6)
	_check("dimmed", main.sleep.world_hidden(), "the screen did not go dark: " + _state())
	await _shot("dim")
	if not await _sync("s2"):
		return
	# 3 Mia clicks Wake: cancelled for both, the count shows again.
	if role == "client":
		var wake := qa.node("WakeButton") as Button
		_check("wake_button", wake != null, "no Wake button while asleep")
		if wake != null:
			await qa.click(wake)
	ok = await qa.until(func(): return not s.sleeping and not main.sleep.mp_dark, 15.0)
	if ok:
		ok = await _card_is("Sleeping 1/2")
	_check("wake_cancels", ok and s.sleep_ready.has(0) and String(s.sleep_note).contains("got up"), _state())
	await qa.wait(1.2)
	if role == "client":
		await _shot("woke")
	if not await _sync("s3"):
		return
	# 4 Mia sleeps again; Kai joins mid-skip.
	if role == "client":
		var again := await qa.until(func(): return qa.button("Sleep (Z)") != null, 10.0)
		_check("sleep_again_shown", again, _state())
		if again:
			await _click("Sleep (Z)")
	ok = await qa.until(func(): return s.sleeping and main.sleep.mp_dark, 15.0)
	_check("asleep_again", ok, _state())
	if role == "host":
		_write("join_now", "1")
	ok = await qa.until(func(): return SleepVote.counts(main.sim)[1] == 3, 150.0)
	_check("joiner_online", ok, _state())
	s = main.sim   # (a join reloads the world on every machine)
	if ok:
		ok = await _card_is("Sleeping 2/3", 20.0)
	_check("join_cancels", ok and not main.sim.sleeping and String(main.sim.sleep_note) == "Someone joined.", _state())
	await qa.wait(1.2)
	await _shot("2of3")
	# Kai leaves: everyone online has pressed again -> asleep, then dawn.
	ok = await qa.until(func(): return SleepVote.counts(main.sim)[1] == 2, 120.0)
	_check("joiner_left", ok, _state())
	if ok:
		ok = await qa.until(func(): return main.sim.sleeping, 15.0)
	_check("asleep_after_leave", ok, _state())
	_keep = false
	# 5 dawn.
	ok = await qa.until(func(): return not main.sim.is_night() and not main.sim.sleeping, 40.0)
	_check("dawn", ok and main.sim.sleep_ready.is_empty() and String(main.sim.sleep_note) == "Good morning.", _state())
	await qa.wait(1.6)
	_check("dawn_light", not main.sleep.world_hidden() and main.sleep.mp_text == "", _state())
	await _shot("dawn")
	if not await _sync("s5"):
		return
	# 6 night again; Owen presses Z, then walks away from the shelter.
	if role == "host":
		_cheat("time", ["night"])
	ok = await qa.until(func(): return main.sim.is_night(), 15.0)
	_check("night_again", ok, _state())
	if role == "host":
		await qa.until(func(): return main.sleep._mp_can, 10.0)
		await qa.tap(KEY_Z)
	ok = await _card_is("Sleeping 1/2")
	_check("count_again", ok and main.sim.sleep_ready.has(0), _state())
	if not await _sync("s6"):
		return
	if role == "host":
		for k in [KEY_D, KEY_S, KEY_A, KEY_W, KEY_D, KEY_S]:
			if main.sim.sleep_ready.is_empty():
				break
			await qa.hold_key(k, 1.5)
			await qa.wait(0.5)
	ok = await qa.until(func(): return main.sim.sleep_ready.is_empty(), 20.0)
	# The note only says why a sleeping world woke; a pending press that walks off just drops (count gone, below).
	_check("left_shelter_cancels", ok and not SleepVote.near_shelter(main.sim, 0) and not main.sim.sleeping, _state())
	await qa.wait(1.0)
	_check("count_gone", not main.sleep.mp_text.begins_with("Sleeping"), _state())
	if role == "client":
		await _shot("left")

## Flush each event so the tap covers both edges without waiting for a slow render frame.
func _tab(down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = KEY_TAB
	e.keycode = KEY_TAB
	e.pressed = down
	Input.parse_input_event(e)
	Input.flush_buffered_events()

# --- the joiner ----------------------------------------------------------------------------------------------------

func _joiner() -> void:
	if not await _wait_flag("join_now", 400.0):
		return
	var ok := await _connect_world("Kai")
	if ok:
		ok = await qa.until(func(): return main.net != null and SleepVote.counts(main.sim)[1] == 3 \
		and not main.has_node("Prewarm"), 120.0)
	_check("join_world", ok, "page " + main.title.current_page())
	if not ok:
		return
	ok = await _card_is("Sleeping 2/3", 20.0)
	_check("sees_2of3", ok and not main.sim.sleeping and main.sim.sleep_ready.size() == 2, _state())
	await qa.esc_clear()
	await qa.wait(1.0)
	await _shot("2of3")

# --- server mode ----------------------------------------------------------------------------------------------------

func _server() -> void:
	var s = main.sim
	_check("server_not_counted", SleepVote.counts(s)[1] == 2 and not s.sleep_ready.has(-1), _state())
	if not await _setup():
		return
	if role == "sadmin":
		await qa.until(func(): return main.sleep._mp_can, 10.0)
		await qa.tap(KEY_Z)
	var ok := await _card_is("Sleeping 1/2")
	_check("server_count_1of2", ok, _state())
	await _shot("server_1of2")
	if not await _sync("s1"):
		return
	if role == "smia":
		var shown := await qa.until(func(): return qa.button("Sleep (Z)") != null, 10.0)
		_check("sleep_button_shown", shown, _state())
		if shown:
			await _click("Sleep (Z)")
	ok = await qa.until(func(): return main.sim.sleeping and main.sleep.mp_dark, 15.0)
	_check("server_asleep_2of2", ok and main.sleep.mp_text.begins_with("Sleeping 2/2"), _state())
	_keep = false
	ok = await qa.until(func(): return not main.sim.is_night() and not main.sim.sleeping, 40.0)
	_check("server_dawn", ok and main.sim.sleep_ready.is_empty() and String(main.sim.sleep_note) == "Good morning.", _state())
	await qa.wait(1.6)
	await _shot("server_dawn")
