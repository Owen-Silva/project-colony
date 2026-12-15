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
const T = Defs.Terrain

const BUILD_TICKS := 40000

## [sim, colony, home, outpost site bid (0 = refused), home dock bid (0 = none)]
static func island(seed_v: int = 616161, dock: bool = true) -> Array:
	var a := TH.arena(seed_v)
	var s = a[0]
	var c = a[1]
	var h: Vector2i = a[2]
	var w = s.world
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
	var want := "Crews can't get here: build a dock at home with a water route to this coast."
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
