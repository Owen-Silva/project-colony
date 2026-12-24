extends RefCounted
## Lane old-lvl: companies of a world saved before building levels (v0.2.11 and older).
##
## There a company's level gave 1, 4, 12, 30, 60 times its first posts; now it gives 1, 2, 4, 8, 16 (DE.level_mult_bp).
## Loaded as they were, a town's companies would stand far above their posts and lay the difference off on the first day.
## So, once, when such a save is loaded, a company whose own building is bigger than its level (the state had it built)
## runs that building from now on: nothing else would ever tell it, once the building is at its top level.
## Then a company with more people than posts
##  1. goes up a level at a time until its posts seat them, where the game itself would let it grow: research, road,
##     power, services and land value as for any growing company, and its building goes up with it, lot and all;
##  2. keeps the posts it still lacks (firms.kept) while people sit on them. It hires nobody onto them and lets nobody
##     go for them; a company that sells less sheds a tenth a day, as every company does.
##
## How a save says it is old: its market has DE.G_V2 goods or fewer. Every save written since building levels has all of
## DE.G, so a repaired world, a friend joining it and a world of the first builds with levels are never touched.

const DE = preload("res://sim/econ/defs_econ.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")

static func is_old(e) -> bool:
	return e != null and e.chartered() and e.market.load_goods > 0 and e.market.load_goods <= DE.G_V2

## Seats colony c's companies. Returns {"over": companies above their posts, "raised", "steps", "kept", "kept_posts",
## "housed": companies brought up to the level of their building}.
static func seat(c) -> Dictionary:
	var out := {"over": 0, "raised": 0, "steps": 0, "kept": 0, "kept_posts": 0, "housed": 0}
	if c == null or not is_old(c.econ):
		return out
	var e = c.econ
	var fm = e.firms
	e.market.load_goods = 0                  # once
	for fid in fm.n:
		if fm.status[fid] != DE.FS_ACTIVE and fm.status[fid] != DE.FS_DISTRESS:
			continue
		var si: int = fm.kind[fid]
		if fm.proj[fid] < 0 and _to_building(c, e, fid, si):
			out.housed += 1
		var w: int = fm._staff(fid)
		if w <= fm.jobs_at(si, fm.level[fid]):
			continue
		out.over += 1
		var at: int = fm.level[fid]
		# A home company's level is its beds (more of them would stand empty), and one that is building has its next level
		# ordered: those only keep their posts.
		if fm.proj[fid] < 0 and String(DE.SECTORS[si].kind) != "housing":
			while w > fm.jobs_at(si, fm.level[fid]) and _raise(c, e, fid, si):
				out.steps += 1
		if fm.level[fid] > at:
			out.raised += 1
		var short: int = w - fm.jobs_at(si, fm.level[fid])
		if short > 0:
			fm.kept[fid] = [fm.serial_of(fid), w]
			out.kept += 1
			out.kept_posts += short
	fm._dirty = true
	e._snap_dirty = true
	return out

## Company fid at the level of its own standing building, if that is higher. True = it went up.
static func _to_building(c, e, fid: int, si: int) -> bool:
	var fm = e.firms
	var lk := DE.level_kind(si)
	if String(DE.SECTORS[si].kind) == "housing" or not Levels.has_levels(lk):
		return false
	var b = c.econ_building_at(_site(c, e, fid))
	if b == null or String(b.kind) != lk or not _owns(e, fid, b):
		return false
	var to := mini(Levels.lv(b), fm.lv_max(si))
	if to <= fm.level[fid]:
		return false
	fm.level[fid] = to
	_note_site(e, fid, Defs.tkey(int(b.x), int(b.y)))
	return true

## Building b is finished, open and company fid's own: the company put it up, or got it from its family at the charter.
static func _owns(e, fid: int, b: Dictionary) -> bool:
	if not b.done or bool(b.get("abandoned", false)) or b.has("ab"):
		return false
	if int(b.get("eo", 0)) != 0:
		return int(b.eo) == DE.ACC_FIRM + fid
	for row in e.cit_hand.get("rows", []):
		if int(row[0]) == int(b.id) and int(row[1]) == fid and int(row[3]) == e.firms.serial_of(fid):
			return true
	return false

## Company fid one level up, with its building if it has one that has levels. False = it may not; nothing changed but,
## at most, a building that stood below its company's level and came nearer to it.
static func _raise(c, e, fid: int, si: int) -> bool:
	var fm = e.firms
	var to: int = fm.level[fid] + 1
	var lk := DE.level_kind(si)
	if to > fm.lv_max(si):
		return false
	if Levels.has_levels(lk):
		if to > c.econ_level_max(lk):
			return false
		var cell := _site(c, e, fid)
		var b = c.econ_building_at(cell)
		if b != null:
			while Levels.lv(b) < to:
				var was := Levels.lv(b)
				if not _fits(c, cell, lk, was + 1):
					return false
				c.econ_upgrade_begin(cell, DE.ACC_FIRM + fid, was + 1)
				c.econ_upgrade_end(cell, true)
				if Levels.lv(b) <= was:
					return false                 # no room for the lot
				cell = Defs.tkey(int(b.x), int(b.y))
				_note_site(e, fid, cell)
		elif cell >= 0 and not _fits(c, cell, lk, to):
			return false
	fm.level[fid] = to
	return true

static func _fits(c, cell: int, kind: String, lv: int) -> bool:
	var d: Dictionary = c.econ_desirability(cell, kind, lv)
	return String(d.get("block", "")) == "" and int(d.get("score", 0)) >= int(d.get("need", 0))

## The cell of the building company fid works in. Handover rows of old saves name a family's building by its id only.
static func _site(c, e, fid: int) -> int:
	var s: int = e.firms.site(fid)
	if s >= 0:
		return s
	for row in e.cit_hand.get("rows", []):
		if int(row[1]) == fid and int(row[3]) == e.firms.serial_of(fid):
			var b = c.building(int(row[0]))
			return Defs.tkey(int(b.x), int(b.y)) if b != null and b.done else -1
	return -1

## A family's building that went up with its company is the company's site from now on, as in worlds of this version.
static func _note_site(e, fid: int, cell: int) -> void:
	for row in e.cit_hand.get("rows", []):
		if int(row[1]) == fid and int(row[3]) == e.firms.serial_of(fid):
			while row.size() < 5:
				row.append(-1)
			row[4] = cell
			e.firms.grace[fid] = [int(row[3]), cell]
