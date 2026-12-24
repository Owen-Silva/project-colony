extends RefCounted
## Lane stone-dry: a town whose quarries are empty. The words it gets (with and without a crew, with and without rock
## left near home), the early warning, the last worker let go, and the outpost whose stone part is paid in logs when
## there is neither stone nor a place for a quarry. A town with rock enough keeps no trace of any of it.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const SH = preload("res://ui/survival_hud.gd")
const CH = preload("res://ui/colony_hud.gd")
const PF = preload("res://tests/test_playfix_1222.gd")
const F2 = preload("res://tests/test_simfix2.gd")
const TO = preload("res://tests/test_outposts.gd")
const TW = preload("res://tests/test_words_1222.gd")
const T := Defs.Terrain
const R := Defs.Res

const HOUR := 750
const LOOK := 200                       # ticks a look at the rock near home may take (one block a tick)
const NEAR := Defs.COLONY_RADIUS + 14    # past the last tile a quarry on home land reaches

# --- Helpers ---

static func _steps(s, n: int) -> void:
	for i in n:
		s.step()

static func _count(s, what: String) -> int:
	var n := 0
	for e in s.events:                   # (the colony writes into the same list)
		if String(e).contains(what):
			n += 1
	return n

static func _said(s) -> String:
	return " | ".join(s.events)

## All rock within r tiles (a square) of p becomes gravel.
static func _clear(s, p: Vector2i, r: int) -> void:
	for y in range(maxi(p.y - r, 0), mini(p.y + r, Defs.WORLD_H - 1) + 1):
		for x in range(p.x - r, p.x + r + 1):
			var tl: int = s.world.tile(x, y)
			if tl == T.ROCK or tl == T.BOULDER:
				s.world.set_tile(posmod(x, Defs.WORLD_W), y, T.GRAVEL)

## Up to n rock tiles round p on open free ground, every third column, so a colonist can stand beside each of them.
static func _paint(s, p: Vector2i, n: int) -> int:
	var got := 0
	for dy in range(-11, 12):
		for dx in range(-9, 10, 3):
			var q := Vector2i(posmod(p.x + 1 + dx, Defs.WORLD_W), p.y + 1 + dy)
			if got >= n or (absi(dx) <= 2 and absi(dy) <= 2) or not s.world.passable(q.x, q.y):
				continue
			s.world.set_tile(q.x, q.y, T.ROCK)
			got += 1
	return got

## A town with one finished quarry that has nothing left. `left` rock tiles stay at another place near home (0 = none).
static func _dry_town(t, left := 0, cit := false) -> Dictionary:
	var f = F2.new()
	var s = TW._town(cit)
	var p: Vector2i = f._spot(s, "quarry", s.colony.home)
	t.check(p.x != -1, "a spot for a quarry")
	var c = s.colony
	var id: int = c.place("quarry", p.x, p.y)
	t.check(id > 0, "the quarry stands")
	c.debug_complete(id)
	_clear(s, c.home, NEAR + 16)
	if left > 0:
		var q := Vector2i(-1, -1)
		for off: Vector2i in c._rings(20):
			var w := Vector2i(posmod(c.home.x + off.x * 2, Defs.WORLD_W), c.home.y + off.y * 2)
			if Defs.tile_dist(w, p) < 26 or c._cut_off(w.x, w.y, Vector2i(2, 2)) or c._enclosed(w.x, w.y, Vector2i(2, 2)):
				continue
			var free := true
			for oy in range(-1, 3):
				for ox in range(-1, 3):
					free = free and s.world.passable(w.x + ox, w.y + oy)
			if free:
				q = w
				break
		t.check(q.x != -1, "a second place near home")
		var n := _paint(s, q, left)
		t.check(n >= mini(left, 40), "rock painted: %d" % n)
		t.check(c.placement_error("quarry", q.x, q.y) == "", "a quarry fits there: '%s'" % c.placement_error("quarry", q.x, q.y))
	return {"s": s, "c": c, "q": id}

static func _next_day(s) -> void:
	s.tick = (s.tick / Defs.DAY_TICKS + 1) * Defs.DAY_TICKS - 1
	_steps(s, 3 + LOOK)

# --- 1: true words, once ---

func test_empty_quarry_without_a_crew_says_so_once(t) -> void:
	var d := _dry_town(t, 60)
	var s = d.s
	var b = d.c.building(d.q)
	t.check(int(b.workers) == 0, "no crew")
	_steps(s, HOUR + LOOK)
	t.check(int(b.get("dry", 0)) == 1, "marked dry without a crew")
	t.check(_count(s, "The quarry has run out of rock in range: build another one near rock.") == 1, "another near rock: %s" % _said(s))
	_steps(s, 2 * HOUR)
	t.check(_count(s, "run out of rock") <= 1, "said once: %s" % _said(s))

func test_empty_quarry_with_no_rock_near_home(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	_steps(s, HOUR + LOOK)
	t.check(_count(s, "run out of rock in range, and no rock is left near home for another one") == 1, "no rock left: %s" % _said(s))
	t.check(_count(s, "Build an outpost at rock farther away and a quarry there.") == 1, "and the way out: %s" % _said(s))
	t.check(_count(s, "near rock.") == 0, "never 'another one near rock' when there is no place")
	_next_day(s)
	_steps(s, HOUR)
	t.check(_count(s, "farther away") <= 1, "the way out is said once: %s" % _said(s))

func test_empty_quarry_lets_its_crew_go(t) -> void:
	for cit in [false, true]:
		var d := _dry_town(t, 0, cit)
		var s = d.s
		var c = d.c
		c.set_workers(d.q, 2)
		var b = c.building(d.q)
		if cit:                                      # just landed: no family works for the town yet, so by hand
			for a in c.agents:
				if int(b.workers) == 0 and int(a.b) == 0 and c.Families.can_work(a):
					a.b = int(d.q)
					b.workers += 1
		t.check(int(b.workers) > 0, "citizens %s: it has a crew (%d)" % [cit, int(b.workers)])
		_steps(s, HOUR + LOOK)
		t.check(int(b.workers) == 0, "citizens %s: the crew is free again (%d)" % [cit, int(b.workers)])
		var on := 0
		for a in c.agents:
			on += 1 if int(a.b) == int(d.q) else 0
		t.check(on == 0, "citizens %s: nobody belongs to it (%d)" % [cit, on])
		var back := 0
		for i in 6:
			_steps(s, HOUR / 2)
			back = maxi(back, int(b.workers))
		t.check(back == 0, "citizens %s: nobody is sent back (%d)" % [cit, back])

func test_warning_before_the_rock_is_gone(t) -> void:
	var d := _dry_town(t, 100)
	var s = d.s
	d.c.produced[R.STONE] = 10
	_next_day(s)
	t.check(_count(s, "Rock near home is running low") == 1, "warned: %s" % _said(s))
	t.check(_count(s, "20 stone") == 1, "with the stone an outpost needs: %s" % _said(s))
	t.check(_count(s, "Logistics") == 1, "and the research it needs first: %s" % _said(s))
	_next_day(s)
	t.check(_count(s, "running low") <= 1, "said once")
	t.check(int(d.c.rock.get("none", 0)) == 0, "a place is left")

func test_rich_town_keeps_no_trace(t) -> void:
	var s = TW._town()
	var c = s.colony
	c.produced[R.STONE] = 10
	_next_day(s)
	t.check(c.rock.is_empty(), "nothing noted: %s" % [c.rock])
	t.check(not c.to_dict().has("rock") and not c.canonical_keys().has("rock"), "nor saved or hashed")
	t.check(_count(s, "running low") == 0, "nor said")

func test_place_comes_back(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	_steps(s, HOUR + LOOK)
	t.check(int(d.c.rock.get("none", 0)) == 1, "none left")
	var b = d.c.building(d.q)
	_paint(s, Vector2i(b.x, b.y), 60)
	_next_day(s)
	t.check(int(d.c.rock.get("none", 0)) == 0, "rock again: the note goes")
	_steps(s, HOUR + LOOK)                             # each quarry is looked at once an hour
	t.check(int(b.get("dry", 0)) == 0, "and the quarry works again")

func test_store_line_says_the_same(t) -> void:
	var d := _dry_town(t, 60)
	var c = d.c
	_steps(d.s, HOUR + LOOK)
	c.stock[R.STONE] = 0
	TW._site(c, "mill", 6)
	t.check(SH.short_text(c, R.STONE).ends_with("The quarry has no rock left in reach: build a new one on grey rock."), "'%s'" % SH.short_text(c, R.STONE))
	d = _dry_town(t, 0)
	c = d.c
	_steps(d.s, HOUR + LOOK)
	c.stock[R.STONE] = 0
	TW._site(c, "mill", 6)
	t.check(SH.short_text(c, R.STONE).ends_with("No rock is left near home: build an outpost at rock farther away and a quarry there."), "'%s'" % SH.short_text(c, R.STONE))

# --- 2: an outpost without stone ---

static func _op_site(s) -> Vector2i:
	var c = s.colony
	c.tech.done["logistics"] = true
	var y: int = TO._row(c)
	s.player(0).explore.reveal_disc(s.world, c.home.x, y, 30)
	for off: Vector2i in c._rings(20):
		if s.placement_error("outpost", c.home.x + off.x, y + off.y) == "":
			return Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), y + off.y)
	return Vector2i(-1, -1)

func test_outpost_in_logs_only_when_there_is_no_other_way(t) -> void:
	for cit in [false, true]:
		var tag := "citizens %s" % cit
		var d := _dry_town(t, 0, cit)
		var s = d.s
		var c = d.c
		TW._set_town(c, R.LOGS, 200)
		TW._set_town(c, R.STONE, 40)
		var p := _op_site(s)
		t.check(p.x != -1, "%s: a site for an outpost" % tag)
		_steps(s, HOUR + LOOK)
		TW._set_town(c, R.LOGS, 200)
		TW._set_town(c, R.STONE, 20)
		var base: Array = Defs.bdef("outpost").cost
		t.check(int(c.rock.get("none", 0)) == 1, "%s: no place left at home" % tag)
		t.check(c.outpost_cost() == base, "%s: with 20 stone the usual price: %s" % [tag, c.outpost_cost()])
		TW._set_town(c, R.STONE, 0)
		var cost: Array = c.outpost_cost()
		t.check(int(cost[R.LOGS]) == 80 and int(cost[R.STONE]) == 0, "%s: 80 logs and no stone: %s" % [tag, cost])
		t.check(int(base[R.LOGS]) == 40 and int(base[R.STONE]) == 20, "%s: the table itself is untouched" % tag)
		t.check(c.outpost_short() == "", "%s: not refused: '%s'" % [tag, c.outpost_short()])
		TW._set_town(c, R.LOGS, 0)
		t.check(c.outpost_short() == "no logs, an outpost needs 80", "%s: '%s'" % [tag, c.outpost_short()])
		TW._set_town(c, R.LOGS, 200)
		t.check(s.placement_error("outpost", p.x, p.y) == "", "%s: '%s'" % [tag, s.placement_error("outpost", p.x, p.y)])
		var keep: int = c.rock.none
		c.rock.erase("none")
		t.check(s.placement_error("outpost", p.x, p.y) == "no stone, an outpost needs 20", "%s: a place left at home: stone it is ('%s')" % [
			tag, s.placement_error("outpost", p.x, p.y)])
		c.rock.none = keep
		var id: int = c.place("outpost", p.x, p.y)
		var b = c.building(id)
		t.check(b != null and int(Defs.cost_of(b)[R.LOGS]) == 80 and int(Defs.cost_of(b)[R.STONE]) == 0, "%s: the site asks for logs only" % tag)
		TW._set_town(c, R.STONE, 40)
		t.check(int(Defs.cost_of(b)[R.STONE]) == 0, "%s: a price once shown stays" % tag)
		c.debug_complete(id)
		TW._set_town(c, R.STONE, 0)
		t.check(c.deconstruct(id) == "", "%s: taken down again" % tag)
		t.check(int(c.stock[R.STONE]) == 0, "%s: taking it down gives no stone (%d)" % [tag, int(c.stock[R.STONE])])

func test_outpost_price_in_a_rich_town_and_a_sandbox(t) -> void:
	var s = TW._town()
	var c = s.colony
	c.stock[R.STONE] = 0
	t.check(c.outpost_cost() == Defs.bdef("outpost").cost, "rock near home: the usual price")
	c.rock = {"low": 1, "none": 1}
	c.sandbox = true
	t.check(c.outpost_cost() == Defs.bdef("outpost").cost, "a sandbox: the usual price")

## At 0 stone nobody may get stone out of an outpost he paid in logs: a cancelled site gives the logs back, and every
## place that asks what the site still needs (carriers, families, the town's shopping list) asks for logs only.
func test_outpost_in_logs_cancelled_gives_the_logs_back(t) -> void:
	for cit in [false, true]:
		var tag := "citizens %s" % cit
		var d := _dry_town(t, 0, cit)
		var s = d.s
		var c = d.c
		TW._set_town(c, R.LOGS, 200)
		TW._set_town(c, R.STONE, 40)
		var p := _op_site(s)
		t.check(p.x != -1, "%s: a site for an outpost" % tag)
		_steps(s, HOUR + LOOK)
		TW._set_town(c, R.LOGS, 90)
		TW._set_town(c, R.STONE, 0)
		var id: int = c.place("outpost", p.x, p.y)
		var b = c.building(id)
		t.check(b != null and int(Defs.cost_of(b)[R.LOGS]) == 80, "%s: started in logs" % tag)
		b.delivered[R.LOGS] = 50                      # what carriers brought so far
		TW._set_town(c, R.LOGS, 40)
		if cit:
			var nr: Array = c.cit_host.cit_building(id).need_res
			t.check(int(nr[R.LOGS]) == 30 and int(nr[R.STONE]) == 0, "%s: the site asks for 30 logs and no stone: %d, %d" % [tag, int(nr[R.LOGS]), int(nr[R.STONE])])
		t.check(not c._supplied(b), "%s: not all there yet" % tag)
		var s2 = Sim.new()
		s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
		var b2 = s2.colony.building(id)
		t.check(Defs.cost_of(b2) == Defs.cost_of(b), "%s: loaded, the half-built site keeps its price: %s" % [tag, Defs.cost_of(b2)])
		t.check(s2.state_hash() == s.state_hash(), "%s: the same hash after loading" % tag)
		for w in [s, s2]:
			var wc = w.colony
			t.check(wc.cancel(id), "%s: cancelled" % tag)
			t.check(wc.building(id) == null, "%s: the site is gone" % tag)
			t.check(int(wc.stock[R.LOGS]) == 90, "%s: all 90 logs are back: %d" % [tag, int(wc.stock[R.LOGS])])
			t.check(int(wc.stock[R.STONE]) == 0, "%s: and still no stone: %d" % [tag, int(wc.stock[R.STONE])])
		t.check(s2.state_hash() == s.state_hash(), "%s: and the same hash after cancelling" % tag)

func test_outpost_in_logs_is_finished_with_logs_alone(t) -> void:
	var d := _dry_town(t, 0)
	var c = d.c
	TW._set_town(c, R.LOGS, 200)
	TW._set_town(c, R.STONE, 40)
	var p := _op_site(d.s)
	_steps(d.s, HOUR + LOOK)
	TW._set_town(c, R.LOGS, 200)
	TW._set_town(c, R.STONE, 0)
	var b = c.building(c.place("outpost", p.x, p.y))
	b.delivered[R.LOGS] = 79
	t.check(not c._supplied(b), "79 logs are not enough")
	b.delivered[R.LOGS] = 80
	t.check(c._supplied(b), "80 logs are")

## The kept list of quarries is the town's quarries, whatever is built or taken down.
func test_kept_quarries_are_the_towns_quarries(t) -> void:
	var d := _dry_town(t, 60)
	var c = d.c
	var ids := func(l: Array) -> Array: return l.map(func(b): return int(b.id))
	t.check(ids.call(c._quarries()) == [int(d.q)], "one: %s" % [ids.call(c._quarries())])
	var p: Vector2i = c.quarry_place(c.home, Defs.COLONY_RADIUS)
	TW._set_town(c, R.LOGS, 200)
	TW._set_town(c, R.STONE, 200)
	var id: int = c.place("quarry", p.x, p.y)
	t.check(ids.call(c._quarries()) == [int(d.q), id], "two: %s" % [ids.call(c._quarries())])
	t.check(c.deconstruct(int(d.q)) == "", "the old one comes down")
	t.check(ids.call(c._quarries()) == [id], "one again: %s" % [ids.call(c._quarries())])
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(d.s.to_dict())))
	t.check(ids.call(s2.colony._quarries()) == [id], "and after loading: %s" % [ids.call(s2.colony._quarries())])

# --- Save and load ---

func test_note_is_saved_and_a_loaded_town_goes_on_the_same(t) -> void:
	for left in [100, 0]:
		var d := _dry_town(t, left)
		var s = d.s
		d.c.produced[R.STONE] = 10
		_next_day(s)
		_steps(s, 40)
		t.check(not d.c.rock.is_empty(), "%d: noted: %s" % [left, d.c.rock])
		var s2 = Sim.new()
		s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
		t.check(s2.colony.rock == d.c.rock, "%d: loaded %s, was %s" % [left, s2.colony.rock, d.c.rock])
		t.check(d.c.canonical_keys().has("rock") and d.c.canonical_part("rock") == JSON.stringify(d.c.to_dict().rock, "", true),
			"%d: the players' games compare it: %s" % [left, d.c.canonical_part("rock")])
		t.check(s2.state_hash() == s.state_hash(), "%d: the same hash after loading" % left)
		_steps(s, HOUR + LOOK)
		_steps(s2, HOUR + LOOK)
		t.check(s2.state_hash() == s.state_hash(), "%d: and an hour later" % left)
		d.c.rock["low"] = 7
		t.check(s2.state_hash() != s.state_hash(), "%d: the note is in the hash" % left)

## Saved in the middle of a look, with the quarry's line still to come: the loaded town says the same at the same time.
func test_saved_in_the_middle_of_a_look(t) -> void:
	for left in [60, 0]:
		var s = _dry_town(t, left).s
		var n := 0
		while n < HOUR + LOOK and not (s.colony.rock.has("look") and int(s.colony.rock.look[2]) > 0):
			s.step()
			n += 1
		t.check(s.colony.rock.has("say") and _count(s, "run out of rock") == 0, "%d: the line waits: %s" % [left, s.colony.rock])
		var s2 = Sim.new()
		s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
		t.check(s2.state_hash() == s.state_hash(), "%d: the same hash after loading" % left)
		_steps(s, LOOK)
		_steps(s2, LOOK)
		t.check(_count(s, "run out of rock") == 1 and _count(s2, "run out of rock") == 1, "%d: said in both: %s | %s" % [left, _said(s), _said(s2)])
		t.check(not s.colony.rock.has("look") and not s.colony.rock.has("say"), "%d: the look is over: %s" % [left, s.colony.rock])
		t.check(s2.state_hash() == s.state_hash(), "%d: and the same hash" % left)

# --- What it costs ---

func test_what_the_look_costs(t) -> void:
	for left in [-1, 60, 0]:
		var s
		if left < 0:
			s = TW._town()
		else:
			s = _dry_town(t, left).s
		var c = s.colony
		var t0 := Time.get_ticks_usec()
		var at := 0
		var stone := 0
		while at >= 0:
			var part: Array = c._count_step(c.home, Defs.COLONY_RADIUS, null, at)
			at = part[0]
			stone += int(part[1])
		var t1 := Time.get_ticks_usec()
		var p: Vector2i = c.quarry_place(c.home, Defs.COLONY_RADIUS)
		var t2 := Time.get_ticks_usec()
		print("STONEDRY cost left=%d stone=%d count=%d us place=%d us at=%s" % [left, stone, t1 - t0, t2 - t1, p])
		t.check((stone >= c.ROCK_LOW) == (left < 0), "left %d: stone %d" % [left, stone])
		t.check((p.x >= 0) == (left != 0), "left %d: place %s" % [left, p])
		if p.x >= 0:
			t.check(c.placement_error("quarry", p.x, p.y) == "", "left %d: and it is one: '%s'" % [left, c.placement_error("quarry", p.x, p.y)])

# --- What the player reads before the click ---

func scene_test_price_and_reason_before_the_click(t) -> void:
	var keep: int = PF.GameTheme.ui_scale
	for vp: Vector2i in TW.SIZES:
		var h := PF.new()
		var m = h._main_at(t, vp)
		var c = m.sim.colony
		c.tech.done["logistics"] = true
		c.stock[R.LOGS] = 100
		c.stock[R.STONE] = 0
		var said: String = m.ghost_price("outpost", -1)
		t.check(said == "Outpost: 40 logs, 20 stone", "%s: the usual price '%s'" % [vp, said])
		c.rock = {"low": 1, "none": 1}
		said = m.ghost_price("outpost", -1)
		t.check(said == "Outpost: 80 logs\nNo rock left near home: logs replace the 20 stone.", "%s: '%s'" % [vp, said])
		var dock = m.build_mode.dock
		dock.refresh(m.sim)
		t.check(String(dock._cost_text["outpost"]) == "80 logs", "%s: the build menu says '%s'" % [vp, dock._cost_text["outpost"]])
		t.check(not dock._short.has("outpost"), "%s: and it is not short: %s" % [vp, dock._short.get("outpost", "")])
		t.check(String(dock.rows["outpost"].tooltip_text).contains("logs replace the 20 stone"), "%s: its tip says why: '%s'" % [vp, dock.rows["outpost"].tooltip_text])
		c.stock[R.STONE] = 20
		dock.refresh(m.sim)
		t.check(String(dock._cost_text["outpost"]) == "40 logs, 20 stone", "%s: back to '%s'" % [vp, dock._cost_text["outpost"]])
		h._drop(m, keep)
