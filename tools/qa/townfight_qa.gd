extends "res://tools/qa/warview_qa.gd"
## lane war-l4: declaring war and storming a civ's real town, in the real game (main.tscn). The war is declared with real
## clicks on the Diplomacy desk, the day of notice runs on the sim's own clock, the garrison, the walls, the houses and the
## fall of the town are the sim's own doing. The attackers are put outside the wall and get the player's own orders
## (Commands.army_order); they are healed while they fight, so the town falls and can be looked at.
## Judge by "WARVIEW SUMMARY checks=N fail=0", no SCRIPT ERROR; then LOOK at the shots. Run: tools/cloud_townfight_qa.sh.

const CW = preload("res://ui/diplo/civ_words.gd")
const TF = preload("res://sim/civs/town_fight.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")
const TT = preload("res://tests/test_town_fight.gd")
const Diplo = preload("res://sim/civs/diplo.gd")

var sid := -1
var mine: Array = []

func _key(k: int) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = down
		root.push_input(e, true)
		await process_frame
	await _wait(0.4)

func _n(nm: String) -> Node:
	return main.civ_desk.root.find_child(nm, true, false)

func _press(nm: String) -> void:
	var c = _n(nm)
	var up: bool = c != null and c.is_visible_in_tree() and not c.disabled
	check(up, "%s can be clicked" % nm)
	if up:
		await _show_and_click(c)

func _show_and_click(c: Control) -> void:
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer:
			await process_frame
			p.ensure_control_visible(c)
			await process_frame
			await process_frame
		p = p.get_parent()
	await _click(c)
	await _wait(0.7)

## Every word of a control is on the screen and in its card.
func _inside(nm: String, card: String) -> void:
	var c: Control = _n(nm)
	var b: Control = _n(card)
	var r := c.get_global_rect()
	check(b.get_global_rect().grow(1).encloses(r) and root.get_visible_rect().encloses(b.get_global_rect()), "%s %s in its card %s, on the screen" % [nm, r, b.get_global_rect()])

## n ticks of the sim, the picture going on; the attackers and the hero stay alive.
func _ticks(n: int, until := Callable()) -> int:
	for i in n:
		s.step()
		if i % 15 == 0:
			for sq in mine:
				if s.army.squads.is_live(sq):
					for u in s.army.squads.members[sq]:
						s.army.hp[u] = s.army.hpmax[u]
						s.army.morale[u] = AD.MORALE_MAX   # (healed men who ran would stand and be hit for ever)
			_guard()
			s.day_time = NOON
			await process_frame
			if until.is_valid() and until.call():
				return i
	return n

## The hero is only the camera here: the defenders can't knock him out (the protection he has after a knock-out).
func _guard() -> void:
	s.hero_hp = Defs.HERO_HP
	s.hero_down = 0
	s.hero_guard = 9000

func _hero_to(x: int, y: int, off := 0) -> void:
	super(x, y, off)
	_guard()

func _order(op: String, x: int, y: int, squads: Array = mine) -> void:
	var was: int = s.events.size()
	s.enqueue(Commands.army_order(s.tick, squads, op, x, y))   # (as the player's own click does it)
	s.apply_due()
	var no: Array = s.events.slice(was).filter(func(e): return String(e).begins_with("Can't order that"))
	check(no.is_empty(), "order %s to %d,%d taken %s" % [op, x, y, no])

func _both(name: String) -> void:
	for z in SIZES:
		await _size(z)
		await _wait(0.6)
		await _shot(name)

func _garrison_near(x: int, y: int, m: int) -> int:
	var k := 0
	for sq in s.town_fight.rows[sid].squads:
		for u in s.army.squads.members[sq]:
			k += int(TF._dist(s.army.x[u] / AD.SUB, s.army.y[u] / AD.SUB, x, y) <= m)
	return k

func _out_of_doors(tw) -> int:
	var k := 0
	for w in tw.walkers:
		k += int(w.spr.visible)
	return k

## A script error ends the coroutine it is in: say so and stop, not wait for the clock.
func _watch() -> void:
	while errs.count == 0:
		await create_timer(2.0, true, false, true).timeout
	_end()

func _run() -> void:
	_watch()
	await _wait(3.0)
	s = main.sim
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()
	for k in s.civs.civ_ids():
		if s.civ_war._reachable(s, k, 0) and s.civs.life.alive(k) and s.civ_war._edge(s, k, 0).x >= 0:
			cid = k
			break
	if cid < 0:
		print("WARVIEW NO CIV in reach with this seed")
		quit(3)
		return
	for k in s.civs.civ_ids():
		s.players[0].trade.meet(s, k, "explored")
	for i in Defs.RES_COUNT:
		s.colony.stock[i] = maxi(4, s.colony.capacity() * 5 / 10 / Defs.RES_COUNT)
	s.difficulty = Defs.Difficulty.HARD
	s._set_difficulty(Defs.Difficulty.HARD)
	s.tick = Raids.PROTECTION_TICKS + 5 * DAY
	s.civs.advance_to(s.tick, s.colony)
	s.raids.set_colony(0, s.colony.home.x, s.colony.home.y, 100, 0, 0, false)
	s.raids._next_event = 1 << 50
	_dry()
	var gc = main.get_node_or_null(^"GoalCards")
	if gc != null:
		gc.visible = false
	TW._rich(s, cid)
	var life = s.civs.life.civ[cid]
	life.ad = 2500000
	life.peak = maxi(int(life.peak), 2500000)
	life.tech = maxi(int(life.tech), 2)
	sid = s.civs.civs[cid].settlements[0]
	var nm: String = CW.name_of(s, cid)
	print("WARVIEW civ %d '%s' of seed %d, town %s" % [cid, nm, s.seed, s.civs.sets[sid].name])
	await _declare(nm)
	if s.diplo == null or s.diplo.wars == 0:
		_end()
		return
	await _storm()
	_end()

func _end() -> void:
	check(errs.count == 0, "no errors (%d)" % errs.count)
	print("WARVIEW SUMMARY checks=%d fail=%d" % [checks, fails])
	quit(0 if fails == 0 else 1)

## The button, the question with its price, no, yes, and a day of notice.
func _declare(nm: String) -> void:
	for z in SIZES:
		await _size(z)
		await _key(KEY_L)
		check(main.civ_desk != null and main.civ_desk.is_open(), "L opens the desk")
		await _show_and_click(main.civ_desk.civs.rows.get(cid))
		await _shot("desk")
		await _press("DeclareWar")
		var said: String = _n("DeclareText").text
		check(_n("DeclareCard").is_visible_in_tree() and s.diplo == null, "it asks first: %s" % said)
		for e in Diplo.declare_cost(s, 0, cid).slice(0, 1 + CW.COST_ROWS):
			check(said.contains("%d now, %d after" % [e[1], e[2]]), "the price of it: %s" % [e])
		_inside("DeclareText", "DeclareCard")
		_inside("DeclareYes", "DeclareCard")
		_inside("DeclareNo", "DeclareCard")
		await _shot("declare_ask")
		if z == SIZES[0]:
			await _press("DeclareNo")
			check(s.diplo == null and not _n("DeclareCard").is_visible_in_tree(), "no: nothing happened")
			await _key(KEY_L)
	var cost: Array = Diplo.declare_cost(s, 0, cid)
	await _press("DeclareYes")
	check(s.diplo != null and s.diplo.decl.size() == 1, "yes: declared")
	for e in cost:
		check(int(s.diplo.standing(int(e[0]), 0)) == int(e[2]), "civ %d thinks what was shown: %s" % [e[0], e])
	check(String(_n("WarText").text).begins_with("You declared war on "), "the desk: %s" % _n("WarText").text)
	await _both("declared")
	await _key(KEY_L)
	TW._go(self, s, s.tick + DAY + 90)
	check(s.diplo.war(AD.player_faction(0), AD.Faction.CIV_FIRST + cid), "at war a day later")

func _storm() -> void:
	var tf = s.town_fight
	var lay: Dictionary = s.civs.layout(sid)
	var mid: Array = TF._plaza_mid(lay)
	var q: Array = lay.rect
	print("WARVIEW town rect %s, %d buildings, %d wall pieces, gates %s" % [q, lay.buildings.size(), lay.walls.size(), lay.gates])
	var gate: Array = lay.gates[0]
	for g in lay.gates:
		if TF._dist(g[0], g[1], s.colony.home.x, s.colony.home.y) < TF._dist(gate[0], gate[1], s.colony.home.x, s.colony.home.y):
			gate = g
	var off := Vector2i(signi(Defs.wrap_dx(gate[0], mid[0])) if gate[1] != q[1] and gate[1] != q[1] + q[3] - 1 else 0, 0)
	if off.x == 0:
		off.y = -1 if gate[1] == q[1] else 1
	var at := Vector2i(posmod(gate[0] + off.x * 14, Defs.WORLD_W), gate[1] + off.y * 14)
	# before: people in the streets
	s.day_time = NOON
	_hero_to(mid[0], mid[1], 0)
	await _wait(6.0)
	var tw = main.civ_layer._towns.get(sid)
	check(tw != null and _out_of_doors(tw) > 0, "people in the streets before")
	check(main.civ_layer.fight_text() == "", "no line")
	await _both("town_before")
	# the garrison comes out
	mine = TT._troops(s, 96, at.x, at.y)
	await _ticks(90)
	check(tf.fighting(sid), "soldiers near: a fight")
	if not tf.fighting(sid):
		return
	var r: Dictionary = tf.rows[sid]
	check(int(r.men) > 0, "%d defenders in %d squads" % [r.men, r.squads.size()])
	check(TW._news(s, s.civs.sets[sid].name) > 0, "news: %s" % [s.players[0].trade.news.slice(-3).map(func(e): return e.text)])
	_hero_to(gate[0], gate[1], 1)
	await _wait(4.0)
	await _both("garrison_gate")
	_hero_to(mid[0], mid[1], 3)
	await _ticks(300)
	await _wait(3.0)
	check(_out_of_doors(tw) == 0, "everybody indoors (%d out)" % _out_of_doors(tw))
	await _both("garrison_plaza")
	# through the gate, against a house near it
	var hi := -1
	for i in lay.buildings.size():
		if lay.buildings[i][0] == "house" and (hi < 0 or TF._house_dist(lay.buildings[i], gate[0], gate[1]) < TF._house_dist(lay.buildings[hi], gate[0], gate[1])):
			hi = i
	var h: Array = lay.buildings[hi]
	var top := Defs.tkey(h[1], h[2])
	for sq in mine:   # (the stance button of the army screen: they go after the crossbowmen who shoot at them)
		s.enqueue(CommandsArmy.squad_set(s.tick, sq, "stance", AD.Stance.AGGRESSIVE))
	s.apply_due()
	check(mine.all(func(q): return int(s.army.squads.stance[q]) == AD.Stance.AGGRESSIVE), "the squads are set to go after the enemy")
	_order("engage", h[1], h[2], mine.slice(0, 2))   # (all of them have it down in seconds: no time for a picture)
	if mine.size() > 2:   # the others stand between the house and the plaza
		_order("engage", posmod(h[1] + clampi(Defs.wrap_dx(mid[0], h[1]), -7, 7), Defs.WORLD_W), h[2] + clampi(mid[1] - h[2], -7, 7), mine.slice(2))
	_hero_to(h[1], h[2] + 4, 1)   # (from below: the squad buttons cover what is south of the hero)
	var t0: int = s.tick
	await _ticks(6000, func(): return tf.solid.dmg.has(sid) and int(tf.solid.dmg[sid].get(top, [0, 1])[0]) * 10 > int(tf.solid.dmg[sid].get(top, [0, 1])[1]) * 6)
	print("WARVIEW house %s after %d ticks: %s, defenders %d" % [h, s.tick - t0, tf.solid.dmg.get(sid, {}).get(top), r.men])
	check(tf.solid.dmg.get(sid, {}).has(top) and not tf.solid.fell(sid, top), "the house is being torn down by an order a player can give")
	s.paused = true
	await _wait(1.5)
	check(main.civ_layer._bars != null and main.civ_layer._bars.items.size() > 0, "a health bar")
	await _both("house_hurt")
	s.paused = false
	await _ticks(3000, func(): return tf.solid.fell(sid, top))
	check(tf.solid.fell(sid, top) and TW._news(s, "tore down a house in ") >= 1, "it fell, and it is news")
	await _wait(3.0)
	await _both("house_down")
	# a piece of the wall, as if they had come through there
	var fac: int = AD.player_faction(0)
	var w: Array = []
	for p in lay.walls:
		if String(p[2]) in ["h", "v"] and TF._dist(p[0], p[1], gate[0], gate[1]) in range(4, 9) and (w.is_empty() or TF._dist(p[0], p[1], w[0], w[1]) >= 2) and w.size() < 6:
			w.append_array([p[0], p[1]])
	print("WARVIEW wall pieces %s of faction %d" % [w, fac])
	for i in range(0, w.size(), 2):
		var k := Defs.tkey(w[i], w[i + 1])
		if s.town_fight.solid.walls._slot.has(k):
			var full: int = s.town_fight.solid.walls.hp[s.town_fight.solid.walls._slot[k]]
			s.town_fight.solid.walls.damage(w[i], w[i + 1], full / 2 if i == 0 else full * 2)
	await _ticks(60)
	_hero_to(gate[0], gate[1], 3)
	await _wait(4.0)
	await _both("wall_broken")
	# the plaza
	_order("engage", mid[0], mid[1])
	_hero_to(mid[0], mid[1], 4)
	await _ticks(1500, func(): return int(r.rally) != 0)
	check(int(r.rally) != 0 or int(r.men) == 0, "the garrison comes to the plaza")
	await _ticks(150)
	print("WARVIEW defenders at the plaza: %d of %d" % [_garrison_near(mid[0], mid[1], 10), r.men])
	await _both("plaza_fight")
	t0 = s.tick
	for i in 30:   # a player sends them on when they have stopped
		await _ticks(300, func(): return tf.seconds_left(sid) >= 0 and tf.seconds_left(sid) <= 45)
		if tf.seconds_left(sid) >= 0 and tf.seconds_left(sid) <= 45:
			break
		if tf.seconds_left(sid) < 0:
			_order("engage", mid[0], mid[1])
	print("WARVIEW %d ticks of fighting for the plaza, defenders %d" % [s.tick - t0, r.men])
	s.paused = true
	await _wait(1.0)
	for z in SIZES:
		await _size(z)
		await _wait(0.6)
		var left: int = tf.seconds_left(sid)
		check(left >= 0 and main.civ_layer.fight_text() == "Ours in %d s" % left, "'%s', the sim says %d" % [main.civ_layer.fight_text(), left])
		check(root.get_visible_rect().encloses(main.civ_layer._fight_box.get_global_rect()), "the line is on the screen: %s" % main.civ_layer._fight_box.get_global_rect())
		await _shot("ours_in")
	var us := Time.get_ticks_usec()
	for i in 600:
		main.civ_layer._update_fight(1.0 / 60.0)
	print("WARVIEW the view's fight part: %d us a frame" % ((Time.get_ticks_usec() - us) / 600))
	s.paused = false
	t0 = s.tick
	await _ticks(2400, func(): return int(r.won) != 0)
	check(int(r.won) != 0 and TW._news(s, "%s has fallen." % s.civs.sets[sid].name) == 1, "the town falls")
	check(s.town_fight.bags.size() > 0, "loot: %s" % [s.players[0].trade.news.slice(-4).map(func(e): return e.text)])
	await _both("fallen")
	check(main.civ_layer.fight_text() == "", "the line is gone")
	await _key(KEY_L)
	await _show_and_click(main.civ_desk.civs.rows.get(cid))
	await _both("tribute_offer")
	var off_: Dictionary = s.diplo.open_paper(cid, 0)
	check(int(off_.get("by", 0)) == 1 and int(off_.get("made", 0)) >= t0 and s.diplo.terms_text(s, off_).contains(" pays you "),
		"their offer is on the desk: %s" % ["" if off_.is_empty() else s.diplo.terms_text(s, off_)])
	await _key(KEY_L)
	# they leave: the people come out again, the house is still down
	TT._gone(s, mine)
	mine = []
	await _ticks(TF.LEAVE_TICKS + 90)
	check(not tf.fighting(sid), "over")
	await _wait(6.0)
	check(_out_of_doors(tw) > 0, "people come out again")
	_hero_to(h[1], h[2] + 4, 1)
	await _wait(3.0)
	await _both("after")
