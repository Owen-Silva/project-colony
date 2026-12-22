extends "res://tools/qa/mp_real.gd"
## Lane sun-l7, sunqa check 2 (cloud: tools/qa/cloud_sunqa.sh): two real clients in one hosted world, sun on from its
## first tick, headless. The host types "/tp" to stand about 6000 tiles from Sam. Each client watches its own clock
## card: every text is the sim's local time where its hero stands, "Night" shows on that place's own tick, the dusk
## call comes on its home's own tick, the two clocks are the offset apart, nobody is offered a vote or a Sleep button,
## Z at night says why, and the lockstep hashes agree. Run with --mode=sunon (the parent's name for "host and sam").

const Hud = preload("res://ui/survival_hud.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

func _initialize() -> void:
	SimQ.sun_new_worlds = true
	SimQ.weather_new_worlds = true
	super()

func _hx() -> int:
	return Contract.hero_tile(main.sim).x

func _label() -> String:
	return main.hud_survival.clock_label.text

func _want(t: int, day: int) -> String:
	var x := _hx()
	var lt: int = SunQ.local_time(t, x)
	var part := "Night" if lt >= DefsQ.NIGHT_START else ("Dusk" if lt >= DefsQ.NIGHT_START - DefsQ.DUSK_CALL else ("Dawn" if lt < DefsQ.DUSK_CALL else "Day"))
	return "Day %d  %s   %s   " % [SunQ.local_day(day, t, x), DC.clock_text(lt), part]

func _sunon() -> void:
	if role == "host":
		var code := await _host_start()
		if code == "":
			flag("end", "the host could not start")
			return
		flag("code", code)
		var ok := await until(func(): return net() != null and net().players_info().size() >= 2 and _all_online(), 300.0)
		check("sunqa: sam joined", "2 online", roster_names(), ok)
		if not ok:
			flag("end", "sam never joined")
			return
		flag("all_in")
	else:
		var code := await wait_flag("code", 300.0)
		if code == "" or not await _join_new(code, "Sam"):
			flag("end", "sam could not join")
			return
		if await wait_flag("all_in", 300.0) == "":
			return
	var n = net()
	if n == null:
		check("sunqa: a session", "a session", "none", false)
		return
	n.ls.checkpoint.connect(func(u, tk, h): _cps[u] = "%d %d" % [tk, h])
	var s = main.sim
	check("sunqa: the shared world has the sun and the weather on", "true true", "%s %s" % [s.sun_on, s.weather_on], s.sun_on and s.weather_on)
	if role == "host":
		await _move_away()
		for i in 2:
			await qa.tap(KEY_EQUAL)
		await until(func(): return main.sim.speed == 3, 10.0)
		flag("placed")
	elif await wait_flag("placed", 300.0) == "":
		check("sunqa: the host took its place", "placed", "never", false)
		return
	await qa.wait(1.0)
	await _night_watch()
	flag("cps_" + role, "\n".join(_cp_lines()))
	var other := "sam" if role == "host" else "host"
	await wait_flag("cps_" + other, 400.0)
	if role == "host":
		_compare()
	flag("bye_" + role)
	await wait_flag("bye_" + other, 60.0)

func _cp_lines() -> Array:
	var l := []
	for u in _cps:
		l.append("%d %s" % [u, _cps[u]])
	return l

## The host's hero to about 6000 tiles east of Sam's, by the real console.
func _move_away() -> void:
	var s = main.sim
	var sx := 0
	for p in s.players:
		if int(p.pid) != my_pid():
			sx = int(s.hero_tile_for(int(p.pid)).x)
	var x0 := _hx()
	for dx in [6000, 5700, 6300, 5400, 6600]:
		var at: Vector2i = s.find_landing(posmod(sx + dx, DefsQ.WORLD_W), s.colony.home.y)
		if at.x < 0:
			continue
		await _type_console("tp %d %d" % [at.x, at.y])
		if await until(func(): return absi(_hx() - x0) > 100, 6.0):
			break
	var d := posmod(_hx() - sx, DefsQ.WORLD_W)
	check("sunqa: the host's hero stands about 6000 tiles east of Sam's", "5000..7000", "%d (from column %d to %d)" % [d, sx, _hx()], d >= 5000 and d <= 7000)

## My own card from now until it is night both where I stand and at my home.
func _night_watch() -> void:
	var s = main.sim
	var c = Contract.colony(s)
	var x0 := _hx()
	var hx: int = c.home.x
	var day_len: int = DefsQ.DAY_TICKS
	var due_n: int = s.tick + posmod(DefsQ.NIGHT_START - SunQ.local_time(s.day_time, x0), day_len)
	var due_c: int = s.tick + posmod(DefsQ.NIGHT_START - DefsQ.DUSK_CALL - SunQ.local_time(s.day_time, hx), day_len)
	note("sunqa: tick %d, hero column %d, home column %d, speed %d: Night due at tick %d, the dusk call at %d" % [s.tick, x0, hx, s.speed, due_n, due_c])
	var seen := ""
	var last_tick: int = s.tick
	var texts := 0
	var bad := []
	var samples := []
	var got_n := -1
	var got_c := -1
	var call0: bool = c.night_call
	var part0 := _label().contains("   Night   ")
	var votes := {}
	var sleep_seen := 0
	var frame := 0
	var moved := false
	var t1 := Time.get_ticks_msec() + 900000
	while (got_n < 0 or got_c < 0) and Time.get_ticks_msec() < t1 and main.playing:
		frame += 1
		var tk: int = s.tick
		if absi(_hx() - x0) > 100:
			moved = true
			break
		var now := _label()
		if now != seen:
			texts += 1
			var hit := false
			for k in tk - last_tick + 1:
				if s.day_time - k >= 0 and now.begins_with(_want(s.day_time - k, s.day)):
					hit = true
					if samples.size() < 400:
						samples.append("%d %d %d" % [tk - k, SunQ.local_time(s.day_time - k, _hx()), s.day_time - k])
					break
			if not hit and seen != "":
				bad.append("tick %d '%s' not '%s'" % [tk, now, _want(s.day_time, s.day)])
			seen = now
		var nn := now.contains("   Night   ")
		if nn and not part0 and got_n < 0:
			got_n = tk
		part0 = nn
		if c.night_call and not call0 and got_c < 0:
			got_c = tk
			check("sunqa: %s's dusk call comes on its home's own tick" % role, "between ticks %d and %d" % [last_tick, tk], "due %d" % due_c, due_c >= last_tick - 1 and due_c <= tk + 1)
		call0 = c.night_call
		if frame % 30 == 0:
			for v in texts_with("vote"):
				votes[v] = 1
		if main.sleep._offer.is_visible_in_tree():
			sleep_seen += 1
		last_tick = tk
		await qa.frames(1)
	if moved:
		skip("sunqa: %s watched to the night" % role, "the hero was moved from column %d to %d (downed?)" % [x0, _hx()])
	var late := got_n - due_n
	check("sunqa: %s's card says Night on its own tick" % role, "0..%d ticks after %d (redrawn every 0.25 s)" % [15 * s.speed, due_n], "%d after" % late, got_n >= 0 and late >= 0 and late <= 15 * int(s.speed))
	check("sunqa: %s's running clock is the sim's" % role, "0 texts off", "%d of %d off %s" % [bad.size(), texts, str(bad.slice(0, 3))], bad.is_empty() and texts > 20)
	check("sunqa: %s is never shown a vote or a Sleep button" % role, "none", "votes %s, Sleep shown %d frames" % [str(votes.keys()), sleep_seen], votes.is_empty() and sleep_seen == 0)
	flag("samples_" + role, "%d\n%s" % [_hx(), "\n".join(samples)])
	# Z at night, once it is night at home too
	if await until(func(): return main.sim.is_night(), 120.0):
		await qa.tap(KEY_Z)
		var ok := await until(func(): return not texts_with("Sleep is single player only").is_empty(), 4.0)
		check("sunqa: %s presses Z at night: refused, with the reason" % role, "the toast, not asleep", "toast %s, asleep %s" % [ok, main.sleep.sleeping], ok and not main.sleep.sleeping)
	else:
		skip("sunqa: %s presses Z at night" % role, "night never came at home")

func _read(name: String) -> Array:
	return Array(FileAccess.get_file_as_string(bus.path_join(name)).split("\n", false))

## Host: the two clocks at the same ticks, and the checkpoint hashes.
func _compare() -> void:
	var a := _read("samples_host")
	var b := _read("samples_sam")
	if a.size() < 2 or b.size() < 2:
		check("sunqa: both clocks were read", "samples from both", "%d and %d" % [a.size(), b.size()], false)
	else:
		var off := posmod(SunQ.offset(int(a[0])) - SunQ.offset(int(b[0])), DefsQ.DAY_TICKS)
		var bad := 0
		for side in [a, b]:
			for i in range(1, side.size()):
				var p: PackedStringArray = String(side[i]).split(" ")
				var base := posmod(int(p[1]) - int(p[2]), DefsQ.DAY_TICKS)
				var want: int = SunQ.offset(int(side[0]))
				if base != want:
					bad += 1
		var gap := posmod((int(String(a[1]).split(" ")[1]) - int(String(a[1]).split(" ")[2])) - (int(String(b[1]).split(" ")[1]) - int(String(b[1]).split(" ")[2])), DefsQ.DAY_TICKS)
		check("sunqa: the two cards differ by exactly the sun's offset", "%d ticks, every sample" % off, "%d ticks, %d of %d samples off" % [gap, bad, a.size() + b.size() - 2], gap == off and bad == 0 and off > 4000)
	var mine := {}
	for l in _read("cps_host"):
		mine[String(l).get_slice(" ", 0)] = l
	var common := 0
	var diff := []
	for l in _read("cps_sam"):
		var u := String(l).get_slice(" ", 0)
		if mine.has(u):
			common += 1
			if mine[u] != l:
				diff.append(l)
	check("sunqa: host and sam checkpoint hashes match", "0 mismatched, 5 or more common", "common %d, mismatched %s" % [common, str(diff.slice(0, 3))], common >= 5 and diff.is_empty())
