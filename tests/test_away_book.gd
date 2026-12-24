extends RefCounted
## v0.3.1 away 5: "While you were away". A line in the town log for each death, and one card on his return, counted from
## the moment he left (sim/away_book.gd), only when more than half a game day passed.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Contract = preload("res://ui/contract.gd")
const Families = preload("res://sim/families.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const AwayCard = preload("res://ui/away_card.gd")
const Book = preload("res://sim/away_book.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const TL = preload("res://tests/test_letters.gd")
const TD = preload("res://tests/test_deals.gd")
const TP = preload("res://tests/test_pacts.gd")
const Away = preload("res://tests/test_away.gd")
const Hazards = preload("res://sim/hazards.gd")
const CivSiege = preload("res://sim/civs/civ_siege.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const DAY := Defs.DAY_TICKS

static func _leave(s, pid: int) -> void:
	Away._host(s, [Commands.player_offline(0, pid)])

static func _back(s, pid: int) -> void:
	Away._host(s, [Commands.player_online(0, pid)])

## He left `n` ticks ago (the wait, cut short).
static func _gone_for(s, pid: int, n: int) -> void:
	s.players[pid].away.t0 = s.tick - n

## Pid away for n ticks, and back. Between: two deaths, one newcomer, one building.
static func _trip(s, pid: int, n: int) -> void:
	_leave(s, pid)
	_things(s.players[pid].colony)
	_gone_for(s, pid, n)
	_back(s, pid)

static func _things(c) -> void:
	c._kill(c.agents[0], "hunger")
	c._kill(c.agents[0], "old age")
	c.note_away("came", 1)

func test_book_counts_while_away(t) -> void:
	var r: Array = WB._duo(t, WB.SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	Away._steps(s, 3)
	var p = s.players[1]
	var c = p.colony
	c._kill(c.agents[0], "hunger")
	t.check(p.away.is_empty() and not s._player_id(p).has("away"), "a player who never left has a book: %s" % [p.away])
	_leave(s, 1)
	t.check(Book.counting(p.away) and int(p.away.t0) == s.tick, "it starts when he leaves: %s" % [p.away])
	_things(c)
	c._kill(c.agents[0], "hunger")
	s.players[0].colony._kill(s.players[0].colony.agents[0], "cold")
	t.check(p.away.died == {"hunger": 2, "old age": 1}, "deaths: %s" % [p.away.died])
	t.check(int(p.away.came) == 1 and int(p.away.born) == 0, "moved in: %s" % [p.away])
	t.check(s.players[0].away.is_empty(), "the player who stayed has a book")
	var site = null
	for b in c.buildings:
		if not Defs.is_army_piece(b.kind):
			site = b
			break
	t.check(site != null, "his town has a building")
	if site != null:
		c.complete(site)
		t.check(int(p.away.built) == 1, "buildings: %s" % [p.away])
	c.tech.unlock("civics")
	_leave(s, 1)
	t.check(p.away.died.size() == 2, "a second offline wiped the book")
	_gone_for(s, 1, 3 * DAY + 5)
	_back(s, 1)
	t.check(int(p.away.tech) >= 1 and int(p.away.t1) == s.tick, "research: %s" % [p.away])
	var was: Dictionary = p.away.duplicate(true)
	c._kill(c.agents[0], "hunger")
	t.check(p.away == was, "it counts on after his return")

func test_book_births_and_newcomers(t) -> void:
	var s = Away._world(Defs.Difficulty.PEACEFUL, true)
	var c = s.colony
	_leave(s, 0)
	var n: int = c.agents.size()
	var b0: int = c.families.births_total
	c.families._birth(c, [c.tick, 0, int(c.agents[0].id)])
	t.check(c.agents.size() == n + 1 and c.families.births_total == b0 + 1, "a child was born")
	t.check(int(s.players[0].away.born) == 1 and int(s.players[0].away.came) == 0, "births: %s" % [s.players[0].away])
	var got: int = c.ship_migrants(3, c.home)
	t.check(got > 0 and int(s.players[0].away.came) == got, "%d came by ship: %s" % [got, s.players[0].away])

## away-fix 8: what was lost is said; "as you left it" only when nothing was. Each loss by the call the game makes.
func test_book_losses(t) -> void:
	var r: Array = WB._duo(t, WB.SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var p = s.players[1]
	var c = p.colony
	Away._steps(s, 3)
	c.deposit_goods(Defs.Res.LOGS, 40)
	_leave(s, 1)
	var hut := func():
		var b: Dictionary = c._new_building("stone_house", c.home.x + 12, c.home.y + 12)
		c._add_building(b)
		c.debug_complete(int(b.id))
		return b
	var n: int = c.buildings.size()
	var a = hut.call()
	a.fire = 100000
	a.out[Defs.Res.PLANKS] = 7      # away-fix 13: what lay in it burnt too
	a.inp[Defs.Res.LOGS] = 4
	Hazards._burn(c, a, Defs.Difficulty.HARD, true)
	t.check(c.buildings.size() == n and int(p.away.get("lost", 0)) == 1, "a fire: %s" % [p.away])
	t.check(int(p.away.get("goods", 0)) == 11, "the goods in it: %s" % [p.away])
	CivSiege._fall(s, c, 1, hut.call())
	t.check(int(p.away.get("lost", 0)) == 2, "a civ's soldiers: %s" % [p.away])
	s._rel_siege_fall(0, p, hut.call())
	t.check(c.buildings.size() == n and int(p.away.get("lost", 0)) == 3, "a rival's soldiers: %s" % [p.away])
	var key: int = Defs.tkey(c.home.x + 14, c.home.y + 14)
	c.walls.breaches.append_array(PackedInt32Array([key, key + 1]))
	s._walls_breached()
	t.check(int(p.away.get("walls", 0)) == 2, "walls: %s" % [p.away])
	var took: int = s.civ_war._rob(s, {"pid": 1, "loot": []}, 5)
	t.check(took > 0 and int(p.away.get("goods", 0)) == took + 11, "%d goods taken: %s" % [took, p.away])
	var copy = WB._roundtrip(t, s, "losses")
	t.check(copy.players[1].away == p.away, "after a load: %s" % [copy.players[1].away])
	_gone_for(s, 1, 3 * DAY)
	_back(s, 1)
	p.away.merge({"born": 0, "came": 0, "built": 0, "tech": 0, "died": {}}, true)
	var said: String = AwayCard.text(s, 1)
	t.check(said.contains("Buildings lost: 3\nWalls broken: 2\nGoods lost: %d" % (took + 11)) and not said.contains("as you left it"), "the card: " + said)

func test_book_half_a_day(t) -> void:
	var r: Array = WB._duo(t, WB.SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var p = s.players[1]
	Away._steps(s, 3)
	_trip(s, 1, DAY / 2)
	t.check(p.away.is_empty(), "half a day exactly is no report: %s" % [p.away])
	_trip(s, 1, DAY / 2 + 1)
	t.check(Book.fresh(p.away, s.tick), "more than half a day is one")
	var told: Dictionary = p.away.duplicate(true)
	_leave(s, 1)
	_gone_for(s, 1, 100)
	_back(s, 1)
	t.check(p.away == told, "a short drop lost the report: %s" % [p.away])
	t.check(Book.fresh(p.away, int(p.away.t1) + DAY - 1) and not Book.fresh(p.away, int(p.away.t1) + DAY), "it is shown for a day")

func test_book_saves(t) -> void:
	var r: Array = WB._duo(t, WB.SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	Away._steps(s, 3)
	var h: int = s.state_hash()
	s.players[1].away = {"t0": 1, "born": 1, "came": 1, "built": 1, "died": {"cold": 1}, "tech": 1}
	t.check(s.state_hash() == h, "the book is in the state hash (old worlds would change)")
	s.players[1].away = {}
	_trip(s, 1, 2 * DAY)
	var back = WB._roundtrip(t, s, "a report")
	t.check(back.players[1].away == s.players[1].away, "a report after a load: %s, was %s" % [back.players[1].away, s.players[1].away])
	_leave(s, 1)                                  # away again, the last report still fresh
	_things(s.players[1].colony)
	var mid = WB._roundtrip(t, s, "in the middle")
	t.check(mid.players[1].away == s.players[1].away and mid.players[1].away.has("prev"), "mid absence: %s, was %s" % [mid.players[1].away, s.players[1].away])
	for w in [s, mid]:
		w.players[1].colony._kill(w.players[1].colony.agents[0], "hunger")
		_gone_for(w, 1, 4 * DAY)
		_back(w, 1)
	t.check(mid.players[1].away == s.players[1].away and int(s.players[1].away.died.hunger) == 2, "both count on: %s, %s" % [mid.players[1].away, s.players[1].away])
	t.check(mid.state_hash() == s.state_hash(), "diverged after a load")

func test_book_town_log_names_the_dead(t) -> void:
	var s = Away._world(Defs.Difficulty.PEACEFUL, true)
	var c = s.colony
	var cit = c.cit_host.cit
	t.check(c.agents.size() >= 3, "three people")
	var grown: Dictionary = c.agents[0]
	var fam: int = cit.hh.crest[cit.household_of(int(grown.id))]
	grown.ls = 0
	c._kill(grown, "hunger")
	t.check(_last(cit).ends_with("Somebody of Family %d died (hunger)" % fam), "the line: " + _last(cit))
	c.agents[0].ls = Families.CHILD
	c._kill(c.agents[0], "cold")
	t.check(_last(cit).contains("A child of Family ") and _last(cit).ends_with("died (cold)"), "a child: " + _last(cit))
	c.agents[0].ls = Families.ELDER
	c._kill(c.agents[0], "old age")
	t.check(_last(cit).contains("An elder of Family ") and _last(cit).ends_with("died (old age)"), "an elder: " + _last(cit))

## The newest death line (a household that dies out may log more after it).
static func _last(cit) -> String:
	for i in range(cit._log.size() - 1, -1, -1):
		if String(cit._log[i]).contains(" died ("):
			return String(cit._log[i])
	return ""

func test_card_text(t) -> void:
	var s = TD._stocked(t, 4242)
	if s == null:
		return
	var p = s.players[1]
	p.away = {"t0": s.tick - 3 * DAY, "t1": s.tick, "born": 2, "came": 4, "built": 3, "tech": 1, "died": {"old age": 1, "hunger": 3, "cold": 1}}
	var said: String = AwayCard.text(s, 1)
	t.check(said.begins_with("3 days passed.\nBorn: 2\nDied: 5\n   cold 1, hunger 3\n   old age 1\nMoved in: 4\nBuildings finished: 3\nResearch finished: 1"), "it says: " + said)
	t.check(not said.contains("Offers") and not said.contains("Letters"), "nothing waits: " + said)
	p.away = {"t0": s.tick - DAY, "t1": s.tick, "born": 0, "came": 0, "built": 0, "tech": 0, "died": {}}
	t.check(AwayCard.text(s, 1) == "1 day passed.\nYour town is as you left it.", "a quiet day: " + AwayCard.text(s, 1))
	p.away.t0 = s.tick - DAY / 2 - 1
	t.check(AwayCard.text(s, 1).begins_with("Less than a day passed."), "a short one: " + AwayCard.text(s, 1))
	TL._send(s, 0, 1, "Welcome back")
	TD._walk_all(s)
	TD._home_all(s)
	TD._offer(s)
	TD._walk_all(s)
	t.check(AwayCard.offers(s, 1) == 1 and AwayCard.offers(s, 0) == 0, "offers for him: %d, for the sender: %d" % [AwayCard.offers(s, 1), AwayCard.offers(s, 0)])
	t.check(s.letters.unread(1) >= 1 and AwayCard.text(s, 1).contains("Letters to read: %d" % s.letters.unread(1)), "letters: " + AwayCard.text(s, 1))
	TP._open(s)
	TP._pact(s, 0, 1, "offer", "peace")
	t.check(AwayCard.text(s, 1).contains("Offers waiting for you: 2"), "trade and peace: " + AwayCard.text(s, 1))

## A town with a report for player `pid`, `ago` ticks after his return.
static func _told(t, tag: int):
	var r: Array = WB._duo(t, WB.SEED_B)
	if r.is_empty():
		return null
	var s = r[0]
	Away._steps(s, 3 + tag)                       # another return tick: AwayCard keeps what was closed
	_trip(s, 0, 2 * DAY)
	return s

func scene_test_card_shows_and_goes(t) -> void:
	AwayCard._closed.clear()
	var s = _told(t, 0)
	if s == null:
		return
	Contract.me_override = 1
	var hud = SurvivalHud.new()
	t.root.add_child(hud)
	hud.refresh(s)
	t.check(not hud.away_card.visible, "the player who stayed sees no card")
	Contract.me_override = 0
	hud.refresh(s)
	t.check(hud.away_card.visible and hud.away_card.lines.text.begins_with("2 days passed.\nDied: 2\n"), "the card: " + hud.away_card.lines.text)
	s.game_over = true                            # (the acting player's lost flag lives here, player 0 between ticks)
	hud.refresh(s)
	t.check(not hud.away_card.visible, "over the lost card")
	s.game_over = false
	hud.refresh(s)
	t.check(hud.away_card.visible, "it comes back after the lost card")
	s.tick += DAY
	hud.refresh(s)
	t.check(not hud.away_card.visible, "a day later it is still up")
	Contract.me_override = -1
	t.root.remove_child(hud)
	hud.queue_free()

func scene_test_card_closes(t) -> void:
	AwayCard._closed.clear()
	for how in ["button", "esc"]:
		var s = _told(t, 1 if how == "esc" else 0)
		if s == null:
			return
		var m = Rig.main_at(t, "awaycard" + how, Vector2i(1280, 720), s)
		var card = m.hud_survival.away_card
		Rig.settle(m)
		t.check(card.is_visible_in_tree(), "%s: the card is up" % how)
		t.check(not (m.hud.status_label.visible and m.hud.status_label.get_global_rect().intersects(card.get_global_rect())), "%s: the speed badge lies over the card" % how)   # (main.away_over_badge: it hides only where they meet)
		if how == "button":
			Rig.press(t, m, card.close_btn, "Close")
		else:
			Rig.key(m, KEY_ESCAPE)
		Rig.frames(m, 3)
		t.check(not card.visible, "%s: it did not close" % how)
		t.check(not m.hud.menu_open(), "%s: the pause menu opened as well" % how)
		Rig.steps(m, 60)
		Rig.frames(m, 3)
		t.check(not card.visible, "%s: it came back" % how)
		t.check(m.hud.status_label.visible, "%s: the speed badge is gone for good" % how)
		Rig.done(m)
