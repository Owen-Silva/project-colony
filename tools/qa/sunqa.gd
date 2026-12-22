extends "res://tools/qa/sun_hud_shots.gd"
## Lane sun-l7, the sunqa gate's single-player half (cloud: tools/qa/cloud_sunqa.sh): sun and weather on from the world's
## first tick, everything reached with real mouse and key events, and every text on screen held against the sim.
##   1 night comes, the real Sleep button is clicked, the clock wakes at local dawn   3 natural rain walks home: chip,
##   rain on screen, slow, map   3b the chip's hover text and the overview   5 dusk and dawn differ across the screen
## (2, two clients, is tools/qa/sunqa_mp.gd; 4, the old save, is tools/qa/sunqa_old.gd.)
## "SUNQA ROW OK|FAIL ..." per check, "SUNQA SUMMARY res=.. ok=N fail=N errors=N".

const Sim = preload("res://sim/sim.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const MapSun = preload("res://game/map_sun.gd")

var oks := 0
var _seen := ""          # the clock text of the last frame it changed in
var _seen_tick := 0
var _bad_text := 0
var _n_text := 0

func _initialize() -> void:
	Sim.sun_new_worlds = true
	Sim.weather_new_worlds = true
	super()

func _row(ok: bool, what: String) -> void:
	if ok:
		oks += 1
	else:
		fails += 1
	print("SUNQA ROW %s %s" % ["OK" if ok else "FAIL", what])

func _shot(name: String) -> void:
	await process_frame
	await process_frame
	var p := out.path_join("sunqa_%s_%s.png" % [name, tag])
	root.get_texture().get_image().save_png(p)
	print("SUNQA SHOT %s clock='%s' chip='%s'" % [p, hud.clock_label.text, hud.weather_chip.label.text if hud.weather_chip.visible else ""])

func _click(c: Control) -> void:
	var at := c.get_global_rect().get_center()
	await _hover(at)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = at
		e.global_position = at
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		e.pressed = down
		root.push_input(e, true)
		await process_frame

## What the clock card must read at planet time `t` of planet day `day`, from the sim's own sun maths.
func _want(day: int, t: int) -> String:
	var s = main.sim
	var x: int = s.hero_tile().x
	var lt := Sun.local_time(t, x)
	var part := "Night" if lt >= Defs.NIGHT_START else ("Dusk" if lt >= Defs.NIGHT_START - Defs.DUSK_CALL else ("Dawn" if lt < Defs.DUSK_CALL else "Day"))
	return "Day %d  %s   %s   %s" % [Sun.local_day(day, t, x), DC.clock_text(lt), part, Defs.DIFFICULTY_NAMES[s.difficulty]]

func _clock_ok(what: String) -> void:
	var s = main.sim
	var w := _want(s.day, s.day_time)
	_row(hud.clock_label.text == w, "%s: clock '%s', sim '%s'" % [what, hud.clock_label.text, w])

## One frame of watching the running clock: a text that changed must be the sim's at a tick since the last frame.
func _watch() -> bool:
	var s = main.sim
	var now: String = hud.clock_label.text
	var changed := now != _seen
	if changed:
		_n_text += 1
		var hit := false
		for k in maxi(1, s.tick - _seen_tick + 1):
			if s.day_time - k >= 0 and _want(s.day, s.day_time - k) == now:
				hit = true
				break
		if not hit:
			_bad_text += 1
			if _bad_text <= 5:
				print("SUNQA NOTE clock '%s' but the sim says '%s' (tick %d, last frame %d)" % [now, _want(s.day, s.day_time), s.tick, _seen_tick])
		_seen = now
	_seen_tick = s.tick
	await process_frame
	return changed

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

## Everyone in a bed, as they are a few seconds into any night.
func _beds() -> void:
	var c = main.sim.colony
	var free := {}
	for b in c.buildings:
		if b.done and c.is_housing_kind(b.kind):
			free[b.id] = int(c.def(b.kind).get("beds", 0))
	for a in c.agents:
		if a.sh != 0 and int(free.get(a.sh, 0)) > 0:
			free[a.sh] -= 1
		else:
			a.sh = 0
	for a in c.agents:
		for id in free:
			if a.sh == 0 and int(free[id]) > 0:
				a.sh = id
				free[id] -= 1
		a.inside = a.sh != 0

func _until(cond: Callable, sec: float) -> bool:
	var t1 := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < t1:
		if cond.call():
			return true
		await process_frame
	return cond.call()

func _run() -> void:
	await _wait(5.0)
	hud = main.hud_survival
	hud.close_help()
	var s = main.sim
	_row(s.sun_on and s.weather_on, "a new world with both flags: sun %s weather %s" % [s.sun_on, s.weather_on])
	s.hero_guard = 1 << 30
	await _sleep_check()
	await _rain_check()
	await _menus_check()
	await _edges_check()
	print("SUNQA SUMMARY res=%s ok=%d fail=%d errors=%d" % [tag, oks, fails, _errs.count])
	quit()

# --- 1: night, the Sleep button, dawn ----------------------------------------------------------------------------------

func _sleep_check() -> void:
	var s = main.sim
	_sky(Weather.CLEAR, 0)
	_shelters()
	_hour(Defs.NIGHT_START - Defs.DUSK_CALL - 90)
	s.paused = false
	_seen = hud.clock_label.text
	_seen_tick = s.tick
	await _wait(0.6)
	_seen = hud.clock_label.text
	_seen_tick = s.tick
	var x: int = s.hero_tile().x
	var due := {"Dusk": s.tick + Defs.NIGHT_START - Defs.DUSK_CALL - s.local_time_at(x), "Night": s.tick + Defs.NIGHT_START - s.local_time_at(x)}
	var got := {}
	var t1 := Time.get_ticks_msec() + 90000
	while got.size() < 2 and Time.get_ticks_msec() < t1:
		await _watch()
		for w in due:
			if not got.has(w) and hud.clock_label.text.contains("   %s   " % w):
				got[w] = s.tick
	for w in due:
		var late: int = int(got.get(w, 1 << 30)) - int(due[w])
		_row(late >= 0 and late <= 15 * maxi(1, s.speed), "the card says %s %d ticks after the sim's tick %d (it redraws every 0.25 s)" % [w, late, due[w]])
	_row(_bad_text == 0 and _n_text > 5, "running clock: %d texts, %d not the sim's" % [_n_text, _bad_text])
	var own: bool = await _until(func(): return main.sleep.offer_visible, 20.0)
	if not own:
		var out_n := 0
		for a in s.colony.agents:
			out_n += 0 if a.inside else 1
		print("SUNQA NOTE no offer after 20 s of night (%d outside, near a shelter %s): everyone put to bed" % [out_n, s.hero_near_shelter()])
		_shelters()
		_beds()
		await _until(func(): return main.sleep.offer_visible, 5.0)
	var b: Button = main.sleep._sleep_btn
	_row(b.is_visible_in_tree() and b.text == "Sleep (Z)", "at night the Sleep button is offered: '%s' at %s" % [b.text, b.get_global_rect()])
	await _shot("1_night_offer")
	var day0 := Sun.local_day(s.day, s.day_time, x)
	var tick0: int = s.tick
	var ms0 := Time.get_ticks_msec()
	await _click(b)
	_row(main.sleep.sleeping, "a click on the button starts sleep")
	if not main.sleep.sleeping:
		return
	await _wait(0.8)
	if main.sleep.sleeping:
		await _shot("1_asleep")
	await _until(func(): return not main.sleep.sleeping, 240.0)
	s.paused = true
	var lt: int = s.local_time_at(x)
	print("SUNQA NOTE slept %d ticks in %d ms" % [s.tick - tick0, Time.get_ticks_msec() - ms0])
	_row(main.sleep.woke_reason == "Good morning." and lt < Defs.DUSK_CALL and Sun.local_day(s.day, s.day_time, x) == day0 + 1,
		"woke '%s' at local tick %d of day %d (slept on day %d)" % [main.sleep.woke_reason, lt, Sun.local_day(s.day, s.day_time, x), day0])
	await _wait(0.7)
	_clock_ok("awake at dawn")
	_row(hud.clock_label.text.contains("   Dawn   "), "the card says Dawn")
	await _shot("1_dawn")
	# the Z key does the same; another key gets you up
	_hour(Defs.NIGHT_START + 60)
	_beds()
	s.paused = false
	await _until(func(): return main.sleep.offer_visible, 5.0)
	await _key(KEY_Z)
	var z: bool = main.sleep.sleeping
	await _wait(0.3)
	await _key(KEY_C)
	_row(z and not main.sleep.sleeping, "Z sleeps (%s), a key gets you up: '%s'" % [z, main.sleep.woke_reason])
	s.paused = true

# --- 3: natural rain on its way home ----------------------------------------------------------------------------------

func _rain_check() -> void:
	var s = main.sim
	var c = s.colony
	var h: Vector2i = c.home
	var me: Vector2i = s.hero_tile()
	_row(me.x >> WD.TAB_CELL_SHIFT == h.x >> WD.TAB_CELL_SHIFT and me.y >> WD.TAB_CELL_SHIFT == h.y >> WD.TAB_CELL_SHIFT, "hero %s and home %s share a weather cell" % [me, h])
	var wv = main.night.weather
	s.wx_force = PackedInt32Array()
	s.paused = true
	var t0: int = s.tick - posmod(s.tick, WD.REFRESH)
	var inc := Vector4i(-1, 0, 0, 0)
	for i in range(1, 40000):
		s.tick = t0 + i * WD.REFRESH * 5
		Weather.refresh(s)
		inc = Weather.incoming(s, h.x, h.y)
		if inc.x > 600 and inc.x < 1500 and inc.y == Weather.RAIN and Weather.cell_at(s, h.x, h.y) & 7 == Weather.CLEAR:
			break
	var ok := inc.x > 600 and inc.x < 1500 and inc.y == Weather.RAIN
	_row(ok, "natural rain on its way home (nothing forced): eta %d ticks, level %d" % [inc.x, inc.z])
	if not ok:
		return
	_hour(4000)
	await _wait(6.0)
	_row(int(c.move_pct) == 100 and wv.rain < 0.02, "before it: move %d%%, rain on screen %.2f" % [c.move_pct, wv.rain])
	_chip_eta("coming")
	await _map("3_coming_map", h)
	# the sim itself, tick by tick, to the moment the eta named
	s.paused = false
	while Weather.eta(s, h.x, h.y) > 90:
		for i in 45:
			s.step()
		await process_frame
	s.paused = true
	await _wait(0.6)
	_chip_eta("nearly here")
	var due: int = s.tick + Weather.eta(s, h.x, h.y)
	var at := -1
	s.paused = false
	for i in 200:
		s.step()
		if int(c.move_pct) < 100:
			at = s.tick
			break
	s.paused = true
	var b: int = Weather.cell_at(s, h.x, h.y)
	_row(at >= due and at <= due + 1 and int(c.move_pct) == Weather.move_pct_b(b), "the slow starts at tick %d (eta said %d): move %d%%, the cell's %d%%" % [at, due, c.move_pct, Weather.move_pct_b(b)])
	await _wait(6.0)
	_row(wv.kind == Weather.RAIN and wv.rain > 0.1, "rain faded in on screen: %.2f" % wv.rain)
	var chip: Label = hud.weather_chip.label
	_row(hud.weather_chip.is_visible_in_tree() and (chip.text.begins_with("Rain, ") or chip.text.begins_with("Storm, ")) and chip.text.begins_with("Storm") == Weather.stormy(b),
		"the chip says it is here: '%s'" % chip.text)
	await _shot("3_rain_here")
	await _map("3_here_map", h)

## "Rain in 34 s, from the west": the seconds and the side are read back from the text and held against the sim.
func _chip_eta(what: String) -> void:
	var s = main.sim
	var h: Vector2i = s.hero_tile()
	var inc := Weather.incoming(s, h.x, h.y)
	var txt: String = hud.weather_chip.label.text
	var sec := txt.get_slice(" in ", 1).get_slice(" s,", 0).to_int()
	var from: String = Weather.DIR_NAMES[(inc.w + 4) & 7]
	_row(hud.weather_chip.is_visible_in_tree() and inc.x == Weather.eta(s, h.x, h.y) and sec == ceili(inc.x / float(Defs.TICK_RATE * maxi(1, s.speed))) and txt.ends_with(" " + from),
		"chip %s '%s' = the sim's eta %d ticks, from the %s" % [what, txt, inc.x, from])

## M opens the map: its weather picture is the sim's table cell for cell, home's cell included; M closes it.
func _map(name: String, h: Vector2i) -> void:
	var s = main.sim
	await _key(KEY_M)
	await _wait(1.0)
	_row(main.map_view.visible, "M opens the map")
	main.map_view.set_zoom_index(0)
	main.map_view.center_on(h.x + 0.5, h.y + 0.5)
	await _wait(1.0)
	var img: Image = main.map_view._sun._wx_img
	var tab: PackedByteArray = Weather.table(s)
	var bad := 0
	var wet := 0
	if img != null:
		for i in tab.size():
			var g := img.get_pixel(i % MapSun.WX_W, i / MapSun.WX_W)
			var w := MapSun.wx_color(tab[i])
			wet += 1 if g.a > 0.0 else 0
			if absf(g.r - w.r) + absf(g.g - w.g) + absf(g.b - w.b) + absf(g.a - w.a) > 0.02:
				bad += 1
	_row(img != null and tab.size() == MapSun.WX_W * MapSun.WX_H and bad == 0 and wet > 0, "map weather: %d of %d cells drawn, %d not the sim's" % [wet, tab.size(), bad])
	if img != null:
		var cell := Vector2i(h.x >> WD.TAB_CELL_SHIFT, h.y >> WD.TAB_CELL_SHIFT)
		var b: int = Weather.cell_at(s, h.x, h.y)
		_row((img.get_pixelv(cell).a > 0.0) == (b & 7 != 0), "home's map cell %s: alpha %.2f, the sim says %s" % [cell, img.get_pixelv(cell).a, WD.KIND_NAMES[b & 7]])
	await _shot(name)
	await _key(KEY_M)
	await _wait(0.6)
	if main.map_view.visible:
		main.close_map()
		_row(false, "M closes the map")

# --- 3b: the hover text and the overview ------------------------------------------------------------------------------

func _menus_check() -> void:
	var s = main.sim
	var c = s.colony
	var h: Vector2i = s.hero_tile()
	var b: int = Weather.cell_at(s, h.x, h.y)
	await _hover(hud.weather_chip.get_global_rect().get_center())
	await _wait(1.0)
	var tip: String = hud.weather_chip.tooltip_text
	_row(root.gui_get_hovered_control() == hud.weather_chip, "the mouse is on the chip")
	_row(tip.to_lower().contains(String(WD.KIND_NAMES[b & 7]).to_lower()) and tip.contains(String(WD.SEASON_NAMES[Weather.season(s, h.y)])) and
		tip.contains("On %s" % Defs.DIFFICULTY_NAMES[c.difficulty]), "hover text: %s" % tip.replace("\n", " | "))
	if int(c.move_pct) < 100:
		_row(tip.contains("%d%%" % (100 - int(c.move_pct))) or tip.contains("%d%%" % int(c.move_pct)), "the hover text gives the sim's slow (move %d%%)" % c.move_pct)
	await _shot("3_tooltip")
	await _hover(Vector2(root.size) * 0.5)
	c.drought_days = WD.DROUGHT_ONSET_DAYS + 1
	await _key(KEY_4)
	await _wait(1.0)
	var lab: Label = main.overview.values["Drought"]
	_row(main.overview.is_open() and lab.is_visible_in_tree() and lab.text.contains(str(int(c.drought_days))) and lab.text.contains("%d%%" % Weather.crop_pct(c)),
		"4 opens the overview: drought '%s', the sim day %d, crops %d%%" % [lab.text, c.drought_days, Weather.crop_pct(c)])
	await _shot("3_overview")
	await _key(KEY_4)
	c.drought_days = 0

# --- 5: dusk and dawn across the screen --------------------------------------------------------------------------------

## Mean brightness of a strip at the left and the right edge (the middle of the height: no HUD cards there).
## The world alone: every panel layer is hidden for the picture (a panel at the left edge does not darken at night).
func _strips() -> Vector2:
	var off: Array = []
	for l in root.find_children("*", "CanvasLayer", true, false):
		var f: String = l.get_script().resource_path if l.get_script() != null else ""
		if l.visible and not f.ends_with("night_overlay.gd") and not f.ends_with("grade.gd"):
			l.visible = false
			off.append(l)
	await process_frame
	await process_frame
	var im := root.get_texture().get_image()
	if not _strip_saved:
		_strip_saved = true
		im.save_png(out.path_join("sunqa_5_no_panels_%s.png" % tag))
	for l in off:
		l.visible = true
	var w := im.get_width()
	var ht := im.get_height()
	var r := Vector2.ZERO
	for side in 2:
		var sum := 0.0
		var n := 0
		for x in range(0, w / 12, 3):
			for y in range(ht * 3 / 10, ht * 6 / 10, 3):
				var p := im.get_pixel(x if side == 0 else w - 1 - x, y)
				sum += p.r + p.g + p.b
				n += 1
		r[side] = sum / (3.0 * n)
	return r

var _strip_saved := false

func _edges_check() -> void:
	var s = main.sim
	s.paused = true
	_sky(Weather.CLEAR, 0)
	Weather.refresh(s)
	for i in 8:
		main.step_zoom(false)
		if main.map_view.visible:
			main.close_map()
			break
	await _wait(6.0)      # the last rain fades out, the zoom settles
	_hour(6000)
	await _wait(1.0)
	var day: Vector2 = await _strips()
	var vh := main.get_viewport().get_visible_rect().size as Vector2
	var xl: int = main.screen_to_tile(Vector2(0.0, vh.y * 0.5)).x
	var xr: int = main.screen_to_tile(Vector2(vh.x, vh.y * 0.5)).x
	print("SUNQA NOTE the screen shows columns %d to %d: %d ticks of sun apart" % [xl, xr, posmod(Sun.offset(xr) - Sun.offset(xl), Defs.DAY_TICKS)])
	for e in [["dusk", Defs.NIGHT_START, -1.0], ["dawn", 0, 1.0]]:
		var best := 0.0
		var at := 0
		for d in range(-600, 601, 150):
			_hour(int(e[1]) + d)
			await _wait(0.4)
			var g: Vector2 = (await _strips()) / day
			var diff: float = (g.y - g.x) * float(e[2])     # east (right) is later: darker at dusk, lighter at dawn
			print("SUNQA EDGE %s %+d left %.4f right %.4f of daylight" % [e[0], d, g.x, g.y])
			if diff > best:
				best = diff
				at = d
		_row(best > 0.02, "%s: the right edge is %s than the left by %.4f of daylight, most at %+d ticks" % [e[0], "darker" if e[0] == "dusk" else "lighter", best, at])
		_hour(int(e[1]) + at)
		await _wait(0.5)
		_clock_ok(String(e[0]))
		await _shot("5_%s_edges" % e[0])
