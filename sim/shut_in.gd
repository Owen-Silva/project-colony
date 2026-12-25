extends RefCounted
## Lane closed-off: is there a way into building b? One question for the building's card, the helper's list, the shortage
## line and the news. A pure read: only World.blocked and World.terrain_peek (which never makes a chunk), no pathfinder,
## no kept answer, nothing written, the same on every computer; so the UI may ask it whenever it likes.
##
## It looks from the free tiles round b towards the crate, 4-way (the walker cuts no corners, so his 8 ways reach the same
## tiles), and gives up after NEAR tiles, or FAR for a building the town has already marked as not reachable.
## What it misses, and then says NOT_KNOWN (never a false SHUT):
##  - a closed yard of more than NEAR free tiles (FAR once the town has marked the building);
##  - a building shut in by buildings on an island of up to FAR tiles: the old words about water are the truer ones;
##  - a free yard on the coast farther out than home ground: an outpost's crew may land there.
## The buildings round it may be another town's. The crate itself, poles, walls and bridges are not asked about.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")

const NOT_KNOWN := 0
const OPEN := 1          # a walk from here to the crate exists
const SHUT := 2          # none, and only because of what was built round it
const NEAR := 96
const FAR := 600

static func shut_in(c, b: Dictionary) -> bool:
	return look(c, b) == SHUT

static func look(c, b: Dictionary) -> int:
	if c.buildings.is_empty() or b.kind == "crate":
		return NOT_KNOWN
	if b.done:
		var d := Defs.bdef(b.kind)
		if d.has("pole") or d.has("piece") or d.has("span"):
			return NOT_KNOWN             # nobody goes in
	var w = c.world
	var free: Array = []
	var ground: Array = []               # the tiles round it one could walk on if nothing stood there
	for y in range(int(b.y) - 1, int(b.y) + int(b.h) + 1):
		for x in range(int(b.x) - 1, int(b.x) + int(b.w) + 1):
			if x >= int(b.x) and x < int(b.x) + int(b.w) and y >= int(b.y) and y < int(b.y) + int(b.h):
				continue
			if Defs.PASSABLE[w.terrain_peek(x, y)]:
				ground.append(Defs.tkey(x, y))
				if not w.blocked.has(Defs.tkey(x, y)):
					free.append(Defs.tkey(x, y))
	if ground.is_empty():
		return NOT_KNOWN                 # water or rock all round
	if not free.is_empty():
		if Defs.tile_dist(Vector2i(int(b.x), int(b.y)), c.home) > Defs.COLONY_RADIUS:
			return NOT_KNOWN
		var way := _walk(c, free, false, FAR if int(b.get("unreach", 0)) != 0 else NEAR)
		if way != SHUT:
			return way
	return NOT_KNOWN if _walk(c, ground, true, FAR) == SHUT else SHUT

## From the tiles `from` towards the crate, nearest side first. OPEN = got there, NOT_KNOWN = gave up after `most` tiles,
## SHUT = no tile left to go on from. `through` = as if no building stood in the way.
static func _walk(c, from: Array, through: bool, most: int) -> int:
	var w = c.world
	var home: Dictionary = c.buildings[0]
	var hx := int(home.x)
	var hy := int(home.y)
	var hw := int(home.w) + 1
	var hh := int(home.h) + 1
	var seen := {}
	for k in from:
		seen[k] = true
	var todo := from.duplicate()
	while not todo.is_empty():
		var k: int = todo.pop_back()
		var x := k % Defs.WORLD_W
		var y := k / Defs.WORLD_W
		if posmod(x - hx + 1, Defs.WORLD_W) <= hw and y >= hy - 1 and y < hy + hh:
			return OPEN
		if seen.size() > most:
			return NOT_KNOWN
		var dx := Defs.wrap_dx(hx, x)
		var dy := hy - y
		var sx := 1 if dx >= 0 else -1
		var sy := 1 if dy >= 0 else -1
		var side: Array = [0, -sy, -sx, 0, sx, 0, 0, sy] if absi(dy) > absi(dx) else [-sx, 0, 0, -sy, 0, sy, sx, 0]
		for i in range(0, 8, 2):         # the last one put down is looked at first
			var nk := Defs.tkey(x + int(side[i]), y + int(side[i + 1]))
			if seen.has(nk) or not Defs.PASSABLE[w.terrain_peek(x + int(side[i]), y + int(side[i + 1]))] \
					or (not through and w.blocked.has(nk)):
				continue
			seen[nk] = true
			todo.append(nk)
	return SHUT

## Colony.building_status as the player should read it: "shut in" = buildings stand all round it; and no "unreachable" that
## is only left over from before a way was opened (the town's mark stays until somebody has walked there).
static func status(c, b: Dictionary) -> String:
	var way := look(c, b)
	if way == SHUT:
		return "shut in"
	var st := String(c.building_status(b))
	if way != OPEN or st != "unreachable" or not c.is_unreachable(b):
		return st
	if b.done and Defs.bdef(b.kind).has("gather") and c.gather_tiles(b.kind, b.x, b.y) == 0 \
			and c.gather_count(b.kind, b.x, b.y, false) > 0:
		return st                        # a way in, but none to what it gathers
	return ""
