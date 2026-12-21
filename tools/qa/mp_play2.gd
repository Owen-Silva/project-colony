extends "res://tools/qa/mp_real.gd"
const Defs = preload("res://sim/defs.gd")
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
var gift_res := ""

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
	await _host_picker()
	await wait_flag("late_done", 1500.0)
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
	var mb_open: bool = lui.mailbox.is_open()
	check("a click on Letters opens the mailbox", "open", str(mb_open), mb_open)
	if not mb_open:
		b.pressed.emit()
		await qa.frames(4)
	await shot("p2_host_mailbox")
	var wb = lui.mailbox.find_child("Write", true, false)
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
	await _pick_gift(wd)
	note("write dialog: mode %d to %d body '%s' reason '%s' send disabled %s" % [wd.mode, wd.to, wd.body.text,
		wd.reason_label.text, wd.send_btn.disabled])
	await shot("p2_host_write")
	# simp-a 7: the Hosting line keeps off the open window (it covered the "Write a letter" title)
	var n = net()
	var lab = n.get("_label") if n != null else null
	if lab is Control and (lab as Control).is_visible_in_tree():
		var lr: Rect2 = (lab as Control).get_global_rect()
		var pr: Rect2 = wd.panel.get_global_rect()
		check("the Hosting line is off the write dialog", "no overlap with %s" % pr, str(lr), not lr.intersects(pr))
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
		note("host letter gift: %s" % str(l))
		flag("letter_id", str(l.get("id")))
	await clear_ui()

## lane play-1221: the gift row, by the keyboard on the real drop-down (its list is a popup window) and real "+" clicks.
func _pick_gift(wd) -> void:
	note("gift list: %s" % str(wd._gifts).left(400))
	if wd._gifts.is_empty():
		note("no gift on offer (the store holds nothing GIFTABLE)")
		return
	await qa.click(wd.gift_pick)
	await qa.frames(4)
	await shot("p2_host_gift_list")
	var pop: PopupMenu = wd.gift_pick.get_popup()
	if pop != null and pop.visible:
		pop.hide()
	wd.gift_pick.select(1)
	wd.gift_pick.item_selected.emit(1)
	await qa.frames(2)
	for i in 4:
		for b in wd.amount_row.find_children("*", "Button", true, false):
			if (b as Button).text == "+" and not (b as Button).disabled:
				await qa.click(b)
				await qa.frames(2)
				break
	gift_res = String(wd.res)
	check("a gift can be picked for the letter", "a good, 1 or more", "%s x%d" % [wd.res, int(wd.amount)],
		String(wd.res) != "" and int(wd.amount) >= 1)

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
	if got:
		var ib: Array = main.sim.letters.inbox(me)
		note("letter in inbox: %s | stock now %s" % [str(ib[0]).left(400), str(col.stock).left(300)])
	check("the host's foot letter reaches the late joiner by its courier's arrival tick", "in inbox", "got %s, %s" % [got, where], got)
	if b != null:
		await qa.click(b)
		await qa.frames(6)
		await shot("p2_late_mailbox")
		for w in 3:                              # the card once more after it has settled / a click on the first letter
			await qa.wait(1.0)
		await shot("p2_late_mailbox_later")
		note("late mailbox texts: %s" % str(_texts_under(lui.mailbox)).left(400))
		await clear_ui()
	flag("late_done", "ok" if got else "not delivered")
	await wait_flag("end", 600.0)
