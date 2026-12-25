extends RefCounted
## Nobody in a town grows older while its player is away (offline and past the grace): no death of old age, no birth, no
## child grows up. sim/families.gd step(c, true), Sim._families_step, and the line on the "While you were away" card.
## Whole days run the families pass alone (`_days`: one Sim._families_step a second for each town); the save tests and the
## wiring test step the real Sim. Red one by one: tools/qa/cloud_age_reds.sh.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Sim = preload("res://sim/sim.gd")
const Families = preload("res://sim/families.gd")
const Rel = preload("res://sim/army/relations.gd")
const Book = preload("res://sim/away_book.gd")
const CA = preload("res://sim/colony_army.gd")
const AwayCard = preload("res://ui/away_card.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Away = preload("res://tests/test_away.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const TL = preload("res://tests/test_letters.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const DAY := Defs.DAY_TICKS
const GRACE := Rel.OFFLINE_GRACE_TICKS
const LINE := "Nobody grew older for "

static func _leave(s, pid: int) -> void:
	Away._host(s, [Commands.player_offline(0, pid)])

static func _back(s, pid: int) -> void:
	Away._host(s, [Commands.player_online(0, pid)])

## n ticks (a multiple of 30) of nothing but the families of every town. Player 0 acts again at the end, as between two real
## steps (the state hash puts the acting player's town first).
static func _run(s, n: int) -> void:
	for i in n / 30:
		s.tick += 30
		for p in s.players:
			s._enter_player(p)
			s.colony.tick = s.tick
			s._families_step()
	s._leave_player()

static func _days(s, n: int) -> void:
	_run(s, n * DAY)

## Two towns on day 5; in town 1 a stone house for four adults, food, two children, somebody just short of old. [s, colony of
## pid 1, id of the house] or [].
static func _towns(t) -> Array:
	var r: Array = WB._duo(t, WB.SEED_B)
	if r.is_empty():
		return []
	var s = r[0]
	s._enter_player(s.players[1])
	var c = s.players[1].colony
	var hid := 0
	for off: Vector2i in c._rings(16):
		if maxi(absi(off.x), absi(off.y)) >= 2 and c.placement_error("stone_house", c.home.x + off.x, c.home.y + off.y) == "":
			hid = c.place("stone_house", c.home.x + off.x, c.home.y + off.y)
			break
	while c.agents.size() < 7:                     # a town starts with five
		var one: Dictionary = c._new_agent(c.home)
		c.agents.append(one)
		if c.cit_host != null:
			c.cit_host.added(one, int(c.agents[0].id))
	t.check(hid > 0 and c.agents.size() >= 7, "a house and seven people, got house %d, %d people" % [hid, c.agents.size()])
	if hid <= 0 or c.agents.size() < 7:
		return []
	c.debug_complete(hid)
	c.stock[Defs.Res.FOOD] = 5000
	c.hunger = 0
	_run(s, 5 * DAY - s.tick / 30 * 30)
	var days := [5, 20, 30, 30, 30, 30, 83]
	for i in c.agents.size():
		var a: Dictionary = c.agents[i]
		var d: int = days[mini(i, 6)]
		a.born = s.tick - d * DAY
		a.ls = Families.CHILD if d < Families.ADULT_AGE_DAYS else Families.ADULT
		a.sh = hid if i >= 2 and i <= 5 else 0
	c._beds_tick = -1
	c.families.pregnant.clear()
	s._leave_player()
	return [s, c, hid]

static func _ages(s, c) -> Dictionary:
	var out := {}
	for a in c.agents:
		out[int(a.id)] = s.tick - int(a.born)
	return out

## The most that anybody's age in `now` is off `was` + `more` ticks.
static func _off(was: Dictionary, now: Dictionary, more: int) -> int:
	var worst := 0
	for id in was:
		worst = maxi(worst, absi(int(now.get(id, -99 * DAY)) - int(was[id]) - more))
	return worst

# --- The long absence ----------------------------------------------------------------------------------------------

func test_age_away_200_days(t) -> void:
	var r := _towns(t)
	if r.is_empty():
		return
	var s = r[0]
	var c = r[1]
	var f = c.families
	var pop: int = c.agents.size()
	var kids := [c.agents[0], c.agents[1]]         # kept: without the rule they are dead after 200 days
	var b0: int = f.births_total
	var d0: int = f.deaths_old_total
	var was := _ages(s, c)
	_leave(s, 1)
	_run(s, GRACE)
	t.check(s.away(1) and not s.away(0), "past the grace pid 1 is away, pid 0 is not")
	var first: Array = [s.tick + 3 * DAY, r[2], int(c.agents[2].id)]
	f.pregnant.push_front(first)
	var old: Dictionary = c.agents[pop - 1]        # the oldest there can be: he would not live another day
	var old_id := int(old.id)
	was.erase(old_id)
	old.born = s.tick - (Families.MAX_AGE_DAYS * DAY - DAY / 2)
	old.ls = Families.ELDER
	_days(s, 200)
	t.check(f.deaths_old_total == d0, "died of old age while he was away: %d" % (f.deaths_old_total - d0))
	t.check(f.births_total == b0, "born while he was away: %d" % (f.births_total - b0))
	t.check(c.agents.size() == pop, "%d people, were %d" % [c.agents.size(), pop])
	# "born" is ahead by what rest_left says (a whole day at the start of each day of the absence): with it, not a day but
	# two of the families' seconds.
	var off := _off(was, _ages(s, c), GRACE - int(f.to_save().get("rest_left", 0)))
	t.check(off <= 60, "somebody's age is %d ticks off (a day is %d)" % [off, DAY])
	for i in 2:
		t.check(int(kids[i].ls) == Families.CHILD and c.agents.has(kids[i]), "child %d is no child any more" % i)
	t.check(f.pregnant.has(first) and first[0] - s.tick == 3 * DAY, "three days to the birth, now %d ticks" % (first[0] - s.tick))
	print("AGEHASH %s %s" % [s.state_hash(), JSON.stringify(f.to_save()).sha256_text().left(16)])
	# He is back: the clock runs for all of them from where it stood.
	_back(s, 1)
	t.check(not s.away(1), "he is back")
	t.check(AwayCard.text(s, 1).contains(LINE), "the card says it: %s" % AwayCard.text(s, 1))
	t.check(int(s.players[1].away.get("rest", 0)) >= 200 * DAY - 60, "the book counts it: %s" % [s.players[1].away])
	_days(s, 2)
	t.check(c.agent(old_id) == null and f.deaths_old_total == d0 + 1,
		"two days later the oldest is dead and nobody else (old age: %d)" % (f.deaths_old_total - d0))
	_run(s, DAY + 60)
	t.check(f.births_total >= b0 + 1, "three days after his return the child is born")
	_days(s, 3)
	t.check(int(kids[1].ls) == Families.ADULT, "the older child has grown up")
	t.check(int(kids[0].ls) == Families.CHILD, "the younger one has not")

## The same town with its player on: people are born and die, so the test above can tell. And town 0 never notices.
func test_age_away_the_other_town(t) -> void:
	var got := []
	for gone in [true, false]:
		var r := _towns(t)
		if r.is_empty():
			return
		var s = r[0]
		if gone:
			_leave(s, 1)
		_days(s, 120)
		var c0 = s.players[0].colony
		got.append(JSON.stringify([_ages(s, c0), c0.families.to_save()]))
		var f = r[1].families
		t.check((f.births_total > 0) != gone and (f.deaths_old_total > 0) != gone,
			"away %s: %d born, %d died of old age" % [gone, f.births_total, f.deaths_old_total])
	t.check(got[0] == got[1], "town 0 is another one because pid 1 was away")

## Before the grace is over everything is as ever, and so it is for one player alone.
func test_age_away_not_before(t) -> void:
	var r := _towns(t)
	if r.is_empty():
		return
	var s = r[0]
	var c = r[1]
	c.families.pregnant.append([s.tick + GRACE - 600, r[2], int(c.agents[2].id)])
	var b0: int = c.families.births_total
	var was := _ages(s, c)
	_leave(s, 1)
	_run(s, GRACE - 300)
	t.check(c.families.births_total == b0 + 1, "a child due in the grace is born")
	t.check(_off(was, _ages(s, c), GRACE - 300) == 0, "in the grace they grow older")
	_back(s, 1)
	t.check(not Book.fresh(s.players[1].away, s.tick) and not s.players[1].away.has("rest"), "no card and nothing rested: %s" % [s.players[1].away])
	var one = Sim.new()
	one.new_game(WB.SEED_B)
	var alone := _ages(one, one.colony)
	_days(one, 3)
	t.check(_off(alone, _ages(one, one.colony), 3 * DAY) == 0, "alone they grow older as ever")

## Ten times away, for all kinds of spans: less than a day off each time.
func test_age_away_ten_times(t) -> void:
	var r := _towns(t)
	if r.is_empty():
		return
	var s = r[0]
	var c = r[1]
	for a in c.agents:
		a.born = s.tick - 30 * DAY
		a.sh = 0
	var start := _ages(s, c)
	var awake := 0
	for i in 10:
		var was := _ages(s, c)
		_leave(s, 1)
		_run(s, GRACE + i * 4200 + 3 * DAY)
		_back(s, 1)
		var off := _off(was, _ages(s, c), GRACE)
		t.check(off < DAY, "absence %d: %d ticks off" % [i, off])
		_run(s, 5100)
		awake += GRACE + 5100
	var all := _off(start, _ages(s, c), awake)
	print("AGE ten absences: %d ticks off at most (a day is %d)" % [all, DAY])
	t.check(all < 10 * DAY, "all ten together: %d ticks off" % all)

# --- Those who are not in the town ----------------------------------------------------------------------------------

func test_age_away_soldiers(t) -> void:
	var r := _towns(t)
	if r.is_empty():
		return
	var s = r[0]
	var c = r[1]
	if c.mil == null:
		c.mil = CA.new()
	var men := [c.agents.pop_back(), c.agents.pop_back()]
	c.mil.sol[990001] = [0, 0, s.tick, -1, men[0], [], [men[1]]]
	_leave(s, 1)
	_run(s, GRACE)
	var was := [s.tick - int(men[0].born), s.tick - int(men[1].born)]
	_days(s, 40)
	for i in 2:
		var off := absi(s.tick - int(men[i].born) - int(was[i]))
		t.check(off < DAY, "%s: %d ticks off" % [["the soldier", "his crew"][i], off])
	_back(s, 1)
	var then: int = s.tick - int(men[0].born)
	_days(s, 4)
	t.check(s.tick - int(men[0].born) == then + 4 * DAY, "he is back: the soldier grows older again")

func test_age_away_couriers(t) -> void:
	var s = TL._duo(t, WB.SEED_B)
	if s == null:
		return
	TL._send(s, 1, 0, "hello")
	TL._send(s, 0, 1, "hello")
	t.check(s.letters.couriers.size() == 2, "two couriers on the road, got %d" % s.letters.couriers.size())
	_leave(s, 1)
	_run(s, GRACE)
	var was := {}
	for cr in s.letters.couriers:
		was[int(cr.pid)] = s.tick - int(cr.agent.born)
	_days(s, 20)
	for cr in s.letters.couriers:
		var pid := int(cr.pid)
		var grew: int = s.tick - int(cr.agent.born) - int(was[pid])
		t.check(absi(grew) < DAY if pid == 1 else grew == 20 * DAY, "the courier of pid %d grew %d ticks older" % [pid, grew])

# --- The real Sim ---------------------------------------------------------------------------------------------------

## Saved and loaded in the middle: the same world goes on, also from a save that has no "rest" in its book yet.
func test_age_away_save_in_the_middle(t) -> void:
	var r := _towns(t)
	if r.is_empty():
		return
	var s = r[0]
	var f = r[1].families
	_leave(s, 1)
	_run(s, GRACE)
	var baby: Array = [s.tick + 600, r[2], int(r[1].agents[2].id)]
	f.pregnant.push_front(baby)
	_run(s, 7 * DAY + 4500)
	var due: int = baby[0] - s.tick
	t.check(s.away(1) and due == 600, "600 ticks to the birth, now %d" % due)
	Away._same_after_load(t, s, 900, "in the middle")
	t.check(absi(baby[0] - s.tick - due) <= 30, "real ticks: still 600 to the birth, now %d" % (baby[0] - s.tick))
	s.players[1].away.erase("rest")
	var copy = WB._roundtrip(t, s, "a save from before")
	t.check(not copy.players[1].away.has("rest"), "no rest in the old book")
	Away._steps(copy, 90)
	t.check(int(copy.players[1].away.get("rest", 0)) == 90, "it counts from now on: %s" % [copy.players[1].away])

## 500 people: a second of a town at rest costs no more than one of a town that is not.
func test_age_away_speed(t) -> void:
	var s = Sim.new()
	s.new_game(WB.SEED_B)
	var c = s.colony
	while c.agents.size() < 500:
		var a: Dictionary = c.agents[c.agents.size() % 5].duplicate(true)
		a.id = 100000 + c.agents.size()
		c.agents.append(a)
	var best := [1 << 40, 1 << 40]
	for turn in 5:
		for rest in [false, true]:
			for a in c.agents:
				a.born = c.tick - 30 * DAY
			var t0 := Time.get_ticks_usec()
			for i in 1200:
				c.tick += 30
				c.families.step(c, rest)
			var k := 1 if rest else 0
			best[k] = mini(best[k], Time.get_ticks_usec() - t0)
	print("AGE SPEED 500 people, us per second of the game: as ever %.2f, at rest %.2f" % [best[0] / 1200.0, best[1] / 1200.0])
	t.check(best[1] <= best[0] * 1.15, "at rest it costs more: %d us, else %d us" % [best[1], best[0]])

# --- The card -------------------------------------------------------------------------------------------------------

func test_age_away_card_line(t) -> void:
	var s = Away._world(Defs.Difficulty.PEACEFUL, true)
	var b := {"born": 0, "came": 0, "built": 0, "tech": 0, "died": {}, "t0": s.tick - 2 * DAY, "t1": s.tick}
	for row in [[0, false], [DAY - 30, false], [DAY, true], [200 * DAY, true]]:
		s.players[0].away = b.merged({"rest": row[0]})
		t.check(AwayCard.text(s, 0).contains(LINE) == row[1], "%d ticks of rest: %s" % [row[0], AwayCard.text(s, 0)])
	var saved := Book.from_save(JSON.parse_string(JSON.stringify(s.players[0].away)))
	t.check(int(saved.get("rest", 0)) == 200 * DAY, "the save keeps it: %s" % [saved])

## The longest report there is, in every window: the card and Close are on the screen, and every line can be read. Every line
## the card has, and every cause of death the sim gives (colony.gd, creatures.gd, families.gd, army.gd, morale.gd, letters.gd).
func scene_test_age_away_card_fits(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160), Vector2i(568, 320)]:
		AwayCard._closed.clear()
		var m = load("res://tests/test_toast_screens.gd").new()._main_at(t, vp)
		m.hud_survival.close_help()
		m.sim.players[0].away = {"born": 12, "came": 14, "built": 23, "tech": 5,
			"died": {"a night stalker": 13, "battle": 14, "drowned": 12, "killed": 21, "left behind": 13, "old age": 11, "the cold": 12, "the storm": 11},
			"lost": 17, "walls": 112, "posts": 11, "goods": 6400, "rest": 282 * DAY,
			"t1": m.sim.tick, "t0": m.sim.tick - 283 * DAY}
		m.sim.letters = Sim.Letters.new()
		m.sim.letters.letters.append({"id": 1, "from": 0, "to": 0, "text": "Hello", "res": -1, "n": 0, "got": -1, "sent": 0,
			"state": "delivered", "at": 0, "read": false})
		m.sim.deals = Sim.Deals.new()
		var side := {"pid": 0, "res": 0, "n": 1, "map": false, "goods": "none", "letter": 0, "got": -1}
		m.sim.deals.deals.append({"id": 1, "state": "waiting", "made": 0, "at": 0, "until": m.sim.tick + 100 * DAY, "letter": 0,
			"prev": 0, "next": 0, "mode": 0, "parties": [side, side.duplicate()], "route": "", "pts": []})
		for i in 4:
			m.hud_survival.refresh(m.sim)
			Rig.settle(m)
		var card = m.hud_survival.away_card
		var win: Rect2 = card.get_viewport_rect()
		var said: String = card.lines.text
		t.check(card.is_visible_in_tree() and said.contains(LINE), "%s: the card is up with the line" % vp)
		t.check(said.split("\n").size() == 18 and said.contains("Offers") and said.contains("Letters") and said.contains("town log"),
			"%s: all 18 lines are there: %s" % [vp, said])
		print("AGE CARD %s: card %s, lines %s, %d of them" % [vp, card.get_global_rect(), card.lines.size, said.split("\n").size()])
		t.check(win.encloses(card.get_global_rect()), "%s: the card %s is not on the screen" % [vp, card.get_global_rect()])
		t.check(card.lines.size.y >= card.lines.get_combined_minimum_size().y and card.get_global_rect().encloses(card.lines.get_global_rect()),
			"%s: the lines %s are not in the card" % [vp, card.lines.get_global_rect()])
		Rig.press(t, m, card.close_btn, "Close")
		t.check(not card.visible, "%s: Close closes it" % vp)
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep
