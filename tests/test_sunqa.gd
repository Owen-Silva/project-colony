extends RefCounted
## Lane sun-l7, the sim half of the sunqa gate (tools/qa/cloud_sunqa.sh presses the real buttons): two homes about 6000
## tiles apart get their dusk call and their cold on their own local ticks, the clock text differs by the offset alone,
## and a natural (not forced) system slows a home on the tick its eta promised.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sun = preload("res://sim/sun.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")
const Hud = preload("res://ui/survival_hud.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const SEED := 424242

func _wdist(a: int, b: int) -> int:
	var d := posmod(a - b, Defs.WORLD_W)
	return mini(d, Defs.WORLD_W - d)

## One player's crossing: the planet time is set a little before `edge` at that home, then stepped over it.
func _cross(t, s, pid: int, edge: int, field: String, what: String) -> void:
	var c = s.players[pid].colony
	s.day_time = posmod(edge - 20 - Sun.offset(c.home.x), Defs.DAY_TICKS)
	s.step()
	t.check(not c.get(field), "%s: player %d already has it 19 ticks early" % [what, pid])
	var at := -1
	for i in 40:
		s.step()
		if c.get(field):
			at = Sun.local_time(s.day_time, c.home.x)
			break
	# the fields are set inside the step, so the clock read after it may already be one tick on
	t.check(at == edge or at == edge + 1, "%s: player %d flips at local %d, not %d" % [what, pid, at, edge])

func test_sunqa_two_homes_flip_on_their_own_ticks(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	s.difficulty = Defs.Difficulty.PEACEFUL
	s.sun_on = true
	var h: Vector2i = s.players[0].colony.home
	var p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 6000, Defs.WORLD_W), h.y))
	t.check(p != null, "Sam did not land near +6000")
	if p == null:
		return
	var g: Vector2i = p.colony.home
	t.check(absi(_wdist(h.x, g.x) - 6000) < 600, "homes are %d tiles apart" % _wdist(h.x, g.x))
	for pid in 2:
		_cross(t, s, pid, Defs.NIGHT_START - Defs.DUSK_CALL, "night_call", "dusk call")
	# the first-night grace holds a far joiner's cold back, never the host's
	_cross(t, s, 0, Defs.NIGHT_START, "cold_now", "night cold")
	# the clock: the text at each home is that home's own time, and nothing but the offset is between them
	var diff := posmod(Sun.offset(g.x) - Sun.offset(h.x), Defs.DAY_TICKS)
	var bad := 0
	for i in range(0, Defs.DAY_TICKS, 97):
		s.day_time = i
		var a := posmod(i + Sun.offset(h.x), Defs.DAY_TICKS)
		var ta: String = Hud.clock_at(s, h.x)
		var tb: String = Hud.clock_at(s, g.x)
		if not ta.ends_with(DC.clock_text(a)) or not tb.ends_with(DC.clock_text(posmod(a + diff, Defs.DAY_TICKS))):
			bad += 1
	t.check(bad == 0, "%d clock texts are not the home's local time" % bad)

func test_sunqa_natural_rain_arrives_on_its_eta(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	s.difficulty = Defs.Difficulty.CHILL
	s._wx_start(false)
	var c = s.colony
	var h: Vector2i = c.home
	var t0: int = s.tick - posmod(s.tick, WD.REFRESH)
	var inc := Vector4i(-1, 0, 0, 0)
	for i in range(1, 40000):
		s.tick = t0 + i * WD.REFRESH * 5
		Weather.refresh(s)
		inc = Weather.incoming(s, h.x, h.y)
		if inc.x > 60 and inc.x < 400 and inc.y == Weather.RAIN and (Weather.cell_at(s, h.x, h.y) & 7) == Weather.CLEAR:
			break
	t.check(inc.x > 60 and inc.x < 400 and inc.y == Weather.RAIN, "no natural rain found on its way home")
	if inc.x <= 0:
		return
	var due: int = s.tick + inc.x
	var at := -1
	for i in inc.x + 60:
		s.step()
		if int(c.move_pct) < 100:
			at = s.tick
			break
	t.check(at >= due and at <= due + 1, "the slow began at tick %d, the eta said %d" % [at, due])
	t.check(int(c.move_pct) == Weather.move_pct_b(Weather.cell_at(s, h.x, h.y)), "move_pct %d is not the cell's" % int(c.move_pct))
