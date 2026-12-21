extends SceneTree
## Lane sun-l3: where a weather-on world's extra tick cost comes from. The same town as tools/cit_charter_tickcost.gd
## (its CITTICK "plain" side), five ways, timed step by step in turns of CHUNK ticks:
##   off      weather off (the old planet-wide storm)
##   nostorm  weather off and no storm ever comes (the shelter calls and slow-downs of the old storm gone)
##   neutral  weather on, every weather call made, its answers thrown away: plays exactly like nostorm (checked)
##   on       weather on
##   replay   weather on, no weather call made: the answers `on` got are read back from a list: plays exactly like `on`
##            (checked: full state hash)
## So: hook = on - replay (and neutral - nostorm), what the weather makes the town do = replay - nostorm, the old
## storm's own effect = off - nostorm. Also the town's work: colonists walking / waiting / in shelter per tick.
## Usage: godot --headless --path . -s tools/weather_split.gd   Env: WXS_DAYS 3, WXS_DIFFS "1,2", WXS_SEEDS "424242"
## Prints WXSPLIT lines and "WXSPLIT DONE same=true|false". Bench numbers only (no pass bar here).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const WD = preload("res://sim/weather_defs.gd")
const Weather = preload("res://sim/weather.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const Commands = preload("res://sim/commands.gd")

const CHUNK := 150
const NAMES := ["off", "nostorm", "neutral", "on", "replay"]
const OFF := 0
const NOSTORM := 1
const NEUTRAL := 2
const ON := 3
const REPLAY := 4

class NeutralSim extends "res://sim/sim.gd":
	func _wx_colony(c) -> void:
		var call: bool = c.night_call
		var cold: bool = c.cold_now
		super(c)
		c.night_call = call
		c.cold_now = cold
		c.storm_now = false
		c.move_pct = 100
		c.wx_on = false
		c.grace_pct = 100
		c.crop_pct = 100

	func _wx_hero_storm() -> bool:
		super()
		return false

class ReplaySim extends "res://sim/sim.gd":
	var rec := PackedInt64Array()   # one word per tick (see _snap)
	var ri := 0
	var last := -1

	func _tick_wx() -> void:
		wx_at = tick - tick % WD.REFRESH   # asked once a stamp, as on the live side

	func _wx_hero_storm() -> bool:
		return (rec[ri] >> 20) & 1 == 1

	func _wx_colony(c) -> void:
		var v := rec[ri]
		ri += 1
		c.storm_now = v & 1 == 1
		c.night_call = v & 2 == 2
		c.cold_now = v & 4 == 4
		c.move_pct = (v >> 3) & 127
		if v != last:
			last = v
			c.wx_on = true
			c.wx_cell = (v >> 10) & 255
			c.wx_season = (v >> 18) & 3
			c.grace_pct = (v >> 21) & 127
			c.crop_pct = (v >> 28) & 255
			c.rain_s = (v >> 36) & 1023
			c.drought_days = (v >> 46) & 63

static func _snap(s) -> int:
	var c = s.colony
	return (1 if c.storm_now else 0) | (2 if c.night_call else 0) | (4 if c.cold_now else 0) | (c.move_pct << 3) \
		| (c.wx_cell << 10) | (c.wx_season << 18) | ((1 if s._wx_hero_storm() else 0) << 20) | (c.grace_pct << 21) \
		| (c.crop_pct << 28) | (c.rain_s << 36) | (c.drought_days << 46)

## cit_charter_tickcost.gd's town, at difficulty `diff`.
func _town(k: int, wseed: int, diff: int, first: int):
	Sim.citizens_new_worlds = true
	Sim.weather_new_worlds = k >= NEUTRAL
	var s
	match k:
		NEUTRAL: s = NeutralSim.new()
		REPLAY:
			s = ReplaySim.new()
			s.rec.append(first)
		_: s = Sim.new()
	s.new_game(wseed)
	Sim.citizens_new_worlds = false
	Sim.weather_new_worlds = false
	if k == NOSTORM:
		s.storm_next = s.WX_NO_STORM
	s.enqueue(Commands.set_difficulty(0, diff))
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	s.step()
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	return s

## The hash without the weather's own entry (neutral vs nostorm).
static func _bare_hash(s) -> int:
	var w: bool = s.weather_on
	s.weather_on = false
	var h: int = s.state_hash()
	s.weather_on = w
	return h

func _env(k: String, d: String) -> String:
	var v := OS.get_environment(k)
	return v if v != "" else d

func _initialize() -> void:
	var days := int(_env("WXS_DAYS", "3"))
	var same := true
	for sd in _env("WXS_SEEDS", "424242").split(","):
		for df in _env("WXS_DIFFS", "1,2").split(","):
			same = _one(int(sd), int(df), days) and same
	print("WXSPLIT DONE same=%s" % same)
	quit()

func _one(wseed: int, diff: int, days: int) -> bool:
	var w := []
	for k in 4:
		w.append(_town(k, wseed, diff, 0))
	w.append(_town(REPLAY, wseed, diff, _snap(w[ON])))
	var n := days * Defs.DAY_TICKS
	var pre := Defs.DAY_TICKS / 2
	var sum := [0, 0, 0, 0, 0]
	var worst := [0, 0, 0, 0, 0]
	var walk := [0, 0, 0, 0, 0]
	var wait := [0, 0, 0, 0, 0]
	var shel := [0, 0, 0, 0, 0]
	var call := [0, 0, 0, 0, 0]
	var slow := [0, 0, 0, 0, 0]
	var samples := 0
	var orders := [[OFF, NOSTORM, NEUTRAL, ON, REPLAY], [ON, REPLAY, NEUTRAL, NOSTORM, OFF], [NEUTRAL, ON, OFF, REPLAY, NOSTORM]]
	var done := 0
	var ch := 0
	while done < pre + n:
		var timed := done >= pre
		for k: int in orders[ch % orders.size()]:
			var s = w[k]
			for i in CHUNK:
				var t0 := Time.get_ticks_usec()
				s.step()
				var du := Time.get_ticks_usec() - t0
				if k == ON:
					w[REPLAY].rec.append(_snap(s))
				if timed:
					sum[k] += du
					worst[k] = maxi(worst[k], du)
					if s.colony.night_call:
						call[k] += 1
					if s.colony.move_pct < 100:
						slow[k] += 1
					if i % 30 == 0:
						for a: Dictionary in s.colony.agents:
							if a.task.get("k", "") == "shelter" and a.path.is_empty():
								shel[k] += 1
							elif a.wait > 0:
								wait[k] += 1
							elif not a.path.is_empty():
								walk[k] += 1
		if timed:
			samples += CHUNK / 30
		done += CHUNK
		ch += 1
	var tag := "seed=%d diff=%d" % [wseed, diff]
	for k in 5:
		print("WXSPLIT %s side=%s ticks=%d avg_us=%.2f worst_us=%d pop=%d walking=%.2f waiting=%.2f sheltered=%.2f call_pct=%.1f slow_pct=%.1f" % [
			tag, NAMES[k], n, float(sum[k]) / n, worst[k], w[k].colony.agents.size(), float(walk[k]) / samples,
			float(wait[k]) / samples, float(shel[k]) / samples, 100.0 * call[k] / n, 100.0 * slow[k] / n])
	# the replay's own list read, to take off
	var rp = w[REPLAY]
	var keep: int = rp.ri
	var c = rp.colony
	var f0 := [c.storm_now, c.night_call, c.cold_now, c.move_pct]
	var t0 := Time.get_ticks_usec()
	for i in 20000:
		rp.ri = keep - 1
		rp._wx_colony(c)
	var rd := (Time.get_ticks_usec() - t0) / 20000.0
	c.storm_now = f0[0]; c.night_call = f0[1]; c.cold_now = f0[2]; c.move_pct = f0[3]
	var hr: bool = w[ON].state_hash() == rp.state_hash()
	var hn: bool = _bare_hash(w[NEUTRAL]) == _bare_hash(w[NOSTORM])
	var a := []
	for k in 5:
		a.append(float(sum[k]) / n)
	print("WXSPLIT %s hook=%.2f us (%.1f%% of off; neutral-nostorm %.2f; list read %.2f) world=%.2f us (%.1f%%) oldstorm=%.2f us (%.1f%%) total on-off=%.2f us (%.1f%%)" % [
		tag, a[ON] - a[REPLAY] + rd, (a[ON] - a[REPLAY] + rd) / a[OFF] * 100, a[NEUTRAL] - a[NOSTORM], rd,
		a[REPLAY] - rd - a[NOSTORM], (a[REPLAY] - rd - a[NOSTORM]) / a[OFF] * 100, a[NOSTORM] - a[OFF],
		(a[NOSTORM] - a[OFF]) / a[OFF] * 100, a[ON] - a[OFF], (a[ON] - a[OFF]) / a[OFF] * 100])
	print("WXSPLIT %s replay plays like on: %s  neutral plays like nostorm: %s" % [tag, hr, hn])
	return hr and hn
