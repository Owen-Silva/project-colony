extends "res://tools/qa/letters_qa.gd"
## Lane civs-b2: the Diplomacy desk in the running game (main.tscn), driven with real mouse clicks. Owen plays here;
## what Sam does comes in the way his game would send it (sim.enqueue_net with by = 1). World, plumbing and fake
## session are letters_qa.gd's, plus three more colonies (six players). Every road is found by the desk's own search.
##
## Path: Letters button > empty desk > offer form > sent > Sam reads and counters > the changes marked > a second offer
## of Sam's waits > Accept > goods on the road > done > peace > a thread of 30 > the Letters tab > the players panel.
## After each step the card's words are compared with the sim's record, and everything on the desk must fit its panel.
## Lines and summary as letters_qa.gd ("LETTERSQA ..."), shots diplo_<step>_<res>.png. Cloud: tools/cloud_diplo_qa.sh.

const Deals = preload("res://sim/deals.gd")
const Rel = preload("res://sim/army/relations.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const WayFinder = preload("res://ui/diplo/way_finder.gd")
const TL = preload("res://tests/test_letters.gd")

const NAMES := ["Owen", "Sam", "Ned", "Marguerite", "Bo", "Christopher W"]
const MORE_DX := [180, -180, 260]

var desk
var sam_way := WayFinder.new()

func shot(name: String) -> String:
	await _frames(3)
	var tb: Control = main.hud.toast_box      # a toast is never cut by the screen edge nor on the open desk
	if tb.is_visible_in_tree():
		var tr := tb.get_global_rect()
		ok("toast_fits_%s" % name, view().grow(0.5).encloses(tr) and not (desk.is_open() and tr.intersects(desk.panel.get_global_rect())), "%s at %s" % [main.hud._toast, tr])
	if desk.is_open() and desk.get("tab") == "players" and desk.rows.has(desk.pid):
		ok("row_marked_%s" % name, desk.rows[desk.pid].button_pressed, "the open thread's player is not marked on the left")
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("diplo_%s_%s.png" % [name, tag])
	img.save_png(p)
	nshot += 1
	print("LETTERSQA SHOT %s %s" % [p, img.get_size()])
	return p

func n(nm: String, inside: Node = null) -> Node:
	return (inside if inside != null else desk.root).find_child(nm, true, false)

func txt(nm: String, inside: Node = null) -> String:
	var x := n(nm, inside)
	return String(x.text) if x != null else "<no %s>" % nm

func card(id: int) -> Node:
	return desk.view.list.find_child("Deal_%d" % id, true, false)

## A real click on a control of the desk; it must be on screen and usable.
func hit(cn: String, c) -> bool:
	var off: bool = c is BaseButton and (c as BaseButton).disabled      # the Letters button is a panel
	if not ok("%s_usable" % cn, c != null and c.is_visible_in_tree() and not off, "missing" if c == null else
			"shown %s greyed %s why '%s' '%s'" % [c.is_visible_in_tree(), off, "" if desk.root == null else txt("DeskWhy"),
			"" if desk.root == null else txt("FormWhy")]):
		return false
	await click(c)
	await _frames(3)
	return true

func wait_way() -> void:
	for f in 3000:
		if not desk.finder.busy():
			break
		await process_frame
	await create_timer(0.7).timeout       # the desk looks again twice a second
	await _frames(3)

func ticks_until(c: Callable, cap := 40000) -> bool:
	var t0 := int(s.tick)
	while int(s.tick) - t0 < cap:
		if c.call():
			return true
		run_ticks(25)
	return c.call()

func sam_route() -> String:
	for i in 100000:
		var w: Dictionary = sam_way.ask(s, 1, 0, DT.M_FOOT)
		if int(w.st) == WayFinder.OK:
			return String(w.route)
		if int(w.st) == WayFinder.BAD:
			info("Sam's road: %s" % w.why)
			return ""
		sam_way.step()
	return ""

func sam(cmd: Dictionary) -> void:
	cmd["by"] = 1
	s.enqueue_net(cmd)
	run_ticks(2)

func st(id: int) -> String:
	return String(s.deals.deal(id).get("state", "gone")) if s.deals != null else "no deals"

func same(cn: String, id: int) -> void:
	await wait_way()
	var c := card(id)
	if not ok("%s_card" % cn, c != null, "no Deal_%d in the thread" % id):
		return
	var d: Dictionary = s.deals.deal(id)
	ok("%s_state" % cn, txt("State", c) == Deals.state_text(s, d, 0), "'%s' sim '%s'" % [txt("State", c), Deals.state_text(s, d, 0)])
	for side in [["Give", Deals.mine(d, 0)], ["Get", Deals.theirs(d, 0)]]:
		if int(side[1].res) >= 0:
			var want := "%d %s" % [int(side[1].n), LettersView.res_name(int(side[1].res))]
			ok("%s_%s" % [cn, side[0]], txt("Goods", n(side[0], c)) == want, "'%s' sim '%s'" % [txt("Goods", n(side[0], c)), want])

## What makes a box as wide as it is: from it down the widest child, each with its siblings' least widths.
func widest(c: Node, cn: String) -> void:
	while c != null:
		var next: Control = null
		var all: Array = []
		for x in c.get_children():
			if x is Control and x.is_visible_in_tree():
				all.append("%s %d" % [x.name if not String(x.name).begins_with("@") else x.get_class(), x.get_combined_minimum_size().x])
				if next == null or x.get_combined_minimum_size().x > next.get_combined_minimum_size().x:
					next = x
		if not all.is_empty():
			info("%s: in %s: %s" % [cn, c.name, ", ".join(all)])
		c = next

## The desk keeps off the minimap, and nothing on it is cut or stands outside its panel.
func desk_fits(cn: String, beside_map := true) -> void:
	await _frames(3)
	var pr: Rect2 = desk.panel.get_global_rect()
	var k := root.get_visible_rect().size.y / 360.0
	ok("fit_%s_panel" % cn, view().grow(0.5).encloses(pr), "panel %s view %s" % [pr, view()])
	ok("fit_%s_minimap" % cn, not beside_map or not pr.intersects(Rect2(532 * k, 18 * k, 104 * k, 78 * k)), "panel %s" % pr)
	for r in lui.hud_rects():
		if r is Rect2 and r.has_area() and r.intersects(pr):
			info("%s: the desk stands over a HUD piece at %s" % [cn, r])
	var bad: Array = []
	var stack: Array = [desk.panel]
	while not stack.is_empty():
		var c: Node = stack.pop_back()
		stack.append_array(c.get_children())
		if not (c is Label or c is BaseButton) or not c.is_visible_in_tree():
			continue
		var box := pr
		var p: Node = c.get_parent()
		var inside_scroll := false
		while p != null and p != desk.panel:
			if p is ScrollContainer:
				box = p.get_global_rect()
				inside_scroll = true
				break
			p = p.get_parent()
		var r: Rect2 = c.get_global_rect()
		var out_x: bool = r.position.x < box.position.x - 0.5 or r.end.x > box.end.x + 0.5
		var out_y: bool = not inside_scroll and (r.position.y < box.position.y - 0.5 or r.end.y > box.end.y + 0.5)
		var cut: bool = c is Label and c.autowrap_mode != TextServer.AUTOWRAP_OFF and c.get_visible_line_count() < c.get_line_count()
		if c is Label and c.autowrap_mode == TextServer.AUTOWRAP_OFF:
			cut = c.get_theme_font(&"font").get_string_size(c.text, HORIZONTAL_ALIGNMENT_LEFT, -1, c.get_theme_font_size(&"font_size")).x > r.size.x + 1.0
		if c is Button and c.clip_text:          # what it would need without cutting its words
			c.clip_text = false
			cut = c.get_combined_minimum_size().x > r.size.x + 1.0
			c.clip_text = true
		if out_x or out_y or cut:
			bad.append("%s '%s' %s in %s%s" % [c.name, c.text, r, box, " CUT" if cut else ""])
	ok("fit_%s_all" % cn, bad.is_empty(), "\n   ".join(bad.slice(0, 12)))

func scroll_end() -> void:
	var p: Node = desk.view.list
	while p != null and not p is ScrollContainer:
		p = p.get_parent()
	if p != null:
		await _frames(2)
		p.scroll_vertical = 1 << 20
		await _frames(2)

func _run() -> void:
	await _frames(30)
	build_world()
	for i in MORE_DX.size():
		var dx: int = MORE_DX[i]
		if absi(dx) > 100:
			paint(dx - 16, -16, dx + 16, 16, G)
		var p = s.add_player(NAMES[i + 3], "Free Folk", i + 3, tile_at(dx, 0))
		ok("world_player_%d" % (i + 3), p != null, "add_player gave null")
	TL._war(s, Defs.Difficulty.CHILL)
	give(0, R.LOGS, 100)         # room is left in both stores: the goods can land
	give(1, R.STONE, 100)
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.mouse_override = Vector2(4, 4)
	s.paused = true
	var sess := FakeSession.new()
	for i in NAMES.size():
		sess.list.append(_p(i, NAMES[i], i != 4, i == 0))
	main.hud.bind_session(sess)
	if main.letters_ui == null:
		main.letters_ui = LettersUI.new()
		main.add_child(main.letters_ui)
	lui = main.letters_ui
	lui.attach(main, sess)
	desk = lui.desk
	await settle()
	run_ticks(30)
	await settle()
	# 1. empty
	await hit("letters_button", lui.button)
	if not ok("desk_opens", desk.is_open(), "a click on Letters did not open it"):
		_sum()
		return
	await hit("tab_letters_empty", n("TabLetters"))
	await desk_fits("letters_empty")
	await shot("letters_empty")
	await hit("tab_sent_empty", desk.mailbox.sent_btn)
	await desk_fits("sent_empty")
	await hit("tab_inbox_back", desk.mailbox.inbox_btn)
	await hit("tab_players_back", n("TabPlayers"))
	await hit("row_sam", desk.rows.get(1))
	ok("six_players", desk.rows.size() == 5, "%d rows" % desk.rows.size())
	await wait_way()
	await desk_fits("empty")
	await shot("empty")
	# 2. the form
	await hit("offer", n("OfferDeal"))
	await pick(n("GivePick"), Commands.GIFTABLE.find("logs") + 1)
	await pick(n("WantPick"), Commands.GIFTABLE.find("stone") + 1)
	await hit("want_less", n("WantLess1"))
	await hit("want_less", n("WantLess1"))
	await hit("want_map", n("WantMap"))
	await wait_way()
	ok("form_says", txt("Says") == "If Sam says yes, you give 10 logs and get 8 stone and a copy of their map.", txt("Says"))
	await desk_fits("form")
	await shot("form")
	await hit("send", n("SendOffer"))
	run_ticks(2)
	await same("sent", 1)
	await shot("sent")
	# 3. Sam gets it and counters
	ok("offer_arrives", ticks_until(func(): return st(1) == "waiting"), st(1))
	await same("waiting_out", 1)
	await desk_fits("waiting_out")
	await shot("offer_waiting_mine")
	var way := sam_route()
	sam(Commands.deal_counter(int(s.tick), 1, "stone", 8, "logs", 12, 0, 0, way))
	ok("counter_made", st(1) == "countered" and st(2) == "sent", "%s %s" % [st(1), st(2)])
	desk.close()
	await _frames(3)
	ok("counter_arrives", ticks_until(func(): return st(2) == "waiting"), st(2))
	await create_timer(0.7).timeout
	ok("toast", lui.last_toast == "Sam offers you a deal (L to read)", lui.last_toast)
	await shot("toast")
	await hit("letters_button2", lui.button)
	ok("toast_answered", not main.hud.toast_box.visible, main.hud._toast)
	await hit("row_sam2", desk.rows.get(1))
	await same("counter", 2)
	await scroll_end()
	ok("counter_marked", txt("Old", n("Give", card(2))) == "10", txt("Old", n("Give", card(2))))
	await desk_fits("counter")
	await shot("counter")
	# 4. accept: goods on the road, then there
	var logs := int(s.players[0].colony.stock[R.LOGS])
	await hit("accept", n("Accept", card(2)))
	s.paused = true
	run_ticks(2)
	ok("agreed", st(2) == "agreed" and int(s.players[0].colony.stock[R.LOGS]) <= logs - 12, "%s logs %d -> %d" % [st(2), logs, int(s.players[0].colony.stock[R.LOGS])])
	await same("agreed", 2)
	await scroll_end()
	await desk_fits("agreed")
	await shot("agreed_on_the_road")
	ok("goods_land", ticks_until(func(): return st(2) == "done"), st(2))
	await same("done", 2)
	await scroll_end()
	await shot("done")
	# 5. a fresh offer of Sam's, and peace
	sam(Commands.deal_offer(int(s.tick), 0, "stone", 10, "", 0, 1, 1, way))
	ok("second_arrives", ticks_until(func(): return st(3) == "waiting"), st(3))
	sam(Commands.pact(int(s.tick), 0, "offer", "peace"))
	await same("waiting", 3)
	await scroll_end()
	await desk_fits("waiting")
	ok("head", txt("HeadState") == String(PlayersPanel.pact_view(s, 0, 1).text), txt("HeadState"))
	await shot("offer_waiting")
	await hit("peace", n("Pact_accept_%d" % Rel.PACT_PEACE))
	run_ticks(70)
	await wait_way()
	ok("peace", s.relations.pact_of(0, 1) == Rel.PACT_PEACE and txt("HeadState") == "Peace", txt("HeadState"))
	await scroll_end()
	await shot("peace")
	# 5b. playfix-1222: with the desk closed, Sam offers an alliance: a toast names it and the Letters badge counts it
	desk.close()
	await _frames(3)
	var unread_was: int = lui.button.unread
	sam(Commands.pact(int(s.tick), 0, "offer", "ally"))
	run_ticks(70)
	await _frames(6)
	ok("offer_told", lui.last_toast == "Sam offers you an alliance (L to read)" and main.hud.toast_box.is_visible_in_tree(), "'%s'" % lui.last_toast)
	ok("offer_badge", lui.button.unread == unread_was + 1 and lui.button.badge.is_visible_in_tree(), "%d, was %d" % [lui.button.unread, unread_was])
	await shot("friend_offer_toast")
	await hit("letters_button_again", lui.button)
	await _frames(3)
	if desk.pid != 1:
		await hit("sam_row", desk.rows.get(1))
	await wait_way()
	ok("offer_seen", desk.is_open() and desk.pid == 1 and lui.button.unread == unread_was, "pid %d, %d unread, was %d" % [desk.pid, lui.button.unread, unread_was])
	await scroll_end()
	await shot("friend_offer_open")
	# 6. a long thread
	for i in 26:
		sam(Commands.letter(int(s.tick), 0, "Letter %d. The mill is up and we have more bread than we can eat, so say if you want some." % (i + 1), "", 0, way))
		ticks_until(func(): return s.letters.couriers.is_empty(), 20000)
	await wait_way()
	await scroll_end()
	info("thread entries %d" % desk.view.list.get_child_count())
	await desk_fits("long")
	await shot("long")
	# 7. the Letters tab, the players panel
	await hit("tab_letters", n("TabLetters"))
	await desk_fits("letters_tab")
	await shot("letters_tab")
	desk.close()
	var pp = PlayersPanel.new()
	main.add_child(pp)
	pp.open(sess)
	await _frames(4)
	await shot("players_panel")
	await hit("deals_button", pp.buttons.get("deals_2"))
	ok("deals_opens_ned", desk.is_open() and desk.pid == 2, "open %s pid %d" % [desk.is_open(), desk.pid])
	await shot("deals_from_players")
	_sum()

func _sum() -> void:
	if errs.count > 0:
		ok("script_errors", false, "%d engine/script errors logged" % errs.count)
	print("LETTERSQA SUMMARY pass=%d fail=%d shots=%d errors=%d res=%s" % [npass, nfail, nshot, errs.count, tag])
	quit(0 if nfail == 0 else 1)
