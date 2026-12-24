extends RefCounted

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const LG = preload("res://sim/levels_growth.gd")
const Levels = preload("res://sim/levels.gd")
const LevelsPanel = preload("res://ui/levels_panel.gd")
const Tech = preload("res://sim/tech.gd")
const TEL = preload("res://tests/test_econ_levels.gd")

class Land:
	var place := 50
	func centre_at(_x: int, _y: int) -> int:
		return place
	func value_at(_x: int, _y: int) -> int:
		return 100

class Grid:
	func ratio_of(_b: Dictionary) -> int:
		return 100

class Town:
	var tech := Tech.new()
	var cit := {"chartered": true, "land": Land.new()}
	var power := Grid.new()
	var econ
	var road := true
	func is_road(_x: int, _y: int) -> bool:
		return road
	func econ_desirability(cell: int, kind: String, lv: int) -> Dictionary:
		var p := Defs.key_tile(cell)
		return LG.lot_desirability(self, p.x, p.y, kind, lv)

func _town() -> Town:
	var c := Town.new()
	c.tech.levels_switch_on()
	for n in Tech.LEVELS_NODES:
		c.tech.done[n.id] = true
	c.econ = TEL.new()._new_econ()[0]
	c.econ.bind(c)
	c.econ.gov.tax[DE.TAX_WHICH.find("land")] = 0   # (its points have their own test, test_subsidy_levels)
	return c

func _building(kind: String, lv: int) -> Dictionary:
	return {"kind": kind, "lv": lv, "x": 10, "y": 10, "w": 3, "h": 3, "done": true}

func test_tower_district_score(t) -> void:
	var c := _town()
	var b := _building("mill", 6)
	var g := DE.good("flour")
	c.econ.market.short_bp[g] = DE.BP
	c.econ.gov.subsidy[g] = DE.SUBSIDY_MAX_BP
	var outside := LG.desirability(c, b)
	t.check(outside.score == 75 and outside.need == 85 and outside.block == "no_district", str(outside))
	t.check(LG.lot_desirability(c, 10, 10, "mill", 7) == outside, "the empty lot agrees outside")
	c.econ.zoning.paint_district(10, 10, 10, 12, true)
	t.check(LG.desirability(c, b) == outside, "the west edge alone does not count")
	c.econ.zoning.paint_district(10, 10, 10, 12, false)
	c.econ.zoning.paint_district(11, 11, 11, 11, true)
	var inside := LG.desirability(c, b)
	t.check(inside.score == 95 and inside.need == 85 and inside.block == "", str(inside))
	t.check(inside.parts == [["short_output", 30], ["centre", 20], ["district", 20], ["subsidy", 15], ["road", 10]], "sorted parts")
	t.check(LG.lot_desirability(c, 10, 10, "mill", 7) == inside, "the centre alone counts for both")
	t.check(LevelsPanel.parts_line(inside.parts).contains("tower district +20"), "panel names the points")
	t.check(LevelsPanel.held_text(c, b, outside) == "only homes can reach level 7 outside a tower district", "panel explains the gate")
	c.cit.land.place = 20
	c.econ.gov.subsidy[g] = 0
	var far := LG.desirability(c, b)
	t.check(far.block == "" and far.score < 85 and far.parts.has(["district", 20]), str(far))

func test_tower_district_steps(t) -> void:
	var c := _town()
	var farm := _building("farm", 4)
	var home := _building("house", 6)
	var five := LG.desirability(c, farm)
	var house := LG.desirability(c, home)
	var six := LG.desirability(c, _building("farm", 5))
	t.check(six.block == "" and not six.parts.has(["district", 20]), "level 6 can grow anywhere")
	t.check(house.block != "no_district" and not house.parts.has(["district", 20]), "no home gate")
	c.econ.zoning.paint_district(11, 11, 11, 11, true)
	t.check(LG.desirability(c, farm) == five, "same score, need and parts at level 5")
	t.check(LG.desirability(c, home) == house, "homes get no extra points")
	t.check(LG.desirability(c, _building("farm", 5)).score == six.score + 20, "farm bonus at level 6")
	c.econ.zoning.reset()
	c.road = false
	t.check(LG.desirability(c, _building("farm", 6)).block == "no_district", "district before road")
	for kind in ["warehouse", "coal_generator", "research_hut"]:
		t.check(Levels.can_upgrade(c, _building(kind, 6), 7) == "", "public upgrade anywhere: %s" % kind)
	for kind in ["farm", "ranch", "mill", "steel_mill"]:       # factories and farms: the same rule, whoever owns or pays
		for own in [0, 7]:
			var b := _building(kind, 6)
			b["own"] = own
			c.econ.zoning.reset()
			t.check(Levels.can_upgrade(c, b, 7, own) == "only homes can reach level 7 outside a tower district",
				"%s of owner %d outside a district: '%s'" % [kind, own, Levels.can_upgrade(c, b, 7, own)])
			c.econ.zoning.paint_district(11, 11, 11, 11, true)
			t.check(Levels.can_upgrade(c, b, 7, own) == "", "%s of owner %d inside one: '%s'" % [kind, own, Levels.can_upgrade(c, b, 7, own)])
	c.econ.zoning.reset()
	t.check(Levels.can_upgrade(c, _building("mill", 5), 6) == "", "level 6 needs no district")
	t.check(Levels.can_upgrade(c, _building("stone_house", 6), 7) == "", "a home needs none for level 7")
	var need: Array = Levels.FAMILY.keys().filter(func(k) -> bool: return Levels.needs_district(k, 7))
	need.sort()
	t.check(need == ["alloy_foundry", "bakery", "cement_works", "electronics_plant", "farm", "glassworks", "kiln",
		"machine_shop", "mason", "mill", "ranch", "sawmill", "smelter", "steel_mill", "weaver"], "the refused kinds: %s" % str(need))
	c.tech.done.erase("arcologies")
	t.check(LG.desirability(c, _building("farm", 6)).block == "locked", "research before district")

func test_tower_district_save(t) -> void:
	var c := _town()
	var e = c.econ
	var z = e.zoning
	z.paint(0, 2, 2, 4, DE.Z_IND)
	z.claim(Defs.tkey(0, 2))
	var before: Dictionary = z.to_dict()
	var counts: PackedInt64Array = z.zone_counts()
	var empty: int = e.state_hash()
	t.check(not before.has("district"), "old zoning format")
	z.paint_district(-1, 2, 1, 2, true)
	t.check(z.in_district(Defs.WORLD_W - 1, 2) and z.zone_at(0, 2) == DE.Z_IND, "wrap and overlap")
	t.check(z.zone_counts() == counts and z.is_claimed(Defs.tkey(0, 2)), "zones and claims stay put")
	var painted: Dictionary = z.to_dict()
	t.check(painted.district == [Defs.tkey(0, 2), Defs.tkey(1, 2), Defs.tkey(-1, 2)], "keys in ascending order")
	t.check(e.state_hash() != empty, "paint is hashed")
	z.paint_district(1, 2, -1, 2, false)
	t.check(z.to_dict() == before and e.state_hash() == empty, "erasing restores the untouched hash")
	z.paint_district(1, 2, 1, 2, true)
	z.paint_district(-1, 2, 0, 2, true)
	t.check(z.to_dict() == painted, "paint order does not matter")
	var loaded = TEL.new()._reload(e)
	t.check(loaded.canonical() == e.canonical(), "save, load, save gives identical text")
	z.from_dict(before)
	t.check(z.to_dict() == before and not z.in_district(0, 2), "old saves clear the district")

## The new cause widens the tallies only once it has a count, in any row, and a widened save loads back the same.
func test_tower_district_tallies(t) -> void:
	var e = _town().econ
	var old: int = DE.CAUSE_COUNT - 1
	t.check(e.labor.to_dict().lay_w.size() == 3 * old and e.households.to_dict().migr_w.size() == old
		and e.stats.to_dict().fev_w.size() == 3 * old, "old width while the new cause is unused")
	for row in 3:
		e.labor.lay_w.fill(0)
		e.labor.lay_w[row * DE.CAUSE_COUNT + DE.Cause.NO_DISTRICT] = 7
		e.labor.lay_w[row * DE.CAUSE_COUNT + 5] = 3
		t.check(e.labor.to_dict().lay_w.size() == 3 * DE.CAUSE_COUNT, "row %d keeps its count" % row)
		var back = TEL.new()._reload(e)
		t.check(back.labor.lay_w == e.labor.lay_w and back.canonical() == e.canonical(), "row %d loads back" % row)

func test_tower_district_commands(t) -> void:
	var c := _town()
	var e = c.econ
	var host = e.sim
	var first := CE.district_paint(0, 0, 0, 63, 63, true)
	var empty: int = e.state_hash()
	c.tech.done.erase("skyscrapers")
	t.check(e.apply_command(first, host) != "" and e.state_hash() == empty, "locked for this colony")
	c.tech.done["skyscrapers"] = true
	var bad := CE.district_paint(0, 0, 0, 64, 63, true)
	t.check(e.apply_command(bad, host) == "That area is too big to paint at once." and e.state_hash() == empty, "area too large")
	bad.x2 = 0
	bad.on = 1
	t.check(CE.validate(bad) != "", "on must be a bool")
	t.check(e.apply_command(first, host) == "", "fill the district")
	var full: int = e.state_hash()
	t.check(e.apply_command(first, host) == "" and e.state_hash() == full, "overlap is free")
	t.check(e.apply_command(CE.district_paint(0, 0, 0, 0, 0, false), host) == "", "one space left")
	var almost: int = e.state_hash()
	var over := CE.district_paint(0, 63, 0, 65, 0, true)
	t.check(e.apply_command(over, host) != "" and e.state_hash() == almost, "no partial paint")
	c.tech.done.erase("skyscrapers")
	t.check(e.apply_command(CE.district_paint(0, 0, 0, 63, 63, false), host) == "" and e.state_hash() == empty, "erase while locked")

## Rows above or below the world: cut off, never kept and never counted against the limit.
func test_tower_district_world_edge(t) -> void:
	var c := _town()
	var e = c.econ
	var host = e.sim
	var z = e.zoning
	var empty: int = e.state_hash()
	for y: int in [-70, Defs.WORLD_H, 1 << 40]:
		t.check(e.apply_command(CE.district_paint(0, 5, y, 9, y + 3, true), host) == "That area is outside the world."
			and e.state_hash() == empty, "row %d is refused" % y)
	t.check(e.apply_command(CE.district_paint(0, 0, -60, 63, 3, true), host) == "", "a box over the top edge")
	t.check(z.to_dict().get("district", []).size() == 64 * 4, "four rows of it are in the world: %d" % z.to_dict().get("district", []).size())
	t.check(e.apply_command(CE.district_paint(0, 0, Defs.WORLD_H - 2, 63, Defs.WORLD_H + 61, true), host) == "", "and the bottom edge")
	var d: Dictionary = z.to_dict()
	t.check(d.district.size() == 64 * 6 and d.district.min() == 0 and d.district.max() < Defs.WORLD_W * Defs.WORLD_H, "two more")
	# 4,096 - 384 tiles are left: a box that fits only because its outside rows are not counted
	t.check(e.apply_command(CE.district_paint(0, 100, -6, 157, 63, true), host) == "" and z.to_dict().district.size() == 384 + 58 * 64,
		"58 x 64 real tiles fill it to the last one")
	t.check(z.to_dict().district.size() == DE.DISTRICT_MAX, "exactly full")
	# a save that already holds such rows drops them
	d.district = d.district + [-5, Defs.WORLD_W * Defs.WORLD_H + 3]
	z.from_dict(d)
	t.check(z.to_dict().district.size() == 384, "they are dropped on load")

func test_tower_district_lockstep(t) -> void:
	var a := _town()
	var b := _town()
	for cmd in [CE.district_paint(0, 5, 6, 9, 10, true), CE.district_paint(1, 8, 7, 6, 6, false),
			CE.district_paint(2, -1, 6, 6, 6, true)]:
		t.check(a.econ.apply_command(cmd, a.econ.sim) == "" and b.econ.apply_command(cmd, b.econ.sim) == "", "same command accepted")
		t.check(a.econ.state_hash() == b.econ.state_hash(), "same hash after each command")

func test_tower_district_news(t) -> void:
	var c := _town()
	var e = c.econ
	var si := DE.sector("mill")
	var fid: int = e.firms.create("mill", Defs.tkey(10, 10), TEL.OWN)
	e.firms.activate(fid, 6)
	var cause: int = e.entry._grow_gate(e, fid, si, 6)
	t.check(cause == DE.Cause.NO_DISTRICT, "the district explains the block")
	var seq: int = e.news.seq()
	e.entry._held_news(e, fid, si, cause, 6)
	var got: Array = e.news.since(seq)
	var line: String = e.firms.name_of(fid) + " cannot grow past level 6: it is not in a tower district."
	t.check(got.size() == 1 and got[0].text == line, str(got))

## join-5b: the scan picked a company for level 7, then its district was erased before its start hour: it borrows nothing,
## pays nothing and starts nothing, and the news says why. With the district back the same company borrows and starts.
func test_tower_district_erased_before_the_start(t) -> void:
	var c := _town()
	var e = c.econ
	var fm = e.firms
	var si := DE.sector("mill")
	var g := DE.good("flour")
	e.market.short_bp[g] = DE.BP
	e.gov.subsidy[g] = DE.SUBSIDY_MAX_BP
	var fid: int = fm.create("mill", Defs.tkey(10, 10), TEL.OWN)
	fm.activate(fid, 6)
	var capex: int = e.construction.expansion_cost(String(DE.SECTORS[si].kind), 6, 7)
	TEL.new()._fund(e, fid, capex * 9 / 10 + fm.reserve(fid))      # a tenth short: it has to borrow
	fm.profit_ema[fid] = capex
	var acct: int = DE.ACC_FIRM + fid
	e.zoning.paint_district(11, 11, 11, 11, true)
	t.check(e.entry._grow_gate(e, fid, si, 6) == 0, "inside the district the scan may pick it")
	for on in [false, true]:
		e.zoning.paint_district(11, 11, 11, 11, on)
		var cash: int = e.ledger.bal(acct)
		var loan: int = e.ledger.loan(acct)
		var jobs: int = e.construction.projects.size()
		var seq: int = e.news.seq()
		e.entry._left = PackedInt64Array()
		e.entry._left.resize(DE.SECTORS.size())
		e.entry._cand = PackedInt64Array([fid, fm.serial_of(fid)])
		e.entry._ci = 0
		e.entry._done = 0
		e.entry._exp_run(e)
		if on:
			t.check(int(fm.proj[fid]) >= 0 and e.ledger.loan(acct) > loan, "painted again: it starts (project %d) with a loan of %d"
				% [int(fm.proj[fid]), e.ledger.loan(acct) - loan])
			continue
		t.check(int(fm.proj[fid]) < 0 and e.construction.projects.size() == jobs and int(fm.level[fid]) == 6, "erased: nothing starts")
		t.check(e.ledger.loan(acct) == loan and e.ledger.bal(acct) == cash, "erased: nothing is borrowed or paid")
		var got: Array = e.news.since(seq)
		t.check(got.size() == 1 and String(got[0].text).ends_with("cannot grow past level 6: it is not in a tower district."), "the news: %s" % str(got))
