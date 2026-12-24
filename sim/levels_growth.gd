extends RefCounted
## v0.2.4 LV-A: the desirability signal private buildings grow on (research/building-levels.md section 4). Static and
## pure: integers only, no RNG, no clock (tests/test_levels.gd scans this file).
##
## score = clamp(LAND + DEMAND + LEVER, 0, 100) (v0.2.4 LV-CIT wires all three, doc 4.2):
## - LAND: the citizens land field (sim/citizens/land.gd value_at, 0..100, cached per 8 x 8 cell, refreshed by its own
##   sweep, so nothing here runs per tick). Homes and commerce 0..60 = value x 60 / 100, split into "centre" / "far"
##   (land.centre_at: the cell's place) and the rest ("road" when the lot's ring has one, else "services"; below the
##   place alone it is "industry_near"). Industry, farms, gathering, mines 0..30: the place x 20 / 50 plus "road" 10.
##   No land field (no citizens, a test colony) = the flat 50 / 30 "land" part of LV-A.
## - DEMAND: before the charter homes count their residents against beds ("crowded" 30 over, 15 full, "roomy" 0) and
##   producers their output on the families' shortage list ("short_output" 30) or crews >= 90 % ("busy" 15, else
##   "idle"). After the charter the city: homes >= 95 % full 30, >= 90 % 15; producers short_bp >= 2500 30, else busy.
## - LEVER: before the charter the shelter grant (+10 homes) and a bounty on the output (+20); after it the subsidy on
##   the output (up to +15) and the land tax (down to -15 at its cap, homes too).
## Every read is guarded (colony.get, has_method), so a colony without citizens or econ keeps the LV-A numbers.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const DE = preload("res://sim/econ/defs_econ.gd")

## Need to reach a level (index = the level grown to).
const GROW_AT := [0, 15, 30, 40, 55, 65, 75, 85]
const LAND_FLAT := 50
const LAND_CAP_HOMES := 60
const LAND_CAP_INDUSTRY := 30
const LAND_PLACE_INDUSTRY := 20   # the place part of industry LAND at the very centre (the road part is the rest)
const LAND_ROAD_INDUSTRY := 10
const PLACE_MAX := 50             # land.gd VALUE_BASE + VALUE_CENTRE: centre_at at the very centre
const PLACE_CENTRE := 35          # centre_at at or above this = "centre" (the inner half of the radius), else "far"
const DEMAND_HIGH := 30
const DEMAND_MID := 15
const FULL_HIGH_PCT := 95         # after the charter: city homes this full = DEMAND_HIGH ...
const FULL_MID_PCT := 90          # ... this full = DEMAND_MID
const BUSY_PCT := 90              # crew at or above this share of the cap = "busy"
const SHORT_BP_HIGH := 2500       # econ market short_bp at or above = "short_output"
const LEVER_GRANT := 10           # shelter grant on (homes)
const LEVER_BOUNTY := 20          # an open bounty on the building's output
const LEVER_SUBSIDY := 15         # at the econ subsidy cap (SUBSIDY_MAX_BP)
const LEVER_LAND_TAX := 15        # taken off at the land tax cap (DE.TAX_CAP_BP)
const LAND_TAX_I := 3             # DE.TAX_WHICH index of the land tax
const HELP_STAFF := 1             # help_mask bits, in the order they are said (they are saved in news records: append only)
const HELP_SHORTAGE := 2
const HELP_SUBSIDY := 4
const HELP_ROAD := 8
const HELP_CENTRE := 16
const HELP_FULL := 32
const HELP_WORDS := ["more workers", "a shortage of %s", "a subsidy", "a road next to it", "a more central lot", "fuller homes"]
const SUBSIDY_MAX_BP := 5000      # sim/econ/defs_econ.gd SUBSIDY_MAX_BP
## DIFFERENT services covering a home or commerce building a level needs (index = level): three wells count once.
const SVC_NEED := [0, 0, 0, 0, 1, 2, 3, 4]
## The kinds that count as services (each has a Defs "svc" radius). The order is the bit order of a news record's
## missing-kinds mask (services_mask), so new kinds go at the end.
const SVC_KINDS := ["well", "town_hall", "school", "clinic"]
const SVC_WORDS := ["a well", "a town hall", "a school", "a clinic"]

## Beds do not outrun people: one home growth step adds at most BEDS_PCT % of the city's people, and always up to
## BEDS_FLOOR so a small city grows. In people (BED_SCALE to a map bed) the steps add:
##   L1 -> L2 30, L2 -> L3 60, L3 -> L4 120, L4 -> L5 260 (= the floor: never held back in any city),
##   L5 -> L6 1,000 (needs 20,000 people), L6 -> L7 3,000 (needs 60,000).
## The economy starts at most MAX_EXPANSIONS (8) steps a quarter on top of this.
const BEDS_PCT := 5
const BEDS_FLOOR := 260
const BED_SCALE := 5              # people per map bed (= DE.BED_SCALE, colony.ECON_SCALE)

## Cause ids (doc 4.2); "land" is the flat placeholder part until the land field's parts land.
const CAUSES := ["road", "no_road", "services", "few_services", "centre", "far", "industry_near", "crowded", "roomy",
	"short_output", "busy", "idle", "grant", "subsidy", "land_tax", "no_power", "low_power", "locked", "no_room",
	"burning", "abandoned", "land", "beds_ahead", "no_district", "district"]

static func _homes_like(kind: String) -> bool:
	var fam := Levels.family(kind)
	return fam == "homes" or fam == "commerce"

static func _cit(colony):
	return colony.get("cit") if colony != null and colony is Object else null

static func _econ(colony):
	return colony.get("econ") if colony != null and colony is Object else null

static func _in_district(colony, x: int, y: int, w: int, h: int) -> bool:
	return Levels.in_district(colony, x, y, w, h)

## LAND parts of a w x h lot at (x, y) (doc 4.2). The land field is read at the lot's centre tile.
static func _land_parts(colony, kind: String, x: int, y: int, w: int, h: int) -> Array:
	var homes := _homes_like(kind)
	var cap := LAND_CAP_HOMES if homes else LAND_CAP_INDUSTRY
	var cit = _cit(colony)
	var land = cit.get("land") if cit != null else null
	if land == null:
		return [["land", mini(LAND_FLAT, cap)]]
	var cx := x + w / 2
	var cy := y + h / 2
	var place: int = clampi(int(land.centre_at(cx, cy)), 0, PLACE_MAX)
	var road: bool = colony.has_method("is_road") and _ring_has_road(colony, x, y, w, h)
	var pid := "centre" if place >= PLACE_CENTRE else "far"
	if not homes:
		var p := place * LAND_PLACE_INDUSTRY / PLACE_MAX
		return [[pid, p], ["road", LAND_ROAD_INDUSTRY] if road else ["no_road", 0]]
	var total := clampi(int(land.value_at(cx, cy)) * cap / 100, 0, cap)
	var pv := place * cap / 100
	var rest := total - pv
	var out := [[pid, pv]]
	if rest > 0:
		out.append(["road" if road else "services", rest])
	elif rest < 0:
		out.append(["industry_near", rest])
	elif not road:
		out.append(["no_road", 0])
	return out

## The good a producer makes (a Defs resource; -1 = none): the families' table, else its craft row. A mine's row says
## "deposit" (and research "research", a generator "fuel"): no good of the kind's own, out_of asks the ground.
static func _out_res(kind: String) -> int:
	if DC.UNITS_DAY.has(kind):
		return int(DC.UNITS_DAY[kind][0])
	if not Defs.has_kind(kind):
		return -1
	var cr = Defs.bdef(kind).get("craft")
	var out = cr.get("out", -1) if cr is Dictionary else -1
	return out if out is int else -1

## Lane firm-grow: the good building b makes (a Defs resource; -1 = none; b = {} for an empty lot): what its company
## sells, else what the ground gives: a mine's own ore, the crop the fields grow now. A mine used to be scored by the
## town's shortage of logs and a farm that sells wheat by the shortage of food.
static func out_of(colony, kind: String, b: Dictionary) -> int:
	if Levels.family(kind) == "homes":
		return -1
	if not b.is_empty() and _chartered(_cit(colony)):
		var econ = _econ(colony)
		var fid := company_of(econ, b)
		if fid >= 0:
			var g: int = econ.firms.out_good(fid)
			return Defs.RES_IDS.find(DE.GOOD_IDS[g]) if g >= 0 else -1
	if b.has("ore"):
		return int(b.ore)
	if kind == "farm" and colony != null and colony.has_method("grows_wheat") and colony.grows_wheat():
		return Defs.Res.WHEAT
	return _out_res(kind)

## People living in building `bid` before the charter: the members of every household whose home it is (households
## are few, scanned in id order; called at reviews and by the panel, never per tick).
static func _residents(cit, bid: int) -> int:
	var hh = cit.get("hh")
	if hh == null:
		return 0
	var n := 0
	for hid in hh.ids():
		if int(hh.home[hid]) == bid:
			n += int(hh.size_of(hid))
	return n

static func _chartered(cit) -> bool:
	return cit == null or bool(cit.get("chartered"))

## DEMAND parts (doc 4.2). `b` = {} for an empty lot (homes: the city's fill only; producers: the output).
## out = the good it makes (out_of).
static func _demand_parts(colony, kind: String, b: Dictionary, out: int) -> Array:
	var cit = _cit(colony)
	var econ = _econ(colony)
	var pre := cit != null and not _chartered(cit)
	if not pre and econ == null:
		return []
	if Levels.family(kind) == "homes":
		if pre:
			if b.is_empty():
				return []
			var beds := int(Levels.row(b).get("beds", 0))
			if beds <= 0:
				return []
			var res := _residents(cit, int(b.get("id", 0)))
			if res > beds:
				return [["crowded", DEMAND_HIGH]]
			return [["crowded", DEMAND_MID]] if res == beds else [["roomy", 0]]
		var hs = econ.get("households")
		if hs == null:
			return []
		var cap := int(hs.get("beds"))
		var fill := int(hs.pop_total()) * 100 / maxi(1, cap) if cap > 0 else 0
		if fill >= FULL_HIGH_PCT:
			return [["crowded", DEMAND_HIGH]]
		return [["crowded", DEMAND_MID]] if fill >= FULL_MID_PCT else [["roomy", 0]]
	if out >= 0:
		if pre:
			var sd = cit.get("short_days")
			if sd != null and out < sd.size() and int(sd[out]) > 0:
				return [["short_output", DEMAND_HIGH]]
		else:
			var mk = econ.get("market")
			var g := DE.good_of_res(out)
			var sb = mk.get("short_bp") if mk != null else null
			if sb != null and g >= 0 and g < sb.size() and int(sb[g]) >= SHORT_BP_HIGH:
				return [["short_output", DEMAND_HIGH]]
	if b.is_empty():
		return []
	if cit != null and not pre:
		var bz := _company_busy(econ, b)
		if bz >= 0:
			return [["busy", DEMAND_MID]] if bz == 1 else [["idle", 0]]
	var wcap := int(Levels.row(b).get("cap", 0))
	if wcap > 0 and int(b.get("workers", 0)) * 100 >= wcap * BUSY_PCT:
		return [["busy", DEMAND_MID]]
	return [["idle", 0]]

## Lane firm-grow: is the company working in b fully staffed (1), short of people (0), or is there no such company (-1)?
## Its own workers against its own posts. The people shown on the map are a few of them, rounded: a works with both its
## posts filled shows one person of two, so a full company read as idle and never grew past level 1.
static func _company_busy(econ, b: Dictionary) -> int:
	var fid := company_of(econ, b)
	if fid < 0:
		return -1
	var fm = econ.firms
	var posts: int = fm.jobs_at(int(fm.kind[fid]), int(fm.level[fid]))
	return 1 if posts > 0 and fm._staff(fid) * 100 >= posts * BUSY_PCT else 0

## The company working in building b, -1 = none (a family's, the town's, an empty one).
static func company_of(econ, b: Dictionary) -> int:
	var fm = econ.get("firms") if econ is Object else null
	if fm == null or b.has("ab") or not econ.has_method("firm_of_building"):
		return -1
	var fid: int = int(b.eo) - DE.ACC_FIRM if b.has("eo") else int(econ.firm_of_building(int(b.get("id", -1))))
	return fid if fid >= 0 and fid < int(fm.n) and int(fm.serial_of(fid)) >= 0 else -1

## Lane firm-grow: what would raise the score of a building that falls short of its next level, from its own parts: bits
## of HELP_WORDS. Only what still has points to give: no shortage when there is one, no subsidy at its top.
static func help_mask(kind: String, parts: Array) -> int:
	var m := 0
	var sub := 0
	for p in parts:
		match String(p[0]):
			"no_road":
				m |= HELP_ROAD
			"far":
				m |= HELP_CENTRE
			"idle":
				m |= HELP_STAFF | HELP_SHORTAGE
			"busy":
				m |= HELP_SHORTAGE
			"roomy":
				m |= HELP_FULL
			"subsidy":
				sub = int(p[1])
	if Levels.family(kind) == "homes":
		return m
	if _out_res(kind) < 0 and not (Defs.has_kind(kind) and Defs.bdef(kind).get("deposit", false)):
		return m & ~HELP_SHORTAGE
	return m | HELP_SUBSIDY if not parts.is_empty() and sub < LEVER_SUBSIDY else m

## "A shortage of planks, a subsidy or a more central lot would help" ("" = nothing would). good = what it makes.
static func help_text(mask: int, good: String = "what it makes") -> String:
	var w: Array = []
	for i in HELP_WORDS.size():
		if mask & (1 << i) != 0:
			w.append(String(HELP_WORDS[i]).replace("%s", good))
	if w.is_empty():
		return ""
	var t := _join(w, "or") + " would help"
	return t.left(1).to_upper() + t.substr(1)

## LEVER parts (doc 4.2): Owen's levers. out = the good it makes (out_of).
static func _lever_parts(colony, kind: String, out: int) -> Array:
	var cit = _cit(colony)
	var homes := Levels.family(kind) == "homes"
	if cit != null and not _chartered(cit):
		var gov = cit.get("gov")
		if gov == null:
			return []
		if homes:
			return [["grant", LEVER_GRANT]] if gov.grants_on() else []
		if out >= 0:
			for bo in gov.get("bounties"):
				if int(bo.get("res", -1)) == out:
					return [["grant", LEVER_BOUNTY]]
		return []
	var econ = _econ(colony)
	# One rule for every level. (This once read econ.government, which does not exist, so neither lever ever counted.)
	var gv = econ.get("gov") if econ != null else null
	if gv == null:
		return []
	var parts := []
	if not homes and out >= 0:
		var sub = gv.get("subsidy")
		var g := DE.good_of_res(out)
		if sub != null and g >= 0 and g < sub.size() and int(sub[g]) > 0:
			parts.append(["subsidy", mini(LEVER_SUBSIDY, int(sub[g]) * LEVER_SUBSIDY / SUBSIDY_MAX_BP)])
	# Every site pays the land tax. A new city's 0.5 % takes 1 point, the cap (5 %) all 15.
	var tx = gv.get("tax")
	if tx != null and tx.size() > LAND_TAX_I:
		var off := mini(LEVER_LAND_TAX, int(tx[LAND_TAX_I]) * LEVER_LAND_TAX / int(DE.TAX_CAP_BP[LAND_TAX_I]))
		if off > 0:
			parts.append(["land_tax", -off])
	return parts

static func _parts(colony, kind: String, x: int, y: int, w: int, h: int, b: Dictionary, to: int, district: bool) -> Array:
	var parts := _land_parts(colony, kind, x, y, w, h)
	var out := out_of(colony, kind, b)
	parts.append_array(_demand_parts(colony, kind, b, out))
	var tower := (to == 6 or to == 7) and not _homes_like(kind)
	parts.append_array(_lever_parts(colony, kind, out))
	if tower and district:
		parts.append(["district", 20])
	return _sort_parts(parts)

static func _sort_parts(parts: Array) -> Array:
	parts.sort_custom(func(a, c):
		if int(a[1]) != int(c[1]):
			return int(a[1]) > int(c[1])
		return String(a[0]) < String(c[0]))
	return parts

static func _score(parts: Array) -> int:
	var s := 0
	for p in parts:
		s += int(p[1])
	return clampi(s, 0, 100)

static func need(to: int) -> int:
	return int(GROW_AT[to]) if to >= 0 and to < GROW_AT.size() else 0

## Desirability of growing a placed building one level: {"score", "need", "block", "parts"}.
static func desirability(colony, b: Dictionary) -> Dictionary:
	var kind := String(b.get("kind", ""))
	var lv := Levels.lv(b)
	var to := lv + 1
	var x := int(b.get("x", 0))
	var y := int(b.get("y", 0))
	var w := int(b.get("w", 1))
	var h := int(b.get("h", 1))
	var district := to >= 6 and _in_district(colony, x, y, w, h)
	var parts := _parts(colony, kind, x, y, w, h, b, to, district)
	var out := {"score": _score(parts), "need": need(to), "block": "", "parts": parts}
	out.block = _block(colony, b, kind, to, district)
	if out.block == "low_power":
		out["add"] = int(power_look(colony, b, to).add)
	if out.block == "few_services":
		out["miss"] = services_mask(services_missing(colony, b))
	return out

## The same for an empty plot or lot (a building of `kind` at level `lv` there).
static func lot_desirability(colony, x: int, y: int, kind: String, lv: int) -> Dictionary:
	var lsz := Levels.size(kind, lv) if Levels.valid_level(kind, lv) else Vector2i(1, 1)
	var district := lv >= 6 and _in_district(colony, x, y, lsz.x, lsz.y)
	var parts := _parts(colony, kind, x, y, lsz.x, lsz.y, {}, lv, district)
	var block := ""
	if not Levels.valid_level(kind, lv) or Levels.level_unlocked(colony, kind, lv) != "":
		block = "locked"
	elif lv == 7 and not _homes_like(kind) and not district:
		block = "no_district"
	elif lv >= 3 and colony != null and colony.has_method("is_road"):
		var sz := Levels.size(kind, lv)
		if not _ring_has_road(colony, x, y, sz.x, sz.y):
			block = "no_road"
	return {"score": _score(parts), "need": need(lv), "block": block, "parts": parts}

## The first hard gate that stops the step to `to` ("" = none). Room (L1 -> L2) is checked by the upgrade itself (LV-B).
static func _block(colony, b: Dictionary, kind: String, to: int, district: bool) -> String:
	if not Levels.valid_level(kind, to):
		return "locked"
	if int(b.get("fire", 0)) > 0:
		return "burning"
	if bool(b.get("abandoned", false)):
		return "abandoned"
	if not bool(b.get("done", false)) or b.has("up"):
		return "locked"
	if Levels.level_unlocked(colony, kind, to) != "":
		return "locked"
	if to == 7 and not _homes_like(kind) and not district:
		return "no_district"
	if colony == null:
		return ""
	if to >= 3 and colony.has_method("is_road"):
		var x := int(b.get("x", 0))
		var y := int(b.get("y", 0))
		if not _ring_has_road(colony, x, y, int(b.get("w", 1)), int(b.get("h", 1))):
			return "no_road"
	if Levels.power_use(kind, to) > 0:
		var pw = colony.get("power")
		if pw == null or int(pw.ratio_of(b)) < 100:
			return "no_power"
	if _homes_like(kind) and services_covering(colony, b).size() < int(SVC_NEED[to]):
		return "few_services"
	if not bool(beds_look(colony, b, to).ok):
		return "beds_ahead"
	var look := power_look(colony, b, to)
	if not bool(look.ok):
		return "low_power" if bool(look.grid) else "no_power"
	return ""

## A home growing to level `to`, in people: {"add": the beds the step adds, "people": the city's people, "allow": the
## most one step may add there, "ok"}. Anything that is not a home, or a colony that cannot say its people, is ok.
static func beds_look(colony, b: Dictionary, to: int) -> Dictionary:
	var kind := String(b.get("kind", ""))
	var add := (Levels.beds(kind, to) - Levels.beds(kind, Levels.lv(b))) * BED_SCALE
	var people := _people(colony)
	var allow := maxi(BEDS_FLOOR, people * BEDS_PCT / 100)
	return {"add": add, "people": people, "allow": allow, "ok": people < 0 or add <= allow}

## The economy's people once the town is chartered, before that the colonists at the same scale; -1 = not known.
static func _people(colony) -> int:
	if colony == null:
		return -1
	var e = colony.get("econ")
	if e != null and e.get("households") != null:
		return int(e.households.pop_total())
	return int(colony.population()) * BED_SCALE if colony.has_method("population") else -1

## Growing b to level `to`: {"add": the power load the step adds, "grid": a power pole reaches b, "spare": the power
## left over there, "ok": the step adds nothing or the spare power covers it}. A growth step that is not ok waits; the
## Upgrade button only warns.
static func power_look(colony, b: Dictionary, to: int) -> Dictionary:
	var kind := String(b.get("kind", ""))
	var add := Levels.power_use(kind, to) - Levels.power_use(kind, Levels.lv(b))
	var out := {"add": add, "grid": true, "spare": 0, "ok": true}
	var pw = colony.get("power") if colony != null else null
	if add <= 0 or pw == null or not pw.has_method("spare_for"):
		return out
	var s: Dictionary = pw.spare_for(colony, b)
	out.grid = bool(s.grid)
	out.spare = int(s.spare)
	out.ok = out.grid and out.spare >= add
	return out

## A road tile on the ring of tiles round a w x h rectangle at (x, y).
static func _ring_has_road(colony, x: int, y: int, w: int, h: int) -> bool:
	for i in range(-1, w + 1):
		if colony.is_road(x + i, y - 1) or colony.is_road(x + i, y + h):
			return true
	for j in h:
		if colony.is_road(x - 1, y + j) or colony.is_road(x + w, y + j):
			return true
	return false

## The service kinds (SVC_KINDS order, each once however many stand there) with a finished building whose radius
## reaches the building's centre.
static func services_covering(colony, b: Dictionary) -> Array:
	var arr = colony.get("buildings") if colony != null else null
	if arr == null:
		return []
	var c := Vector2i(int(b.get("x", 0)) + int(b.get("w", 1)) / 2, int(b.get("y", 0)) + int(b.get("h", 1)) / 2)
	var got := 0
	for s in arr:
		if s == null or not bool(s.get("done", false)):
			continue
		var i := SVC_KINDS.find(String(s.get("kind", "")))
		if i < 0 or (got & (1 << i)) != 0:
			continue
		var r := Defs.svc_radius(SVC_KINDS[i])
		var sc := Vector2i(int(s.get("x", 0)) + int(s.get("w", 1)) / 2, int(s.get("y", 0)) + int(s.get("h", 1)) / 2)
		if Defs.tile_dist(sc, c) <= r:
			got |= 1 << i
	return services_of(got)

## The service kinds not covering the building (SVC_KINDS order).
static func services_missing(colony, b: Dictionary) -> Array:
	return services_of(((1 << SVC_KINDS.size()) - 1) & ~services_mask(services_covering(colony, b)))

static func services_mask(kinds: Array) -> int:
	var m := 0
	for k in kinds:
		m |= 1 << SVC_KINDS.find(String(k))
	return m

static func services_of(mask: int) -> Array:
	var out: Array = []
	for i in SVC_KINDS.size():
		if (mask & (1 << i)) != 0:
			out.append(SVC_KINDS[i])
	return out

## What a home short of services for level `to` needs, by name, from the kinds it misses: "needs a clinic nearby" when
## every missing kind is needed, else "needs 1 more service nearby: a school or a clinic".
static func services_text(missing: Array, to: int) -> String:
	var short := int(SVC_NEED[clampi(to, 0, SVC_NEED.size() - 1)]) - (SVC_KINDS.size() - missing.size())
	if short <= 0 or missing.is_empty():
		return ""
	var w: Array = []
	for k in missing:
		w.append(SVC_WORDS[SVC_KINDS.find(String(k))])
	if short >= w.size():
		return "needs %s nearby" % _join(w, "and")
	return "needs %d more service%s nearby: %s" % [short, "" if short == 1 else "s", _join(w, "or")]

static func _join(w: Array, last: String) -> String:
	if w.size() < 2:
		return "" if w.is_empty() else String(w[0])
	return "%s %s %s" % [", ".join(w.slice(0, w.size() - 1)), last, String(w[w.size() - 1])]
