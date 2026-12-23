extends RefCounted
## rel-fix-net 4: a building that grows never comes down on a hero, his own colony's or a visitor's, nor walls him in:
## another corner is taken, else the refusal says why. A company's expansion waits until the hero has moved on.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Levels = preload("res://sim/levels.gd")
const TB = preload("res://tests/test_bridges.gd")
const TS = preload("res://tests/test_levels_sim.gd")
const TEL = preload("res://tests/test_econ_levels.gd")
const T = Defs.Terrain

static func _mid(v: int) -> int:
	return v * Defs.SUB + Defs.SUB / 2

static func _hero(s, x: int, y: int) -> void:
	s.hero_x = _mid(x)
	s.hero_y = _mid(y)

## Water on the west and north sides of the 2x2 house at (x, y): only the SE corner is left to grow to.
static func _only_se(c, x: int, y: int) -> void:
	TB.paint(c.world, x - 1, y - 1, x - 1, y + 2, T.WATER)
	TB.paint(c.world, x - 1, y - 1, x + 2, y - 1, T.WATER)

func test_net_growth_own_hero(t) -> void:
	var r: Array = TS._arena(5151)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	var a = TS._built(c, h, "house", 12, 12)
	t.check(a != null, "a house on the arena grass")
	if a == null:
		return
	var x := int(a.x)
	var y := int(a.y)
	_hero(s, x + 2, y + 2)
	t.check(Levels.grow_error(c, a, x, y, Vector2i(3, 3)) == "the hero is standing there", "SE is where he stands: '%s'"
		% Levels.grow_error(c, a, x, y, Vector2i(3, 3)))
	t.check(Levels.grow_anchor(c, a, 2) == Vector2i(x - 1, y), "so it grows SW (%s)" % str(Levels.grow_anchor(c, a, 2)))
	_only_se(c, x, y)
	var why: String = Levels.can_upgrade(c, a, 2)
	t.check(why == "no room to grow to 3x3: the hero is standing there", "no other corner: '%s'" % why)
	t.check(Levels.apply_upgrade(c, {"id": int(a.id), "to": 2, "by": 0}) == why and not a.has("up") and int(a.w) == 2
		and not c.world.blocked.has(Defs.tkey(x + 2, y + 2)), "refused, nothing changed")
	# a house beside him that would close the last way out: refused as a placement is
	_hero(s, x + 3, y + 1)
	for q: Vector2i in [Vector2i(4, 1), Vector2i(3, 0), Vector2i(3, 2)]:
		TB.paint(c.world, x + q.x, y + q.y, x + q.x, y + q.y, T.WATER)
	why = Levels.can_upgrade(c, a, 2)
	t.check(why == "no room to grow to 3x3: that would wall the hero in", "walled in: '%s'" % why)
	t.check(Levels.hero_in_way(c, a, 2), "only he is in the way")
	_hero(s, x + 9, y + 9)
	t.check(not Levels.hero_in_way(c, a, 2) and Levels.can_upgrade(c, a, 2) == "", "he moved on: '%s'" % Levels.can_upgrade(c, a, 2))

func test_net_growth_visitor_family_company(t) -> void:
	var r: Array = TS._arena(5151)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	var a = TS._built(c, h, "house", 12, 12)
	t.check(p != null and a != null, "a visitor and a house")
	if p == null or a == null:
		return
	var x := int(a.x)
	var y := int(a.y)
	_only_se(c, x, y)
	p.hero.x = _mid(x + 2)
	p.hero.y = _mid(y + 2)
	var why: String = Levels.can_upgrade(c, a, 2)
	t.check(why.begins_with("no room to grow to 3x3: ") and why.ends_with("'s hero is standing there"), "the visitor is named: '%s'" % why)
	a.own = 1                            # a family's step starts by itself: refused the same, and asked again later
	t.check(Levels.apply_upgrade(c, {"id": int(a.id), "to": 2, "by": 1}) == why and not a.has("up"), "a family's house waits")
	a.erase("own")
	# a company's: the lot is told to wait, and grows once he is gone
	var cell := Defs.tkey(x, y)
	var acct := DE.ACC_FIRM + 1
	a.eo = acct
	t.check(Levels.hero_in_way(c, a, 2) and c.econ_lot_fits(cell, 2), "a hero beside it is no reason not to start: only the end waits")
	c.econ_upgrade_begin(cell, acct, 2)
	t.check(c.lot_waits(cell), "a company's finished expansion waits for him")
	p.present = false
	t.check(not c.lot_waits(cell), "a visitor who left the world holds up nothing")
	p.present = true
	p.hero.x = _mid(x + 9)
	p.hero.y = _mid(y + 9)
	t.check(not c.lot_waits(cell), "nor one who moved on")
	c.econ_upgrade_end(cell, true)
	t.check(int(a.w) == 3 and int(a.h) == 3 and Levels.lv(a) == 2, "then it grows: level %d, %dx%d" % [Levels.lv(a), int(a.w), int(a.h)])
	# a new company building on an empty lot
	var q := Vector2i(posmod(h.x + 12, Defs.WORLD_W), h.y - 14)
	p.hero.x = _mid(q.x + 1)
	p.hero.y = _mid(q.y + 1)
	t.check(c.lot_waits(Defs.tkey(q.x, q.y)), "a new building waits too")

## The project itself: all work done and a hero on the lot = still open, firm and lot at the old level; he goes = done.
func test_net_growth_project_waits(t) -> void:
	var r: Array = TEL.new()._expanding(9)
	var e = r[0]
	var host = r[1]
	var fid: int = r[2]
	var fm = e.firms
	var pid: int = fm.proj[fid]
	t.check(pid >= 0, "the expansion started")
	if pid < 0:
		return
	host.colony.waits[40] = true
	var p = e.construction._find(pid)
	for d in 90:
		for i in DE.HOURS_PER_DAY:
			e.hour(host)
		e.sim = host
		if int(p.done_mh) >= int(p.work_h) * 1000 and e.construction._mat_frac(p) >= DE.BP or fm.proj[fid] < 0:
			break
	t.check(int(p.done_mh) >= int(p.work_h) * 1000, "all the work is done")
	for i in DE.HOURS_PER_DAY * 12:      # longer than STALL_D: it is waiting, not given up
		e.hour(host)
	t.check(fm.proj[fid] == pid and int(fm.level[fid]) == 1 and int(host.colony.lots[40].lv) == 1,
		"twelve days later it still waits (project %d, level %d)" % [fm.proj[fid], fm.level[fid]])
	host.colony.waits.clear()
	e.hour(host)
	e.hour(host)
	t.check(fm.proj[fid] < 0 and int(fm.level[fid]) == 2 and int(host.colony.lots[40].lv) == 2, "he moved on: level %d, lot %s"
		% [fm.level[fid], str(host.colony.lots[40])])
	t.check(e.check_invariants().is_empty(), "invariants: %s" % str(e.check_invariants()))
