extends "res://tools/qa/mpmenu_qa.gd"
## Lane server-prep: two things of the friends server nobody had looked at, with real clicks, at 3 window sizes:
##  1. the Allow / Deny card the server's admin gets when a friend asks to pause the world (Deny: nothing changes;
##     Allow: paused for everyone);
##  2. Select World -> Play on a world that runs as a server: the line that says so and "Join the Server", which joins.
## The server is a REAL second process; the friend is an in-process guest Session with its own key.
## Prints mpmenu_qa's MPMENU PASS / FAIL lines, "SERVERUI SUMMARY pass=N fail=M" and "SERVERUI GATE OK" when fail=0.

const Commands = preload("res://sim/commands.gd")

func _run() -> void:
	await qa.frames(30)
	await qa.set_window(SIZES[0])
	Session.save_name("Owen")
	await _step_ask()
	await _settle()
	await _step_join_the_server()
	await _settle()
	_cleanup()
	check("no script errors", _errs.count == 0, "errors %d" % _errs.count)
	print("SERVERUI SUMMARY pass=%d fail=%d" % [passes, fails])
	if fails == 0:
		print("SERVERUI GATE OK")
	quit(0 if fails == 0 else 1)

func _card() -> Control:
	var w = main.get_node_or_null("WorldRequests")
	return w.panel if w != null and w.panel.is_visible_in_tree() else null

## The friend asks; the admin's card with that row (null = it never came).
func _ask_pause(tag: String) -> Control:
	_guest.ls.local_command(Commands.set_paused(_guest.ls.sim.tick, true))
	var ok: bool = await qa.until(func(): return _card() != null and qa.button("Allow", _card()) != null, 20.0)
	check("%s: the admin gets a card with Allow and Deny" % tag, ok and qa.button("Deny", _card()) != null)
	return _card() if ok else null

func _step_ask() -> void:
	_world = String(main.world_store.create_world("Harbor", 4242, Defs.Difficulty.CHILL, PLANET).get("id", ""))
	await _mp_page()
	main.title.refresh_hosts()
	await qa.frames(4)
	if not await _select(_world):
		return
	var sb = qa.node("RunAsServer")
	if not check("Host as a server shows", sb != null):
		return
	await qa.click(sb)
	await _names("Owen")
	if not check("in as the server's admin", await _wait_playing(60.0) and main.menu_role() == "admin", main.menu_role()):
		return
	var port := int(WorldLock.holder(main.world_store.world_dir(_world)).get("port", 0))
	var mp = JSON.parse_string(FileAccess.get_file_as_string(main.world_store.world_dir(_world).path_join("mp.json")))
	_guest = Session.new()
	_guest.log_lines = false
	_guest.key_override = "qa-serverui-guest-0123456789abcdef"
	_guest.need_names.connect(func(): _guest.send_names("Sam", "Sams"))   # (the title's names page)
	root.add_child(_guest)
	_guest.start_join("ws://127.0.0.1:%d" % port, String(mp.code) if mp is Dictionary else "", "Sam")
	var ok: bool = await qa.until(func(): return _guest.ls.sim != null and _guest_pid(main.net) > 0, 40.0)
	if not check("a friend is in the server's world", ok, "colony %d" % _guest_pid(main.net)):
		return
	var card := await _ask_pause("first ask")
	if card == null:
		return
	var says := ""
	for l in card.find_children("*", "Label", true, false):
		if (l as Label).is_visible_in_tree():
			says += (l as Label).text
	check("the card says who asks for what", says == "Sam asks to pause the world", "'%s'" % says)
	for sz in SIZES:
		await qa.set_window(sz)
		await qa.frames(8)
		_clip("ask card %dx%d" % [sz.x, sz.y], card)
		var r: Rect2 = card.get_global_rect()
		check("ask card %dx%d: inside the window" % [sz.x, sz.y], root.get_visible_rect().encloses(r), str(r))
		await qa.shot("ask_card_%dx%d" % [sz.x, sz.y])
	await qa.set_window(SIZES[0])
	await qa.frames(8)
	await qa.click(qa.button("Deny", _card()))
	ok = await qa.until(func(): return _card() == null, 5.0)
	check("Deny: the card goes", ok)
	await qa.wait(3.0)
	check("Deny: nobody is paused", not main.sim.paused and not _guest.ls.sim.paused)
	if await _ask_pause("second ask") == null:
		return
	await qa.click(qa.button("Allow", _card()))
	ok = await qa.until(func(): return main.sim.paused and _guest.ls.sim.paused, 10.0)
	check("Allow: paused for the admin and the friend", ok, "admin %s friend %s" % [main.sim.paused, _guest.ls.sim.paused])
	ok = await qa.until(func(): return _card() == null, 5.0)
	check("Allow: the card goes", ok)
	await qa.shot("allowed_1280x720")
	_guest.close()

func _step_join_the_server() -> void:
	var q: Button = await _pause()
	check("pause: 'Leave (server keeps running)'", q != null and q.text == "Leave (server keeps running)")
	if q != null:
		await qa.click(q)
	var ok: bool = await qa.until(func(): return main.title.visible and not main.playing, 10.0)
	if not check("left; the server runs on", ok and _held()):
		return
	await _home()
	var sp: Button = qa.button("Singleplayer", main.title)
	if not check("the title's Singleplayer button", sp != null):
		return
	await qa.click(sp)
	await qa.frames(6)
	var row = qa.node("World_" + _world)
	if not check("Select World: the world's row", row != null, main.title.current_page()):
		return
	check("no Join the Server before Play", qa.button("Join the Server", main.title) == null)
	await qa.click(row)
	await qa.frames(2)
	await qa.click(qa.button("Play Selected World", main.title))
	await qa.frames(6)
	check("Play on it does not open a second copy", not main.playing)
	var says := String(main.title._busy_label.text) if main.title._busy_label.is_visible_in_tree() else ""
	check("it says the world runs as a server", says.begins_with("This world is running as a server"), "'%s'" % says)
	if not check("'Join the Server' shows", qa.button("Join the Server", main.title) != null):
		return
	await _three("join_the_server")
	await qa.frames(6)
	await qa.click(qa.button("Join the Server", main.title))
	await _names("Owen")
	ok = await _wait_playing(60.0)
	check("Join the Server: in the world as its admin", ok and main.menu_role() == "admin", main.menu_role())
	if not ok:
		return
	await qa.shot("joined_1280x720")
	await _pause()
	var sl = qa.node("StopLeaveButton")
	if check("'Stop server & Leave' shows", sl != null):
		await qa.click(sl)
		await qa.frames(4)
		if main.mp_confirm != null and main.mp_confirm.is_open():
			await qa.click(main.mp_confirm.yes_btn)
		check("the server stops and lets the world go", await qa.until(func(): return not _held(), 20.0))
