extends "res://tools/qa/civdesk_qa.gd"
## War and peace on the Civilizations page with real clicks (lane war-l3): read a demand and sign it, offer to surrender,
## take it back, offer again and end the war. Every text is held against the sim. A real world with a civ in reach
## (tests/test_civ_war.gd). Run by tools/cloud_civdesk_qa.sh with CIVDESK_SCRIPT=warpeace_qa.

const TW = preload("res://tests/test_civ_war.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const St = CivWar.St

func check(cond: bool, why := "") -> void:
	if not cond:
		ok("world", false, why)

func _run() -> void:
	await _frames(30)
	var w := TW._world(self)
	s = w[0]
	if s == null:
		_sum()
		return
	var a: int = w[1]
	s.players[0].name = "Owen"
	give(0, R.LOGS, 400)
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
	var nm := CW.name_of(s, a)
	# 1. the demand: what, how much a day, how long, until when
	TW._anger(s, a)
	ok("arms", TW._go(self, s, s.tick + 3 * DAY, a, St.MUSTER), "state %d" % TW._state(s, a))
	await key(KEY_L)
	if not ok("l_opens", main.civ_desk != null and main.civ_desk.is_open(), "L did not open the desk"):
		_sum()
		return
	desk = main.civ_desk
	await hit("row", desk.civs.rows.get(a))
	var d: Dictionary = s.civ_war.demand_of(s, a, 0)
	if not ok("demand", not d.is_empty() and paper(int(d.id)) != null, "%s" % [d]):
		_sum()
		return
	var time := CW.span(int(s.civ_war.rows[a].launch_tick) - int(s.tick))
	var card := paper(int(d.id))
	ok("title", String(n("By", card).text) == nm + " demands", String(n("By", card).text))
	ok("war_text", txt("WarText") == CW.war_text(s, 0, a) and txt("WarText").contains("They leave in %s." % time), txt("WarText"))
	ok("state", String(n("State", card).text).contains("Their soldiers leave in %s." % time), String(n("State", card).text))
	info("demand: %s | %s | %s" % [txt("WarText"), n("State", card).text, s.diplo.terms_text(s, d)])
	await desk_fits("demand")
	await step_shot("demand")
	# 2. sign it: nobody marches
	await hit("sign", n("Sign", card))
	TW._go(self, s, s.tick + 60)
	ok("signed", String(d.state) == "signed" and TW._state(s, a) == St.WAIT and not s.diplo.war(0, 3 + a), "%s, state %d" % [d.state, TW._state(s, a)])
	ok("no_surrender_in_peace", not n("OfferSurrender").is_visible_in_tree(), "shown without a war")
	await settle()
	await step_shot("demand_signed")
	# 3. at war again (the 5 days of peace are taken away here), the soldiers on the road
	s.diplo.truce.clear()
	TW._anger(s, a)
	if not TW._go(self, s, s.tick + 12 * DAY, a, St.MARCH):
		info("no march: row %s, hungry %s, open %s, war %s" % [s.civ_war.host_info(a), s.civ_war._hungry(s.civs.life.civ[a]),
			s.civ_war._open(s, 0), s.diplo.war(0, 3 + a)])
		var c = s.civs.life.civ[a]
		info("why: could send %d (4 is the least), strength %s, people %d, goods %d, food %d of %d, calm %d, bandits lately %s, near %s" % [
			s.civ_war._host_size(s, a, 0), s.civ_war.strength_of(a), (c.ch + c.ad + c.el) / 1000, c.goods / 1000, c.food / 1000,
			c.need / 1000, c.stab, s.civ_war._raided(s, 0), s.civ_war._reachable(s, a, 0)])
		for e in s.players[0].trade.news:
			if String(e.text).contains(nm):
				info("news at %d: %s" % [int(e.tick), e.text])
		TW._rich(s, a)
		ok("marches", TW._go(self, s, s.tick + 5 * DAY, a, St.MARCH), "state %d" % TW._state(s, a))
	await settle()
	await hit("row", desk.civs.rows.get(a))
	await desk_fits("at_war")
	await step_shot("at_war")
	for i in 2:
		await hit("surrender_%d" % i, n("OfferSurrender"))
		var want: Array = s.diplo.surrender_terms(s, a, 0)
		var cmd: Dictionary = desk.civs.form.command()
		ok("filled_%d" % i, (cmd.terms as Array).map(Diplo._read_term) == want and int(cmd.days) == Diplo.PEACE_DAYS, "%s, want %s" % [cmd, want])
		ok("they_take_it_%d" % i, txt("CivHint").begins_with("Right now %s would take this." % nm), txt("CivHint"))
		if i == 0:
			info("surrender: %s | %s" % [txt("CivSays"), txt("CivHint")])
			await desk_fits("surrender_form")
			await shot("surrender_form")
		await hit("send_%d" % i, n("SendAgreement"))
		run_ticks(2)
		await settle()
		d = last(a)
		ok("waits_%d" % i, String(d.state) == "waiting" and n("OfferSurrender").disabled, "%s" % [d])
		if i == 0:
			await step_shot("surrender_sent")
			await hit("take_back", n("TakeBackCiv", paper(int(d.id))))
			run_ticks(2)
			await settle()
			ok("taken_back", String(d.state) == "declined" and not n("OfferSurrender").disabled, "%s" % [d])
			await step_shot("surrender_taken_back")
	TW._go(self, s, s.tick + Diplo.ANSWER_TICKS + 60)
	await settle()
	ok("war_over", String(d.state) == "signed" and not s.diplo.war(0, 3 + a), "%s" % [d])
	ok("button_gone", not n("OfferSurrender").is_visible_in_tree(), "still there")
	for e in s.players[0].trade.news.slice(-6):
		info("news: " + String(e.text))
	await step_shot("war_over")
	_sum()
