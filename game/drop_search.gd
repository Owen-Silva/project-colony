extends RefCounted
## Where soldiers can come down from orbit, for the window that shows the ground (ui/landing_picker.gd): the face of
## game/landing_search.gd, and line(at) with its own words about a place. Open ground round the towns he has seen there comes
## first, nearest first: of those he attacks, then his own. Then the good landing places, each moved to open ground beside it.
## Only looks, and no rule: soldiers may land wherever Drops.error() says yes, so also under trees.

const Defs = preload("res://sim/defs.gd")
const Drops = preload("res://sim/space/drops.gd")
const DealWords = preload("res://ui/diplo/deal_words.gd")

const MOST := 5
const OF_TOWN := 2                   # places round one town
const ROOM := 4                      # tiles each way without a tree, water or rock
const WOODS := 8                     # trees that many tiles round: "in the woods"
const STEP := 3                      # tiles from one ring to the next
const RINGS := 16                    # rings round a town, one a frame
const ASIDE := 8                     # rings round a landing place
const APART := 20                    # tiles between two places
const SEEN_FROM := 96                # tiles from which a town is worth a word

var to := 0
var spots: Array = []
var world = null
var done := false

var _uni
var _pid := 0
var _inner                           # game/landing_search.gd
var _towns: Array = []               # {at, name, n: places found}: those he has seen, foes first
var _town := 0                       # the one looked round now
var _ring := 1
var _took := 0                       # landing places looked at

func _init(uni, p_to: int, pid: int, inner) -> void:
	_uni = uni
	to = p_to
	_pid = pid
	_inner = inner

func step() -> void:
	if done:
		return
	if world == null:                    # the ground may still be made by a worker
		_inner.step()
		world = _inner.world
		done = world == null and _inner.done
		if world != null:
			_see_towns(_uni._look(to))
		return
	var s = _uni._look(to)               # (the planet may have woken or fallen asleep)
	if s == null:
		done = true
		return
	world = s.world
	if _town < _towns.size():
		_round_town(s, _towns[_town])
	elif _took < _inner.spots.size():
		_beside(s, _inner.spots[_took])
		_took += 1
	elif not _inner.done:
		_inner.step()
	else:
		done = true
		if spots.is_empty():             # no open ground anywhere: where a ship lands there is room at least
			spots = _inner.spots.filter(func(at: Vector2i) -> bool: return Drops.error(s, _pid, at.x, at.y) == "")
	done = done or spots.size() >= MOST

## "Open ground, 40 steps north of Kai's town." / "In the woods, 12 steps east of place 1.": with no town near, places far from
## each other would all read the same. Place 1 itself says only what it is.
func line(at: Vector2i) -> String:
	var trees := 0
	var shut := false
	for oy in range(-ROOM, ROOM + 1):
		for ox in range(-ROOM, ROOM + 1):
			trees += int(world.tile(at.x + ox, at.y + oy) == Defs.Terrain.FOREST)
			shut = shut or not world.passable(at.x + ox, at.y + oy)
	var out := "In the woods" if trees >= WOODS else ("Water or rock close by" if shut else ("A few trees" if trees > 0 else "Open ground"))
	var near := {}
	for t: Dictionary in _towns:
		if near.is_empty() or Defs.tile_dist(at, t.at) < Defs.tile_dist(at, near.at):
			near = t
	if near.is_empty() or Defs.tile_dist(at, near.at) > SEEN_FROM:
		near = {"at": spots[0], "name": "place 1"} if not spots.is_empty() else {}
	if near.is_empty() or near.at == at:
		return out + "."
	var far := Defs.tile_dist(at, near.at)
	return "%s, %d %s %s of %s." % [out, far, "step" if far == 1 else "steps", way(near.at, at), near.name]

## The way from tile `a` to tile `b` in words, over the map's edge where that is shorter: "north", "south-west".
static func way(a: Vector2i, b: Vector2i) -> String:
	var dx := posmod(b.x - a.x + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
	var dy := b.y - a.y
	var ns := "" if absi(dy) * 12 < absi(dx) * 5 else ("north" if dy < 0 else "south")     # 5 : 12 = the edge between two of eight ways
	var ew := "" if absi(dx) * 12 < absi(dy) * 5 else ("west" if dx < 0 else "east")
	return ns + ("-" if ns != "" and ew != "" else "") + ew

func _see_towns(s) -> void:
	var me = s.player(_pid) if s != null else null
	if me == null or me.explore == null:
		return
	var whose: Array = []
	for r: Dictionary in _uni.orbit.rows:
		if int(r.body) == to and int(r.by) == _pid and not whose.has(int(r.foe)):
			whose.append(int(r.foe))
	whose.append(_pid)
	for pid: int in whose:
		var p = s.player(pid)
		if p == null or p.colony == null or p.colony.buildings.is_empty():
			continue
		var at: Vector2i = p.colony.center(p.colony.buildings[0])
		if me.explore.is_explored(at.x, at.y):
			_towns.append({"at": at, "name": ("your" if pid == _pid else DealWords.sim_name(_uni.home, pid) + "'s") + " town", "n": 0})

func _round_town(s, t: Dictionary) -> void:
	var far := Drops.FAR + STEP * _ring
	for at: Vector2i in _ring_of(t.at, far, STEP * 3):
		if t.n < OF_TOWN and _add(s, at):
			t.n += 1
	_ring += 1
	if t.n >= OF_TOWN or _ring > RINGS:
		_town += 1
		_ring = 1

## The nearest open ground to a landing place, itself first.
func _beside(s, at: Vector2i) -> void:
	for k in ASIDE + 1:
		for p: Vector2i in _ring_of(at, STEP * k, STEP):
			if _add(s, p):
				return

## Tiles on the edge of the square `far` tiles round `at`, `gap` apart: the middles of its sides first.
static func _ring_of(at: Vector2i, far: int, gap: int) -> Array:
	if far == 0:
		return [at]
	var out: Array = []
	for d in range(0, far + 1, gap):
		for e: int in ([0] if d == 0 else [d, -d]):
			out.append_array([at + Vector2i(far, e), at + Vector2i(-far, e), at + Vector2i(e, far), at + Vector2i(e, -far)])
	return out

func _add(s, tile: Vector2i) -> bool:
	var at := Vector2i(posmod(tile.x, Defs.WORLD_W), tile.y)
	if spots.size() >= MOST or spots.any(func(o: Vector2i) -> bool: return Defs.tile_dist(o, at) < APART) or not _is_open(at) \
			or Drops.error(s, _pid, at.x, at.y) != "":
		return false
	spots.append(at)
	return true

func _is_open(at: Vector2i) -> bool:
	for oy in range(-ROOM, ROOM + 1):
		for ox in range(-ROOM, ROOM + 1):
			if world.tile(at.x + ox, at.y + oy) == Defs.Terrain.FOREST or not world.passable(at.x + ox, at.y + oy):
				return false
	return true
