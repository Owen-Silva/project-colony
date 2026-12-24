extends RefCounted
## Lane reach-3: the three ways a civilization's traders can come (Trade screen: By land / By ship / By plane). The
## buttons are pressed in a real Sim, and what the card says is compared with what the sim holds: the mark with
## Trade.mode_for, the times with Trade.eta_of, each grey reason with the sim's own refusal of the same command.
## And the search for a ship's route (ui/transport/trade_way.gd) in real worlds: every route it finds passes the
## sim's check with the real water, and no step holds a frame up.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Trade = preload("res://sim/trade.gd")
const Transport = preload("res://sim/transport/transport.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const Lines = preload("res://sim/transport/lines.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const LinesPanel = preload("res://ui/transport/lines_panel.gd")
const TradeWay = preload("res://ui/transport/trade_way.gd")
const TradeScreen = preload("res://ui/trade_screen.gd")
const Sea = preload("res://tests/test_trade_sea.gd")
const WR = preload("res://tests/test_water_route.gd")
const World = preload("res://sim/world.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")

const BID2 := 9002

## A search that takes two steps and answers with a straight route (the water is open in these tests).
class FakeJob:
	extends RefCounted
	var pts: Array = []
	var reason := 0
	var _left := 2
	var _a: Vector2i
	var _b: Vector2i
	func _init(a: Vector2i, b: Vector2i) -> void:
		_a = Sea._wrap(a + Vector2i(10, 0))
		_b = b
	func step(_budget: int) -> bool:
		_left -= 1
		if _left <= 0:
			pts = [_a, _b]
		return _left <= 0

## {s, tr, cid, scr, sent}: a world where I have met the nearest civ, and the Trade screen open on it. Commands
## reach the sim's queue; they are answered at s.apply_due().
static func _open(t, harbours: int, meet := true) -> Dictionary:
	var s = Sea._game()
	var cid := Sea._near(s)
	if meet:
		s.trade.meet(s, cid, "explored")
	if harbours > 0:
		Sea._port(s)
	if harbours > 1:
		var at := Sea._wrap(s.colony.home + Vector2i(-40, 0))
		s.transport.add_port(s, s.trade.pid, DT.P_HARBOUR, BID2, at, at)
	var scr = TradeScreen.new()
	scr.sim = s
	scr.ways.job_fn = func(_w, a, b): return FakeJob.new(a, b)
	t.root.add_child(scr)
	var sent: Array = []
	scr.command.connect(func(c): sent.append(c); s.enqueue(c))
	scr.open(s)
	return {"s": s, "tr": s.trade, "cid": cid, "scr": scr, "sent": sent}

static func _close(t, g: Dictionary) -> void:
	t.root.remove_child(g.scr)
	g.scr.queue_free()

static func _part(g: Dictionary) -> Dictionary:
	for p in g.scr._parts:
		if int(p.id) == int(g.cid):
			return p
	return {}

static func _note(g: Dictionary) -> String:
	var l: Label = _part(g).note
	return l.text if l.is_visible_in_tree() else ""

static func _marked(g: Dictionary) -> Array:
	var out: Array = []
	for m in _part(g).ways:
		if (_part(g).ways[m] as Button).button_pressed:
			out.append(m)
	return out

static func _frames(g: Dictionary, n: int) -> void:
	for i in n:
		g.scr.refresh(g.s)

## A real click: the engine flips a toggle first, then emits `pressed`.
static func _press(t, g: Dictionary, m: int) -> void:
	var b: Button = _part(g).ways[m]
	t.check(b.is_visible_in_tree() and not b.disabled, "%s can be pressed" % b.text)
	b.button_pressed = not b.button_pressed
	b.pressed.emit()

## The reason in the sim's own refusal event for this command.
static func _refusal(g: Dictionary, cmd: Dictionary) -> String:
	var s = g.s
	s.events.clear()
	s.enqueue(cmd)
	s.apply_due()
	for e in s.events:
		var x := String(e.text) if e is Dictionary else String(e)
		var i := x.find(" refused: ")
		if x.begins_with("Trade route to") and i > 0:
			return x.substr(i + 10).trim_suffix(".")
	return ""

func scene_test_ways_grey_with_the_sims_reason(t) -> void:
	var g := _open(t, 0)
	_frames(g, 3)
	var p := _part(g)
	t.check(_marked(g) == [DT.M_FOOT], "no route: by land is marked (%s)" % [_marked(g)])
	for m in [DT.M_SHIP, DT.M_PLANE]:
		var b: Button = p.ways[m]
		var why := _refusal(g, Trade.cmd_route(g.cid, m, 0, [], true))
		t.check(why != "", "the sim refuses %s" % b.text)
		t.check(b.disabled, "%s is grey" % b.text)
		t.check(_note(g).contains("%s: %s." % [b.text, why]), "%s says the sim's reason \"%s\" (%s)" % [b.text, why, _note(g)])
		t.check(b.tooltip_text == "%s: %s." % [b.text, why], "... and its tooltip too (%s)" % b.tooltip_text)
	t.check(not (p.ports[DT.M_SHIP] as Control).visible, "no harbour: no list")
	# too far to walk
	var d0: int = g.tr._dist[g.cid]
	g.tr._dist[g.cid] = Trade.CARAVAN_RANGE + 200
	g.tr.version += 1
	_frames(g, 1)
	t.check((p.ways[DT.M_FOOT] as Button).disabled and _marked(g) == [], "too far to walk: by land is grey, nothing is marked")
	t.check(_note(g).to_lower().contains(g.tr.far_text(g.cid)), "... and says so (%s)" % _note(g))
	g.tr._dist[g.cid] = d0
	_close(t, g)

func scene_test_ship_pressed_then_land(t) -> void:
	var g := _open(t, 1)
	var s = g.s
	var tr = g.tr
	var p := _part(g)
	var ship: Button = p.ways[DT.M_SHIP]
	g.scr.ways.clear()
	g.scr._fill_way(s, p)
	t.check(ship.disabled and _note(g).contains("Looking for a way by ship"), "the way is still being looked for (%s)" % _note(g))
	_frames(g, 3)
	t.check(not ship.disabled and not _note(g).contains("Looking"), "found: By ship can be pressed (%s)" % _note(g))
	t.check(_marked(g) == [DT.M_FOOT] and g.sent.is_empty(), "nothing is sent or marked by itself")
	_press(t, g, DT.M_SHIP)
	t.check(g.sent.size() == 1, "one command (%d)" % g.sent.size())
	if g.sent.is_empty():
		return
	var c: Dictionary = g.sent[0]
	var port: int = s.transport.ports_of(tr.pid)[0].id
	t.check(c.type == "trade" and c.op == "route" and int(c.mode) == DT.M_SHIP and int(c.port) == port and bool(c.force),
		"by ship, my harbour, and by ship only (%s)" % [c])
	t.check(_marked(g) == [DT.M_FOOT] and _note(g).contains("Asking for trade by ship"), "asked: the mark waits for the sim (%s)" % _note(g))
	t.check(ship.disabled, "no second press while waiting")
	s.apply_due()
	_frames(g, 1)
	t.check(int(tr.mode_for(s, g.cid)) == DT.M_SHIP and _marked(g) == [DT.M_SHIP], "the sim took it: By ship is marked (%s)" % [_marked(g)])
	t.check(not _note(g).contains("Asking"), "answered (%s)" % _note(g))
	var want := "One way: by land %s, by ship %s." % [LinesPanel.eta_text(tr.eta_of(s, g.cid, DT.M_FOOT)), LinesPanel.eta_text(tr.eta_of(s, g.cid, DT.M_SHIP))]
	t.check((p.times as Label).text == want, "times = the sim's (%s / %s)" % [(p.times as Label).text, want])
	_press(t, g, DT.M_SHIP)
	t.check(g.sent.size() == 1 and _marked(g) == [DT.M_SHIP], "pressing the way in use sends nothing")
	_press(t, g, DT.M_FOOT)
	t.check(g.sent.size() == 2 and int(g.sent[1].mode) == DT.M_FOOT, "back to land")
	s.apply_due()
	_frames(g, 1)
	t.check(not tr.routes.has(g.cid) and _marked(g) == [DT.M_FOOT], "by land again")
	_close(t, g)

func scene_test_ship_not_answered(t) -> void:
	var g := _open(t, 1)
	_frames(g, 4)
	_press(t, g, DT.M_SHIP)
	_frames(g, 3)
	t.check(_note(g).contains("Asking for trade by ship"), "still asking")
	g.scr._asked[g.cid].until = 0
	_frames(g, 1)
	t.check(not _note(g).contains("Asking") and _marked(g) == [DT.M_FOOT] and not (_part(g).ways[DT.M_SHIP] as Button).disabled,
		"the time is over: the sim's state, ready for another press (%s)" % _note(g))
	# the harbour goes while the press is under way: the sim says no, the card gives its reason
	_press(t, g, DT.M_SHIP)
	g.s.transport.remove_port(g.s, Sea.BID)
	g.s.apply_due()
	_frames(g, 1)
	t.check(int(g.tr.last_reason) != 0 and _note(g).contains(Trade.route_reason_text(int(g.tr.last_reason), DT.M_SHIP)),
		"refused, with the reason (%s)" % _note(g))
	t.check(_marked(g) == [DT.M_FOOT], "still by land")
	_close(t, g)

## Lane reach-fix: two civs asked in the same tick, one refused. The refusal stands on that civ's card only, whichever
## of the two the sim answered last.
func scene_test_refusal_on_its_own_card(t) -> void:
	for k in 2:
		var g := _open(t, 2)
		var s = g.s
		var tr = g.tr
		var other := -1
		var bd := 1 << 30
		for id in s.civs.civ_ids():
			var d: int = tr.dist_of(id)
			if int(id) != int(g.cid) and s.civs.life.civ[id].alive and d >= 0 and d < bd:
				bd = d
				other = int(id)
		tr.meet(s, other, "explored")
		var h: Dictionary = g.duplicate()
		h.cid = other
		var far_port := int(TradeWay.ports(s, tr, DT.M_SHIP)[1][1])
		g.scr._port_of[[other, DT.M_SHIP]] = far_port
		_frames(g, 12)
		for one in ([g, h] if k == 0 else [h, g]):
			_press(t, one, DT.M_SHIP)
		t.check(g.sent.size() == 2, "both asked (%d)" % g.sent.size())
		s.transport.remove_port(s, BID2)
		s.apply_due()
		_frames(g, 1)
		t.check(tr.routes.has(g.cid) and not tr.routes.has(other), "one taken, one refused")
		var why: String = Trade.route_reason_text(Lines.R_NO_PORT, DT.M_SHIP)
		t.check(_note(h).contains("By ship: %s." % why), "%d: the refused one says why (%s)" % [k, _note(h)])
		t.check(not _note(g).contains("By ship"), "%d: the other one says nothing about it (%s)" % [k, _note(g)])
		_close(t, g)

func scene_test_two_harbours(t) -> void:
	var g := _open(t, 2)
	_frames(g, 6)
	var s = g.s
	var o: OptionButton = _part(g).ports[DT.M_SHIP]
	t.check(o.is_visible_in_tree() and o.item_count == 2, "two harbours: a list (%d)" % o.item_count)
	if o.item_count < 2:
		return
	var d: Array = []
	for i in 2:
		d.append(Trade.road_tiles(s.transport.port(o.get_item_id(i)).land, s.colony.home))
	t.check(d[0] < d[1] and o.selected == 0, "nearest first and chosen (%s)" % [d])
	t.check(o.get_item_text(0) == "%s (%d tiles away)" % [s.transport.port_name(o.get_item_id(0)), d[0]], "named as elsewhere (%s)" % o.get_item_text(0))
	_press(t, g, DT.M_SHIP)
	s.apply_due()
	_frames(g, 1)
	t.check(int(g.tr.routes[g.cid].port) == o.get_item_id(0), "the nearest one is used")
	o.select(1)
	o.item_selected.emit(1)
	t.check(g.sent.size() == 1 and _note(g).contains("Looking for a way to %s..." % LinesPanel.port_label(s, o.get_item_id(1))),
		"its way is looked for first, and the card says so (%s)" % _note(g))
	_frames(g, 6)
	t.check(g.sent.size() == 2 and int(g.sent[1].port) == o.get_item_id(1), "found: sent by itself, once (%d)" % g.sent.size())
	s.apply_due()
	_frames(g, 2)
	t.check(g.sent.size() == 2 and int(g.tr.routes[g.cid].port) == o.get_item_id(1) and o.selected == 1, "the other harbour is used (%d sent)" % g.sent.size())
	# that harbour is lost
	s.transport.remove_port(s, BID2)
	g.tr.version += 1
	_frames(g, 6)
	t.check(int(g.tr.mode_for(s, g.cid)) == DT.M_FOOT and _marked(g) == [DT.M_FOOT], "the sim falls back to land")
	t.check(_note(g).contains("By ship does not work now: ") and _note(g).contains("They come by land."), "the card says so (%s)" % _note(g))
	t.check(not (_part(g).ways[DT.M_SHIP] as Button).disabled, "my other harbour can still be used")
	_close(t, g)

## Lane left-ui: a search that takes long counts its seconds on the card, can be stopped there and started again. A stopped
## one costs nothing more, and the next card's search takes its place.
func scene_test_long_search_shows_and_stops(t) -> void:
	var g := _open(t, 1)
	var scr = g.scr
	scr.ways.clear()
	var jobs: Array = []
	scr.ways.job_fn = func(_w, a, b):
		var j := FakeJob.new(a, b)
		j._left = 1 << 30
		jobs.append(j)
		return j
	g.tr.version += 1
	_frames(g, 2)
	var stop := g.scr.find_child("WayStop", true, false) as Button
	t.check(stop != null and stop.is_visible_in_tree() and stop.text == "Stop looking", "a search can be stopped on its card")
	if stop == null:
		return
	t.check(_note(g).contains("Looking for a way by ship...") and not _note(g).contains(" so far"), "it has just begun (%s)" % _note(g))
	scr.ways._run_t0 -= 12000
	_frames(g, 1)
	t.check(_note(g).contains("Looking for a way by ship... 12 s so far"), "it counts (%s)" % _note(g))
	scr.ways._run_t0 -= 3000
	_frames(g, 1)
	t.check(_note(g).contains("15 s so far"), "... and goes on counting (%s)" % _note(g))
	stop.pressed.emit()
	_frames(g, 5)
	t.check(not scr.ways.busy() and jobs.size() == 1, "stopped: nothing searches any more (%d searches)" % jobs.size())
	t.check(_note(g).contains("By ship: you stopped the search.") and (_part(g).ways[DT.M_SHIP] as Button).disabled, "the card says so (%s)" % _note(g))
	t.check(stop.is_visible_in_tree() and stop.text == "Look again", "it can be started again (%s)" % stop.text)
	t.check(g.sent.is_empty(), "no command is sent for any of it")
	scr.ways.job_fn = func(_w, a, b): return FakeJob.new(a, b)
	stop.pressed.emit()
	_frames(g, 6)
	t.check(not (_part(g).ways[DT.M_SHIP] as Button).disabled and not stop.visible, "looked again: the way is found, the button goes (%s)" % _note(g))
	_close(t, g)

## The real search, stopped in the middle: its memory is cleared in small steps, it leaves no answer, the next one runs.
func test_real_search_stopped(t) -> void:
	var s = Sim.new()
	s.new_game(4242, -1, -1, Sim.GEN_GAME)
	var tr = s.trade
	var berth := _berth(s.world, s.colony.home)
	t.check(berth.x >= 0, "big water near home")
	if berth.x < 0:
		return
	s.transport = Transport.new()
	var port: int = s.transport.add_port(s, tr.pid, DT.P_HARBOUR, Sea.BID, berth, s.colony.home)
	var tw := TradeWay.new()
	var stopped := 0
	for cid in s.civs.civ_ids():
		if stopped >= 3 or not s.civs.life.civ[cid].alive:
			continue
		tr.meet(s, cid, "explored")
		if int(tw.way(s, tr, cid, DT.M_SHIP, port).st) != TradeWay.FINDING:
			continue
		for i in 5 + 40 * stopped:
			if tw.busy():
				tw.step()
		if not tw.busy():
			continue
		t.check(tw.secs(cid, port) >= 0 and tw.secs(cid + 1, port) == -1, "it knows whose search is on")
		tw.stop(cid, port)
		stopped += 1
		var n := 0
		while tw.busy() and n < 3000:
			tw.step()
			n += 1
		t.check(not tw.busy(), "civ %d: cleared up in %d steps" % [cid, n])
		t.check(int(tw.way(s, tr, cid, DT.M_SHIP, port).st) == TradeWay.OFF and not tw.busy(), "asked again: still off, no search")
		tw.resume(cid, port)
		t.check(int(tw.way(s, tr, cid, DT.M_SHIP, port).st) == TradeWay.FINDING and tw.busy(), "resumed: it looks again")
		tw.stop(cid, port)
		while tw.busy() and n < 6000:
			tw.step()
			n += 1
	t.check(stopped > 0, "%d searches stopped" % stopped)

## Lane reach-fix: a pick is sent once its way is known, unless the player changed his mind before that.
func scene_test_picked_away_again(t) -> void:
	for k in 4:
		var g := _open(t, 2)
		_frames(g, 6)
		var s = g.s
		var o: OptionButton = _part(g).ports[DT.M_SHIP]
		var near := o.get_item_id(0)
		var other := o.get_item_id(1)
		_press(t, g, DT.M_SHIP)
		if k < 3:
			s.apply_due()
			_frames(g, 1)
		o.select(1)
		o.item_selected.emit(1)
		match k:
			0:                                    # back to the one in use
				o.select(0)
				o.item_selected.emit(0)
				_frames(g, 8)
				t.check(g.sent.size() == 1 and g.scr._want.is_empty() and not _note(g).contains("Looking"), "back again: nothing is sent (%d, %s)" % [g.sent.size(), _note(g)])
			1:                                    # by land instead
				_press(t, g, DT.M_FOOT)
				s.apply_due()
				_frames(g, 8)
				t.check(g.sent.size() == 2 and int(g.sent[1].mode) == DT.M_FOOT and not g.tr.routes.has(g.cid), "by land: only that is sent (%d)" % g.sent.size())
			2:                                    # the screen closed at once
				g.scr.close()
				for i in 6:
					g.scr._process(0.0)
				t.check(g.sent.size() == 2 and int(g.sent[1].port) == other, "closed: still sent (%d)" % g.sent.size())
			3:                                    # picked while the first press waits for the sim
				_frames(g, 8)
				t.check(g.sent.size() == 1 and int(g.sent[0].port) == near, "the first press first (%d)" % g.sent.size())
				s.apply_due()
				_frames(g, 8)
				s.apply_due()
				_frames(g, 1)
				t.check(g.sent.size() == 2 and int(g.tr.routes[g.cid].port) == other, "then the pick (%d)" % g.sent.size())
		_close(t, g)

func scene_test_by_plane(t) -> void:
	var g := _open(t, 0)
	Sea._port(g.s, DT.P_AIRPORT)
	var s = g.s
	g.tr.version += 1
	_frames(g, 1)
	_press(t, g, DT.M_PLANE)
	s.apply_due()
	_frames(g, 1)
	t.check(_marked(g) == [DT.M_PLANE] and int(g.tr.mode_for(s, g.cid)) == DT.M_PLANE, "by plane")
	t.check((_part(g).times as Label).text.contains("by plane %s" % LinesPanel.eta_text(g.tr.eta_of(s, g.cid, DT.M_PLANE))), "its time (%s)" % (_part(g).times as Label).text)
	t.check((_part(g).ways[DT.M_SHIP] as Button).disabled and _note(g).contains("By ship: "), "an airport is no harbour (%s)" % _note(g))
	_close(t, g)

## A trip by ship or plane is never called a caravan: the card, the news and the toasts, from leaving to coming home.
func test_trip_words(t) -> void:
	for mode in [DT.M_SHIP, DT.M_PLANE]:
		var s = Sea._game()
		var tr = s.trade
		var cid := Sea._near(s)
		tr.meet(s, cid, "explored")
		Sea._prime(s, cid)
		var port := Sea._port(s, DT.P_HARBOUR if mode == DT.M_SHIP else DT.P_AIRPORT)
		Sea._route(s, cid, port, true, mode)
		tr.far_ticks = 1
		# a plane carries light goods only: light things to sell, and bread to buy (they must know how to bake it)
		s.civs.life.civ[cid].tech = maxi(3, int(s.civs.life.civ[cid].tech))
		s.colony.sandbox = true
		for r in Defs.RES_COUNT:
			var food: bool = s.colony.is_food(r)
			var light: bool = DT.is_light(r) and not food
			s.enqueue(Trade.cmd_policy(r, 3000 if food else 0, light, food))
			s.colony.stock[r] = 300 if light else 0
		s.apply_due()
		var word := "trading ship" if mode == DT.M_SHIP else "trading plane"
		var idle: String = tr.summary_of(s, cid).state
		t.check(idle == "no %s on the way" % word, "nothing on the way: %s" % idle)
		var plan: Dictionary = tr.plan(s, cid, s.tick)
		t.check(bool(plan.ok), "a deal")
		if not bool(plan.ok):
			continue
		var n0: int = tr.news.size()
		s.events.clear()
		tr._dispatch(s, cid, plan, s.tick)
		tr._update_due()
		var seen := {}
		var guard := 0
		while not tr.caravans.is_empty() and guard < 400000:
			guard += 1
			var leg := String(tr.caravans[0].leg)
			if not seen.has(leg):
				seen[leg] = tr.summary_of(s, cid).state
			s.tick = maxi(s.tick, tr.next_due)
			tr.step(s)
		t.check(seen.size() >= 6, "every leg seen (%s)" % [seen])
		for leg in seen:
			t.check(not String(seen[leg]).contains("caravan") and String(seen[leg]).contains(word.get_slice(" ", 1)), "%s: %s" % [leg, seen[leg]])
		var left := false
		for n in tr.news.slice(n0):
			t.check(not String(n.text).to_lower().contains("caravan"), "news: %s" % n.text)
			left = left or String(n.text).begins_with("A %s left " % word)
		t.check(left, "news: a %s left" % word)
		var toast := false
		for e in s.events:
			var x := String(e.text) if e is Dictionary else String(e)
			toast = toast or x.begins_with("T%s from " % word.substr(1))
			t.check(not x.begins_with("Caravan from"), "toast: %s" % x)
		t.check(toast, "toast: a %s's deal" % word)

## A harbour's berth in a big water round `home` (looks every 8 tiles, then walks back to the shore), or (-1, -1).
static func _berth(w, home: Vector2i) -> Vector2i:
	for r in range(8, 1000, 8):
		for k in range(-r, r + 1, 8):
			for q: Vector2i in [Vector2i(k, -r), Vector2i(k, r), Vector2i(-r, k), Vector2i(r, k)]:
				var v := Sea._wrap(home + q)
				if int(w.terrain_peek(v.x, v.y)) != Defs.Terrain.WATER or WaterRoute.component_of(w, v) != WaterRoute.BIG_BODY:
					continue
				for i in 8:
					var u := Sea._wrap(v - Vector2i(signi(q.x) if absi(q.x) >= absi(q.y) else 0, signi(q.y) if absi(q.y) > absi(q.x) else 0))
					if int(w.terrain_peek(u.x, u.y)) != Defs.Terrain.WATER or WaterRoute.component_of(w, u) != WaterRoute.BIG_BODY:
						break
					v = u
				return v
	return Vector2i(-1, -1)

## What the search is at (for the slow steps' print).
static func _doing(tw) -> String:
	var j = tw._run
	if j == null:
		return "over"
	if j._old != null:
		return "clearing"
	if j._plan != null:
		return "plan phase %d stage %d" % [j._plan._phase, j._plan._fs]
	return "body" if j._body == -2 or j._fl != null else "shore"

func test_real_water_routes(t) -> void:
	var found := 0
	var worst := 0
	var worst_all := 0
	var worst_ask := 0
	var worst_sim := 0
	var all_steps := 0
	var slow_steps := 0                              # over 4 ms
	var bench := {"whole": [], "step": 0, "steps": 0, "slow": 0, "ask": 0, "tiles": 0, "pts": 0}
	for seed in [4242, 6330, 77]:
		var s = Sim.new()
		s.new_game(seed, -1, -1, Sim.GEN_GAME)       # the kind of world the game makes: continents and seas
		var tr = s.trade
		var berth := _berth(s.world, s.colony.home)
		if berth.x < 0:
			print("reach3 seed %d: no big water near home" % seed)
			continue
		s.transport = Transport.new()
		var port: int = s.transport.add_port(s, tr.pid, DT.P_HARBOUR, Sea.BID, berth, s.colony.home)
		var tw := TradeWay.new()
		var n := 0
		for cid in s.civs.civ_ids():
			if n >= 12 or not s.civs.life.civ[cid].alive:
				continue
			n += 1
			tr.meet(s, cid, "explored")
			var t0 := Time.get_ticks_usec()
			var steps := 0
			var w: Dictionary = tw.way(s, tr, cid, DT.M_SHIP, port)
			var longest := 0
			while int(w.st) == TradeWay.FINDING and steps < 20000:
				steps += 1
				tw.worst_us = 0
				var doing := _doing(tw)
				tw.step()
				if tw.worst_us > 4000:
					print("reach3 slow step %d us: %s, then %s" % [tw.worst_us, doing, _doing(tw)])
				longest = maxi(longest, tw.worst_us)
				slow_steps += 1 if tw.worst_us > 4000 else 0
				var t1 := Time.get_ticks_usec()
				w = tw.way(s, tr, cid, DT.M_SHIP, port)
				worst_ask = maxi(worst_ask, Time.get_ticks_usec() - t1)
			all_steps += steps
			var us := Time.get_ticks_usec() - t0
			worst = maxi(worst, longest)
			worst_all = maxi(worst_all, us)
			t.check(int(w.st) != TradeWay.FINDING, "seed %d civ %d: the search ends (%d steps)" % [seed, cid, steps])
			print("reach3 seed %d civ %d: %s, %d points, %d steps, longest %d us, all %d us" % [seed, cid,
				"ok" if int(w.st) == TradeWay.OK else Trade.route_reason_text(int(w.rc), DT.M_SHIP), w.rec.pts.size(), steps, longest, us])
			if int(w.st) == TradeWay.OK:
				found += 1
				s.enqueue(Trade.cmd_route(cid, DT.M_SHIP, port, w.rec.pts, true))
				s.apply_due()
				var t2 := Time.get_ticks_usec()
				tr.mode_for(s, cid)
				worst_sim = maxi(worst_sim, Time.get_ticks_usec() - t2)
				t.check(int(tr.last_reason) == 0 and tr.routes.has(cid), "seed %d civ %d: the sim takes the route (%d)" % [seed, cid, tr.last_reason])
				_water_edit(t, s, tr, cid)
				_pieces(t, s, tr, cid, bench)
	bench.whole.sort()
	print("reach3 following a known way again: %d ways, in one go %d..%d us (middle %d), in pieces the longest %d us, %d of %d steps over 3.5 ms, longest question %d us, longest way %d tiles, %d points" % [
		bench.whole.size() / 4, bench.whole[0], bench.whole[-1], bench.whole[bench.whole.size() / 2], bench.step, bench.slow, bench.steps, bench.ask, bench.tiles, bench.pts])
	t.check(bench.step < 16000 and bench.ask < 16000, "following it in pieces holds no frame up (%d, %d us)" % [bench.step, bench.ask])
	print("reach3 found %d routes, longest step %d us, %d of %d steps over 4 ms, longest search %d us, asking again %d us, mode_for %d us" % [
		found, worst, slow_steps, all_steps, worst_all, worst_ask, worst_sim])
	t.check(found > 0, "some civs can come by ship (%d)" % found)
	t.check(worst < 16000, "no step holds a frame up (%d us)" % worst)
	t.check(slow_steps * 100 <= all_steps, "a step stays under 4 ms (%d of %d did not)" % [slow_steps, all_steps])
	t.check(worst_ask < 16000, "asking with the way known holds no frame up (%d us)" % worst_ask)
	t.check(worst_sim < 4000, "the sim does not follow the way again each time it is asked (%d us)" % worst_sim)

## Lane reach-fix: the shore nearest their capital has a way that is too long, a shore further on has a shorter one.
## The search goes on to it (it used to stop at the first one), at most TRIES shores in all.
func test_too_long_from_the_nearest_shore(t) -> void:
	var w := World.new(7)
	WR.paint(w, 1040, 4000, 1200, 4120, Defs.Terrain.GRASS)
	WR.paint(w, 1094, 4040, 1096, 4082, Defs.Terrain.WATER)
	WR.paint(w, 1094, 4080, 1160, 4082, Defs.Terrain.WATER)
	var cap := Vector2i(1100, 4050)
	var berth := Vector2i(1158, 4081)
	var first = _shore_job(w, cap, berth, -1)
	t.check(first.pts.size() >= 2 and first.tries == 1, "the nearest shore has a way (%s, %d tries)" % [first.pts, first.tries])
	if first.pts.size() < 2:
		return
	var full: int = WaterRoute.length_of(w, first.pts)
	var next = _shore_job(w, cap, berth, full - 1)
	t.check(next.pts.size() >= 2 and next.pts[0] != first.pts[0], "one tile too long: the next shore is used (%s)" % [next.pts])
	t.check(next.tries >= 2 and next.tries <= TradeWay.TRIES, "tries %d" % next.tries)
	if next.pts.size() >= 2:
		t.check(WaterRoute.length_of(w, next.pts) < full and next.reason == Lines.R_OK, "and it is short enough")
	var none = _shore_job(w, cap, berth, 5)
	t.check(none.pts.is_empty() and none.reason == Lines.R_FAR, "too long from every shore: still says so (%d)" % none.reason)
	t.check(none.tries <= TradeWay.TRIES, "and the search ends (%d tries)" % none.tries)

static func _shore_job(w, cap: Vector2i, berth: Vector2i, longest: int):
	var j := TradeWay.SeaJob.new(w, cap, berth)
	if longest >= 0:
		j._range = longest
	for i in 20000:
		if j.step(TradeWay.STEP_US):
			break
	return j

## Lane reach-fix: the screen never follows a whole way in one go, and gets the sim's answer: for the way as it is, with
## land in it, with a tight spot in it, and with both (land counts first, also when it comes later).
func _pieces(t, s, tr, cid: int, bench: Dictionary) -> void:
	var r: Dictionary = tr.routes[cid]
	var tiles := WaterRoute.tiles_of(r.pts)
	bench.tiles = maxi(bench.tiles, tiles.size())
	bench.pts = maxi(bench.pts, r.pts.size())
	var tight := Defs.key_tile(tiles[tiles.size() / 3])
	var land := Defs.key_tile(tiles[tiles.size() * 3 / 4])
	for k in 4:
		var was := []
		var put := []
		if k & 1:
			put.append(land)
		if k & 2:
			for q: Vector2i in [Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
				put.append(Sea._wrap(tight + q))
		for v: Vector2i in put:
			was.append(s.world.terrain_peek(v.x, v.y))
			s.world.set_tile(v.x, v.y, Defs.Terrain.GRASS)
		tr._water_seen = []
		tr._water_ok = {}
		var tw := TradeWay.new()
		var got := TradeWay.UNKNOWN
		var asked := 0
		while got == TradeWay.UNKNOWN and asked < 2000:
			var t0 := Time.get_ticks_usec()
			got = tw.check(s, tr, cid, r)
			bench.ask = maxi(bench.ask, Time.get_ticks_usec() - t0)
			asked += 1
			if got == TradeWay.UNKNOWN:
				tw.worst_us = 0
				tw.step()
				bench.step = maxi(bench.step, tw.worst_us)
				bench.steps += 1
				bench.slow += 1 if tw.worst_us > 3500 else 0
		t.check(asked > 1 and tr._water_ok.is_empty(), "civ %d, %d: not followed in the question itself, nothing written into the sim" % [cid, k])
		var mode := tw.mode_now(s, tr, cid)
		var t1 := Time.get_ticks_usec()
		var want: int = tr.route_check(s, cid, r)
		bench.whole.append(Time.get_ticks_usec() - t1)
		t.check(got == want, "civ %d, %d: in pieces %d, the sim %d" % [cid, k, got, want])
		t.check((want == 0) == (k == 0) and mode == int(tr.mode_for(s, cid)), "civ %d, %d: the way is judged (%d), mode %d" % [cid, k, want, mode])
		for i in range(put.size() - 1, -1, -1):
			s.world.set_tile(put[i].x, put[i].y, was[i])

## Lane reach-fix: the Trade screen opened on a loaded game (the sim remembers no way yet): it fills by itself without
## one frame that follows the whole way, and a press in the first frame is not lost.
func scene_test_known_way_followed_in_pieces(t) -> void:
	var s = Sim.new()
	s.new_game(4242, -1, -1, Sim.GEN_GAME)
	var tr = s.trade
	s.transport = Transport.new()
	var port: int = s.transport.add_port(s, tr.pid, DT.P_HARBOUR, Sea.BID, _berth(s.world, s.colony.home), s.colony.home)
	var tw := TradeWay.new()
	var cid := -1
	for id in s.civs.civ_ids():
		if cid != -1 or not s.civs.life.civ[id].alive:
			continue
		tr.meet(s, id, "explored")
		var w: Dictionary = tw.way(s, tr, id, DT.M_SHIP, port)
		while int(w.st) == TradeWay.FINDING:
			tw.step()
			w = tw.way(s, tr, id, DT.M_SHIP, port)
		if int(w.st) == TradeWay.OK:
			cid = int(id)
			s.enqueue(Trade.cmd_route(id, DT.M_SHIP, port, w.rec.pts, true))
			s.apply_due()
	t.check(tr.routes.has(cid), "a civ comes by ship")
	if not tr.routes.has(cid):
		return
	tr._water_seen = []
	tr._water_ok = {}
	var scr = TradeScreen.new()
	scr.sim = s
	t.root.add_child(scr)
	var g := {"s": s, "tr": tr, "cid": cid, "scr": scr, "sent": []}
	scr.open(s)
	t.check(_note(g).contains("Checking the ways here...") and _marked(g) == [], "first it is being checked (%s)" % _note(g))
	var n := 0
	while not _part(g).has("full") and n < 5000:
		n += 1
		scr.ways.worst_us = 0
		_frames(g, 1)
	_frames(g, 1)
	t.check(n > 0 and _marked(g) == [DT.M_SHIP] and not _note(g).contains("Checking"), "then by ship is marked (%d frames, %s)" % [n, _note(g)])
	t.check((_part(g).times as Label).text.contains("by ship"), "with its time (%s)" % (_part(g).times as Label).text)
	t.check(tr._water_ok.is_empty(), "no frame followed it in one go")
	_close(t, g)

## Lane reach-fix: the lines window too: the planned way is followed over some frames, with the sim's answer, and land put
## in it since is seen the next time the window judges it.
func scene_test_lines_window_follows_in_pieces(t) -> void:
	var s = Sim.new()
	s.new_game(4242, -1, -1, Sim.GEN_GAME)
	var tr = s.trade
	s.transport = Transport.new()
	s.transport.water = WaterRoute
	var home := _berth(s.world, s.colony.home)
	var a: int = s.transport.add_port(s, tr.pid, DT.P_HARBOUR, Sea.BID, home, s.colony.home)
	var tw := TradeWay.new()
	var far := []                                    # the longest of a few ways: its other end gets a harbour of mine
	var n := 0
	for id in s.civs.civ_ids():
		if n >= 6 or not s.civs.life.civ[id].alive:
			continue
		n += 1
		tr.meet(s, id, "explored")
		var w: Dictionary = tw.way(s, tr, id, DT.M_SHIP, a)
		while int(w.st) == TradeWay.FINDING:
			tw.step()
			w = tw.way(s, tr, id, DT.M_SHIP, a)
		if int(w.st) == TradeWay.OK and (far.is_empty() or WaterRoute.length_of(s.world, w.rec.pts) > WaterRoute.length_of(s.world, far)):
			far = w.rec.pts
	t.check(not far.is_empty(), "a way over the sea")
	if far.is_empty():
		return
	s.transport.add_port(s, tr.pid, DT.P_HARBOUR, BID2, far[0], far[0])
	for e in DT.vdef(DT.V_SHIP).cost:
		s.colony.stock[int(e[0])] = int(e[1]) + int(s.colony.stock_reserved[int(e[0])])
	var p = LinesPanel.new()
	t.root.add_child(p)
	p.open(s, a)
	p.v_pick.select(p.vkinds.find(DT.V_SHIP))
	p._vessel_changed()
	var run := func() -> Array:                      # [frames it was followed over, the longest of them in us]
		var out := [0, 0]
		for i in 20000:
			if p.code != -1:
				break
			var follows: bool = p._plan != null and p._plan.done
			var t0 := Time.get_ticks_usec()
			p._process(0.0)
			if follows:
				out = [out[0] + 1, maxi(out[1], Time.get_ticks_usec() - t0)]
		return out
	var got: Array = run.call()
	var pts: Array = p.route_pts.duplicate()
	t.check(p.code == Lines.R_OK and not p.send_btn.disabled and pts.size() > 1, "the way is found and good (%d, '%s')" % [p.code, p.preview.text])
	t.check(got[0] > 0, "it is not followed in the frame that ends the search")
	if pts.size() > 1:
		var t1 := Time.get_ticks_usec()
		var whole: int = Lines.check_route(s.world, WaterRoute, DT.V_SHIP, pts)
		print("reach3 lines window: %d tiles, in one go %d us, now %d frames, the longest %d us" % [
			WaterRoute.length_of(s.world, pts), Time.get_ticks_usec() - t1, got[0], got[1]])
		t.check(whole == p.code, "as the sim says (%d)" % whole)
		p._restate()
		t.check(p.code == Lines.R_OK, "another good picked: known at once")
		var tiles := WaterRoute.tiles_of(pts)
		var v := Defs.key_tile(tiles[tiles.size() / 2])
		var was: int = s.world.terrain_peek(v.x, v.y)
		s.world.set_tile(v.x, v.y, Defs.Terrain.GRASS)
		p._restate()
		run.call()
		t.check(p.code == Lines.R_BLOCKED and p.send_btn.disabled and p.preview.text == LinesPanel.refusal(Lines.R_BLOCKED, DT.V_SHIP),
			"land in the way shuts it (%d, '%s')" % [p.code, p.preview.text])
		s.world.set_tile(v.x, v.y, was)
		p._restate()
		run.call()
		t.check(p.code == Lines.R_OK and not p.send_btn.disabled, "water again opens it (%d)" % p.code)
	p.free()

## A route's check is remembered, never past a change of the water: land on the way shuts it at once, water again opens it.
func _water_edit(t, s, tr, cid: int) -> void:
	var r: Dictionary = tr.routes[cid]
	var tiles := WaterRoute.tiles_of(r.pts)
	var v := Defs.key_tile(tiles[tiles.size() / 2])
	var fresh := func() -> int: return Lines.check_route(s.world, WaterRoute, DT.V_SHIP, r.pts)
	var was: int = s.world.terrain_peek(v.x, v.y)
	t.check(tr.route_check(s, cid, r) == 0, "civ %d: the way is good" % cid)
	s.world.set_tile(v.x, v.y, Defs.Terrain.GRASS)
	var shut: int = tr.route_check(s, cid, r)
	t.check(shut == Lines.R_BLOCKED and shut == fresh.call(), "civ %d: land at %s shuts it (%d, fresh %d)" % [cid, v, shut, fresh.call()])
	s.world.set_tile(v.x, v.y, was)
	t.check(tr.route_check(s, cid, r) == 0 and fresh.call() == 0, "civ %d: water again opens it" % cid)

## The sliced walk through a water body gives the same id as the planner's own, however small the slices.
func test_sliced_water_ids(t) -> void:
	var a = Sim.new()
	a.new_game(4242, -1, -1, Sim.GEN_GAME)
	var b = Sim.new()
	b.new_game(4242, -1, -1, Sim.GEN_GAME)
	var n := 0
	var waters := {}
	for i in 4000:
		var v := Vector2i(posmod(i * 7919, Defs.WORLD_W), 2 + (i * 104729) % (Defs.WORLD_H - 4))
		if n >= 25 or int(a.world.terrain_peek(v.x, v.y)) != Defs.Terrain.WATER:
			continue
		n += 1
		var want: int = WaterRoute.component_of(a.world, v)
		var job := TradeWay.SeaJob.new(b.world, v, v)
		var got := -2
		var calls := 0
		while got == -2 and calls < 200000:
			calls += 1
			got = job._body_of(v, 0)                       # no time at all: one piece of work a call
		waters[want] = true
		t.check(got == want, "%s: water %d, in slices %d (%d calls)" % [v, want, got, calls])
	t.check(n >= 10 and waters.size() >= 2, "enough waters looked at (%d tiles, %d waters)" % [n, waters.size()])

## How many lines of text stand whole in the civ list, scrolled to its top.
static func _lines_seen(scr) -> int:
	var list: Rect2 = scr.civ_scroll.get_global_rect()
	var tops := []
	for l: Label in scr.civ_box.find_children("*", "Label", true, false):
		if not l.is_visible_in_tree() or l.text == "":
			continue
		var r := l.get_global_rect()
		var n := maxi(1, l.get_line_count())
		var h := r.size.y / n
		for i in n:
			var y := r.position.y + i * h
			if y < list.position.y - 1.0 or y + h > list.end.y + 1.0:
				continue
			if not tops.any(func(o): return absf(o - y) < h * 0.6):
				tops.append(y)
	return tops.size()

## The panel and every shown button in it: what the desktop page must keep.
static func _sizes(scr) -> Array:
	var out := [Rect2i(scr.panel.get_global_rect())]
	for b: BaseButton in scr.panel.find_children("*", "BaseButton", true, false):
		if b.is_visible_in_tree():
			out.append(Rect2i(b.get_global_rect()))
	return out

## The phone page's buttons a thumb can hit, and Sell / Buy over theirs.
func _thumb_checks(t, scr, vp: Vector2i) -> void:
	var least := 24.0 * GameTheme.ui_scale
	var small := []
	for b: BaseButton in scr.panel.find_children("*", "BaseButton", true, false):
		if b.is_visible_in_tree() and (b.size.x < least or b.size.y < least):
			small.append("%s %s" % [b.get("text"), b.size])
	t.check(small.is_empty(), "%s: too small for a thumb: %d, %s" % [vp, small.size(), small.slice(0, 4)])
	for word: String in ["Sell", "Buy"]:
		var b: Button = scr.levers[0][word.to_lower()]
		for l: Label in scr.panel.find_children("*", "Label", true, false):
			if l.text == word and l.is_visible_in_tree():
				var off := l.get_global_rect().get_center().x - b.get_global_rect().get_center().x
				t.check(absf(off) <= 2.0, "%s: '%s' stands %d px off its buttons" % [vp, word, off])

## Lane reach-fix: the game started on a phone: the page is narrow before its first scaling, which sets every least size.
func scene_test_phone_from_the_start(t) -> void:
	var nits = load("res://tests/test_nits_3.gd").new()
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(393, 852), Vector2i(320, 640)]:
		GameTheme.ui_scale = 1
		var m = nits._main_at(t, vp)
		var s = m.sim
		var met := 0
		for id in s.civs.civ_ids():
			if met < 3 and s.civs.life.civ[id].alive:
				s.trade.meet(s, id, "explored")
				met += 1
		t.check(met == 3, "%s: %d civs met" % [vp, met])
		var scr = m.trade_screen
		scr.open(s)
		for i in 10:
			scr.refresh(s)
			nits._lay(scr.root)
		_thumb_checks(t, scr, vp)
		t.check(_lines_seen(scr) >= 6, "%s: %d lines of the civs in sight" % [vp, _lines_seen(scr)])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## Lane reach-fix, item 9: the Trade page on a phone held upright shows at least 6 lines of the civs, every button is big
## enough for a thumb, and nothing reaches out of the page. The wide page is the same before and after it was a phone.
func scene_test_phone_shows_the_civs(t) -> void:
	var nits = load("res://tests/test_nits_3.gd").new()
	var keep: int = GameTheme.ui_scale
	var m = nits._main_at(t, Vector2i(1920, 1080))
	var s = m.sim
	var met := 0
	for id in s.civs.civ_ids():
		if met < 5 and s.civs.life.civ[id].alive:
			s.trade.meet(s, id, "explored")
			met += 1
	t.check(met >= 3, "%d civs met" % met)
	s.enqueue(Trade.cmd_policy(0, 50))                   # its "auto" button shows
	s.apply_due()
	var scr = m.trade_screen
	scr.open(s)
	var lay := func(vp: Vector2i) -> void:
		nits._resize(m, vp)
		for i in 10:
			scr.refresh(s)
			nits._lay(scr.root)
	var wide := {}
	for vp: Vector2i in [Vector2i(1920, 1080), Vector2i(1280, 720)]:
		lay.call(vp)
		wide[vp] = _sizes(scr)
	for vp: Vector2i in [Vector2i(393, 852), Vector2i(320, 640)]:
		lay.call(vp)
		t.check((scr.levers[0].auto as Button).is_visible_in_tree(), "%s: a level of your own has its auto button" % vp)
		var seen := _lines_seen(scr)
		t.check(seen >= 6, "%s: %d lines of the civs in sight (list %d high)" % [vp, seen, scr.civ_scroll.size.y])
		print("reach3 phone %s: %d lines of the civs, list %d px, goods %d px, deals %d px" % [vp, seen,
			scr.civ_scroll.size.y, scr.lever_scroll.size.y, scr.deals_scroll.size.y])
		_thumb_checks(t, scr, vp)
		var page := Rect2(0, 0, vp.x, vp.y - GameMenuBar.reserve_px(Vector2(vp)))
		t.check(page.grow(1.0).encloses(scr.panel.get_global_rect()), "%s: the page %s stands in %s (%s)" % [vp,
			scr.panel.get_global_rect(), page, nits._why(scr.panel, 0)])
		var past: Array = nits._past(scr.panel, page, [])
		t.check(past.is_empty(), "%s: reaches out: %s" % [vp, past.slice(0, 4)])
	for vp: Vector2i in wide:
		lay.call(vp)
		t.check(_sizes(scr) == wide[vp], "%s: the wide page is as it was before the phone" % vp)
		var esc: Array = scr.panel.find_children("*", "Label", true, false).filter(func(l): return l.text == "Esc to close")
		t.check(esc.size() == 1 and esc[0].is_visible_in_tree() and scr._sub.is_visible_in_tree(), "%s: with all its lines" % vp)
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep
