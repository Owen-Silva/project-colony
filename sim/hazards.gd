extends RefCounted
## Stage 3 hazards, scaled by difficulty and OFF on Peaceful (and before stage 3 starts: nothing
## burns or wears until the first tech node is researched, so stage 1-2 play is unchanged).
## Fire: lightning in storms sets a wooden building alight (`b.fire` = seconds burning); it may
## jump to one wooden neighbour every FIRE_SPREAD_SECONDS; colonists douse it (a well nearby helps);
## Chill: it burns out (buffers lost), Hard: the building burns down. Wear: powered machines that
## ran wear 1% per WEAR_SECONDS; worn ones run slower (never break); 1 part resets it.
## Chance rolls hash the tick and the landing tile (no draws from the sim RNG, so stage 1-2 RNG
## streams are untouched). View effects go to colony.fx (never saved or hashed).

const Defs = preload("res://sim/defs.gd")
const R = Defs.Res
const Tech = preload("res://sim/tech.gd")

static func active(c) -> bool:
	if c.difficulty == Defs.Difficulty.PEACEFUL:
		return false
	for n in Tech.NODES:
		if c.tech.unlocked(n.id):
			return true
	return false

## Deterministic roll in [0, 1000).
static func roll(c, salt: int) -> int:
	var h: int = (c.tick * 374761393 + (c.home.x * 7919 + c.home.y) * 668265263 + salt * 2246822519) & 0xffffffff
	h = ((h ^ (h >> 15)) * 0x2c1b3c6d) & 0xffffffff
	h = ((h ^ (h >> 12)) * 0x297a2d39) & 0xffffffff
	return ((h ^ (h >> 15)) & 0x7fffffff) % 1000

static func fx(c, k: String, b: Dictionary) -> void:
	c.fx.append({"k": k, "id": b.id, "x": b.x, "y": b.y})
	if c.fx.size() > 64:
		c.fx.pop_front()

## Once a second. `running`: consumer ids that worked this second; `gens`: generators that ran.
static func tick_second(c, running: Dictionary, gens: Dictionary) -> void:
	if not active(c):
		if c.difficulty == Defs.Difficulty.PEACEFUL:
			for b in c.buildings:
				if b.has("fire"):
					b.erase("fire")     # switched to Peaceful mid-fire
		return
	var d: int = c.difficulty
	if c.storm_now and roll(c, 1) < int(Defs.FIRE_STRIKE_PERMIL[d]):
		var wooden: Array = []
		for b in c.buildings:
			if b.done and Defs.burns(b.kind) and int(b.get("fire", 0)) == 0:
				wooden.append(b)
		if not wooden.is_empty():
			var b: Dictionary = wooden[roll(c, 2) * wooden.size() / 1000]
			fx(c, "lightning", b)
			ignite(c, b)
	for b in c.buildings.duplicate():
		if int(b.get("fire", 0)) > 0:
			_burn(c, b, d)
	_wear(c, running, gens, d)

static func ignite(c, b: Dictionary) -> bool:
	if int(b.get("fire", 0)) > 0 or not Defs.burns(b.kind):
		return false
	b.fire = 1
	fx(c, "fire_start", b)
	c._event("Fire! The %s is burning." % String(Defs.bdef(b.kind).name).to_lower())
	return true

static func _burn(c, b: Dictionary, d: int) -> void:
	b.fire = int(b.fire) + 1
	if int(b.fire) % Defs.FIRE_SPREAD_SECONDS == 0 and roll(c, 100 + b.id) < int(Defs.FIRE_SPREAD_PCT[d]) * 10:
		for o in c.buildings:
			if o.id != b.id and o.done and Defs.burns(o.kind) and int(o.get("fire", 0)) == 0 and gap(b, o) <= Defs.FIRE_SPREAD_GAP:
				o.fire = 1
				fx(c, "fire_spread", o)
				c._event("The fire spread to the %s." % String(Defs.bdef(o.kind).name).to_lower())
				break
	if int(Defs.FIRE_DESTROY[d]) > 0 and int(b.fire) >= int(Defs.FIRE_DESTROY[d]):
		fx(c, "fire_destroyed", b)
		c._event("The %s burned down." % String(Defs.bdef(b.kind).name).to_lower())
		c._release_all_for(b.id)
		if b.kind == "ranch":
			c._free_sheep(b, int(b.get("herd", 0)))
		c._remove_building(b)
	elif int(Defs.FIRE_BURNOUT[d]) > 0 and int(b.fire) >= int(Defs.FIRE_BURNOUT[d]):
		b.erase("fire")
		for r in Defs.RES_COUNT:
			b.out[r] = 0
			b.inp[r] = 0
		fx(c, "fire_burnout", b)
		c._event("The fire in the %s burned itself out; the goods inside are lost." % String(Defs.bdef(b.kind).name).to_lower())

## Tiles of open ground between two footprints (0 = touching), wrap-safe.
static func gap(a: Dictionary, b: Dictionary) -> int:
	var dx := Defs.wrap_dx(b.x, a.x)
	var gx := 0
	if dx >= a.w:
		gx = dx - a.w
	elif dx + b.w <= 0:
		gx = -(dx + b.w)
	var gy := 0
	if b.y >= a.y + a.h:
		gy = b.y - a.y - a.h
	elif b.y + b.h <= a.y:
		gy = a.y - b.y - b.h
	return maxi(gx, gy)

static func well_near(c, b: Dictionary) -> bool:
	var p: Vector2i = c.center(b)
	for o in c.buildings:
		if o.done and Defs.bdef(o.kind).get("well", false) and Defs.tile_dist(p, Vector2i(o.x, o.y)) <= int(Defs.bdef(o.kind).radius):
			return true
	return false

## A colonist free to help (idle, or a worker) heads for the nearest-id fire with room for one more.
static func think_douse(c, a: Dictionary) -> bool:
	for b in c.buildings:
		if int(b.get("fire", 0)) > 0 and not c._skip_unreachable(b) and c._count_tasks("douse", b.id) < Defs.FIREFIGHTERS:
			a.task = {"k": "douse", "s": "go", "b": b.id}
			return true
	return false

## A bucket thrown (task "douse" finished its work).
static func douse(c, a: Dictionary, b) -> void:
	if b == null or int(b.get("fire", 0)) <= 0:
		return
	var pct: int = int(Defs.DOUSE_PCT[c.difficulty]) + (Defs.WELL_BONUS_PCT if well_near(c, b) else 0)
	if roll(c, 5000 + a.id) < pct * 10:
		b.erase("fire")
		fx(c, "fire_out", b)
		c._event("The fire in the %s is out." % String(Defs.bdef(b.kind).name).to_lower())

static func _wear(c, running: Dictionary, gens: Dictionary, d: int) -> void:
	var per: int = int(Defs.WEAR_SECONDS[d]) * c.tech.bonus_pct("maintenance") / 100
	for b in c.buildings:
		if not b.done or not Defs.bdef(b.kind).get("wears", false):
			continue
		if int(b.get("wear", 0)) >= Defs.WEAR_REPAIR_AT and b.inp[R.PARTS] > 0:
			b.inp[R.PARTS] -= 1
			b.wear = 0
			b.wear_t = 0
			fx(c, "repaired", b)
			continue
		if per <= 0 or not (running.has(b.id) or gens.has(b.id)):
			continue
		b.wear_t = int(b.get("wear_t", 0)) + 1
		if int(b.wear_t) >= per:
			b.wear_t = 0
			b.wear = mini(100, int(b.get("wear", 0)) + 1)
