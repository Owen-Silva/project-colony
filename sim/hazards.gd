extends RefCounted
## Stage 3 hazards, scaled by difficulty and OFF on Peaceful (and before stage 3 starts: nothing
## burns or wears until the first tech node is researched, so stage 1-2 play is unchanged).
## Fire: lightning in storms sets a wooden building alight (`b.fire` = seconds burning); it may
## jump to one wooden neighbour every FIRE_SPREAD_SECONDS; colonists douse it (a well nearby helps);
## Chill: it burns out (buffers lost), Hard: the building burns down. Wear: powered machines that
## ran wear 1% per WEAR_SECONDS; worn ones run slower (never break); 1 part resets it.
## Chance rolls hash the tick and the landing tile (no draws from the sim RNG, so stage 1-2 RNG
## streams are untouched). View effects go to colony.fx (never saved or hashed).
## Fire safety (lane fire-tame, QA S1): before it a fire is a real threat (above). After it:
## firebreaks (a fire jumps with FIRE_SAFE_SPREAD_PCT, and a fire that was itself caught from a
## neighbour, `b.caught`, never jumps again, so a fire stays at its first building and the ones
## touching it) and lightning rods (strikes at FIRE_SAFE_STRIKE_PERMIL, never while a fire burns).
## Why: lightning only strikes in storms, and storms (then often the dusk call) send everyone to
## shelter, so a lightning fire burns unfought for minutes while each burning building rolls its
## own spread: before this the tech changed nothing until a well was built within 12 tiles.

const FIRE_SAFETY := "fire_safety"
const FIRE_SAFE_SPREAD_PCT := [0, 8, 15]     # vs Defs.FIRE_SPREAD_PCT [0, 35, 60]
const FIRE_SAFE_STRIKE_PERMIL := [0, 2, 4]   # vs Defs.FIRE_STRIKE_PERMIL [0, 5, 10]

const Defs = preload("res://sim/defs.gd")
const Weather = preload("res://sim/weather.gd")   # lane sun-l3: lightning and gale spread by the colony's weather
const R = Defs.Res
const Tech = preload("res://sim/tech.gd")
const Levels = preload("res://sim/levels.gd")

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
					put_out(b)          # switched to Peaceful mid-fire
		return
	var d: int = c.difficulty
	var safe: bool = c.tech.unlocked(FIRE_SAFETY)
	var bolt: int = Weather.bolt_pct(c)   # lane sun-l3: weather off = 100 in any storm (as before)
	if bolt > 0 and roll(c, 1) < strike_permil(c, d) * bolt / 100:
		var wooden: Array = []
		var burning := false
		for b in c.buildings:
			if int(b.get("fire", 0)) > 0:
				burning = true
			elif b.done and can_burn(b):
				wooden.append(b)
		if not wooden.is_empty() and not (safe and burning):   # lightning rods: one fire at a time
			var b: Dictionary = wooden[roll(c, 2) * wooden.size() / 1000]
			fx(c, "lightning", b)
			ignite(c, b, true)
	for b in c.buildings.duplicate():
		if int(b.get("fire", 0)) > 0:
			if b.has("lv") and not can_burn(b):   # level-nums: grown to stone or concrete while alight, the fire dies
				put_out(b)
				fx(c, "fire_out", b)
				continue
			_burn(c, b, d, safe)
	_wear(c, running, gens, d)

## Lightning chance per storm second, in tenths of a percent (lower after Fire safety).
static func strike_permil(c, d: int) -> int:
	return int((FIRE_SAFE_STRIKE_PERMIL if c.tech.unlocked(FIRE_SAFETY) else Defs.FIRE_STRIKE_PERMIL)[d])

## Chance (percent) that burning building `b` jumps to a neighbour on a spread try: after Fire
## safety lower, and 0 for a fire that was itself caught from a neighbour (firebreaks).
static func spread_pct(c, b: Dictionary, d: int) -> int:
	if not c.tech.unlocked(FIRE_SAFETY):
		return int(Defs.FIRE_SPREAD_PCT[d])
	return 0 if b.has("caught") else int(FIRE_SAFE_SPREAD_PCT[d])

## Can building `b` catch fire? A grown building goes by its own level (level 2 and up never burns), the rest by kind.
static func can_burn(b: Dictionary) -> bool:
	return Levels.burns(b) if b.has("lv") else Defs.burns(b.kind)

## The fire is over (doused, burned out, Peaceful): clear its keys.
static func put_out(b: Dictionary) -> void:
	b.erase("fire")
	b.erase("caught")

## `bolt`: lightning did it, and the news says so (words only: never saved, never hashed).
static func ignite(c, b: Dictionary, bolt := false) -> bool:
	if int(b.get("fire", 0)) > 0 or not can_burn(b):
		return false
	b.fire = 1
	fx(c, "fire_start", b)
	c._event(("Lightning set the %s on fire." if bolt else "Fire! The %s is burning.") % Levels.name_of(b).to_lower())
	return true

static func _burn(c, b: Dictionary, d: int, safe: bool) -> void:
	b.fire = int(b.fire) + 1
	if int(b.fire) % Defs.FIRE_SPREAD_SECONDS == 0 and roll(c, 100 + b.id) < spread_pct(c, b, d) * 10 * (Weather.spread_pct(c) if c.wx_on else 100) / 100:
		var up: bool = c.wx_on and roll(c, 100 + b.id) >= spread_pct(c, b, d) * 10   # lane sun-l3: the gale's extra odds jump downwind only
		for o in c.buildings:
			if o.id != b.id and o.done and can_burn(o) and int(o.get("fire", 0)) == 0 and gap(b, o) <= Defs.FIRE_SPREAD_GAP \
					and (not up or Weather.downwind(c, b, o)):
				o.fire = 1
				if safe:
					o.caught = 1      # firebreaks: this one won't jump on (only marked after the tech)
				fx(c, "fire_spread", o)
				c._event("The fire spread to the %s." % Levels.name_of(o).to_lower())
				break
	if int(Defs.FIRE_DESTROY[d]) > 0 and int(b.fire) >= int(Defs.FIRE_DESTROY[d]):
		fx(c, "fire_destroyed", b)
		c._event("The %s burned down." % Levels.name_of(b).to_lower())
		c._release_all_for(b.id)
		var burnt := _inside(b)
		if b.kind == "ranch":
			c._free_sheep(b, int(b.get("herd", 0)))
		c._remove_building(b)
		c.note_away("lost")
		c.note_away("goods", burnt)
	elif int(Defs.FIRE_BURNOUT[d]) > 0 and int(b.fire) >= int(Defs.FIRE_BURNOUT[d]):
		put_out(b)
		var burned := _inside(b)
		for r in Defs.RES_COUNT:
			b.out[r] = 0
			b.inp[r] = 0
		c.note_away("goods", burned)
		fx(c, "fire_burnout", b)
		c._event("The fire in the %s burned itself out; the goods inside are lost." % Levels.name_of(b).to_lower())

## Goods lying in a building: what it made and what it was going to use.
static func _inside(b: Dictionary) -> int:
	var n := 0
	for r in Defs.RES_COUNT:
		n += int(b.out[r]) + int(b.inp[r])
	return n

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
		put_out(b)
		fx(c, "fire_out", b)
		c._event("The fire in the %s is out." % Levels.name_of(b).to_lower())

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
