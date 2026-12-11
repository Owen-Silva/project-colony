extends SceneTree
## Lane v021-qol2: how long a night's sleep takes in the real game (real frames, the real renderer). Owen 12-11:
## "sleeping through the night needs to skip the night way faster".
## Only uses APIs that exist before the lane too (main.sleep.request / sleeping / woke_reason, main.clock), so
## tools/qa/cloud_sleep_bench.sh copies it into the base tree unchanged for the before / after numbers.
## Worlds: early = --no-title --seed=<s> (a fresh landing); mid = a sandbox "developed town" made through the title's
## form (create_from_form), a bigger colony. Night starts at NIGHT_START + 30 with a bed for every colonist by the
## hero; sleep runs until "Good morning." (another wake re-beds and re-sleeps, counted) or --cap seconds.
## Lines: "SLEEPBENCH <side> <world> ticks=<n> secs=<s> frames=<f> ticks_per_s=<x> night_s=<y> tick_us=<a> other_ms=<b>
## fps=<c> pop=<p> buildings=<q> wakes=<w> woke=<reason>"; --shots=DIR saves the dark / sunrise frames (new side).
## Usage: godot --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/sleep_bench.gd [--no-title
##   --seed=N] -- --world=early|mid --side=base|new [--seed=N] [--cap=240] [--shots=DIR]

const Defs = preload("res://sim/defs.gd")

var main
var world := "early"
var side := "new"
var seed_text := "1044246578"
var cap := 240.0
var shots := ""
var _phase := "boot"
var _t := 0.0
var _wall0 := 0
var _tick0 := 0
var _us0 := 0
var _st0 := 0
var _frames := 0
var _wakes: Array = []
var _shot_i := 0
var _after := -1.0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--world="):
			world = a.substr(8)
		elif a.begins_with("--side="):
			side = a.substr(7)
		elif a.begins_with("--seed="):
			seed_text = a.substr(7)
		elif a.begins_with("--cap="):
			cap = float(a.substr(6))
		elif a.begins_with("--shots="):
			shots = a.substr(8)
	if shots != "":
		DirAccess.make_dir_recursive_absolute(shots)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _say(s: String) -> void:
	print("SLEEPBENCH %s %s %s" % [side, world, s])

func _shot(name: String) -> void:
	if shots == "":
		return
	var p := shots.path_join("sleep_%s_%s.png" % [world, name])
	root.get_texture().get_image().save_png(p)
	_say("shot %s" % p)

func _process(d: float) -> bool:
	_t += d
	match _phase:
		"boot":
			if world == "mid":
				if main.title != null and main.title.visible and _t > 2.0:
					main.title.create_from_form("sleepbench", seed_text, 1, "", "sandbox", "town", true)
					_phase = "warm"
					_t = 0.0
				elif _t > 60.0:
					_say("FAIL no title")
					return true
			elif main.sim != null and main.playing and _t > 2.0:
				_phase = "warm"
				_t = 0.0
		"warm":
			if main.sim != null and main.playing and _t > 4.0:
				_start()
		"asleep":
			_frames += 1
			if not main.sleep.sleeping:
				if main.sleep.woke_reason == "Good morning.":
					_finish()
					_phase = "sunrise"
					_t = 0.0
					_shot("sunrise_first")
				else:
					_wakes.append(main.sleep.woke_reason)
					_beds()
					if not main.sleep.request():
						_finish()
						_say("STOPPED could not sleep again after '%s'" % main.sleep.woke_reason)
						return true
			elif _shot_i == 0 and _t > 0.6:
				_shot_i = 1
				_shot("dark")
			if _t > cap:
				_finish()
				return true
		"sunrise":
			if _t > 0.25 and _shot_i < 2:
				_shot_i = 2
				_shot("sunrise_quarter")
			if _t > 0.8:
				_shot("sunrise_done")
				return true
	return false

func _start() -> void:
	var s = main.sim
	main.set_hand("")
	s.day_time = Defs.NIGHT_START + 30
	# The bench times a whole night, so nothing may wake the hero: respawn protection (no damage, no stalker
	# target) for the night, the same on both sides. A packed town has no room for a new shelter by the hero:
	# stand him by a finished house instead.
	s.hero_guard = 1 << 30
	if not s.hero_near_shelter():
		for b in s.colony.buildings:
			if b.done and s.colony.is_housing_kind(b.kind):
				var ct: Vector2i = s.colony.center(b)
				s.hero_x = ct.x * Defs.SUB + Defs.SUB / 2
				s.hero_y = ct.y * Defs.SUB + Defs.SUB / 2
				s.prev_x = s.hero_x
				s.prev_y = s.hero_y
				break
	_shelters()
	_beds()
	var ok: bool = main.sleep.request()
	_say("start pop=%d buildings=%d near_shelter=%s request=%s speed=%d" % [s.colony.population(), s.colony.buildings.size(), s.hero_near_shelter(), ok, s.speed])
	if not ok:
		_say("FAIL sleep did not start")
		quit(2)
		return
	_phase = "asleep"
	_t = 0.0
	_wall0 = Time.get_ticks_usec()
	_tick0 = s.tick
	_us0 = main.clock.step_usec_total
	_st0 = main.clock.steps_total

func _finish() -> void:
	var s = main.sim
	var secs := float(Time.get_ticks_usec() - _wall0) / 1.0e6
	var ticks: int = s.tick - _tick0
	var sim_us: int = main.clock.step_usec_total - _us0
	var steps: int = maxi(1, main.clock.steps_total - _st0)
	var tps := float(ticks) / maxf(secs, 0.001)
	var night := Defs.DAY_TICKS - Defs.NIGHT_START
	var other_ms := (secs * 1000.0 - float(sim_us) / 1000.0) / float(maxi(1, _frames))
	_say("ticks=%d secs=%.2f frames=%d ticks_per_s=%.0f night_s=%.1f tick_us=%.0f other_ms=%.2f fps=%.1f pop=%d buildings=%d wakes=%d woke=%s" % [
		ticks, secs, _frames, tps, float(night) / maxf(tps, 0.001), float(sim_us) / float(steps), other_ms,
		float(_frames) / maxf(secs, 0.001), s.colony.population(), s.colony.buildings.size(), _wakes.size(),
		main.sleep.woke_reason.replace(" ", "_")])

## Shelters by the hero until the hero is by one and every colonist has a bed (as tools/qol_shots.gd).
func _shelters() -> void:
	var s = main.sim
	var c = s.colony
	var h: Vector2i = s.hero_tile()
	for r in range(2, 16):
		for dx in range(-r, r + 1):
			for dy in [-r, r]:
				if s.hero_near_shelter() and c.shelter_capacity() >= c.population():
					return
				var id: int = c.place("shelter", posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if id != 0:
					c.debug_complete(id)

## Every colonist in a bed (what they reach on their own a few seconds into the night).
func _beds() -> void:
	var c = main.sim.colony
	var free := {}
	for b in c.buildings:
		if b.done and c.is_housing_kind(b.kind):
			free[b.id] = int(c.def(b.kind).get("beds", 0))
	for a in c.agents:
		if a.sh != 0 and free.has(a.sh) and int(free[a.sh]) > 0:
			free[a.sh] = int(free[a.sh]) - 1
		else:
			a.sh = 0
	for a in c.agents:
		if a.sh == 0:
			for id in free:
				if int(free[id]) > 0:
					a.sh = id
					free[id] = int(free[id]) - 1
					break
		a.inside = a.sh != 0
