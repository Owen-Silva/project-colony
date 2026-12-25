extends RefCounted
## Lane reserve-cap: when a town signs, its reserve of every building material becomes all the public store holds. Workshops,
## research huts and the state office took that number in full: two of twelve test towns stood still for good (space-032,
## seeds 5 and 7). Now the charter's own reserve counts as at most one building's worth; one the player set counts in full.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Sim = preload("res://sim/sim.gd")
const News = preload("res://sim/econ/news.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")
const BrickT = preload("res://tests/test_bricks.gd")
const FirstT = preload("res://tests/test_brick_first.gd")
const EconScreen = preload("res://ui/econ/econ_screen.gd")
const R = Defs.Res

## [workshop, the input the reserve held back from it]
const SHOPS := [["research_hut", R.PLANKS], ["sawmill", R.LOGS]]
const BIG := 5000

## The charter's reserve of r is n (the sim sets it at signing, by no command).
static func _signed_with(c, r: int, n: int) -> void:
	c.econ.gov.reserve[r] = n

static func _player(t, c, r: int, n: int) -> void:
	t.check(c.econ.apply_command(CE.set_reserve(0, String(Defs.RES_IDS[r]), n), c) == "", "the player sets %s to %d" % [Defs.RES_IDS[r], n])

## One building's worth plus what the open public sites need.
static func _stays(c, r: int) -> int:
	c.cit_host._need_tick = -1
	return int(c.cit_host.build_want(r))

## What the state has asked for of r: bids at the market and open tenders.
static func _asked(c, r: int) -> int:
	var g: int = DE.good_of_res(r)
	var q := int(c.econ.contracts.state_pending(g))
	var bq: PackedInt64Array = c.econ.market.bq
	for i in range(0, bq.size(), 4):
		if int(bq[i]) == g and int(bq[i + 1]) == DE.ACC_GOV:
			q += int(bq[i + 2])
	return q

## Goods leave the over full test store until it has room.
static func _room(c) -> void:
	for r in c.stock.size():
		var out: int = maxi(0, int(c.cit.pub[r]) - (100 if c.is_food(r) else 20))
		c.stock[r] -= out
		c.cit.pub[r] -= out
	c.cit_host._need_tick = -1

func test_rescap_at_signing(t) -> void:
	var s = BrickT._asking()
	var c = s.colony
	for row in SHOPS:
		var r: int = row[1]
		var one: int = c.cit_host._build_floor(r)
		var signed: int = c.econ.gov.reserve[r]
		t.check(one > 0 and signed > one, "setup: %s: the charter's reserve %d is more than a building's %d" % [Defs.RES_IDS[r], signed, one])
		t.check(int(c.cit_host._state_keep(r)) == one, "%s: %d of it count, one building's worth is %d" % [Defs.RES_IDS[r], c.cit_host._state_keep(r), one])
		_signed_with(c, r, one - 1)
		t.check(int(c.cit_host._state_keep(r)) == one - 1, "%s: a smaller one counts as it is" % Defs.RES_IDS[r])

func test_rescap_workshops(t) -> void:
	for row in SHOPS:
		var s = BrickT._asking()
		var c = s.colony
		var h = c.cit_host
		var r: int = row[1]
		var b := FirstT._shop(s, row[0])
		var what := "%s, %s" % [row[0], Defs.RES_IDS[r]]
		_signed_with(c, r, BIG)
		var stays := _stays(c, r)
		FirstT._hold(c, r, stays * 2)
		t.check(h.avail_for(b, r) == stays, "%s: it may take what is past %d: %d of %d" % [what, stays, h.avail_for(b, r), stays * 2])
		t.check(h.input_kept(b) != r, "%s: its people stay" % what)
		FirstT._hold(c, r, stays)
		t.check(h.avail_for(b, r) == 0 and h.input_kept(b) == r, "%s: one building's worth and what sites need stay: %d to take" % [what, h.avail_for(b, r)])
		# the player's own number: all of it stays, as before
		FirstT._hold(c, r, stays * 2)
		_player(t, c, r, BIG)
		t.check(int(h._state_keep(r)) == BIG and h.avail_for(b, r) < 0 and h.input_kept(b) == r, "%s: a reserve the player set stays whole: keeps %d" % [what, h._state_keep(r)])
		_player(t, c, r, 0)
		t.check(int(h._state_keep(r)) == 0, "%s: and so does his 0" % what)

## A hut with nothing to research takes no goods: the dearest topic open to this town is not known yet.
static func _topic(c) -> void:
	var best := ""
	for n: Dictionary in c.tech.nodes():
		var id := String(n.id)
		if c.tech._known(id) and c.tech._stage_ok(id) and c.tech._missing_req(id) == "" and (best == "" or c.tech.cost(id) > c.tech.cost(best)):
			best = id
	c.tech.done.erase(best)
	c.tech.queue_add(best)

## Played: the goods come into the building, or never do.
func test_rescap_played(t) -> void:
	for row in SHOPS:
		var got: Array = []
		for own: bool in [false, true]:
			var s = BrickT._asking()
			var c = s.colony
			var r: int = row[1]
			var b := FirstT._shop(s, row[0])
			_room(c)
			_topic(c)
			t.check(c.tech.current != "", "setup: a topic is set")
			if own:
				_player(t, c, r, BIG)
			else:
				_signed_with(c, r, BIG)
			FirstT._hold(c, r, _stays(c, r) + 60)
			var id: int = int(b.id)
			got.append(BrickT._run(s, Defs.DAY_TICKS, func() -> bool: return int(c.building(id).inp[r]) > 0))
			print("RESCAP played %s own=%s workers=%d held=%s can_take=%d of %d topic=%s" % [row[0], own, int(c.building(id).workers), str(c.cit_host.held.get(id, "-")),
				c.cit_host.avail_for(c.building(id), r), c.cit.held(0, r), c.tech.current])
		print("RESCAP %s gets its %s after %d ticks, with the player's own reserve after %d" % [row[0], Defs.RES_IDS[row[1]], got[0], got[1]])
		t.check(int(got[0]) >= 0, "%s: with the charter's reserve it gets %s from the store within a day" % [row[0], Defs.RES_IDS[row[1]]])
		t.check(int(got[1]) == -1, "%s: with the player's it gets none in a day" % row[0])

func test_rescap_state_office(t) -> void:
	for own: bool in [false, true]:
		var s = BrickT._asking()                   # (kept: the colony only points at its sim)
		var c = s.colony
		var e = c.econ
		var r: int = R.PLANKS
		var g: int = DE.good_of_res(r)
		_room(c)
		e.market.withdraw(DE.ACC_GOV, g, 1000000)
		e.gov.arrears_on = 0
		if own:
			_player(t, c, r, 400)
		else:
			_signed_with(c, r, 400)
		var stays := _stays(c, r)
		t.check(stays < 200 and int(c.econ_room(r)) >= 400, "setup: %d stay, room for %d" % [stays, c.econ_room(r)])
		FirstT._hold(c, r, stays)
		var q0 := _asked(c, r)
		e.gov._state_office(e, c, r)
		var q1 := _asked(c, r) - q0
		if own:
			t.check(q1 > 0, "below the player's reserve it buys: %d" % q1)
			continue
		t.check(q1 == 0, "with one building's worth in store it does not buy back to the charter's 400: %d" % q1)
		FirstT._hold(c, r, 200)
		e.gov._state_office(e, c, r)
		t.check(int(e.market.offered(DE.ACC_GOV, g)) == 0 and int(c.cit.public_stock(r)) == 200, "and sells nothing under the 400")
		FirstT._hold(c, r, 0)
		q0 = _asked(c, r)
		e.gov._state_office(e, c, r)
		q1 = _asked(c, r) - q0
		t.check(q1 > 0 and q1 <= stays, "an empty store: it asks for %d, one building's worth and what sites need is %d" % [q1, stays])

## Food and what the food minister keeps stay on the full number.
func test_rescap_other_goods(t) -> void:
	var s = BrickT._asking()
	var c = s.colony
	var wheat: int = Defs.RES_IDS.find("wheat")
	_signed_with(c, wheat, 300)
	t.check(int(c.cit_host._state_keep(wheat)) == 300, "no building costs wheat: its reserve counts as it is (%d)" % c.cit_host._state_keep(wheat))
	t.check(int(c.cit_host._state_keep(R.FOOD)) == 0, "food is never held back")

func test_rescap_save(t) -> void:
	var s = BrickT._asking()
	var c = s.colony
	_room(c)
	_signed_with(c, R.LOGS, BIG)
	FirstT._hold(c, R.LOGS, 300)
	s.enqueue(CE.set_reserve(s.tick, "planks", 333))
	for i in 700:
		s.step()
	t.check(int(c.econ.gov.reserve[R.PLANKS]) == 333 and int(c.cit_host._state_keep(R.PLANKS)) == 333, "setup: the player's 333 planks count in full")
	var text := SaveSystem.to_json(s, 1)
	var s2 = Sim.new()
	t.check(SaveSystem.from_json(text, s2) == "" and s2.state_hash() == s.state_hash(), "it loads to the same hash")
	t.check(int(s2.colony.cit_host._state_keep(R.PLANKS)) == 333, "and the 333 are still his")
	for i in 3000:
		s.step()
		s2.step()
	t.check(s2.state_hash() == s.state_hash(), "and stays the same for 3000 ticks")
	# a save from v0.3.0 to v0.3.2 does not say whose a number is; its news say who changed it last (small-5)
	var d: Dictionary = s.to_dict()
	var gov := _find_gov(d)
	t.check(not gov.is_empty() and gov.erase("reserve_own"), "setup: the new field is in the save")
	var old := JSON.stringify(d)
	var s3 = Sim.new()
	s3.from_dict(JSON.parse_string(old))
	var g3 = s3.colony.econ.gov
	t.check(int(g3.reserve[R.PLANKS]) == 333 and int(s3.colony.cit_host._state_keep(R.PLANKS)) == 333, "an old save: the player's 333 planks count in full (%d)" % s3.colony.cit_host._state_keep(R.PLANKS))
	t.check(g3._own_list() == [int(R.PLANKS)], "and nothing else is his: %s" % str(g3._own_list()))
	var s4 = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s3, 1), s4) == "" and s4.state_hash() == s3.state_hash(), "saved again it loads to the same hash")
	for i in 3000:
		s3.step()
		s4.step()
	t.check(s4.state_hash() == s3.state_hash(), "and stays the same for 3000 ticks")
	# the change has left the news: it can't be told, so the number stays the town's
	d = JSON.parse_string(old)
	var ring: Array = _find_key(d, "ring")
	var cut := 0
	for j in range(0, ring.size(), DE.NEWS_FIELDS):
		if int(ring[j + 2]) == DE.NewsKind.POLICY_CHANGE and int(ring[j + 3]) == News.POL_RESERVE:
			ring[j + 3] = News.POL_BENEFIT
			cut += 1
	t.check(cut > 0, "setup: the change was in the news")
	var s5 = Sim.new()
	s5.from_dict(d)
	var one: int = s5.colony.cit_host._build_floor(R.PLANKS)
	t.check(int(s5.colony.cit_host._state_keep(R.PLANKS)) == mini(333, one), "nothing in the news: 333 planks count as %d, one building's worth is %d" % [s5.colony.cit_host._state_keep(R.PLANKS), one])

## Whose number it is by the news alone: the last one to change it.
func test_rescap_told_by_the_news(t) -> void:
	var s = BrickT._asking()
	var gov = s.colony.econ.gov
	t.check(gov._own_by_news().is_empty(), "signing the charter is no change by the player")
	gov.set_reserve(R.PLANKS, 333)
	gov.set_reserve(R.LOGS, 90)
	t.check(gov._own_by_news() == [int(R.LOGS), int(R.PLANKS)] or gov._own_by_news() == [int(R.PLANKS), int(R.LOGS)], "both are his: %s" % str(gov._own_by_news()))
	gov.set_reserve(R.LOGS, 80, DE.Cause.OFFICIAL)
	t.check(gov._own_by_news() == [int(R.PLANKS)], "an official changed the logs after him: %s" % str(gov._own_by_news()))
	for i in DE.NEWS_RING - 1:                # the ring is full and starts again: the planks' line is the one before the last to go
		s.colony.econ.news.log(DE.NewsKind.POLICY_CHANGE, News.POL_BENEFIT, DE.Cause.PLAYER, 0, i)
	t.check(gov._own_by_news().is_empty(), "his change has left the news")
	gov.set_reserve(R.PLANKS, 40)
	t.check(gov._own_by_news() == [int(R.PLANKS)], "a full ring is read in its order")

static func _find_key(d: Dictionary, key: String):
	if d.has(key):
		return d[key]
	for k in d:
		if d[k] is Dictionary:
			var got = _find_key(d[k], key)
			if got != null:
				return got
	return null

## The part of the save that holds the reserves.
static func _find_gov(d: Dictionary) -> Dictionary:
	if d.has("reserve") and d.has("pub_jobs"):
		return d
	for k in d:
		if d[k] is Dictionary:
			var got := _find_gov(d[k])
			if not got.is_empty():
				return got
	return {}

## small-5: the news forget, the officials don't. A reserve the player took over from a minister and still holds is his in a
## save of v0.3.0 to v0.3.2 too, long after its line has left the news.
func test_rescap_told_by_what_he_holds(t) -> void:
	var s = BrickT._asking()
	var c = s.colony
	c.econ.gov.set_reserve(R.PLANKS, 333)
	c.econ.gov.set_reserve(R.LOGS, 90)
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	_find_gov(d).erase("reserve_own")
	var ring: Array = _find_key(d, "ring")
	for j in range(0, ring.size(), DE.NEWS_FIELDS):
		if int(ring[j + 2]) == DE.NewsKind.POLICY_CHANGE and int(ring[j + 3]) == News.POL_RESERVE:
			ring[j + 3] = News.POL_BENEFIT
	d.colony.econ.officials["holds"] = [0, "reserve:planks"]
	var s2 = Sim.new()
	s2.from_dict(d)
	var gov = s2.colony.econ.gov
	t.check(gov._own_by_news().is_empty() and s2.colony.econ.officials.held_by("reserve:planks") == 0, "setup: not in the news, but he holds the planks")
	t.check(gov._own_list() == [int(R.PLANKS)], "the planks are his, the logs can't be told: %s" % str(gov._own_list()))
	t.check(int(s2.colony.cit_host._state_keep(R.PLANKS)) == 333, "his 333 count in full (%d)" % s2.colony.cit_host._state_keep(R.PLANKS))
	var s3 = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s2, 1), s3) == "" and s3.state_hash() == s2.state_hash(), "saved again it loads to the same hash")
	# Auto while he still holds it: the save says so, or the next load would make it his again
	gov.auto_reserve(R.PLANKS)
	t.check(not gov.reserve_own.has(int(R.PLANKS)) and gov.to_dict().get("reserve_own") == [], "after Auto the save has an empty list")
	var s4 = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s2, 1), s4) == "" and s4.state_hash() == s2.state_hash() and s4.colony.econ.gov.reserve_own.is_empty(), "and it stays the town's after a load")

## A town nobody has touched saves what it saved before.
func test_rescap_no_new_field_untouched(t) -> void:
	var s = BrickT._asking()
	t.check(not _find_gov(s.to_dict()).has("reserve_own"), "no reserve set by the player, no new field")

## small-5: "Auto" gives a reserve back to the town. A number the player set stood for good: 0 left workshops the last
## plank, 5000 stopped them, and no lever led back to the town's own rule.
func test_rescap_auto_again(t) -> void:
	var s = BrickT._asking()
	var c = s.colony
	var r: int = R.PLANKS
	_room(c)
	FirstT._hold(c, r, 40)
	s.enqueue(CE.set_reserve(s.tick, "planks", 333))
	for i in 700:
		s.step()
	t.check(int(c.cit_host._state_keep(r)) == 333 and c.econ.gov.reserve_own.has(r), "setup: 333 planks of the player's own count in full")
	t.check((c.econ.gov.snapshot_part().reserve_own as Array).has(r), "the panel is told it is the player's own")
	var auto := {"type": "econ_set_reserve", "tick": s.tick, "good": "planks", "n": -1}
	t.check(CE.validate(auto) == "" and CmdCheck.refusal(JSON.parse_string(JSON.stringify(auto))) == "", "the order for automatic is a good one, also off the wire")
	t.check(CE.validate(CE.set_reserve(0, "planks", -2)) != "", "-2 is not")
	var g: Dictionary = c.econ.gov.to_dict()
	s.enqueue(auto)
	for i in 700:
		s.step()
	var one: int = c.cit_host._build_floor(r)
	# the list is there and empty: with no list at all the load would ask the news, and the last change there is his
	t.check(not c.econ.gov.reserve_own.has(r) and c.econ.gov.to_dict().get("reserve_own") == [], "after Auto it is the town's again, in the save too")
	t.check(str(c.econ.gov.to_dict()) != str(g), "and the state of the town says so")
	t.check(one > 0 and int(c.econ.gov.reserve[r]) >= one and int(c.cit_host._state_keep(r)) == one, "%d of %d count: one building's worth is %d" % [c.cit_host._state_keep(r), c.econ.gov.reserve[r], one])
	var s2 = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), s2) == "" and s2.state_hash() == s.state_hash(), "it loads to the same hash")
	for i in 3000:
		s.step()
		s2.step()
	t.check(s2.state_hash() == s.state_hash(), "and stays the same for 3000 ticks")

## Every good goes back to the number the charter would give it: food two a person, a building material what the store
## holds and one building's worth at least, anything else nothing.
func test_rescap_auto_numbers(t) -> void:
	var s = BrickT._asking()
	var c = s.colony
	var gov = c.econ.gov
	for r: int in [R.BREAD, R.WHEAT, R.PLANKS]:
		_player(t, c, r, 7)
		_player(t, c, r, -1)
		var want := 0
		if r == R.BREAD:
			want = c.agents.size() * 2
		elif r == R.PLANKS:
			want = maxi(int(c.cit.public_stock(r)), int(c.cit_host._build_floor(r)))
		t.check(int(gov.reserve[r]) == want and not gov.reserve_own.has(r), "%s: %d, the charter's rule says %d" % [Defs.RES_IDS[r], gov.reserve[r], want])
	t.check(gov.reserve_own.is_empty(), "nothing is the player's own any more")

# ---- small-6: what the news say after Auto ----

## The policy lines about the planks, oldest first: [subject, cause, units].
static func _plank_lines(s) -> Array:
	var n = s.colony.econ.news
	var out := []
	for i in n.count:
		var j: int = posmod(n.head - n.count + i, DE.NEWS_RING) * DE.NEWS_FIELDS
		if int(n.ring[j + 2]) == DE.NewsKind.POLICY_CHANGE and int(n.ring[j + 3]) in [News.POL_RESERVE, News.POL_RESERVE_AUTO] and int(n.ring[j + 7]) == R.PLANKS:
			out.append([int(n.ring[j + 3]), int(n.ring[j + 4]), int(n.ring[j + 6])])
	return out

## The words of the News page's rows about the state's reserve, newest first: [story, why, tooltip].
static func _told(scr) -> Array:
	scr.show_page("news")
	scr._poll()
	var out := []
	for row in scr.pages.news.list.get_children():
		if row.is_queued_for_deletion() or row.get_child_count() < 5 or not String(row.tooltip_text).begins_with("The state "):
			continue
		out.append([String(row.get_child(2).text), String(row.get_child(3).text), String(row.tooltip_text)])
	return out

## Apply and Auto pressed on the real page; the News page then says whose number it is, with the number the sim keeps.
func scene_test_rescap_auto_news_says_the_towns_rules(t) -> void:
	var s = BrickT._asking()
	var r: int = R.PLANKS
	_room(s.colony)
	FirstT._hold(s.colony, r, 40)
	var gov = s.colony.econ.gov
	var scr = EconScreen.new()
	t.root.add_child(scr)
	scr.command.connect(s.enqueue)
	scr.open(s)
	scr.show_page("levers")
	scr._poll()
	var pg = scr.pages.levers
	(pg.pick_buttons[DE.good("planks")] as Button).pressed.emit()
	pg.lv.reserve.st.set_value(333)
	pg._mark(pg.lv.reserve)
	(pg.lv.reserve.ap as Button).pressed.emit()
	for i in 700:
		s.step()
	s.colony.econ._snap_dirty = true
	scr._poll()
	t.check(int(gov.reserve[r]) == 333 and gov.reserve_own.has(r), "setup: Apply made it 333, his own (%d)" % gov.reserve[r])
	var told := _told(scr)
	t.check(not told.is_empty() and told[0][0] == "The state now keeps 333 planks in reserve: your decision.", "his number is told as his: %s" % str(told.slice(0, 1)))
	scr.show_page("levers")
	scr._poll()
	t.check(pg.auto_res.visible, "Auto shows beside his number")
	pg.auto_res.pressed.emit()
	for i in 700:
		s.step()
	s.colony.econ._snap_dirty = true
	scr._poll()
	t.check(not gov.reserve_own.has(r) and int(gov.reserve[r]) != 333, "setup: Auto arrived, the town keeps %d" % gov.reserve[r])
	told = _told(scr)
	print("SAY small-6 news after Auto: %s" % str(told.slice(0, 2)))
	var want := "The state is back to keeping what its rules ask for: %d planks." % gov.reserve[r]
	t.check(not told.is_empty() and told[0][0] == want, "the newest line is '%s': %s" % [want, str(told.slice(0, 1))])
	t.check(not told.is_empty() and told[0][1] == "-" and not str(told[0]).contains("your decision"), "and nothing beside it says it was his decision: %s" % str(told.slice(0, 1)))
	t.check(told.size() >= 2 and told[1][0] == "The state now keeps 333 planks in reserve: your decision.", "the line before it still says what was true then")
	t.check(_plank_lines(s).back() == [News.POL_RESERVE_AUTO, DE.Cause.PLAYER, int(gov.reserve[r])], "in the sim's news the same: %s" % str(_plank_lines(s)))
	scr.close()
	scr.queue_free()

## His number can be the very one the rules give: Auto changes whose it is, so it is told. Pressed twice, it is told once.
func test_rescap_auto_told_once(t) -> void:
	var s = BrickT._asking()
	var gov = s.colony.econ.gov
	FirstT._hold(s.colony, R.PLANKS, 40)           # the rule asks for what the store holds: some
	_player(t, s.colony, R.PLANKS, -1)             # by the order, as in play: it tells the economy whose town it is
	var rule: int = gov.reserve[R.PLANKS]
	_player(t, s.colony, R.PLANKS, rule + 7)
	_player(t, s.colony, R.PLANKS, rule)
	t.check(gov.reserve_own.has(int(R.PLANKS)) and rule > 0, "setup: %d is his now" % rule)
	var was := _plank_lines(s).size()
	_player(t, s.colony, R.PLANKS, -1)
	t.check(int(gov.reserve[R.PLANKS]) == rule and _plank_lines(s).size() == was + 1 and _plank_lines(s).back()[0] == News.POL_RESERVE_AUTO, "the same number, but the town's: %s" % str(_plank_lines(s)))
	_player(t, s.colony, R.PLANKS, -1)
	t.check(_plank_lines(s).size() == was + 1, "nothing changed, nothing told: %s" % str(_plank_lines(s)))

## A save that does not say whose a reserve is (v0.3.0 to v0.3.2) is told by its news as before; the new line never makes a number his.
func test_rescap_auto_news_is_never_guessed_his(t) -> void:
	t.check(News.POL_IDS.slice(0, 17) == ["benefit", "min_wage", "pub_wage", "jobs", "reserve", "subsidy", "zone", "auto_award", "rate_auto",
		"project", "directive", "arrears", "borrow", "restructure", "freight_cap", "freight_cover", "freight"], "the words old saves are read by stand as they were")
	var s = BrickT._asking()
	var gov = s.colony.econ.gov
	gov.set_reserve(R.LOGS, 90)
	gov.set_reserve(R.PLANKS, 333)
	var old: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	_find_gov(old).erase("reserve_own")
	var a = Sim.new()
	a.from_dict(old)
	t.check(a.colony.econ.gov._own_list().size() == 2 and a.colony.econ.gov.reserve_own.has(int(R.PLANKS)), "an old save: both are his: %s" % str(a.colony.econ.gov._own_list()))
	gov.auto_reserve(R.PLANKS)
	t.check(gov._own_by_news() == [int(R.LOGS)], "the news alone: the logs are his, the planks are not: %s" % str(gov._own_by_news()))
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	t.check(_find_gov(d).has("reserve_own"), "the save says whose the numbers are")
	_find_gov(d).erase("reserve_own")
	var b = Sim.new()
	b.from_dict(d)
	t.check(b.colony.econ.gov._own_list() == [int(R.LOGS)], "without that list too: %s" % str(b.colony.econ.gov._own_list()))
	gov.auto_reserve(R.LOGS)
	t.check(_find_gov(s.to_dict()).get("reserve_own") == [], "all back on Auto: the save has an empty list, as before")
	gov.set_reserve(R.PLANKS, 50)
	t.check(gov._own_by_news() == [int(R.PLANKS)], "set by him again, it is his again: %s" % str(gov._own_by_news()))
	# his number can be the very one the rules ask for: only the line of Auto tells that it is his no more
	FirstT._hold(s.colony, R.PLANKS, 40)
	_player(t, s.colony, R.PLANKS, -1)
	var rule: int = gov.reserve[R.PLANKS]
	_player(t, s.colony, R.PLANKS, rule + 7)
	_player(t, s.colony, R.PLANKS, rule)
	t.check(rule > 0 and gov._own_by_news() == [int(R.PLANKS)], "%d, set by him: his" % rule)
	_player(t, s.colony, R.PLANKS, -1)
	t.check(int(gov.reserve[R.PLANKS]) == rule and gov._own_by_news() == [], "%d by the rules: not his: %s" % [rule, str(gov._own_by_news())])
	d = JSON.parse_string(JSON.stringify(s.to_dict()))
	t.check(_find_gov(d).get("reserve_own") == [], "the save says that nothing is his")
	_find_gov(d).erase("reserve_own")
	var e = Sim.new()
	e.from_dict(d)
	t.check(e.colony.econ.gov._own_list() == [], "without that list too: %s" % str(e.colony.econ.gov._own_list()))
