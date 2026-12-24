extends RefCounted
## v0.2.3 crew boats (lane v023-crewsail, sim/crew_sail.gd): an outpost on an island (rule 2: coastal, no land route
## from home) is built and worked by colonists who SAIL from a home dock, in real sim play (no debug_complete).
## Arena (TH.arena plus): a water box x+16..x+120, y-30..y+30 joined to the home river (x+12..x+15); in it an island
## x+76..x+100, y-12..y+12 (625 tiles: more than REACH_FLOOD_TILES, or placement calls the site enclosed). The outpost (2x2) sits on the island's west shore at (x+76, y-1). Home dock A (2x3) at
## (x+10, y-1) berths on the home river.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Outposts = preload("res://sim/outposts.gd")
const CrewSail = preload("res://sim/crew_sail.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const TH = preload("res://tests/test_transport_hooks.gd")
const TBeds = preload("res://tests/test_bed_count.gd")
const T = Defs.Terrain

const BUILD_TICKS := 40000

## [sim, colony, home, outpost site bid (0 = refused), home dock bid (0 = none)]
static func island(seed_v: int = 616161, dock: bool = true) -> Array:
	var a := TH.arena(seed_v)
	var s = a[0]
	var c = a[1]
	var h: Vector2i = a[2]
	var w = s.world
	c.tech.unlock("logistics")     # the outpost's lock (Owen 12-16)
	c.tech.unlock("boatbuilding")
	TH.paint(w, h.x + 16, h.y - 30, h.x + 120, h.y + 30, T.WATER)
	TH.paint(w, h.x + 76, h.y - 12, h.x + 100, h.y + 12, T.GRASS)
	c._reach_memo.clear()
	s.player(0).explore.reveal_disc(w, Defs.wrap_x(h.x + 88), h.y, 40)
	var ida := 0
	if dock:
		ida = c.place("dock", h.x + 10, h.y - 1)
		if ida > 0:
			c.debug_complete(ida)        # the dock is not under test: the outpost is
	for r in [Defs.Res.LOGS, Defs.Res.STONE]:
		c.stock[r] = maxi(int(c.stock[r]), 120)
	var ob: int = c.place(Outposts.KIND, h.x + 76, h.y - 1)
	return [s, c, h, ob, ida]

static func _ok(t, d: Array, need_dock: bool) -> bool:
	if int(d[3]) <= 0:
		t.check(false, "outpost site placed on the island (rule 2): '%s'" % d[1].placement_error(Outposts.KIND, d[2].x + 76, d[2].y - 1))
		return false
	if need_dock and (int(d[4]) <= 0 or d[0].transport == null or d[0].transport.port_of_building(int(d[4])) == 0):
		t.check(false, "home dock built with a port")
		return false
	var b = d[1].building(int(d[3]))
	t.check(CrewSail.isle_live(d[1], int(d[3])), "the outpost is an island (no walk from the crate)")
	return b != null

static func _sailing(c) -> int:
	var n := 0
	for a in c.agents:
		if a.has("sv") and int(a.sv.ph) == 1:
			n += 1
	return n

## Every colonist not aboard stands on walkable ground.
static func _dry(c) -> bool:
	for a in c.agents:
		if a.has("sv") and int(a.sv.ph) == 1:
			continue
		var p := Vector2i(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB)
		if not c.world.passable(p.x, p.y):
			return false
	return true

## Runs until the outpost is built; [built, max sailing at once, ever wet (a colonist off a boat on water)].
static func _build(s, c, ob: int, ticks: int) -> Array:
	var most := 0
	var wet := false
	for i in ticks:
		s.step()
		if i % 50 == 0:
			most = maxi(most, _sailing(c))
			if not _dry(c):
				wet = true
		var b = c.building(ob)
		if b != null and bool(b.done):
			return [true, most, wet]
	return [false, most, wet]

# --- tests --------------------------------------------------------------------------------------------

## 1: the island outpost gets built in real play by crews who sail there (no debug_complete).
func test_crewsail_island_outpost_built_by_sailing_crews(t) -> void:
	var d := island()
	if not _ok(t, d, true):
		return
	var s = d[0]
	var c = d[1]
	var ob: int = d[3]
	t.check(not c.is_unreachable(c.building(ob)), "a site crews can sail to is not flagged unreachable at placement")
	t.check(ColonyHud.alert_line(s, c.building(ob)) == "", "no red line on the site while crews can sail: '%s'" % ColonyHud.alert_line(s, c.building(ob)))
	var r := _build(s, c, ob, BUILD_TICKS)
	t.check(bool(r[0]), "the island outpost is built in %d ticks (progress %s, delivered %s, trips %d)" % [BUILD_TICKS,
		str(c.building(ob).progress) if c.building(ob) != null else "gone", str(c.building(ob).delivered) if c.building(ob) != null else "-", c.crew_trips])
	t.check(int(r[1]) > 0 and c.crew_trips > 0, "colonists sailed (most at once %d, trips %d)" % [int(r[1]), c.crew_trips])
	t.check(not bool(r[2]), "nobody stood on water off a boat")
	var x := CrewSail.known(c, ob)
	t.check(not x.is_empty() and int(x.tpt) > 0 and CrewSail.ticks_of(x) > 0, "the crossing is on the outpost row: %s" % str(x))
	var line := ColonyHud.crew_sail_line(c, c.building(ob))
	t.check(line.begins_with("Crews sail from the home dock, about ") and line.ends_with(" s"), "panel line: '%s'" % line)
	t.check(ColonyHud.alert_line(s, c.building(ob)) == "", "no red line once crews sail: '%s'" % ColonyHud.alert_line(s, c.building(ob)))

## 2: no home dock: nobody sails, nothing gets stuck, the panel says why and what to do.
func test_crewsail_no_dock_honest_and_not_stuck(t) -> void:
	var d := island(616161, false)
	if not _ok(t, d, false):
		return
	var s = d[0]
	var c = d[1]
	var ob: int = d[3]
	var moved := 0
	var at := {}
	for a in c.agents:
		at[int(a.id)] = Vector2i(int(a.x), int(a.y))
	TH.run(s, 3000)
	for a in c.agents:
		if at.has(int(a.id)) and at[int(a.id)] != Vector2i(int(a.x), int(a.y)):
			moved += 1
	var sv := 0
	for a in c.agents:
		sv += int(a.has("sv")) + int(a.has("isle"))
	t.check(sv == 0, "no colonist set off or claims to be on the island (%d)" % sv)
	t.check(moved > 0, "colonists keep working (moved %d)" % moved)
	t.check(_dry(c), "nobody on water")
	var b = c.building(ob)
	t.check(b != null and not bool(b.done), "the site waits (not built)")
	var want := "Crews can't get here: place a dock at home, on water that reaches this coast."
	var al := ColonyHud.alert_line(s, b)
	var info := ColonyHud.crew_sail_line(c, b)
	t.check(al.ends_with(want) or info == want, "panel says why: red '%s' info '%s'" % [al, info])
	t.check(not (al.ends_with(want) and info == want), "said once, not twice")

## 3: save / load mid-voyage: same hash, the voyage resumes and lands.
func test_crewsail_save_load_mid_voyage(t) -> void:
	var d := island(626262)
	if not _ok(t, d, true):
		return
	var s = d[0]
	var c = d[1]
	var found := false
	for i in 8000:
		s.step()
		if _sailing(c) > 0:
			found = true
			break
	t.check(found, "someone boards within 8000 ticks (trips %d)" % c.crew_trips)
	if not found:
		return
	TH.run(s, 60)
	var id := -1
	for a in c.agents:
		if a.has("sv") and int(a.sv.ph) == 1:
			id = int(a.id)
			break
	t.check(id >= 0, "still someone aboard after 60 ticks")
	if id < 0:
		return
	var l = Sim.new()
	l.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(l.state_hash() == s.state_hash(), "same hash after load")
	var lc = l.players[0].colony
	var la = null
	for a in lc.agents:
		if int(a.id) == id:
			la = a
	t.check(la != null and la.has("sv") and int(la.sv.ph) == 1, "the loaded colonist is still aboard")
	var landed := false
	for i in 3000:
		s.step()
		l.step()
		if la != null and not la.has("sv") and not landed:
			landed = true
			var p := Vector2i(int(la.x) / Defs.SUB, int(la.y) / Defs.SUB)
			t.check(lc.world.passable(p.x, p.y), "landed on walkable ground %s" % p)
	t.check(landed, "the loaded voyage landed")
	t.check(l.state_hash() == s.state_hash(), "same hash 3000 ticks on")

## 4: crews come back: after the outpost is built, a colonist who was on the island sails home again.
func test_crewsail_crew_returns_home(t) -> void:
	var d := island(636363)
	if not _ok(t, d, true):
		return
	var s = d[0]
	var c = d[1]
	var h: Vector2i = d[2]
	var ob: int = d[3]
	var r := _build(s, c, ob, BUILD_TICKS)
	t.check(bool(r[0]), "the island outpost is built (trips %d)" % c.crew_trips)
	if not bool(r[0]):
		return
	var was := {}
	var back := false
	for i in 12000:
		s.step()
		if i % 20 != 0:
			continue
		for a in c.agents:
			var aid := int(a.id)
			if a.has("isle"):
				was[aid] = true
			elif was.has(aid) and not a.has("sv"):
				var p := Vector2i(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB)
				if Defs.wrap_dx(p.x, h.x) < 16:
					back = true
		if back:
			break
	t.check(not was.is_empty(), "someone stood on the island")
	t.check(back, "a colonist from the island sailed back home (was %d)" % was.size())
	t.check(_dry(c), "nobody on water off a boat")

## Lockstep: two runs of the same seed with a crossing give the same hash.
func test_crewsail_same_seed_same_hash(t) -> void:
	var hs: Array = []
	for k in 2:
		var d := island(646464)
		if not _ok(t, d, true):
			return
		TH.run(d[0], 4000)
		hs.append(d[0].state_hash())
		t.check(d[1].crew_trips > 0, "run %d crossed (trips %d)" % [k, d[1].crew_trips])
	t.check(hs[0] == hs[1], "two runs, same hash")

# --- rc-review-sail findings 1 and 2 (lane v023-sailfix) ----------------------------------------------------------

static func _tile_of(a) -> Vector2i:
	return Vector2i(posmod(int(a.x) / Defs.SUB, Defs.WORLD_W), int(a.y) / Defs.SUB)

static func _agent(c, id: int):
	for a in c.agents:
		if int(a.id) == id:
			return a
	return null

## Home side: off the boat, no island mark, on ground with a walk to the crate.
static func _home_side(c, a) -> bool:
	if a == null or a.has("sv") or a.has("isle"):
		return false
	var p := _tile_of(a)
	return c.world.passable(p.x, p.y) and not c._cut_off(p.x, p.y, Vector2i(1, 1))

## Removes the outpost the way a player would: cancel the site, or deconstruct it once finished.
static func _remove_outpost(c, ob: int) -> bool:
	var b = c.building(ob)
	if b == null:
		return false
	if not bool(b.done):
		return c.cancel(ob)
	return c.deconstruct(ob) == "" and c.building(ob) == null

## Runs until the colonist is off the boat (and off the island); then checks it is home side and keeps working.
func _check_gets_home(t, s, c, id: int, what: String) -> void:
	var a = _agent(c, id)
	var home := false
	for i in 4000:
		s.step()
		if a != null and not a.has("sv") and not a.has("isle"):
			home = true
			break
	t.check(home, "%s: off the boat and off the island within 4000 ticks" % what)
	t.check(_home_side(c, a), "%s: stands home side with a walk to the crate (at %s)" % [what, str(_tile_of(a)) if a != null else "-"])
	var at := _tile_of(a) if a != null else Vector2i(-1, -1)
	var moved := false
	var tasked := false
	for i in 1500:
		s.step()
		if a != null and _tile_of(a) != at:
			moved = true
		if a != null and not a.task.is_empty():
			tasked = true
	t.check(moved and tasked, "%s: back at work (moved %s, had a task %s)" % [what, str(moved), str(tasked)])
	var left := 0
	for o in c.agents:
		left += int(o.has("isle")) + int(o.has("sv"))
	t.check(left == 0, "%s: nobody left on the island or aboard (%d)" % [what, left])
	t.check(_dry(c), "%s: nobody on water off a boat" % what)

## 6 (rc-review-sail 1): a site on the mainland shore inside an island outpost's claim is walked to and built. Before
## the fix crews sailed to the island for it, couldn't walk to it, sailed back and picked it again: a ferry loop.
func test_crewsail_mainland_site_in_island_claim_walked(t) -> void:
	var d := island(656565)
	if not _ok(t, d, true):
		return
	var s = d[0]
	var c = d[1]
	var h: Vector2i = d[2]
	var ob: int = d[3]
	c.debug_complete(ob)                 # the outpost is not under test here: the shore site is
	# Mainland shore south of the water box, joined to home by land across the home river's south end.
	TH.paint(s.world, h.x + 5, h.y + 31, h.x + 92, h.y + 44, T.GRASS)
	TH.paint(s.world, h.x + 70, h.y + 38, h.x + 84, h.y + 40, T.FOREST)   # trees for the woodcutter (rule 4: a gatherer)
	c._reach_memo.clear()
	s.player(0).explore.reveal_disc(s.world, Defs.wrap_x(h.x + 77), h.y + 36, 14)
	for r in [Defs.Res.LOGS, Defs.Res.STONE]:
		c.stock[r] = maxi(int(c.stock[r]), 120)
	var sx := h.x + 76
	var sy := h.y + 32
	var err: String = c.placement_error("woodcutter", sx, sy)
	var hb: int = c.place("woodcutter", sx, sy)
	t.check(hb > 0, "woodcutter placed on the mainland shore inside the island claim: '%s'" % err)
	if hb <= 0:
		return
	var hbb = c.building(hb)
	t.check(int(c.claim_op(hbb)) == ob, "the site is in the island outpost's claim (claim_op %d, outpost %d)" % [int(c.claim_op(hbb)), ob])
	t.check(not c._cut_off(posmod(int(hbb.x), Defs.WORLD_W), int(hbb.y), Vector2i(int(hbb.w), int(hbb.h))), "the site has a walk from the crate")
	t.check(CrewSail.isle_of_b(c, hbb) == 0, "the site is not an island site: crews walk (isle_of_b %d)" % CrewSail.isle_of_b(c, hbb))
	var ferried := 0
	var built := false
	for i in 30000:
		s.step()
		if i % 10 == 0:
			for a in c.agents:
				if (a.has("sv") or a.has("isle")) and (int(a.task.get("b", 0)) == hb or int(a.task.get("to", 0)) == hb):
					ferried += 1
		var b = c.building(hb)
		if b != null and bool(b.done):
			built = true
			break
	t.check(built, "the shore woodcutter is built by walking crews within 30000 ticks (trips %d)" % c.crew_trips)
	t.check(ferried == 0, "nobody sailed to the island for the shore site (%d samples)" % ferried)
	t.check(_dry(c), "nobody on water off a boat")

## 7 (rc-review-sail 2a): the outpost is removed while a crew sails out to it: the boat turns back, the colonist lands
## home side and goes back to work. Save / load straight after the turn keeps the hash.
func test_crewsail_outpost_removed_mid_sail_turns_back(t) -> void:
	var d := island(676767)
	if not _ok(t, d, true):
		return
	var s = d[0]
	var c = d[1]
	var ob: int = d[3]
	var id := -1
	for i in 8000:
		s.step()
		for a in c.agents:
			if a.has("sv") and int(a.sv.ph) == 1 and int(a.sv.bk) == 0:
				id = int(a.id)
				break
		if id >= 0:
			break
	t.check(id >= 0, "a crew sets off for the island within 8000 ticks (trips %d)" % c.crew_trips)
	if id < 0:
		return
	TH.run(s, 20)
	var a = _agent(c, id)
	t.check(a != null and a.has("sv") and int(a.sv.ph) == 1, "still aboard 20 ticks on")
	t.check(_remove_outpost(c, ob), "the outpost is removed mid-crossing")
	t.check(a != null and a.has("sv") and int(a.sv.ph) == 1 and int(a.sv.bk) == 1, "the boat turns back (sv %s)" % str(a.get("sv") if a != null else null))
	var l = Sim.new()
	l.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(l.state_hash() == s.state_hash(), "same hash after load (turned back)")
	for i in 300:
		s.step()
		l.step()
	t.check(l.state_hash() == s.state_hash(), "loaded copy: same hash 300 ticks on")
	_check_gets_home(t, s, c, id, "turned-back crew")

## 8 (rc-review-sail 2b): the outpost is removed while a colonist stands on its island: the colonist gets home
## (sails back on the outpost's crossing) and goes back to work.
func test_crewsail_outpost_removed_with_crew_on_island(t) -> void:
	var d := island(686868)
	if not _ok(t, d, true):
		return
	var s = d[0]
	var c = d[1]
	var ob: int = d[3]
	var id := -1
	for i in 15000:
		s.step()
		for a in c.agents:
			if a.has("isle") and not a.has("sv"):
				id = int(a.id)
				break
		if id >= 0:
			break
	t.check(id >= 0, "a colonist stands on the island within 15000 ticks (trips %d)" % c.crew_trips)
	if id < 0:
		return
	t.check(_remove_outpost(c, ob), "the outpost is removed with a colonist on its island")
	_check_gets_home(t, s, c, id, "islander")

## 9 (rc-review-sail 3): the landing tile is checked again on landing. Something built on it during the sail (here a
## wall piece, world.blocked = Colony.WALL_BLOCK, the same mark a wall leaves) must not put the colonist inside it:
## it steps ashore on the nearest open tile on the island and gets on with its job. Before the fix it stood in the wall.
func test_crewsail_landing_tile_blocked_mid_sail(t) -> void:
	var d := island(696969)
	if not _ok(t, d, true):
		return
	var s = d[0]
	var c = d[1]
	var ob: int = d[3]
	var a = null
	for i in 8000:
		s.step()
		for o in c.agents:
			if o.has("sv") and int(o.sv.ph) == 1 and int(o.sv.bk) == 0:
				a = o
				break
		if a != null:
			break
	t.check(a != null, "someone sails out to the island within 8000 ticks (trips %d)" % c.crew_trips)
	if a == null:
		return
	var l := Vector2i(int(a.sv.l[0]), int(a.sv.l[1]))
	t.check(c.world.passable(l.x, l.y), "the landing tile %s is open when the boat sets off" % str(l))
	c.world.blocked[Defs.tkey(l.x, l.y)] = -1    # Colony.WALL_BLOCK: a wall piece lands on it mid-sail
	c._reach_memo.clear()
	var landed := false
	for i in 4000:
		s.step()
		if not a.has("sv"):
			landed = true
			break
	t.check(landed, "the boat lands within 4000 ticks")
	if not landed:
		return
	var p := _tile_of(a)
	t.check(c.world.passable(p.x, p.y), "landed on open ground, not in the wall (at %s, landing tile %s)" % [str(p), str(l)])
	t.check(int(a.get("isle", 0)) == ob and c._cut_off(p.x, p.y, Vector2i(1, 1)), "landed on the island (isle %d, outpost %d)" % [int(a.get("isle", 0)), ob])
	t.check(Defs.tile_dist(p, l) <= 8, "landed next to the blocked landing tile (%s vs %s)" % [str(p), str(l)])
	var moved := false
	for i in 1500:
		s.step()
		if _tile_of(a) != p:
			moved = true
			break
	t.check(moved, "the colonist walks on from where it landed")
	t.check(_dry(c), "nobody on water off a boat")

## 10 (rc-review-sail 8): a freight crew member whose vessel's home port is a dock in an island outpost's claim sails
## there. HostColony._fr_post sends crew to the port as a "wander" to its lowest ring tile; target_isle read every
## wander as home side, so the walk failed (no path), aborted and was tried again for good. The task below is built
## exactly as _fr_post builds it (a citizens host here would switch the whole colony to citizens play).
func test_crewsail_freight_crew_sails_to_island_port(t) -> void:
	var d := island(707070)
	if not _ok(t, d, true):
		return
	var s = d[0]
	var c = d[1]
	var h: Vector2i = d[2]
	var ob: int = d[3]
	c.debug_complete(ob)
	for r in [Defs.Res.LOGS, Defs.Res.STONE]:
		c.stock[r] = maxi(int(c.stock[r]), 200)
	var err: String = c.placement_error("dock", h.x + 99, h.y - 1)
	var pd: int = c.place("dock", h.x + 99, h.y - 1)
	t.check(pd > 0, "dock placed on the island's east shore in the outpost claim: '%s'" % err)
	if pd <= 0:
		return
	c.debug_complete(pd)
	var db = c.building(pd)
	t.check(CrewSail.isle_of_b(c, db) == ob, "the island dock is an island building (isle_of_b %d)" % CrewSail.isle_of_b(c, db))
	var g: Dictionary = c._ring_goals(db)
	var to := -1                        # _fr_post: the lowest goal key
	for k in g:
		if to < 0 or int(k) < to:
			to = int(k)
	t.check(to >= 0, "the island dock has a ring to wait on")
	if to < 0:
		return
	var a = null
	for o in c.agents:
		if not o.has("sv") and not o.has("isle") and _home_side(c, o):
			a = o
			break
	t.check(a != null, "a colonist home side")
	if a == null:
		return
	a["fcv"] = 987654
	a["fcp"] = pd
	a.task = {"k": "wander", "s": "go", "t": to}
	a.path = []
	a.wait = 0
	t.check(CrewSail.target_isle(c, a, 0) == ob, "the crew walk to the island port ends on the island (target_isle %d)" % CrewSail.target_isle(c, a, 0))
	var plain := {"task": {"k": "wander", "s": "go", "t": to}}
	t.check(CrewSail.target_isle(c, plain, 0) == 0, "a plain wander (no crew) is unchanged: home side")
	var goal := Defs.key_tile(to)
	var sailed := false
	var there := false
	for i in 8000:
		s.step()
		if a.has("sv"):
			sailed = true
		if int(a.get("isle", 0)) == ob and Defs.tile_dist(_tile_of(a), goal) <= 1:
			there = true
			break
	t.check(sailed, "the crew member boards a crew boat (trips %d, failed walks pf=%d)" % [c.crew_trips, int(a.get("pf", 0))])
	t.check(there, "the crew member reaches the island port's ring within 8000 ticks (at %s, goal %s, isle %d)" % [str(_tile_of(a)), str(goal), int(a.get("isle", 0))])
	t.check(_dry(c), "nobody on water off a boat")

## rc-review-sail 7: a crossing that fails (same water body, but every route is longer than a barge's range) is
## searched again every RETRY ticks inside the tick. The retry must cost next to nothing while the water is the same,
## give the same answer as a cold search, and search again (and find the route) as soon as a tile's WATER-ness changes.
static func _serpent(w, h: Vector2i, open_row: bool) -> void:
	for i in 9:
		var x := h.x + 22 + 6 * i
		if i % 2 == 0:
			TH.paint(w, x, h.y - 30, x, h.y + 27, T.GRASS)
		else:
			TH.paint(w, x, h.y - 27, x, h.y + 30, T.GRASS)
	if open_row:
		TH.paint(w, h.x + 22, h.y - 1, h.x + 70, h.y - 1, T.WATER)

static func _timed_find(c, ob: int) -> Array:
	c.building(ob).erase("xg")               # the retry is due
	var t0 := Time.get_ticks_usec()
	var xg: Dictionary = CrewSail.crossing(c, ob, false)
	return [xg, Time.get_ticks_usec() - t0]

func test_crewsail_failed_crossing_retry_is_cheap(t) -> void:
	var d := island(717171)
	if not _ok(t, d, true):
		return
	var c = d[1]
	var h: Vector2i = d[2]
	var ob: int = d[3]
	_serpent(c.world, h, false)
	c._reach_memo.clear()
	var sc = load("res://sim/crew_sail.gd")     # untyped: the method is new (the test also parses against base)
	var has_clear := false
	for m in sc.get_script_method_list():
		if String(m.name) == "clear_fail_memo":
			has_clear = true
	if has_clear:
		sc.call("clear_fail_memo")
	var cold := _timed_find(c, ob)
	t.check((cold[0] as Dictionary).is_empty(), "the serpent crossing (over a barge's range) is not found")
	var xg = c.building(ob).get("xg")
	t.check(xg is Dictionary and int(xg.get("f", 0)) == int(c.tick) + CrewSail.RETRY, "a failed search waits RETRY ticks")
	var warm := _timed_find(c, ob)
	t.check((warm[0] as Dictionary).is_empty(), "the retry gives the same answer: none")
	var nomemo := -1
	if has_clear:
		sc.call("clear_fail_memo")
		nomemo = int(_timed_find(c, ob)[1])
	# a land-to-land edit (farmland) leaves the water as it was
	c.world.tile(h.x + 95, h.y + 10)            # island grass
	c.world.set_tile(h.x + 95, h.y + 10, T.FARMLAND)
	var farm := _timed_find(c, ob)
	t.check((farm[0] as Dictionary).is_empty(), "a farmland edit changes nothing: still none")
	print("CREWSAIL HITCH cold_usec=%d retry_usec=%d retry_nomemo_usec=%d after_farm_usec=%d" % [int(cold[1]), int(warm[1]), nomemo, int(farm[1])])
	t.check(int(warm[1]) * 10 < int(cold[1]), "the retry skips the searches that already failed on this water (retry %d us, cold %d us)" % [int(warm[1]), int(cold[1])])
	t.check(int(farm[1]) * 10 < int(cold[1]), "a land-to-land edit keeps the remembered failures (%d us, cold %d us)" % [int(farm[1]), int(cold[1])])
	# open a straight channel through the walls: water changed, so the crossing is searched again and found
	_serpent(c.world, h, true)
	c._reach_memo.clear()
	var open := _timed_find(c, ob)
	t.check(not (open[0] as Dictionary).is_empty(), "once a channel opens the retry searches again and finds the crossing")
	if not (open[0] as Dictionary).is_empty():
		t.check(int(open[0].port) == d[0].transport.port_of_building(int(d[4])), "from the home dock")

# --- Lane kept-fix ---------------------------------------------------------------------------------------------

## A colonist who stays on the island for the night gives back the bed just picked at home: whoever asks next in the
## same tick gets it.
func test_crewsail_island_night_leaves_the_bed(t) -> void:
	var d := island()
	if not _ok(t, d, true):
		return
	var c = d[1]
	var h: Vector2i = d[2]
	var e: Dictionary = TBeds.one_bed_left(t, c, h, 6, 10)
	if e.is_empty():
		return
	var id := int(e.b.id)
	var a: Dictionary = e.who[0]
	TBeds.put(a, h.x + 80, h.y + 5)
	a["isle"] = int(d[3])
	c._go(a)
	t.check(int(a.sh) == 0 and bool(a.task.get("w", false)), "huddles on the island (bed in %d, %s)" % [int(a.sh), a.task])
	TBeds.count_right(t, c, id, "after the night on the island")
	c._go(e.who[1])
	t.check(int(e.who[1].sh) == id, "the next one gets the bed at home (bed in %d)" % int(e.who[1].sh))
