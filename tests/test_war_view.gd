extends RefCounted
## lane war-l2: a civ's soldiers as the player sees them: game/civ_hosts.gd, the column / tents / alarm in
## game/army_view.gd and the rows on the Army screen's Raids tab. The hosts are REAL ones: tests/test_civ_war.gd's world,
## angered until the civ arms, marches, arrives and goes home. The view gets a stub main (sim, me, chunks).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Explore = preload("res://sim/explore.gd")
const AD = preload("res://sim/army/army_defs.gd")
const ART = preload("res://game/art/army_art.gd")
const ArmyView = preload("res://game/army_view.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const CivHosts = preload("res://game/civ_hosts.gd")
const CivMarks = preload("res://game/civ_marks.gd")
const TW = preload("res://tests/test_civ_war.gd")
const St = CivWar.St
const TPX := Defs.TILE_PX

class Chunks:
	var origin_x := 0.0
	var origin_y := 0.0

class Main:
	extends Node
	var sim
	var me := 0
	var chunks := Chunks.new()
	var night = null
	var colony_view = null

## [view, main]
func _view(t, s) -> Array:
	var m := Main.new()
	m.sim = s
	t.root.add_child(m)
	var v = ArmyView.new()
	v.main = m
	v.ysort = Node2D.new()
	m.add_child(v.ysort)
	m.add_child(v)
	ART.texture()
	return [v, m]

## One frame with the camera on world px (x, y). (The atlas is baked on a worker: wait for it once.)
func _look(v, x: float, y: float) -> void:
	for i in 400:
		v.update_view(x, y, Vector2(1280, 720), 1.0)
		if v._tex_rid != RID():
			break
		OS.delay_msec(10)
	v._hscan = -1e9
	v.update_view(x, y, Vector2(1280, 720), 1.0)

static func _figs(v) -> int:
	var n := 0
	for i in v._mvis.size():
		n += int(v._mvis[i])
	return n

static func _tents(v) -> int:
	var n := 0
	for d in v._hdraw:
		if d >= 0:
			n += d / 32
	return n

## The player sees everything (on) or nothing at all (off).
static func _sight(s, h: Dictionary, on: bool) -> void:
	var ex = s.players[0].explore
	ex.counts.clear()
	ex.masks.clear()
	if not on:
		return
	var dx: int = Defs.wrap_dx(int(h.edge[0]), int(h["from"][0]))
	var dy: int = int(h.edge[1]) - int(h["from"][1])
	var n := maxi(1, maxi(absi(dx), absi(dy)))
	for i in range(0, n + 1, 2):
		var x := int(h["from"][0]) + dx * i / n
		var y := int(h["from"][1]) + dy * i / n
		for oy in range(-40, 41, Explore.CELL):
			for ox in range(-40, 41, Explore.CELL):
				if y + oy >= 0 and y + oy < Defs.WORLD_H:
					ex.counts[Explore.cell_key(posmod(x + ox, Defs.WORLD_W) / Explore.CELL, (y + oy) / Explore.CELL)] = 1

static func _px(tile: int) -> float:
	return float(tile * TPX + TPX / 2)

static func _text(scr) -> String:
	var out := ""
	for l in scr.body.find_children("*", "Label", true, false):
		out += l.text + "\n"
	return out

static func _find(scr, name: String):
	return scr.body.find_child(name, true, false)

## The row says exactly what host_info says.
func _check_row(t, s, scr, cid: int, what: String) -> void:
	scr._refresh(false)
	var h: Dictionary = s.civ_war.host_info(cid)
	var row = _find(scr, "Host_%d" % cid)
	t.check(row != null, "%s: a row for the civ" % what)
	if row == null:
		return
	var who: String = row.find_child("Who", true, false).text
	var tiles := maxi(absi(Defs.wrap_dx(int(h["from"][0]), int(h.target[0]))), absi(int(h["from"][1]) - int(h.target[1])))
	t.check(who == "%s: %d soldier%s, from their town %d tiles %s" % [s.players[0].trade.civ_name(s, cid), int(h.soldiers),
		"" if int(h.soldiers) == 1 else "s", tiles, ArmyScreen._compass(h["from"], h.target)], "%s: who = '%s'" % [what, who])
	var kinds: String = row.find_child("Kinds", true, false).text
	var sum := 0
	for k in h.kinds:
		sum += int(h.kinds[k])
		t.check(kinds.split(", ").has(ArmyScreen.kind_count(int(h.kinds[k]), String(k))), "%s: %s in '%s'" % [what, k, kinds])
	t.check(sum == int(h.soldiers), "%s: kinds add up (%d of %d)" % [what, sum, h.soldiers])
	var when: String = row.find_child("When", true, false).text
	var left := maxi(0, int(h.launch if int(h.state) == St.MUSTER else h.arrive) - s.tick)
	match int(h.state):
		St.MUSTER: t.check(when == "Arming, marches in %s" % CivWar._march_time(left), "%s: when = '%s'" % [what, when])
		St.MARCH: t.check(when == "On the march, arrives in %s" % CivWar._march_time(left), "%s: when = '%s'" % [what, when])
		St.HERE: t.check(when == "Attacking now", "%s: when = '%s'" % [what, when])
		St.HOME: t.check(when == "On the way home, back in %s" % CivWar._march_time(left), "%s: when = '%s'" % [what, when])
	var want: String = row.find_child("Want", true, false).text
	if int(h.state) == St.HOME:
		for r in h.loot:
			t.check(want.contains("%d %s" % [int(h.loot[r]), Defs.RES_NAMES[int(r)]]), "%s: loot '%s'" % [what, want])
		t.check(want.contains("nothing") == h.loot.is_empty(), "%s: loot '%s' of %s" % [what, want, h.loot])
	elif int(h.aim) == CivWar.Aim.DEMAND:
		t.check(want.begins_with("They want a deal"), "%s: want = '%s'" % [what, want])
	else:
		t.check(want.begins_with("They want what is in your stores"), "%s: want = '%s'" % [what, want])
	var all := _text(scr)
	t.check(not all.contains("No raids coming."), "%s: not 'No raids coming.'" % what)
	for w in ["host", "muster", "Aim", "civ "]:
		t.check(not all.contains(w), "%s: no inside word '%s'" % [what, w])

func test_war_view_words_and_places(t) -> void:
	t.check([0, 3, 7, 8, 38, 42, 49, 54, 96, 199, 230].map(CivHosts.rough) == [0, 3, 5, 10, 40, 40, 50, 50, 100, 200, 250], "rough numbers %s" %
		[[0, 3, 7, 8, 38, 42, 49, 54, 96, 199, 230].map(CivHosts.rough)])
	# launch 1000, 600 ticks of walking
	t.check(CivHosts.along(St.MARCH, 1000, 1000, 1600, 600, 1000.0) == 0.0, "sets out from the town")
	t.check(ArmyScreen.kind_count(1, "swordsman") == "1 swordsman" and ArmyScreen.kind_count(27, "crossbowman") == "27 crossbowmen"
		and ArmyScreen.kind_count(2, "machine_gunner") == "2 machine gunners" and ArmyScreen.kind_count(20, "militia") == "20 militia",
		"kinds in plain words")
	t.check(is_equal_approx(CivHosts.along(St.MARCH, 1000, 1000, 1600, 600, 1300.0), 0.5), "half way at half time")
	t.check(CivHosts.along(St.MARCH, 1000, 1000, 1600, 600, 1600.0) == 1.0 and CivHosts.along(St.MARCH, 1000, 1000, 1600, 600, 9999.0) == 1.0, "stops at the edge")
	t.check(CivHosts.along(St.HOME, 1000, 2000, 2600, 600, 2000.0) == 1.0 and CivHosts.along(St.HOME, 1000, 2000, 2600, 600, 2600.0) == 0.0, "and home again")
	t.check(is_equal_approx(CivHosts.along(St.HOME, 1000, 1150, 1300, 600, 1150.0), 0.25), "turned back a quarter of the way: starts there")
	t.check(ArmyView.camp_tents(60) > ArmyView.camp_tents(20) and ArmyView.camp_drillers(60) > ArmyView.camp_drillers(20), "a bigger host has more tents and more soldiers drilling")

func scene_test_war_view_nothing_going_on(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	var h: int = s.state_hash()
	t.check(not CivHosts.any(s) and CivHosts.trips(s).is_empty() and CivHosts.sig(s) == 0, "nobody on the move")
	var r := _view(t, s)
	var v = r[0]
	_look(v, _px(s.colony.home.x), _px(s.colony.home.y))
	t.check(v._hosts.is_empty() and v._hci.is_empty() and v._tci.is_empty() and v._hsig == 0, "nothing made")
	var scans: float = v._hscan
	for i in 5:
		v.update_view(0.0, 0.0, Vector2(1280, 720), 1.0)
	t.check(v._hscan == scans, "and nothing looked at")
	var scr = ArmyScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	scr.show_tab(ArmyScreen.T_RAIDS)
	t.check(_text(scr).contains("No raids coming."), "Raids tab: nothing coming")
	var b: int = scr.builds
	for i in 5:
		s.tick += 30
		scr._refresh(false)
	t.check(scr.builds == b, "rows are not rebuilt each second (%d)" % (scr.builds - b))
	t.check(s.state_hash() != 0 and h != 0, "hashes")
	s.tick -= 150
	t.check(s.state_hash() == h, "looking changes nothing")
	scr.queue_free()
	r[1].queue_free()

func scene_test_war_view_whole_trip(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	TW._anger(s, cid)
	var r := _view(t, s)
	var v = r[0]
	var scr = ArmyScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	scr.show_tab(ArmyScreen.T_RAIDS)
	t.check(_text(scr).contains("No raids coming."), "before: nothing coming")
	# --- arming
	t.check(TW._go(t, s, s.tick + 12 * Defs.DAY_TICKS, cid, St.MUSTER), "arms")
	var h: Dictionary = s.civ_war.host_info(cid)
	var hash0: int = s.state_hash()
	_check_row(t, s, scr, cid, "arming")
	var b: int = scr.builds
	s.tick += 90
	_check_row(t, s, scr, cid, "arming, 3 s on")
	t.check(scr.builds == b, "the time ticks without new rows")
	s.tick -= 90
	_sight(s, h, false)
	_look(v, _px(h["from"][0]), _px(h["from"][1]))
	t.check(v._hosts.size() == 1 and _tents(v) == 0 and _figs(v) == 0, "land never explored: no tents (%d, %d figures)" % [_tents(v), _figs(v)])
	_sight(s, h, true)
	var c: Vector2i = v._hosts[0].camp
	_look(v, _px(c.x), _px(c.y))
	t.check(_tents(v) == ArmyView.camp_tents(int(h.soldiers)), "explored: %d tents for %d soldiers" % [_tents(v), h.soldiers])
	t.check(_figs(v) == ArmyView.camp_drillers(int(h.soldiers)) + 1, "%d drilling and one who leads" % (_figs(v) - 1))
	t.check(v._tints[AD.Faction.CIV_FIRST + cid].is_equal_approx(CivHosts.color(s, cid)), "in the civ's own colour")
	# --- on the road
	t.check(TW._go(t, s, s.tick + 5 * Defs.DAY_TICKS, cid, St.MARCH), "marches")
	h = s.civ_war.host_info(cid)
	_check_row(t, s, scr, cid, "marching")
	var t0: int = s.tick
	var dx := Defs.wrap_dx(int(h.edge[0]), int(h["from"][0]))
	var dy := int(h.edge[1]) - int(h["from"][1])
	_sight(s, h, true)
	for pct: int in [0, 50, 100]:
		s.tick = int(h.launch) + (int(h.arrive) - int(h.launch)) * pct / 100
		v.update_view(_px(h["from"][0]) + dx * TPX * pct / 100.0, _px(h["from"][1]) + dy * TPX * pct / 100.0, Vector2(1280, 720), 1.0)
		var e: Dictionary = v._hosts[0]
		t.check(absf(e.hx - (_px(h["from"][0]) + dx * TPX * pct / 100.0)) < 2.0 and absf(e.hy - (_px(h["from"][1]) + dy * TPX * pct / 100.0)) < 2.0,
			"%d%% of the way: at (%.1f, %.1f)" % [pct, e.hx / TPX, e.hy / TPX])
		t.check(_figs(v) == mini(ArmyView.HOST_FIGS, int(h.soldiers)) and _tents(v) == 0, "%d%%: %d figures, no tents left" % [pct, _figs(v)])
		t.check(e.mine and e.seen and e.label.begins_with(s.players[0].trade.civ_name(s, cid)), "%d%%: the alarm says '%s'" % [pct, e.label])
		t.check(e.label.ends_with("  " + CivWar._march_time(int(h.arrive) - s.tick)), "%d%%: in the letter's own words: '%s'" % [pct, e.label])
		_check_row(t, s, scr, cid, "%d%%" % pct)
	s.tick = (int(h.launch) + int(h.arrive)) / 2
	_sight(s, h, false)
	_look(v, v._hosts[0].hx, v._hosts[0].hy)
	t.check(_figs(v) == 0 and v._hosts[0].mine and not v._hosts[0].seen, "out of sight: no figure, the alarm still points there")
	s.tick = t0
	# --- at the town: the sim's own soldiers, no column
	t.check(TW._go(t, s, s.tick + 5 * Defs.DAY_TICKS, cid, St.HERE), "arrives")
	h = s.civ_war.host_info(cid)
	_sight(s, h, true)
	_look(v, _px(h.edge[0]), _px(h.edge[1]))
	var units := 0
	var foes := 0
	for u in s.army.n:
		if s.army.faction[u] == AD.Faction.CIV_FIRST + cid and s.army.state[u] != AD.St.FREE:
			units += 1
			foes += int(v._host[s.army.faction[u]])
	t.check(units == int(h.soldiers) and _figs(v) == 0, "%d real soldiers, %d figures: nobody twice" % [units, _figs(v)])
	t.check(foes == units, "they show as foes (red ring and bar)")
	t.check(v._hosts[0].mine and v._hosts[0].label.ends_with("attacks!"), "alarm: '%s'" % v._hosts[0].label)
	var sx := 0.0
	for q in h.squads:
		sx += float(s.army.x[s.army.squads.leader[q]]) / AD.SUB * TPX
	t.check(absf(v._hosts[0].hx - sx / h.squads.size()) < TPX * 2, "the alarm is where they are")
	_check_row(t, s, scr, cid, "attacking")
	# --- home with the loot
	t.check(TW._go(t, s, s.tick + 5 * Defs.DAY_TICKS, cid, St.HOME), "goes home")
	h = s.civ_war.host_info(cid)
	_check_row(t, s, scr, cid, "going home")
	_sight(s, h, true)
	s.tick = (int(h.since) + int(h.arrive)) / 2
	_look(v, _px(h["from"][0]) + dx * TPX * 0.5, _px(h["from"][1]) + dy * TPX * 0.5)
	t.check(_figs(v) == mini(ArmyView.HOST_FIGS, int(h.soldiers)) + int(not h.loot.is_empty()), "%d figures home, a cart for the loot %s" % [_figs(v), h.loot])
	t.check(v._hosts[0].label.ends_with("home in " + CivWar._march_time(int(h.arrive) - s.tick)), "'%s'" % v._hosts[0].label)
	t.check(TW._go(t, s, s.tick + 5 * Defs.DAY_TICKS, cid, St.REST), "is home")
	_look(v, _px(h["from"][0]), _px(h["from"][1]))
	t.check(v._hosts.is_empty() and _figs(v) == 0 and _tents(v) == 0 and v._hsig == 0, "nothing left on the map")
	scr._refresh(false)
	t.check(_text(scr).contains("No raids coming."), "Raids tab: nothing coming again")
	t.check(hash0 != 0, "ran")
	scr.queue_free()
	r[1].queue_free()

## Never the name of a civ the player has not met.
func scene_test_war_view_unmet_civ(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	TW._anger(s, cid)
	t.check(TW._go(t, s, s.tick + 12 * Defs.DAY_TICKS, cid, St.MARCH), "marches")
	var tr = s.players[0].trade
	var name: String = tr.civ_name(s, cid)
	t.check(CivHosts.strength_line(s, 0, cid).begins_with("About "), "met: '%s'" % CivHosts.strength_line(s, 0, cid))
	var n := int(s.civ_war.strength_of(cid).soldiers)
	t.check(CivHosts.strength_line(s, 0, cid) == "About %d could fight." % CivHosts.rough(n), "from the sim's %d" % n)
	var r := _view(t, s)
	var scr = ArmyScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	scr.show_tab(ArmyScreen.T_RAIDS)
	t.check(_text(scr).contains(name), "met: named")
	tr.met.erase(cid)
	t.check(not tr.is_met(cid), "not met")
	scr._refresh(false)
	_look(r[0], 0.0, 0.0)
	t.check(not _text(scr).contains(name) and _text(scr).contains("A distant nation: "), "Raids tab: a distant nation")
	t.check(r[0]._hosts[0].name == "A distant nation" and not r[0]._hosts[0].label.contains(name), "map: '%s'" % r[0]._hosts[0].label)
	t.check(CivHosts.strength_line(s, 0, cid) == "", "no head count of strangers")
	scr.queue_free()
	r[1].queue_free()
