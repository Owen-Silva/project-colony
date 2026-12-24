extends RefCounted
## Navy N5 carry list from the N4 review (navy-air plan). Pure tests, no nodes.
## 1. army.gd _pick uses combat.gd engage_ok: a row never picks what it cannot hit (the air rule: only F_AA rows aim
##    at a plane; the shore rule: a ship picks a land row only within SHORE_RANGE, a ship at any range);
## 2. army.gd _act calls fire_area_act for every AREA_FIRE_FLAGS row: a destroyer (F_SHORE_FIRE) on a FIRE_AREA
##    order shells its tile from _act's head, a patrol boat (no shore fire) does not;
## 3. game/army_view.gd MOD_DEFS: wall kinds 10 aa_gun / 11 coastal_gun / 12 radar_post have their own atlas cells
##    (they fell back to the landmine cell before), inside the atlas and drawn (not blank, not the landmine);
## 4. sim.gd _wall_run: a coastal gun goes only on a shore tile (land next to open water); elsewhere the run is
##    refused with the reason in the event, on the shore it is placed.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const World = preload("res://sim/world.gd")
const Army = preload("res://sim/army/army.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const AV = preload("res://game/army_view.gd")

const BX := 1000
const BY := 5000
const PF := AD.Faction.PLAYER
const BF := AD.Faction.BANDIT

# --- Helpers ---------------------------------------------------------------------------------------------------

static func _arena():
	var w = World.new(77)
	for yy in range(-40, 41):
		for xx in range(-40, 41):
			w.set_tile(posmod(BX + xx, Defs.WORLD_W), BY + yy, Defs.Terrain.GRASS)
	var a = Army.new()
	a.attach_world(w)
	a.lod_force = AD.Lod.HOT
	return a

static func _put(a, kind: String, fac: int, tx: int, ty: int, sq: int = -1) -> int:
	return a.spawn(kind, fac, posmod(tx, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)

static func _tiles(n: int) -> int:
	return n * AD.SUB

static func _apply_now(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

static func _has_event(list: Array, part: String) -> bool:
	for e in list:
		if String(e).contains(part):
			return true
	return false

## A free horizontal run of n tiles near home with no water within 3 tiles (passable, no road, no hero).
static func _dry_run(s, c, n: int) -> Vector2i:
	var h: Vector2i = c.home
	var ht: Vector2i = s.hero_tile()
	for dy in range(6, 40):
		for dx in range(-30, 30):
			var ok := true
			for i in range(-3, n + 3):
				for oy in range(-3, 4):
					var x := posmod(h.x + dx + i, Defs.WORLD_W)
					var y := h.y + dy + oy
					if y < 0 or y >= Defs.WORLD_H or s.world.tile(x, y) == Defs.Terrain.WATER:
						ok = false
			for i in n:
				var x := posmod(h.x + dx + i, Defs.WORLD_W)
				var y := h.y + dy
				if not ok or not s.world.passable(x, y) or c.roads.has(Defs.tkey(x, y)) or ht == Vector2i(x, y):
					ok = false
					break
			if ok:
				return Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
	return Vector2i(-1, -1)

# --- 1. _pick: the air rule and the shore rule ------------------------------------------------------------------

func test_hooks_pick_air_rule(t) -> void:
	var a = _arena()
	var rif := _put(a, "rifleman", PF, BX, BY)
	var fig := _put(a, "fighter", BF, BX + 2, BY)
	var r := _tiles(12)
	t.check(a._pick(rif, r, r) == -1, "a rifleman picked a fighter (only F_AA rows aim at planes)")
	var thug := _put(a, "bandit_thug", BF, BX + 8, BY)
	t.check(a._pick(rif, r, r) == thug, "a rifleman passed over the thug behind the plane (%d)" % a._pick(rif, r, r))
	var sc := _put(a, "scout_plane", PF, BX - 2, BY + 1)
	var p: int = a._pick(sc, r, r)
	t.check(p != fig, "a scout plane (no AA) picked a fighter")
	t.check(p == thug, "a scout plane hits land: it should pick the thug (%d)" % p)
	var b = _arena()
	var ff := _put(b, "fighter", PF, BX, BY)
	var ef := _put(b, "fighter", BF, BX + 3, BY)
	t.check(b._pick(ff, r, r) == ef, "a fighter (F_AA) should pick the enemy fighter (%d)" % b._pick(ff, r, r))
	var de := _put(b, "destroyer", PF, BX - 2, BY + 2)
	t.check(b._pick(de, r, r) == ef, "a destroyer (F_AA) should pick the enemy fighter (%d)" % b._pick(de, r, r))

func test_hooks_pick_shore_rule(t) -> void:
	var a = _arena()
	var pb := _put(a, "patrol_boat", PF, BX, BY)
	var r := _tiles(34)
	var far := _put(a, "bandit_thug", BF, BX + 20, BY)
	t.check(a._pick(pb, r, r) == -1, "a boat picked a land row 20 tiles off (shore cap 16)")
	var eb := _put(a, "patrol_boat", BF, BX + 30, BY)
	t.check(a._pick(pb, r, r) == eb, "ship vs ship has no shore cap: should pick the boat 30 tiles off (%d)" % a._pick(pb, r, r))
	var near := _put(a, "bandit_thug", BF, BX + 6, BY + 1)
	var p: int = a._pick(pb, r, r)
	t.check(p == near or p == eb, "a boat should pick within the shore range or a ship (%d)" % p)
	t.check(p != far, "a boat picked the land row beyond the shore range")
	# a land row still picks a ship at any range it can see (the shore rule binds the ship, not the shore)
	var rif := _put(a, "rifleman", BF, BX - 4, BY)
	var q: int = a._pick(rif, _tiles(8), _tiles(8))
	t.check(q == pb, "a rifleman 4 tiles off should pick the boat (%d)" % q)
	t.check(a.engage_ok(pb, near, 36 * AD.SUB * AD.SUB) and not a.engage_ok(pb, far, 400 * AD.SUB * AD.SUB), "engage_ok edges")

# --- 2. _act: area fire for every AREA_FIRE_FLAGS row -----------------------------------------------------------

func test_hooks_act_shore_fire(t) -> void:
	t.check((Army.AREA_FIRE_FLAGS & AD.F_SHORE_FIRE) != 0 and (Army.AREA_FIRE_FLAGS & AD.F_INDIRECT) != 0, "AREA_FIRE_FLAGS")
	var a = _arena()
	var sq: int = a.squads.create(0)
	var de := _put(a, "destroyer", PF, BX, BY, sq)
	a.set_order(sq, AD.Op.FIRE_AREA, BX + 12, BY)
	a.state[de] = AD.St.IDLE
	a.now = 50
	a._act(de, 1)
	t.check(a.shells_n == 1 and a.shells[Army.SH_FL] == 1, "_act did not shell the FIRE_AREA tile for a destroyer (%d)" % a.shells_n)
	var sq2: int = a.squads.create(0)
	var pb := _put(a, "patrol_boat", PF, BX, BY + 4, sq2)
	a.set_order(sq2, AD.Op.FIRE_AREA, BX + 5, BY + 4)
	a.state[pb] = AD.St.IDLE
	a._act(pb, 1)
	t.check(a.shells_n == 1, "a patrol boat (no shore fire) shelled from _act")

## The tick path too: a destroyer on a FIRE_AREA order shells within a few ticks (hot loop head).
func test_hooks_tick_shore_fire(t) -> void:
	var a = _arena()
	var sq: int = a.squads.create(0)
	_put(a, "destroyer", PF, BX, BY, sq)
	a.set_order(sq, AD.Op.FIRE_AREA, BX + 10, BY)
	for i in 40:
		a.tick(null)
		if a.shells_n > 0:
			break
	t.check(a.shells_n > 0, "a destroyer on a FIRE_AREA order 10 tiles off never shelled in 40 ticks")

# --- 3. army_view MOD_DEFS: the navy defence cells ---------------------------------------------------------------

func test_hooks_mod_cells_navy(t) -> void:
	t.check(AV.MOD_DEFS.size() * 2 + 32 == AV.MOD_CELLS, "MOD_CELLS = 32 concrete + 2 per defence (%d)" % AV.MOD_CELLS)
	t.check(AV.MOD_CELLS <= ((AV.MOD_CELLS + AV.MOD_COLS - 1) / AV.MOD_COLS) * AV.MOD_COLS, "atlas rows hold every cell")
	var seen := {}
	for st in 2:
		var mine: int = AV.mod_cell(AV.KD_MINE, 0, st)
		for kd in [Walls.AA_GUN, Walls.COASTAL_GUN, Walls.RADAR]:
			var c: int = AV.mod_cell(kd, 0, st)
			t.check(c != mine, "wall kind %d stage %d still draws the landmine cell" % [kd, st])
			t.check(c >= 32 and c < AV.MOD_CELLS, "cell %d inside the atlas" % c)
			seen[c] = true
		for kd in [Walls.BUNKER, Walls.MG_NEST, Walls.AT_GUN, AV.KD_MINE, AV.KD_SPIKE, Walls.SKY_LAUNCHER]:
			seen[AV.mod_cell(kd, 0, st)] = true
	t.check(seen.size() == 18 and AV.mod_cell(Walls.SKY_LAUNCHER, 0, 1) == 49, "18 distinct defence cells: 9 defences x 2 stages (%d)" % seen.size())
	t.check(AV.MOD_DEFS[5] == "aa_gun" and AV.MOD_DEFS[6] == "coastal_gun" and AV.MOD_DEFS[7] == "radar_post", "MOD_DEFS ids")
	# the atlas really draws them: each cell has ink and differs from the landmine cell
	var im: Image = AV.mod_image()
	for st in 2:
		var mr: Rect2 = AV.mod_rect(AV.KD_MINE, 0, st)
		var mine_px: PackedByteArray = im.get_region(Rect2i(mr)).get_data()
		for kd in [Walls.AA_GUN, Walls.COASTAL_GUN, Walls.RADAR]:
			var rr: Rect2 = AV.mod_rect(kd, 0, st)
			var reg: Image = im.get_region(Rect2i(rr))
			var ink := 0
			for yy in reg.get_height():
				for xx in reg.get_width():
					if reg.get_pixel(xx, yy).a > 0.5:
						ink += 1
			t.check(ink > 40, "wall kind %d stage %d cell is blank (%d px)" % [kd, st, ink])
			t.check(reg.get_data() != mine_px, "wall kind %d stage %d cell is the landmine art" % [kd, st])

# --- 4. _wall_run: a coastal gun only on the shore ---------------------------------------------------------------

func test_hooks_coastal_gun_shore_only(t) -> void:
	var s = Sim.new()
	s.new_game(5252)
	var c = s.colony
	for i in Defs.RES_COUNT:
		c.stock[i] = 5000
	c.tech.unlock("naval_yards")
	t.check(c.tech.kind_unlocked("coastal_gun"), "naval_yards unlocks coastal_gun")
	var p := _dry_run(s, c, 3)
	t.check(p.x >= 0, "no dry run of 3 tiles near home")
	if p.x < 0:
		return
	t.check(not s.shore_tile(p.x, p.y) and not s.shore_tile(p.x + 1, p.y), "the dry run is not shore")
	var n0: int = s.events.size()
	_apply_now(s, [Commands.wall(0, p.x, p.y, p.x, p.y, "coastal_gun")])
	t.check(c.walls.piece_at(p.x, p.y) < 0, "a coastal gun went up inland")
	t.check(_has_event(s.events.slice(n0), "coastal gun needs a shore tile"), "no reason in the refusal: %s" % [s.events.slice(n0)])
	# open water two tiles east makes the middle tile shore (and only it: p is two tiles off)
	var wx := posmod(p.x + 2, Defs.WORLD_W)
	s.world.tile(wx, p.y)   # load the chunk first: set_tile edits cached chunks only
	s.world.set_tile(wx, p.y, Defs.Terrain.WATER)
	t.check(s.shore_tile(p.x + 1, p.y) and not s.shore_tile(p.x, p.y), "shore_tile: next to water yes, two off no")
	t.check(not s.shore_tile(wx, p.y), "a water tile is not shore")
	var n1: int = s.events.size()
	_apply_now(s, [Commands.wall(0, p.x + 1, p.y, p.x + 1, p.y, "coastal_gun")])
	t.check(c.walls.kind_at(posmod(p.x + 1, Defs.WORLD_W), p.y) == Walls.COASTAL_GUN, "a coastal gun on the shore was refused: %s"
		% [s.events.slice(n1)])
	# any other piece still goes up inland
	_apply_now(s, [Commands.wall(0, p.x, p.y, p.x, p.y, "palisade")])
	t.check(c.walls.piece_at(p.x, p.y) >= 0, "a palisade inland was refused: %s" % [s.events.slice(n1)])
