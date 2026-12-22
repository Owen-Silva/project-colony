extends "res://tools/qa/diplo_qa.gd"
## Lane civs-c2: the Civilizations page of the Diplomacy desk and the Trade screen's prices in the running game
## (main.tscn), driven with real key presses and mouse clicks. First single player (the L key), then the same page
## behind the Letters button of a multiplayer game. The civs answer by their own rules, at their own time.
##
## Path: L > nobody met > met civs > agreement form > sent > their counter > signed > break asks > broken > an offer of
## theirs answered with another > six terms > war notice > at war > Trade screen > Agreements > multiplayer page.
## Lines and summary as letters_qa.gd ("LETTERSQA ..."), shots civs_<step>_<res>.png. Cloud: tools/cloud_civdesk_qa.sh.

const Diplo = preload("res://sim/civs/diplo.gd")
const CW = preload("res://ui/diplo/civ_words.gd")
const DAY := Defs.DAY_TICKS

class NoHud extends RefCounted:
	func hud_rects() -> Array:
		return []

func shot(name: String) -> String:
	var p := await super.shot(name)
	var q := p.replace("diplo_%s" % name, "civs_%s" % name)
	DirAccess.rename_absolute(p, q)
	return q

## Bring a control into its scroll window first: a real click needs it on screen.
func hit(cn: String, c) -> bool:
	await reveal(c)
	return await super.hit(cn, c)

func pick(o: OptionButton, i: int) -> void:
	await reveal(o)
	await super.pick(o, i)

func reveal(c) -> void:
	var p: Node = c.get_parent() if c is Node else null
	while p != null:
		if p is ScrollContainer:
			await process_frame
			p.ensure_control_visible(c)
			await _frames(2)
		p = p.get_parent()

func top() -> void:
	desk.civs.scroll.scroll_vertical = 0
	await _frames(2)

func paper(id: int) -> Node:
	return n("Paper_%d" % id)

func last(cid: int) -> Dictionary:
	var ps: Array = s.diplo.papers_of(0, "", cid)
	return ps.back() if not ps.is_empty() else {}

func stand(cid: int, v: int) -> Array:
	if s.diplo == null:
		s.diplo = Diplo.new()
	s.diplo.opened |= 1
	var w: Array = s.diplo._row(s, cid, 0)
	w[Diplo.ST] = v
	w[Diplo.IDEA] = s.tick
	s.diplo._after(s, s.tick)
	return w

func key(k: int) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = down
		root.push_input(e, true)
		await process_frame
	await _frames(3)

## The words on the open page against the sim's record.
func page_same(cn: String) -> void:
	await create_timer(0.7).timeout
	await _frames(3)
	var cid: int = desk.civs.cid
	var v := Diplo.standing_of(s, cid, 0)
	ok(cn + "_name", txt("CivName") == CW.name_of(s, cid), txt("CivName"))
	ok(cn + "_standing", txt("CivStanding").to_lower() == "%s (standing %d)" % [Diplo.standing_word(v), v], "%s = %d" % [txt("CivStanding"), v])
	var pr: Array = s.diplo.price_pct(cid, 0) if s.diplo != null else [100, 100]
	if s.diplo != null and s.diplo.barred(cid, 0):
		ok(cn + "_prices", txt("Prices").begins_with("No caravans"), txt("Prices"))
	elif int(pr[0]) != 100 or int(pr[1]) != 100:
		ok(cn + "_prices", txt("Prices").contains("pay %d%%" % pr[0]) and txt("Prices").contains("get %d%%" % pr[1]), "%s = %s" % [txt("Prices"), pr])
	for d in s.diplo.papers_of(0, "", cid) if s.diplo != null else []:
		var c := paper(int(d.id))
		if not ok("%s_card_%d" % [cn, d.id], c != null, "no card"):
			continue
		ok("%s_state_%d" % [cn, d.id], txt("State", c) == String(CW.state_line(s, d)[0]), txt("State", c))
		if String(d.state) == "signed":
			ok("%s_cost_%d" % [cn, d.id], txt("Cost", c).contains(" %d standing" % s.diplo.break_cost(s, d)), txt("Cost", c))

func _row_i(i: int) -> Node:
	return n("Row_%d" % i)

func step_shot(name: String) -> void:
	await page_same(name)
	await desk_fits(name)
	await shot(name)

func _run() -> void:
	await _frames(30)
	build_world()
	TL._war(s, Defs.Difficulty.CHILL)
	give(0, R.LOGS, 60)
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.mouse_override = Vector2(4, 4)
	main.playing = true
	s.paused = true
	lui = NoHud.new()
	await settle()
	run_ticks(30)
	await settle()
	# 1. the L key, nobody met
	await key(KEY_L)
	if not ok("l_opens", main.civ_desk != null and main.civ_desk.is_open(), "L did not open the desk"):
		_sum()
		return
	desk = main.civ_desk
	var ids: Array = s.civs.civ_ids()
	info("civs %s" % [ids])
	ok("nobody_named", n("NoCivs") != null and n("NoCivs").is_visible_in_tree() and desk.civs.rows.is_empty(), "%d rows" % desk.civs.rows.size())
	await desk_fits("nobody")
	await shot("nobody")
	await key(KEY_L)
	ok("l_closes", not desk.is_open(), "still open")
	# 2. all but the last met; the first is the one we deal with
	for i in ids.size() - (1 if ids.size() > 2 else 0):
		s.players[0].trade.meet(s, ids[i], "test")
	var a: int = ids[0]
	var b: int = ids[1]
	for i in ids.size() - 1:
		stand(ids[i], [12, -25, 60, -55, 33, 5][i % 6])
	await key(KEY_L)
	await hit("row_a", desk.civs.rows.get(a))
	ok("rows", desk.civs.rows.size() == (ids.size() - 1 if ids.size() > 2 else ids.size()), "%d" % desk.civs.rows.size())
	await step_shot("list")
	# 3. the form: 40 days is longer than it will sign at this standing
	await hit("offer", n("OfferAgreement"))
	await pick(n("Kind", _row_i(0)), Diplo.TRADE)
	await pick(n("Side", _row_i(0)), 0)
	await hit("add", n("AddTerm"))
	await pick(n("Kind", _row_i(1)), Diplo.MAP)
	await pick(n("Side", _row_i(1)), 0)
	await hit("days", n("DaysMore10"))
	await hit("days", n("DaysMore10"))
	await hit("renew", n("Renew"))
	info("says: %s | hint: %s" % [txt("CivSays"), txt("CivHint")])
	await desk_fits("form")
	await shot("form")
	await hit("send", n("SendAgreement"))
	run_ticks(2)
	var d := last(a)
	ok("sent", String(d.get("state", "")) == "waiting", "%s" % [d])
	await step_shot("sent")
	# 4. they answer by themselves
	ok("answer", ticks_until(func(): return String(d.state) != "waiting", DAY), String(d.state))
	d = last(a)
	info("answer: %s" % [d])
	ok("countered", String(d.state) == "offered" and int(d.by) != int(s.diplo.papers_of(0, "", a)[0].by), "%s" % [d])
	await step_shot("counter")
	if n("Sign", paper(d.id)) != null:
		await hit("sign", n("Sign", paper(d.id)))
		run_ticks(2)
	ok("signed", String(d.state) == "signed", String(d.state))
	await step_shot("signed")
	# 5. break: the cost first
	var cost: int = s.diplo.break_cost(s, d)
	var before := Diplo.standing_of(s, a, 0)
	await hit("break", n("Break", paper(d.id)))
	ok("only_asks", String(d.state) == "signed", String(d.state))
	await step_shot("break_asks")
	await hit("break_yes", n("BreakYes", paper(d.id)))
	run_ticks(2)
	ok("broken", String(d.state) == "broken" and Diplo.standing_of(s, a, 0) == before - cost, "%s %d - %d = %d" % [d.state, before, cost, Diplo.standing_of(s, a, 0)])
	await step_shot("broken")
	# 6. their offer to us, answered with six terms
	stand(b, 95)
	var ts: Array = [Diplo._read_term({"k": "trade", "s": 1, "n": 10}), Diplo._read_term({"k": "tribute", "s": 0, "n": 5, "res": "logs"})]
	d = s.diplo._write(b, 0, 1, "offered", s.tick, s.tick + 3 * DAY, ts, 30, 1, "", {})
	s.diplo._after(s, s.tick)
	await create_timer(0.7).timeout
	await hit("row_b", desk.civs.rows.get(b))
	await step_shot("their_offer")
	await hit("counter", n("CounterCiv", paper(d.id)))
	while n("AddTerm") != null and n("AddTerm").is_visible_in_tree() and not n("AddTerm").disabled and _row_i(5) == null:
		await hit("add", n("AddTerm"))
	var kinds := [Diplo.TRADE, Diplo.TRIBUTE, Diplo.EMBARGO, Diplo.TARIFF, Diplo.MAP, Diplo.ALLY]
	for i in 6:
		if ok("row_%d" % i, _row_i(i) != null, "missing"):
			await pick(n("Kind", _row_i(i)), kinds[i])
	await top()
	info("six: %s | why '%s'" % [txt("CivSays"), txt("CivFormWhy")])
	await desk_fits("six_terms")
	await shot("six_terms")
	await reveal(n("SendAgreement"))
	await shot("six_terms_end")
	if not n("SendAgreement").disabled:
		await hit("send_six", n("SendAgreement"))
		run_ticks(2)
		var six := last(b)
		ok("six_sent", String(six.state) == "waiting" and six.terms.size() == 6 and int(six.prev) == int(d.id), "%s" % [six])
		await step_shot("six_sent")
		ok("six_answer", ticks_until(func(): return String(six.state) != "waiting", DAY), String(six.state))
		info("six answer: %s" % [last(b)])
		await step_shot("six_answer")
	else:
		ok("six_why", txt("CivFormWhy") != "", "greyed without a reason")
		await hit("form_back", n("CivFormBack"))
	# 7. the warning, then the war
	var w := stand(a, -60)
	w[Diplo.GRUDGE] = 90
	w[Diplo.DUTY] = 20
	w[Diplo.WARN] = s.tick
	s.diplo._after(s, s.tick)
	run_ticks(60)
	await create_timer(0.7).timeout
	await hit("row_a", desk.civs.rows.get(a))
	ok("war_notice", n("WarText") != null and txt("WarText") == CW.war_text(s, 0, a) and txt("WarText").contains("warned you"), txt("WarText"))
	await step_shot("war_notice")
	# 8. the Trade screen says the same prices, and its button comes here
	await key(KEY_L)
	stand(b, 95)
	var civ_desk = desk
	desk = main.trade_screen
	desk.open(s)
	await settle()
	for p in desk._parts:
		var want: Array = CW.price_line(s, 0, int(p.id))
		ok("trade_prices_%d" % p.id, String(p.prices.text) == String(want[0]), "'%s' = '%s'" % [p.prices.text, want[0]])
	if desk.panel.size.x > view().size.x:
		widest(desk.panel, "wide")
		widest(desk._civ_col, "wide civs")
	await desk_fits("trade", false)        # a full width window, over the minimap by design
	await shot("trade")
	for p in desk._parts:
		if int(p.id) == b:
			await reveal(p.deal)
			await click(p.deal)
			await _frames(3)
			break
	desk = civ_desk
	ok("agreements_opens", desk.is_open() and desk.civs.cid == b and not main.trade_screen.is_open(), "open %s cid %d" % [desk.is_open(), desk.civs.cid])
	await step_shot("from_trade")
	await key(KEY_ESCAPE)
	ok("esc_closes", not desk.is_open(), "still open")
	# 9. multiplayer: the same page behind the Letters button
	var sess := FakeSession.new()
	for i in 3:
		sess.list.append(_p(i, NAMES[i], true, i == 0))
	main.hud.bind_session(sess)
	if main.letters_ui == null:
		main.letters_ui = LettersUI.new()
		main.add_child(main.letters_ui)
	lui = main.letters_ui
	lui.attach(main, sess)
	desk = lui.desk
	await settle()
	await hit("letters_button", lui.button)
	await hit("tab_civs", desk.tab_civs)
	await hit("row_b", desk.civs.rows.get(b))
	ok("no_reply_said", n("NoReply") != null and n("NoReply").is_visible_in_tree(), "missing")
	await step_shot("mp")
	if not n("OfferAgreement").disabled:
		await hit("mp_offer", n("OfferAgreement"))
	await desk_fits("mp_form")
	await shot("mp_form")
	_sum()
