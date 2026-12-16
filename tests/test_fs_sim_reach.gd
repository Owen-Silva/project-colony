extends RefCounted
## fs-sim (QA play-1216 Issue 1): on seed 7 the real-input driver's hero "could not walk within 5 of (13172, 1893)
## ... (no path" 145 times in run1, for the quarry and mine the families sited. Cause: the families' planner sites
## anywhere inside the build radius (Defs.COLONY_RADIUS = 64, Chebyshev from the crate, as Colony.placement_error,
## which also refuses an enclosed or cut-off site), but the bot brain's walk flood (Player._refresh_reach) only
## covered REACH_R = 46 tiles round home, so every goal tile 47-64 out counted as unreachable and the approach gave up
## with "no path". The ground was open all along. The driver now widens the flood to the build radius (reach_r); the
## balance and pacing bots keep 46, so their runs are unchanged.

const TB = preload("res://tests/test_balance.gd")
const Defs = preload("res://sim/defs.gd")

const SEED := 7
# run1's family mine was (13172, 1893), 52-55 tiles out from where the hero stood; this bot world's seed 7 lands
# elsewhere, so the test picks the same kind of site here: open ground joined to the hero, 56-64 tiles from home.
const SITE_MIN := 56

var _keep: Array = []

func _player():
	var p = TB.Player.new(SEED, Defs.Difficulty.CHILL)
	_keep.append(p)
	for i in 3:
		p.s.step()
	return p

## Open ground joined to the hero (4-way, as the brain's flood), anywhere inside the build radius plus the margin.
static func _joined(s, lim: int) -> Dictionary:
	var home: Vector2i = s.colony.home
	var h: Vector2i = s.hero_tile()
	var seen := {Defs.tkey(h.x, h.y): true}
	var open: Array = [h]
	var i := 0
	while i < open.size():
		var q: Vector2i = open[i]
		i += 1
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx := posmod(q.x + d.x, Defs.WORLD_W)
			var ny := q.y + d.y
			var k := Defs.tkey(nx, ny)
			if seen.has(k) or Defs.tile_dist(Vector2i(nx, ny), home) > lim or not s.world.passable(nx, ny):
				continue
			seen[k] = true
			open.append(Vector2i(nx, ny))
	return seen

static func _reset(p) -> void:
	p.reach_tick = -(1 << 40)
	p.path = null
	p.fail_aim = -1
	p.still = 0

## A worksite past the old 46-tile flood but inside the build radius, on open ground joined to the hero: the bots'
## flood says "no path" (run1's anomaly), the driver's widened flood reaches it and the brain walks there.
func test_fs_sim_family_site_is_walkable(t) -> void:
	var p = _player()
	var s = p.s
	var home: Vector2i = s.colony.home
	var joined := _joined(s, Defs.COLONY_RADIUS + 10)
	var site := Vector2i(-1, -1)
	for k in joined:
		var q := Defs.key_tile(k)
		var d := Defs.tile_dist(q, home)
		if d >= SITE_MIN and d <= Defs.COLONY_RADIUS:
			site = q
			break
	t.check(site.x >= 0, "setup: open ground joined to the hero %d-%d tiles from home %s (found %s)" % [
		SITE_MIN, Defs.COLONY_RADIUS, home, site])
	if site.x < 0:
		return
	_reset(p)
	t.check(not p._reachable_near(site, 4), "the bots' 46-tile flood does not reach %s (the run1 'no path')" % [site])
	p.reach_r = Defs.COLONY_RADIUS + 10
	_reset(p)
	t.check(p._reachable_near(site, 4), "the driver's build-radius flood reaches it")
	var ok: bool = p._walk_to_goals(p._near_goals(site, 4))
	t.check(ok and p.path is Array and not (p.path as Array).is_empty(),
		"the brain finds a walking path to the site (path %s)" % [(p.path as Array).size() if p.path is Array else -1])

## Every open tile joined to the hero inside the build radius is inside the driver's flood: no site a family may
## place can be "no path" for the driver again while the ground to it is open.
func test_fs_sim_flood_covers_build_radius(t) -> void:
	var p = _player()
	var s = p.s
	p.reach_r = Defs.COLONY_RADIUS + 10
	_reset(p)
	p._refresh_reach()
	var home: Vector2i = s.colony.home
	var joined := _joined(s, Defs.COLONY_RADIUS + 10)
	var miss := 0
	var first := Vector2i(-1, -1)
	for k in joined:
		var q := Defs.key_tile(k)
		if Defs.tile_dist(q, home) <= Defs.COLONY_RADIUS + 5 and not p.reach.has(k):
			miss += 1
			if first.x < 0:
				first = q
	t.check(miss == 0, "joined open tiles within the build radius + 5 missing from the flood: %d (first %s)" % [miss, first])
