extends SceneTree
## Tab through the real input path. Cloud: bash tools/qa/cloud_mptab.sh runs a host, client and single player.
## The two games share an invite code and wait for each other's shots. The launcher totals all three logs.

const Qa = preload("res://tools/qa/qa_lib.gd")
const SIZE := Vector2i(1280, 720)

var main
var qa: Qa
var role := ""
var bus := ""
var failed := false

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
	if role == "solo":
		await _solo()
	elif role in ["host", "client"]:
		var joined := await _connect_world()
		_check("join_world", joined, "could not reach a two-player game from " + main.title.current_page())
		if joined:
			await _multiplayer()
		_write(role + "_done", "1")
		var other := "client_done" if role == "host" else "host_done"
		if not failed and not await qa.until(func(): return FileAccess.file_exists(bus.path_join(other)), 90.0):
			_check("peer_finished", false, "timed out waiting for " + other)
	else:
		_check("role", false, "unknown role")
	print("MPTAB DONE " + role)
	quit(1 if failed else 0)

func _write(tag: String, value: String) -> void:
	var f := FileAccess.open(bus.path_join(tag), FileAccess.WRITE)
	if f == null:
		_check(tag, false, "could not write flag")
		return
	f.store_string(value)
	f.close()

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

## + New world (NewWorldtoHost) and Join (JoinaFriend), with separate player keys (--profile).
func _connect_world() -> bool:
	if not await _click("Multiplayer"):
		return false
	if role == "host":
		if not await _click_name("NewWorldtoHost"):
			return false
		var world := qa.node("WorldName") as LineEdit
		if world == null:
			return false
		await qa.fill(world, "Maple Hollow")
		if not await _click("Create New World"):
			return false
	else:
		var code := bus.path_join("code")
		if not await qa.until(func(): return FileAccess.file_exists(code) and FileAccess.get_file_as_string(code) != "", 120.0):
			return false
		var invite := qa.node("InviteCode") as LineEdit
		if invite == null:
			return false
		await qa.fill(invite, FileAccess.get_file_as_string(code))
		if not await _click_name("JoinaFriend"):
			return false
	if not await qa.until(func(): return main.title.current_page() == "names" or main.playing, 60.0):
		return false
	if not main.playing:
		await qa.frames(2)
		await qa.fill(qa.node("Username") as LineEdit, "Owen" if role == "host" else "Mia")
		if not await _click("Continue"):
			return false
	if not await qa.until(func(): return main.playing and main.net != null and main.net.role == role, 90.0):
		return false
	if role == "host":
		_write("code", main.net.code)
	return await qa.until(func(): return main.net != null and main.net.ls.roster.size() == 2 \
		and main.hud.tab_list.session == main.net and not main.has_node("Prewarm"), 120.0)

## Flush each event so the tap covers both edges without waiting for a slow render frame.
func _tab(down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = KEY_TAB
	e.keycode = KEY_TAB
	e.pressed = down
	Input.parse_input_event(e)
	Input.flush_buffered_events()

func _multiplayer() -> void:
	await qa.wait(1.0)
	if main.hud_survival.help.is_visible_in_tree():
		await qa.tap(KEY_ESCAPE)
	await qa.esc_clear()
	var tl = main.hud.tab_list
	var people: int = main.menus.slot_of("people")
	if role == "client":
		_tab(true)
		var visible_on_press: bool = tl.is_visible_in_tree()
		var opened: bool = main.menus.open_slot() == people
		_tab(false)
		await qa.frames(2)
		_check("press_shows_list", visible_on_press, "hidden on press")
		_check("tap_keeps_people_closed", not opened and main.menus.open_slot() != people, "People opened")
		_check("tap_release", not tl.visible, "list stayed up")
	_tab(true)
	await qa.wait(0.65)
	if role == "client":
		var pattern := RegEx.create_from_string("^your ping [0-9]+ ms$")
		var measured := await qa.until(func(): return pattern.search(tl.ping_label.text) != null, 15.0)
		_check("ping", measured and tl.ping_label.is_visible_in_tree(), tl.ping_label.text)
	else:
		_check("header", tl.ping_label.is_visible_in_tree() and tl.ping_label.text == "you are the host", tl.ping_label.text)
	_check("hold", tl.is_visible_in_tree() and main.menus.open_slot() != people, "expected list alone")
	await _shot()
	_tab(false)
	await qa.frames(2)
	_check("release", not tl.visible and main.menus.open_slot() != people, "list or People open")

func _solo() -> void:
	# The boot world registers the citizens version of People on the first CitUi sync.
	if not await qa.until(func(): return main.playing and main.cit_ui.is_on(), 15.0):
		_check("world", false, "single-player citizens world did not open")
		return
	await qa.esc_clear()
	_tab(true)
	await qa.frames(2)
	_check("people", main.net == null and main.cit_ui.people.root.is_visible_in_tree() \
		and not main.hud.tab_list.visible, "expected People alone on press")
	_tab(false)
	await _shot()

func _shot() -> void:
	await qa.frames(3)
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	var path := qa.out.path_join("mptab_%s.png" % role)
	_check("png", img != null and img.get_size() == SIZE and img.save_png(path) == OK, "expected 1280x720 " + path)

func _check(tag: String, ok: bool, why: String) -> void:
	if ok:
		print("MPTAB PASS %s_%s" % [role, tag])
	else:
		failed = true
		print("MPTAB FAIL %s_%s: %s" % [role, tag, why])
