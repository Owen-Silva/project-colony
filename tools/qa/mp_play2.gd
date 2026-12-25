extends "res://tools/qa/mp_real.gd"
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Letters = preload("res://sim/letters.gd")
## Lane play-1216: a 2-player real-input session (tools/qa/cloud_mp_play2.sh). Reuses mp_real.gd's real-UI helpers
## (title > Multiplayer > + New world > names > hosting; Join with a code) and adds what a friend's first evening hits:
##   host : hosts a Chill world, plays alone for --late=S seconds, then lets the late joiner in (flag late_go, the
##          shell starts the "late" game). Once she is in: the Players roster, then a letter to her written through the
##          REAL Letters button > mailbox > Write > To > body > Send (foot), then the build picker's Outpost and Dock
##          tiles (what a new player sees about them).
##   late : joins the running world with the code; checks she is playing with her own colony, the Letters button is on
##          her HUD, and the host's letter reaches her mailbox (opened with a real click), or notes where it still is.
## Prints the same MPQA CHECK / NOTE / SHOT lines as mp_real.gd.

var late_s := 240.0

func _run() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--late="):
			late_s = a.substr(7).to_float()
	note("start play2 role=%s pid=%d profile=%d version=%s display=%s" % [role, OS.get_process_id(), Session.profile(),
		Session.game_version(), DisplayServer.get_name()])
	flag("pid_" + role, str(OS.get_process_id()))
	await until(func(): return main.title != null and main.title.visible, 30.0)
	await qa.wait(1.0)
	match role:
		"host": await _p2_host()
		"late": await _p2_late()
	_finish()

func _letters_n() -> int:
	if main.sim == null:
		return -1
	return main.sim.letters.letters.size() if main.sim.letters != null else 0   # null = no letter ever

func _p2_host() -> void:
	var code := await _host_start()
	if code == "":
		return
	flag("code", code)
	note("host playing alone for %d s before the late join" % int(late_s))
	var t0 := Time.get_ticks_msec()
	while (Time.get_ticks_msec() - t0) / 1000.0 < late_s:
		await qa.wait(30.0)
		note("host alone t=%d s tick=%d" % [int((Time.get_ticks_msec() - t0) / 1000.0), int(main.sim.tick)])
	await shot("p2_host_before_late")
	flag("late_go")
	var lp := await wait_flag("late_in", 600.0)
	check("late joiner is in the running world", "late_in flag with her pid", "'%s'" % lp, lp != "")
	if lp == "":
		flag("end", "late joiner never arrived")
		return
	await qa.wait(3.0)
	note("roster after the late join: %s" % roster_names())
	var opened := await open_players()
	await shot("p2_host_players")
	note("Players panel opened=%s texts=%s" % [opened, str(texts_with("Lata")).left(300)])
	await clear_ui()
	await _host_letter(int(lp))
	await _host_deal(int(lp))
	await _host_picker()
	await wait_flag("late_done", 1500.0)
	await _host_deal_end(int(lp))
	await _host_pact(int(lp))
	await shot("p2_host_end")
	flag("end", "done")

func _host_letter(to_pid: int) -> void:
	var lui = main.letters_ui
	check("Letters UI made on the multiplayer attach", "letters_ui present", str(lui != null), lui != null)
	if lui == null:
		return
	var b: Control = lui.button
	check("Letters button on the host HUD", "visible", str(b != null and b.is_visible_in_tree()), b != null and b.is_visible_in_tree())
	if b == null:
		return
	await qa.click(b)
	await qa.frames(4)
	var dk_open: bool = lui.desk.is_open()
	check("a click on Letters opens the Diplomacy desk", "open", str(dk_open), dk_open)
	if not dk_open:
		b.pressed.emit()
		await qa.frames(4)
	await qa.click(lui.desk.tab_letters)     # civs-b2: the mailbox is the desk's Letters tab
	await qa.frames(4)
	check("the desk's Letters tab shows the mailbox", "open", str(lui.mailbox.is_open()), lui.mailbox.is_open())
	await shot("p2_host_mailbox")
	var wb = lui.mailbox.write_btn
	check("mailbox has a usable Write button", "visible + enabled",
		"%s" % ("none" if wb == null else "vis %s dis %s" % [wb.is_visible_in_tree(), wb.disabled]),
		wb != null and wb.is_visible_in_tree() and not wb.disabled)
	if wb == null:
		return
	await qa.click(wb)
	await qa.frames(4)
	var wd = lui.write_dialog
	if not wd.is_open():
		wb.pressed.emit()
		await qa.frames(4)
	check("Write opens the write dialog", "open", str(wd.is_open()), wd.is_open())
	if not wd.is_open():
		return
	var i: int = wd._pids.find(to_pid)
	check("the late joiner is listed in To", "pid %d listed" % to_pid, str(wd._pids), i >= 0)
	if i < 0:
		return
	await qa.click(wd.to_pick)
	await qa.frames(2)
	var pop: PopupMenu = wd.to_pick.get_popup()
	if pop != null and pop.visible:
		pop.hide()
	wd.to_pick.select(i)
	wd.to_pick.item_selected.emit(i)
	await qa.frames(2)
	wd.body.grab_focus()
	await qa.type_text("Welcome! Come say hi.")
	await qa.frames(2)
	note("write dialog: mode %d to %d body '%s' reason '%s' send disabled %s" % [wd.mode, wd.to, wd.body.text,
		wd.reason_label.text, wd.send_btn.disabled])
	await shot("p2_host_write")
	# simp-a 7: the Hosting line keeps off the open window (it covered the "Write a letter" title)
	var n = net()
	var lab = n.get("_label") if n != null else null
	if lab is Control and (lab as Control).is_visible_in_tree():
		var lr: Rect2 = (lab as Control).get_global_rect()
		var pr: Rect2 = wd.panel.get_global_rect()
		# With no free row under a tall dialog the HUD draws the line see-through till it closes (hud.gd, play-fix 2),
		# so its place counts only while it is drawn.
		var seen := (lab as Control).modulate.a > 0.0
		check("the Hosting line is off the write dialog", "not drawn, or no overlap with %s" % pr,
			"%s alpha %.2f" % [lr, (lab as Control).modulate.a], not seen or not lr.intersects(pr))
	var n0 := _letters_n()
	await qa.click(wd.send_btn)
	var t0 := Time.get_ticks_msec()
	var last_note := 0
	# lane fs-fix-ui: Send closes the dialog at once; the road is found in the background (is_routing)
	while (wd.is_open() or wd.is_routing()) and wd.route_error == "" and Time.get_ticks_msec() - t0 < 300000:
		await qa.frames(1)
		if Time.get_ticks_msec() - last_note > 30000:
			last_note = Time.get_ticks_msec()
			note("send: %d s, reason '%s'" % [int((last_note - t0) / 1000.0), wd.reason_label.text])
			await shot("p2_host_finding_road_%d" % int((last_note - t0) / 1000.0))
	note("send took %.1f s (dialog open %s, route_error '%s')" % [(Time.get_ticks_msec() - t0) / 1000.0, wd.is_open(), wd.route_error])
	await qa.wait(2.0)
	var n1 := _letters_n()
	check("Send closes the dialog and a letter exists in the sim", "closed, letters %d -> %d" % [n0, n0 + 1],
		"open %s, letters %d, route_error '%s', reason '%s'" % [wd.is_open(), n1, wd.route_error, wd.reason_label.text],
		not wd.is_open() and n1 == n0 + 1)
	if n1 > n0:
		var l: Dictionary = main.sim.letters.letters[n1 - 1]
		note("host letter: id %s to %s mode %s state %s at %s now %d" % [l.get("id"), l.get("to"), l.get("mode", 0),
			l.get("state"), l.get("at"), int(main.sim.tick)])
		flag("letter_id", str(l.get("id")))
	await clear_ui()

func _host_picker() -> void:
	await qa.tap(KEY_E)
	await qa.frames(6)
	for k in ["outpost", "dock", "barracks"]:
		var t := qa.node("Tile_" + k, null, false) as Control
		if t == null:
			note("build picker: no Tile_%s" % k)
			continue
		var dis := t is BaseButton and (t as BaseButton).disabled
		note("build picker Tile_%s visible %s disabled %s tooltip '%s' texts %s" % [k, t.is_visible_in_tree(), dis,
			t.tooltip_text.replace("\n", " / ").left(200), str(_texts_under(t)).left(200)])
	await shot("p2_host_picker")
	await clear_ui()

func _texts_under(n: Node) -> Array:
	var o: Array = []
	for c in n.find_children("*", "Label", true, false):
		if (c as Label).text != "":
			o.append((c as Label).text)
	return o

func _p2_late() -> void:
	var code := await wait_code(600.0)
	if code == "":
		return
	var r := await ui_join(code, 60.0)
	if r == "names":
		r = await names_continue("Lata")
	var ok := await until(func(): return main.playing, 90.0)
	check("late joiner reaches playing in a running world", "playing", r, ok)
	if not ok:
		await shot("p2_late_not_playing")
		flag("late_done", "not playing")
		return
	await qa.wait(3.0)
	var me := my_pid()
	var col = main.sim.players[me].colony if main.sim != null and me >= 0 and me < main.sim.players.size() else null
	check("late joiner has her own colony", "colony for pid %d" % me, str(col != null), col != null)
	await shot("p2_late_arrived")
	# simp-a 7: the "You are Lata, blue" card and the goal column never cover the left side together
	var gc = main.get_node_or_null("GoalCards")
	var card_up: bool = main.hud.colour_card_up()
	var col_up: bool = gc != null and String(gc.get("shown")) not in ["", "wait"]
	check("goal column hidden while the colour card is up", "not both", "card %s column %s" % [card_up, col_up],
		not (card_up and col_up))
	flag("late_in", str(me))
	var lui = main.letters_ui
	var b: Control = lui.button if lui != null else null
	check("Letters button on the late joiner's HUD", "visible", str(b != null and b.is_visible_in_tree()),
		b != null and b.is_visible_in_tree())
	var lid := await wait_flag("letter_id", 900.0)
	if lid == "":
		note("host never sent a letter")
		flag("late_done", "no letter")
		return
	var t0 := Time.get_ticks_msec()
	var got := false
	# The courier's own arrival tick (sim/letters.gd leg_end): wait for it plus 30 s, capped at 20 real min.
	var eta := -1
	var sent := -1
	for c in main.sim.letters.couriers:
		if str(c.get("letter")) == lid:
			eta = main.sim.letters.leg_end(c)
			sent = int(c.get("t0"))
	note("courier for letter %s: sent tick %d, arrives tick %d (%.1f game min on the road at 1x), now %d" % [
		lid, sent, eta, float(eta - sent) / float(Defs.TICK_RATE) / 60.0, int(main.sim.tick)])
	var last_note := 0
	while Time.get_ticks_msec() - t0 < 1200000:
		if not main.sim.letters.inbox(me).is_empty():
			got = true
			break
		if eta >= 0 and int(main.sim.tick) > eta + 30 * Defs.TICK_RATE:
			break
		if Time.get_ticks_msec() - last_note > 60000:
			last_note = Time.get_ticks_msec()
			note("waiting for the letter: tick %d, eta %d" % [int(main.sim.tick), eta])
		await qa.wait(5.0)
	var where := ""
	for l in main.sim.letters.letters:
		if str(l.get("id")) == lid:
			where = "state %s at %s now %d" % [l.get("state"), l.get("at"), int(main.sim.tick)]
	check("the host's foot letter reaches the late joiner by its courier's arrival tick", "in inbox", "got %s, %s" % [got, where], got)
	if b != null:
		await qa.click(b)
		await qa.frames(6)
		await qa.click(lui.desk.tab_letters)
		await qa.frames(4)
		await shot("p2_late_mailbox")
		note("late mailbox texts: %s" % str(_texts_under(lui.desk.letters_box)).left(400))
		await clear_ui()
	await _late_deal()
	flag("late_done", "ok" if got else "not delivered")
	await _late_pact()
	await _late_neighbour()
	await wait_flag("end", 600.0)

# --- civs-b2: one deal between two real games, all of it on the Diplomacy desk -------------------------------------

const DealsS = preload("res://sim/deals.gd")

func _desk_at(pid: int):
	var lui = main.letters_ui
	if not lui.desk.is_open():
		await qa.click(lui.button)
		await qa.frames(4)
	if lui.desk.tab != "players":
		await qa.click(lui.desk.tab_players)
		await qa.frames(4)
	var row = lui.desk.rows.get(pid)
	if row == null or not row.is_visible_in_tree():
		return null
	await qa.click(row)
	await qa.wait(1.0)
	return lui.desk if lui.desk.is_open() and lui.desk.pid == pid else null

func _d(nm: String, inside: Node = null):
	return (inside if inside != null else main.letters_ui.desk.root).find_child(nm, true, false)

## The card's state line against this game's own sim.
func _deal_same(what: String, id: int) -> void:
	await qa.wait(1.0)
	var c = _d("Deal_%d" % id, main.letters_ui.desk.view.list)
	var want: String = DealsS.state_text(main.sim, main.sim.deals.deal(id), my_pid()) if main.sim.deals != null else "no deals"
	var got: String = String(_d("State", c).text) if c != null else "no card"
	check(what, want, got, got == want)

func _host_deal(to_pid: int) -> void:
	var desk = await _desk_at(to_pid)
	check("the desk shows the late joiner", "her page", str(desk != null), desk != null)
	if desk == null:
		return
	await qa.click(desk.offer_btn)
	await qa.frames(4)
	check("Offer a deal opens the form", "open", str(desk.form.is_open()), desk.form.is_open())
	if not desk.form.is_open():
		return
	var good := 0
	for i in Commands.GIFTABLE.size():
		if Letters.gift_free(main.sim.players[my_pid()].colony, int(Defs.Res[String(Commands.GIFTABLE[i]).to_upper()])) >= 12:
			good = i + 1
			break
	check("the host has something to offer", "a good with 12 free", str(good), good > 0)
	var gp: OptionButton = _d("GivePick")
	gp.select(good)
	gp.item_selected.emit(good)
	await qa.click(_d("WantMap"))
	var send: Button = _d("SendOffer")
	await until(func(): return not send.disabled, 300.0)
	note("offer form: '%s' / '%s' / '%s'" % [_d("Says").text, _d("Trip").text, _d("FormWhy").text])
	await shot("p2_host_offer_form")
	check("Send the offer is on once the road is found", "enabled", str(not send.disabled), not send.disabled)
	await qa.click(send)
	await until(func(): return main.sim.deals != null and not main.sim.deals.deal(1).is_empty(), 10.0)
	var made: bool = main.sim.deals != null and not main.sim.deals.deal(1).is_empty()
	check("the offer is in the sim", "deal 1", str(made), made)
	if made:
		await _deal_same("the host's card says what the sim says (sent)", 1)
		await shot("p2_host_offer_sent")
		flag("deal_id", "1")
	await clear_ui()

func _late_deal() -> void:
	if read_flag("deal_id") == "":
		return
	var there := func(): return main.sim.deals != null and String(main.sim.deals.deal(1).get("state", "")) == "waiting"
	await until(there, 400.0)
	check("the offer reaches the late joiner", "waiting", str(main.sim.deals.deal(1).get("state", "gone")) if main.sim.deals != null else "no deals", there.call())
	note("late toast: '%s'" % main.letters_ui.last_toast)
	var from := int(main.sim.deals.deal(1).parties[0].pid)
	if await _desk_at(from) == null:
		check("the desk shows the host", "his page", "no", false)
		return
	await _deal_same("the late joiner's card says what the sim says (waiting)", 1)
	var acc := func(): return _d("Accept", _d("Deal_1", main.letters_ui.desk.view.list))
	await until(func(): return acc.call() != null and not acc.call().disabled, 300.0)
	await shot("p2_late_offer")
	var on: bool = acc.call() != null and not acc.call().disabled
	check("Accept is on", "enabled", str(on), on)
	if on:
		await qa.click(acc.call())
		var said := func(): return String(main.sim.deals.deal(1).state) in ["agreed", "done"]
		await until(said, 10.0)
		check("a click on Accept agrees the deal", "agreed", String(main.sim.deals.deal(1).state), said.call())
		await _deal_same("the late joiner's card says what the sim says (agreed)", 1)
		await shot("p2_late_agreed")
	await clear_ui()

func _host_deal_end(to_pid: int) -> void:
	if main.sim.deals == null or main.sim.deals.deal(1).is_empty():
		return
	var state := String(main.sim.deals.deal(1).state)
	check("the host's game has the same answer", "agreed or done", state, state in ["agreed", "done"])
	if await _desk_at(to_pid) != null:
		await _deal_same("the host's card says what the sim says (answered)", 1)
		await shot("p2_host_deal")

# --- play-1222: an alliance between two real games, and its break, all on the Diplomacy desk ------------------------

const RelS = preload("res://sim/army/relations.gd")

func _pact_now(other: int) -> int:
	return int(main.sim.relations.pact_of(my_pid(), other))

## The desk's state line for that player, noted and shot.
func _pact_page(other: int, name: String) -> bool:
	if await _desk_at(other) == null:
		check("the desk shows the other player (%s)" % name, "a page", "no", false)
		return false
	var row := []
	for b in main.letters_ui.desk.pact_box.get_children():
		if b is Button:
			row.append("%s%s" % [b.text, " (off)" if b.disabled else ""])
	note("%s: state '%s', buttons %s, note '%s'" % [name, main.letters_ui.desk.head_state.text, row, main.letters_ui.desk.why.text])
	await shot(name)
	return true

func _pact_press(op: String, kind: int) -> bool:
	var b = _d("Pact_%s_%d" % [op, kind], main.letters_ui.desk.pact_box)
	var on: bool = b != null and b.is_visible_in_tree() and not b.disabled
	check("the %s button is on" % op, "enabled", "none" if b == null else str(on), on)
	if on:
		await qa.click(b)
		await qa.frames(6)
	return on

func _host_pact(to_pid: int) -> void:
	const ALLY := RelS.PACT_ALLY
	await _pact_page(to_pid, "p2_host_pact_before")
	if not await _pact_press("offer", ALLY):
		flag("pact_sent", "no")
		return
	await until(func(): return int(main.sim.relations.offer_of(my_pid(), to_pid)) == ALLY, 10.0)
	check("the alliance offer is in the sim", str(ALLY), str(main.sim.relations.offer_of(my_pid(), to_pid)),
		int(main.sim.relations.offer_of(my_pid(), to_pid)) == ALLY)
	await _pact_page(to_pid, "p2_host_pact_offered")
	await clear_ui()
	flag("pact_sent", "yes")
	await wait_flag("pact_answered", 300.0)
	await until(func(): return _pact_now(to_pid) == ALLY, 20.0)
	check("the host's game says allies", str(ALLY), str(_pact_now(to_pid)), _pact_now(to_pid) == ALLY)
	await shot("p2_host_allied_world")
	await _pact_page(to_pid, "p2_host_allied")
	if await _pact_press("break", ALLY):
		var b = _d("Pact_break_%d" % ALLY, main.letters_ui.desk.pact_box)
		check("the first press only asks", "Break it?", str(b.text) if b != null else "none", b != null and b.text == "Break it?")
		check("still allies after one press", "breaker -1", str(main.sim.relations.pact_breaker(my_pid(), to_pid)),
			int(main.sim.relations.pact_breaker(my_pid(), to_pid)) < 0)
		await shot("p2_host_break_ask")
		await _pact_press("break", ALLY)
		await until(func(): return int(main.sim.relations.pact_breaker(my_pid(), to_pid)) >= 0, 10.0)
		check("the second press breaks it", "breaker %d" % my_pid(), str(main.sim.relations.pact_breaker(my_pid(), to_pid)),
			int(main.sim.relations.pact_breaker(my_pid(), to_pid)) == my_pid())
		await qa.wait(1.0)
		await _pact_page(to_pid, "p2_host_broken")
	await clear_ui()
	flag("pact_broken", "yes")
	await wait_flag("pact_done", 200.0)

func _late_pact() -> void:
	if await wait_flag("pact_sent", 400.0) != "yes":
		return
	var other := 0 if my_pid() != 0 else 1
	await until(func(): return int(main.sim.relations.offer_of(other, my_pid())) == RelS.PACT_ALLY, 20.0)
	await shot("p2_late_pact_toast")
	await _pact_page(other, "p2_late_pact_offer")
	await _pact_press("accept", RelS.PACT_ALLY)
	await until(func(): return _pact_now(other) == RelS.PACT_ALLY, 10.0)
	check("the late joiner's game says allies", str(RelS.PACT_ALLY), str(_pact_now(other)), _pact_now(other) == RelS.PACT_ALLY)
	await qa.wait(1.0)
	await _pact_page(other, "p2_late_allied")
	await clear_ui()
	flag("pact_answered", "yes")
	await wait_flag("pact_broken", 300.0)
	await until(func(): return int(main.sim.relations.pact_breaker(my_pid(), other)) >= 0, 20.0)
	await shot("p2_late_broken_toast")
	await _pact_page(other, "p2_late_broken")
	await clear_ui()
	flag("pact_done", "yes")

# --- play-1223: can two friends build next to each other? Read only: where the second friend may put a house ----------

func _late_neighbour() -> void:
	var me := my_pid()
	var other := 0 if me != 0 else 1
	var a: Vector2i = main.sim.players[me].colony.home
	var b: Vector2i = main.sim.players[other].colony.home
	note("towns: mine %s, the host's %s, %d tiles apart" % [a, b, Defs.tile_dist(a, b)])
	for kind in ["house", "outpost"]:
		var why := {}
		var near := -1
		var at := Vector2i(-1, -1)
		for r in range(4, 100, 3):
			for i in 16:
				var t := b + Vector2i(Vector2.from_angle(TAU * i / 16.0) * float(r))
				t.x = posmod(t.x, Defs.WORLD_W)
				var e: String = main.sim.placement_error_for(kind, t.x, t.y, me)
				if e == "":
					near = r
					at = t
					break
				why[e] = int(why.get(e, 0)) + 1
			if near >= 0:
				break
			await qa.frames(1)
		note("nearest %s I may place by the host's town: %d tiles at %s; refusals on the way %s" % [kind, near, at, why])
	await qa.tap(KEY_M)
	await qa.wait(1.5)
	await shot("p2_late_map")
	await clear_ui()
