extends RefCounted
## Lane sun-l1: the real sun (sim/sun.gd), behind sun_on (on in new worlds since v0.3.3). Covers: the longitude offset and the wrap seam,
## local time, a new sun world's first night at the same minute as a shared-clock world, flag off bit-identical (no
## sun state in the hash or the save), save round trip with the sun on (v8, refused without "sun"), an old save
## loading with the sun off, "/sun on" (one-way, at the planet day boundary, the host's local clock continuous), the
## first-night grace for joiners (Owen Q1), two colonies ~6000 tiles apart with different dusk call / cold, single
## player sleep waking at the home's local dawn, no floats in sun.gd, the army's night arc matching is_night_at
## column by column, and derived caches (colony fields, army arc) the same whether refreshed warm or from cold.

const OldSky = preload("res://tests/old_sky.gd")
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sun = preload("res://sim/sun.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Army = preload("res://sim/army/army.gd")
const SleepNode = preload("res://game/sleep.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Console = preload("res://ui/console.gd")

const SEED := 424242
const FIXTURE := "res://tests/fixtures/charter_pre_save_3fd5885.json"

# --- setup ---------------------------------------------------------------------------------------------------------

## Two players, the second landed about dx tiles east of the host (wrapping). null (with a failed check) if no land.
func _world2(t, dx: int):
	var s = Sim.new()
	OldSky.start(s, SEED)
	s.difficulty = Defs.Difficulty.PEACEFUL
	var h: Vector2i = s.players[0].colony.home
	var p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + dx, Defs.WORLD_W), h.y))
	t.check(p != null, "setup: Sam did not land near +%d" % dx)
	if p == null:
		return null
	return s

## Wrap-aware tile distance between two columns.
func _wdist(a: int, b: int) -> int:
	var d := posmod(a - b, Defs.WORLD_W)
	return mini(d, Defs.WORLD_W - d)

func _has_sun_entry(s) -> bool:
	for e in s.state_array():
		if typeof(e) == TYPE_ARRAY and e.size() > 0 and typeof(e[0]) == TYPE_STRING and e[0] == "sun":
			return true
	return false

## The host's local day number (sun off: the shared day).
func _ld(s, hx: int) -> int:
	return s.day if not s.sun_on else Sun.local_day(s.day, s.day_time, hx)

## Lane sun-a (perf-late P1, compact saves): the save text's version, its last key (sorted), pretty or compact JSON.
static func _is_version(text: String, v: int) -> bool:
	var tail := text.strip_edges().right(48).replace("\n", "").replace("\t", "").replace(" ", "")
	return tail.ends_with("\"version\":%d}" % v)

## Turn the sun on in place (as _sun_start would, without the rebase), the grace long past for everyone.
func _sun_on_now(s) -> void:
	s.sun_on = true
	s.sun_pending = false
	s.sun_since = s.tick - 2 * Defs.DAY_TICKS
	for p in s.players:
		p.joined = s.sun_since

func _twin(s):
	var b = Sim.new()
	b.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	return b

# --- sun.gd --------------------------------------------------------------------------------------------------------

func test_sun_offset_and_wrap_seam(t) -> void:
	var W := Defs.WORLD_W
	t.check(Sun.offset(0) == 0, "offset(0) = %d" % Sun.offset(0))
	t.check(Sun.offset(W / 2) == Defs.DAY_TICKS / 2, "offset(W/2) = %d" % Sun.offset(W / 2))
	t.check(Sun.offset(-1) == Sun.offset(W - 1) and Sun.offset(W) == 0 and Sun.offset(W + 77) == Sun.offset(77),
		"offset does not wrap: %d %d %d" % [Sun.offset(-1), Sun.offset(W), Sun.offset(W + 77)])
	var bad := 0
	var ones := 0
	for x in W:
		var step := posmod(Sun.offset(x + 1) - Sun.offset(x), Defs.DAY_TICKS)   # x = W-1 crosses the seam
		if step < 0 or step > 1:
			bad += 1
		ones += step
		var o := Sun.offset(x)
		if o < 0 or o >= Defs.DAY_TICKS:
			bad += 1
	t.check(bad == 0, "offset jumps or leaves 0..DAY-1 at %d columns" % bad)
	t.check(ones == Defs.DAY_TICKS, "one lap of the planet is not one day: %d" % ones)
	t.check(posmod(Sun.offset(0) - Sun.offset(W - 1), Defs.DAY_TICKS) == 1, "the seam steps %d ticks" % posmod(Sun.offset(0) - Sun.offset(W - 1), Defs.DAY_TICKS))

func test_sun_local_time(t) -> void:
	for pt in [0, 1, Defs.START_DAY_TIME, Defs.NIGHT_START - 1, Defs.NIGHT_START, Defs.DAY_TICKS - 1]:
		t.check(Sun.local_time(pt, 0) == pt, "local time at x=0 is not the planet clock (%d)" % pt)
		for x in [1, 333, 10240, 20479, -5, 20480 + 9]:
			var lt := Sun.local_time(pt, x)
			if lt != posmod(pt + Sun.offset(x), Defs.DAY_TICKS) or lt < 0 or lt >= Defs.DAY_TICKS:
				t.check(false, "local_time(%d, %d) = %d" % [pt, x, lt])
	t.check(Sun.is_night(Defs.NIGHT_START) and not Sun.is_night(Defs.NIGHT_START - 1), "is_night edge")
	t.check(Sun.dusk_call(Defs.NIGHT_START - Defs.DUSK_CALL) and not Sun.dusk_call(Defs.NIGHT_START - Defs.DUSK_CALL - 1), "dusk_call edge")
	t.check(Sun.local_day(5, Defs.DAY_TICKS - 1, Defs.WORLD_W / 2) == 6 and Sun.local_day(5, 10, 0) == 5, "local_day")
	# The sim's readers: sun off = the shared clock everywhere, sun on = by longitude.
	var s = Sim.new()
	OldSky.start(s, SEED)
	s.day_time = Defs.NIGHT_START + 5
	var hx: int = s.colony.home.x
	t.check(s.local_time_at(hx + 4000) == s.day_time and s.is_night_at(hx + 4000) == s.is_night(), "sun off: local != shared")
	t.check(s.hero_is_night() == s.is_night(), "sun off: hero night != shared")
	_sun_on_now(s)
	t.check(s.local_time_at(hx + 4000) == Sun.local_time(s.day_time, hx + 4000), "sun on: local_time_at")
	t.check(s.is_night() == Sun.is_night(Sun.local_time(s.day_time, hx)), "sun on: is_night is not the home's")
	t.check(s.hero_is_night() == Sun.is_night(Sun.local_time(s.day_time, s.hero_x / Defs.SUB)), "sun on: hero night is not the hero tile's")

## A new sun world's home starts at the shared clock's start time: same first dusk, same first night.
func test_sun_new_world_same_start_at_home(t) -> void:
	var keep: bool = Sim.sun_new_worlds
	Sim.sun_new_worlds = false
	var a = Sim.new()
	a.new_game(SEED)
	Sim.sun_new_worlds = true
	var b = Sim.new()
	b.new_game(SEED)
	Sim.sun_new_worlds = keep
	t.check(not a.sun_on and b.sun_on, "sun flags: off world %s, sun world %s" % [a.sun_on, b.sun_on])
	t.check(a.colony.home == b.colony.home, "the clock moved the landing: %s vs %s" % [a.colony.home, b.colony.home])
	var hx: int = b.colony.home.x
	t.check(a.day_time == Defs.START_DAY_TIME and b.local_time_at(hx) == Defs.START_DAY_TIME,
		"start: shared %d, sun world home-local %d" % [a.day_time, b.local_time_at(hx)])
	t.check(b.day == a.day and b.sun_since == 0 and not b.sun_pending, "sun world day %d since %d" % [b.day, b.sun_since])
	for i in 120:
		a.step()
		b.step()
	t.check(a.day_time == b.local_time_at(hx) and a.is_night() == b.is_night() and a.shelter_call() == b.shelter_call(),
		"after 120 ticks: shared %d vs home-local %d" % [a.day_time, b.local_time_at(hx)])
	var first_a: int = Defs.NIGHT_START - a.day_time
	var first_b: int = Defs.NIGHT_START - b.local_time_at(hx)
	t.check(first_a == first_b and first_a > 0, "first night in %d vs %d ticks" % [first_a, first_b])

## Sun off: no sun state anywhere (hash, save), the shared clock's fields on every colony, twins stay identical.
func test_sun_flag_off_bit_identity(t) -> void:
	var s = _world2(t, 400)
	if s == null:
		return
	s.day_time = Defs.NIGHT_START - Defs.DUSK_CALL - 60   # the dusk call and nightfall both happen in the window
	var b = _twin(s)
	var bad := 0
	for i in 600:
		s.step()
		b.step()
		if s.state_hash() != b.state_hash():
			bad += 1
		var night: bool = s.day_time >= Defs.NIGHT_START
		for p in s.players:
			if p.colony.cold_now != night:
				bad += 1
	t.check(bad == 0, "sun off: %d bad ticks (twin hash or shared-clock cold)" % bad)
	t.check(not s.sun_on and not s.sun_pending and not _has_sun_entry(s), "sun off: a sun entry in the hash")
	t.check(not s.to_dict().has("sun"), "sun off: a sun key in the save")
	t.check(_is_version(SaveSystem.to_json(s, 1), SaveSystem.SAVE_VERSION) and SaveSystem.SAVE_VERSION == 7,
		"sun off: not a v7 save")
	t.check(s.army == null or not s.army.env_sun, "sun off: the army reads the sun")

## Lane sun-a: the lockstep "w:clock" slice carries the sun only once switched (the same rule as Sim.state_array()), so a
## sun-off world's slice is the pre-sun array exactly and a pending or live sun is caught slice by slice.
func test_sun_lockstep_clock_slice(t) -> void:
	var s = Sim.new()
	OldSky.start(s, SEED)
	for i in 20:
		s.step()
	var off: int = Lockstep.slice_hash(s, "w:clock")
	var old := [s.seed, s.tick, s.paused, s.speed, s.rng.state, s._queue.size(), s.difficulty, s.day_time,
		s.day, s.storm_t, s.storm_next]
	t.check(off == hash(old), "sun off: the w:clock slice is not the pre-sun array")
	s.sun_pending = true
	var pend: int = Lockstep.slice_hash(s, "w:clock")
	t.check(pend != off, "a pending /sun on does not change the w:clock slice")
	s.sun_pending = false
	s.sun_on = true
	s.sun_since = 5
	var on5: int = Lockstep.slice_hash(s, "w:clock")
	s.sun_since = 6
	var on6: int = Lockstep.slice_hash(s, "w:clock")
	t.check(on5 != off and on5 != pend and on6 != on5, "w:clock slice misses sun_on / sun_since (%d %d %d %d)" % [off, pend, on5, on6])

## Lane sun-a: "/sun on" typed in the game console is the sim's "sun" cheat (it was "Unknown command" before); only "on"
## (one way); a multiplayer client is refused like every cheat; /help lists it; the sim arms the switch from it.
func test_sun_console_command(t) -> void:
	var r: Dictionary = Console.parse("/sun on", 7, 1)
	t.check(not bool(r.error) and r.cmd is Dictionary and r.cmd == Commands.cheat(7, "sun", ["on"]),
		"/sun on -> cheat sun [on] (got %s / %s)" % [r.cmd, r.reply])
	t.check(not String(r.reply).contains("is up") and not String(r.reply).contains("is on"), "/sun on reply claims no result: %s" % r.reply)
	for bad in ["/sun", "/sun off", "/sun on now", "/sun maybe"]:
		var b: Dictionary = Console.parse(bad, 7, 1)
		t.check(b.cmd == null and bool(b.error), "'%s' -> usage error (got %s / %s)" % [bad, b.cmd, b.reply])
	var c: Dictionary = Console.parse("/sun on", 7, 1, false)
	t.check(c.cmd == null and String(c.reply) == Console.HOST_ONLY, "client /sun on refused (got %s)" % c.reply)
	t.check(String(Console.parse("/help", 7, 1).reply).contains("/sun on"), "/help lists /sun on")
	var s = Sim.new()
	OldSky.start(s, SEED)
	s.enqueue(Console.parse("/sun on", s.tick, 1).cmd)
	for i in 3:
		s.step()
	t.check(s.sun_pending and not s.sun_on, "the console's /sun on arms the switch (pending %s on %s)" % [s.sun_pending, s.sun_on])

func test_sun_save_round_trip_sun_on(t) -> void:
	var s = _world2(t, 6000)
	if s == null:
		return
	_sun_on_now(s)
	s.sun_since = s.tick   # a recent switch: the grace start is saved too
	for i in 30:
		s.step()
	t.check(_has_sun_entry(s), "sun on: no sun entry in the hash")
	var text: String = SaveSystem.to_json(s, 1)
	t.check(_is_version(text, SaveSystem.SUN_SAVE_VERSION) and SaveSystem.SUN_SAVE_VERSION > SaveSystem.SAVE_VERSION,
		"a sun save is not v%d (pre-sun builds read 1..%d)" % [SaveSystem.SUN_SAVE_VERSION, SaveSystem.SAVE_VERSION])
	var b = Sim.new()
	var err: String = SaveSystem.from_json(text, b)
	t.check(err == "", "sun save refused: %s" % err)
	if err != "":
		return
	t.check(b.sun_on and not b.sun_pending and b.sun_since == s.sun_since, "loaded sun %s %s %d" % [b.sun_on, b.sun_pending, b.sun_since])
	t.check(b.state_hash() == s.state_hash(), "hash differs after the sun save round trip")
	var bad := 0
	for i in 300:
		s.step()
		b.step()
		if s.state_hash() != b.state_hash():
			bad += 1
	t.check(bad == 0, "loaded sun world drifts: %d ticks" % bad)
	# v8 without "sun" is refused (only a sun world may be v8); a pending switch also saves as v8.
	var d: Dictionary = JSON.parse_string(text)
	d["sim"].erase("sun")
	t.check(SaveSystem.from_json(JSON.stringify(d), Sim.new()) != "", "a v8 save with no sun key loaded")
	var p = Sim.new()
	OldSky.start(p, SEED)
	p.sun_pending = true
	var pt: String = SaveSystem.to_json(p, 1)
	var q = Sim.new()
	t.check(_is_version(pt, SaveSystem.SUN_SAVE_VERSION) and SaveSystem.from_json(pt, q) == "" and q.sun_pending and not q.sun_on,
		"a pending-switch save does not round trip as v8")

func test_sun_old_save_loads_sun_off(t) -> void:
	var text := FileAccess.get_file_as_string(FIXTURE)
	t.check(text != "", "fixture missing")
	if text == "":
		return
	var a = Sim.new()
	var b = Sim.new()
	t.check(SaveSystem.from_json(text, a) == "" and SaveSystem.from_json(text, b) == "", "old save refused")
	t.check(not a.sun_on and not a.sun_pending and a.sun_since == 0, "old save loaded with sun state")
	var hx: int = a.colony.home.x
	t.check(a.local_time_at(hx + 5000) == a.day_time, "old save: the clock is not shared")
	var bad := 0
	for i in 120:
		a.step()
		b.step()
		if a.state_hash() != b.state_hash() or a.is_night() != (a.day_time >= Defs.NIGHT_START):
			bad += 1
	t.check(bad == 0, "old save plays differently: %d ticks" % bad)
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(a, 1))
	t.check(int(d["version"]) == SaveSystem.SAVE_VERSION and not d["sim"].has("sun"), "old save re-saved as v%d" % int(d["version"]))

## "/sun on": armed now, on at the planet day boundary, the host's local clock and day run on without a jump, one-way.
func test_sun_on_rebase_at_day_boundary(t) -> void:
	var s = Sim.new()
	OldSky.start(s, SEED)
	s.difficulty = Defs.Difficulty.PEACEFUL
	var hx: int = s.players[0].colony.home.x
	s.day_time = Defs.DAY_TICKS - 40
	var c: Dictionary = Commands.cheat(s.tick, "sun", ["on"])
	s.enqueue(c)
	s.step()
	t.check(s.sun_pending and not s.sun_on, "after /sun on: pending %s on %s" % [s.sun_pending, s.sun_on])
	t.check(_has_sun_entry(s), "a pending switch is not in the hash")
	var lt: int = s.local_time_at(hx)
	var ld: int = _ld(s, hx)
	var day0: int = s.day
	var expect: int = Defs.DAY_TICKS - 1 - s.day_time   # steps until the planet clock wraps
	var on_at := -1
	var bad := 0
	for i in 120:
		s.step()
		var lt2: int = s.local_time_at(hx)
		var ld2: int = _ld(s, hx)
		if lt2 != posmod(lt + 1, Defs.DAY_TICKS) or ld2 != ld + (1 if lt2 == 0 else 0):
			bad += 1
			t.check(false, "tick %d: host clock jumped %d/%d -> %d/%d" % [s.tick, ld, lt, ld2, lt2])
		if s.sun_on and on_at < 0:
			on_at = i
			t.check(lt2 == 0 and absi(s.tick - s.sun_since) <= 1, "on at host local %d, since %d tick %d" % [lt2, s.sun_since, s.tick])
			var off := Sun.offset(hx)
			t.check(s.day_time == posmod(-off, Defs.DAY_TICKS) and s.day == (day0 if off > 0 else day0 + 1),
				"rebase: planet %d/%d, host offset %d" % [s.day, s.day_time, off])
		lt = lt2
		ld = ld2
		if bad > 3:
			break
	t.check(on_at == expect, "the sun came on at step %d, not at the day boundary (%d)" % [on_at, expect])
	t.check(s.sun_on and not s.sun_pending, "not on after the boundary")
	for arg in ["on", "off"]:
		s.enqueue(Commands.cheat(s.tick, "sun", [arg]))
		s.step()
		t.check(s.sun_on and not s.sun_pending, "/sun %s changed a sun world" % arg)

## Owen Q1: a joiner's first local night holds off the colony cold (x SUN_GRACE_COLD_MULT) and the stalkers count from
## its landing; the host gets no grace; the second night is normal.
func test_sun_first_night_grace(t) -> void:
	var s = _world2(t, 6000)
	if s == null:
		return
	s.difficulty = Defs.Difficulty.PEACEFUL
	s.sun_on = true
	s.sun_since = 0
	var h1: int = s.players[1].colony.home.x
	var hold: int = int(Defs.COLD_GRACE[s.difficulty]) * Defs.TICK_RATE * (Defs.SUN_GRACE_COLD_MULT - 1)
	t.check(hold > 0, "no extra grace")
	# Landed in deep local night.
	s.tick = 5 * Defs.DAY_TICKS
	s.players[1].joined = s.tick
	s.day_time = posmod(Defs.NIGHT_START + 3000 - Sun.offset(h1), Defs.DAY_TICKS)
	var lt1: int = s.local_time_at(h1)
	t.check(lt1 == Defs.NIGHT_START + 3000, "setup: joiner local %d" % lt1)
	t.check(s.sun_night_age(1, h1) == 0 and s.sun_night_age(0, h1) == 3000, "night age joiner %d host %d" % [s.sun_night_age(1, h1), s.sun_night_age(0, h1)])
	t.check(s.sun_night_age(1, h1) < int(Defs.STALKER_FIRST_SPAWN[s.difficulty]), "a joiner's first stalker is not held back")
	t.check(s._sun_cold_held(1, lt1) and not s._sun_cold_held(0, lt1), "cold held: joiner %s host %s" % [s._sun_cold_held(1, lt1), s._sun_cold_held(0, lt1)])
	s.tick += hold - 1
	s.day_time = posmod(s.day_time + hold - 1, Defs.DAY_TICKS)
	t.check(s._sun_cold_held(1, s.local_time_at(h1)), "cold not held one tick before the grace ends")
	s.tick += 1
	s.day_time = posmod(s.day_time + 1, Defs.DAY_TICKS)
	t.check(not s._sun_cold_held(1, s.local_time_at(h1)) and s.sun_night_age(1, h1) == hold, "grace did not end (age %d)" % s.sun_night_age(1, h1))
	s.tick += Defs.DAY_TICKS   # the next local night: no grace
	t.check(not s._sun_cold_held(1, s.local_time_at(h1)) and s.sun_night_age(1, h1) == 3000 + hold, "second night graced (age %d)" % s.sun_night_age(1, h1))
	# Landed by day: the grace runs from its first nightfall.
	s.players[1].joined = s.tick
	s.day_time = posmod(1000 - Sun.offset(h1), Defs.DAY_TICKS)
	t.check(s.sun_night_age(1, h1) == -1, "day reads as night")
	var k: int = Defs.NIGHT_START - 1000
	s.tick += k
	s.day_time = posmod(s.day_time + k, Defs.DAY_TICKS)
	t.check(s._sun_cold_held(1, s.local_time_at(h1)) and s.sun_night_age(1, h1) == 0, "first nightfall after a day landing not graced")
	# The colony fields use it.
	s.storm_t = 0
	s.storm_next = s.tick + 100000
	s._sun_colony_fields()
	t.check(s.players[1].colony.night_call and not s.players[1].colony.cold_now, "joiner colony: call %s cold %s" % [s.players[1].colony.night_call, s.players[1].colony.cold_now])

## Two colonies ~6000 tiles apart: one in local day, the other in local night, with their own call and cold.
func test_sun_two_colonies_6000_apart(t) -> void:
	var s = _world2(t, 6000)
	if s == null:
		return
	var h0: int = s.players[0].colony.home.x
	var h1: int = s.players[1].colony.home.x
	t.check(_wdist(h0, h1) >= 4000, "setup: colonies only %d tiles apart" % _wdist(h0, h1))
	_sun_on_now(s)
	s.storm_t = 0
	s.storm_next = s.tick + 1000000
	for flip in [false, true]:
		var a: int = 1 if flip else 0
		var b: int = 0 if flip else 1
		var ha: int = s.players[a].colony.home.x
		var hb: int = s.players[b].colony.home.x
		var pt := -1
		for cand in range(0, Defs.DAY_TICKS, 30):   # a: midday-ish, b: deep night, with margin for the step below
			var la := Sun.local_time(cand, ha)
			var lb := Sun.local_time(cand, hb)
			if la < Defs.NIGHT_START - Defs.DUSK_CALL - 100 and lb >= Defs.NIGHT_START + 100 and lb < Defs.DAY_TICKS - 100:
				pt = cand
				break
		t.check(pt >= 0, "no planet time with %d by day and %d by night" % [a, b])
		if pt < 0:
			return
		s.day_time = pt
		s.step()
		var ca = s.players[a].colony
		var cb = s.players[b].colony
		t.check(not ca.night_call and not ca.cold_now, "colony %d by day: call %s cold %s" % [a, ca.night_call, ca.cold_now])
		t.check(cb.night_call and cb.cold_now, "colony %d by night: call %s cold %s" % [b, cb.night_call, cb.cold_now])
		t.check(s.is_night_at(hb) and not s.is_night_at(ha), "is_night_at disagrees")

## Single player: sleep (game/sleep.gd wakes on not is_night()) wakes at the HOME's local dawn, not the planet's.
func test_sun_sp_sleep_wakes_at_home_dawn(t) -> void:
	var s = Sim.new()
	OldSky.start(s, SEED)
	s.difficulty = Defs.Difficulty.PEACEFUL
	_sun_on_now(s)
	var hx: int = s.colony.home.x
	var off := Sun.offset(hx)
	s.day_time = posmod(Defs.DAY_TICKS - 200 - off, Defs.DAY_TICKS)
	t.check(s.is_night() and SleepNode.wake_reason(s, s.hero_hp) != "Good morning.", "setup: not night at home")
	var n := 0
	while s.is_night() and n < 400:
		s.step()
		n += 1
	t.check(n == 200 and s.local_time_at(hx) == 0, "woke after %d ticks at home-local %d" % [n, s.local_time_at(hx)])
	t.check(s.day_time == posmod(-off, Defs.DAY_TICKS), "planet clock %d at the home's dawn (offset %d)" % [s.day_time, off])
	t.check(SleepNode.wake_reason(s, s.hero_hp) == "Good morning.", "wake reason at home dawn: %s" % SleepNode.wake_reason(s, s.hero_hp))

## No floats, RNG or wall clock in sun.gd and weather.gd (test_biomes_core's scan). Strings and comments stripped.
func test_sun_no_float_in_sun(t) -> void:
	var banned := RegEx.new()
	banned.compile("\\b(float|randf|randi|randf_range|randi_range|randomize|RandomNumberGenerator|Time|OS|sqrt|pow|exp|sin|cos|tan|lerp|lerpf|INF|NAN|PI|TAU|Vector2|Vector3|snapped|floor|ceil|round|fmod|fposmod)\\b")
	var flit := RegEx.new()
	flit.compile("(?<![\\w.])(\\d+\\.\\d*|\\.\\d+)(e[+-]?\\d+)?(?![\\w.])|\\b\\d+e[+-]?\\d+\\b")
	var strs := RegEx.new()
	strs.compile("\"(\\\\.|[^\"\\\\])*\"")
	var hits: Array = []
	var lines := 0
	for f in ["res://sim/sun.gd", "res://sim/weather.gd"]:
		var src := FileAccess.get_file_as_string(f)
		t.check(src != "", "%s missing" % f)
		var ln := 0
		for line in src.split("\n"):
			ln += 1
			lines += 1
			var code := strs.sub(line, "\"\"", true)
			var hashp := code.find("#")
			if hashp >= 0:
				code = code.substr(0, hashp)
			var m := banned.search(code)
			if m != null:
				hits.append("%s:%d %s" % [f, ln, m.get_string()])
			var m2 := flit.search(code)
			if m2 != null:
				hits.append("%s:%d float literal %s" % [f, ln, m2.get_string()])
	t.check(lines > 20, "scanned %d lines" % lines)
	t.check(hits.is_empty(), "no float/RNG/clock in sun.gd / weather.gd: %s" % [hits])
	t.check(banned.search("var x: float = 1") != null and flit.search("var y := 0.5") != null, "the scan finds nothing")

## The army's per-longitude night (combat.gd sun_arc + sun_sight / sun_hit) is exactly is_night_at, column by column.
func test_sun_army_arc_matches_is_night_at(t) -> void:
	var a = Army.new()
	a._sun_sight_d = 100
	a._sun_sight_n = 55
	a._sun_hit_d = 3
	a._sun_hit_n = 4000
	var bad := 0
	for dt in [0, 1, 2, Defs.START_DAY_TIME, 9137, Defs.NIGHT_START - 1, Defs.NIGHT_START, Defs.NIGHT_START + 1, 15000, Defs.DAY_TICKS - 1]:
		a.sun_arc(dt)
		if a._sun_nlen != Defs.WORLD_W * (Defs.DAY_TICKS - Defs.NIGHT_START) / Defs.DAY_TICKS:
			bad += 1
		var arc: Vector2i = Sun.night_arc(dt)
		for x in Defs.WORLD_W:
			var night := Sun.is_night(Sun.local_time(dt, x))
			var xs: int = x * Defs.SUB + (x * 37) % Defs.SUB
			if a.sun_sight(xs) != (55 if night else 100) or a.sun_hit(xs) != (4000 if night else 3):
				bad += 1
			if (posmod(x - arc.x, Defs.WORLD_W) < arc.y) != night:   # the stalkers' per-step arc (creatures.gd)
				bad += 1
			if Sun.local_time(dt, x) != posmod(dt + Sun.offset(x), Defs.DAY_TICKS):   # offset inlined in local_time
				bad += 1
		for x in [-1, -Defs.WORLD_W, -Defs.WORLD_W - 5, Defs.WORLD_W, Defs.WORLD_W + 7, 3 * Defs.WORLD_W - 1]:
			if Sun.local_time(dt, x) != posmod(dt + Sun.offset(x), Defs.DAY_TICKS) \
					or (posmod(x - arc.x, Defs.WORLD_W) < arc.y) != Sun.is_night(Sun.local_time(dt, x)):
				bad += 1
	t.check(bad == 0, "army / stalker night arc or local_time differs from is_night_at at %d columns" % bad)

## Derived caches (the colony fields, the army's arc) are rebuilt from saved state: the same warm or from cold, and
## never in the hash.
func test_sun_refresh_warm_equals_cold(t) -> void:
	var s = _world2(t, 6000)
	if s == null:
		return
	_sun_on_now(s)
	s.day_time = Defs.NIGHT_START - Defs.DUSK_CALL - 20
	for i in 40:
		s.step()
	var b = _twin(s)
	t.check(b.sun_on and b.state_hash() == s.state_hash(), "setup: twin differs")
	var bad := 0
	for i in 60:
		s.step()
		b.step()
		if s.state_hash() != b.state_hash():
			bad += 1
		for pid in s.players.size():
			var ca = s.players[pid].colony
			var cb = b.players[pid].colony
			if ca.night_call != cb.night_call or ca.cold_now != cb.cold_now or ca.storm_now != cb.storm_now or ca.move_pct != cb.move_pct:
				bad += 1
		if s.army != null and b.army != null and (s.army.env_sun != b.army.env_sun or s.army._sun_n0 != b.army._sun_n0 or s.army._sun_nlen != b.army._sun_nlen):
			bad += 1
	t.check(bad == 0, "warm vs cold refresh differ on %d checks" % bad)
	# A cold sim refreshed by hand matches the warm one.
	var c = _twin(s)
	c._sun_colony_fields()
	for pid in s.players.size():
		t.check(c.players[pid].colony.cold_now == s.players[pid].colony.cold_now and c.players[pid].colony.night_call == s.players[pid].colony.night_call,
			"cold refresh differs for pid %d" % pid)
	if s.army != null:
		var h0: int = s.state_hash()
		s.army._sun_n0 = posmod(s.army._sun_n0 + 777, Defs.WORLD_W)
		t.check(s.state_hash() == h0, "the army's sun arc cache is in the hash")
