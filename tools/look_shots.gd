extends SceneTree
## Lane look-lk8: the look-pass shot set (A/B: tools/cloud_look_shots.sh). Needs a real renderer (cloud: xvfb +
## opengl3). Two modes:
##  shoot: <godot> --path . --rendering-driver opengl3 --resolution 1280x720 --fixed-fps 30 -s tools/look_shots.gd --
##           --view=<v> --out=<dir> [--sizes=1280x720,1920x1080,393x852,320x568] <main args>
##         views (seed 77 always; <main args> = "--no-title --seed=77" for all but title, "--seed=77" for title):
##           town_noon   my colony (game/bench.gd build_colony, 12 colonists) at noon, hero at home, 2x zoom
##           town_night  the same at midnight
##           storm_night town_night in heavy storm rain (is the ground still readable when night and storm stack?)
##           industry    that colony plus game/bench.gd's powered stage 3 block (smelter, generator, mine...), noon, 2x,
##                       camera on the block
##           outpost     that colony plus one finished outpost (trading post look) on the nearest legal site outside
##                       home land, noon, 2x, camera on the outpost (lane look-lk2)
##           civ_noon    lane look-lk4: the nearest other civ's town (revealed, hero at its centre) at noon, 2x zoom
##           civ_night   the same at midnight
##           port_noon   lane look-lk4: that colony plus a finished harbour, dock and airport on the first legal sites
##                       nearest home (their research unlocked, as the outpost view does; no shore in the home square:
##                       on a coastal outpost's land), noon, 2x, camera on the harbour + dock
##           port_night  the same at midnight
##           air_noon    lane look-lk4: the port_noon colony, camera on the airport terminal end (runway south third), noon, 2x
##           air_night   the same at midnight
##           shore_night lane lv-port-2: port_night plus a small town on the harbour's land (each building raised as far
##                       as its lot allows, L2-L7, where the tree has building levels): beach, town and port in one frame
##           Any world view takes "-z<zoom>" (town_night-z0.5, shore_night-z0.25): the same view at that zoom.
##           map         the world map at its opening zoom, centred on home, after a trip to the nearest settlement
##           map_z<n>    the same at n px per tile (map_z1 map_z2 map_z4 map_z8)
##           title       the real title screen of a fresh install (no saved worlds, default home design)
##           town_dawn   lane look-lk6: the port_noon town and camera just after sunrise (day 3%: no night tint left,
##                       the dawn mist at full; game/art/ambient.gd mist_for_time), 2x
##           campfire    lane look-lk6: that colony plus three finished campfires on the first legal tiles near home,
##                       camera on them, early evening (10 s before nightfall: smoke columns + embers), 2x
##           ui_dock     lane look-lk5: the port_noon colony in Build mode, the dock list scrolled to the Dock card, noon
##           ui_army     lane look-lk5: town_noon, a finished Barracks + stock + research, Army screen open
##           ui_sleep_army lane look-lk5: town_night, every colonist inside and the hero by a house (the Sleep (Z)
##                       card's rule), Army screen open
##           ui_board_dock lane look-lk5b: the port_noon ports, the Dock's building panel open (Automation row) and its
##                       Port row's Board window open beside it
##           ui_thought  lane look-lk5b: town_noon, a building panel open and a colonist's thought card shown for a
##                       cursor just left of the panel's title (the card keeps off the panel)
##           ui_command  lane look-lk5b: town_noon in Command mode (the COMMAND card and its title)
##           ui_econ     lane look-lk5: town_noon, a Town Hall built and the charter signed, economy Overview open
##         Saves <out>/<view>_<WxH>.png per size. Line: "LOOKSHOT saved <view> <WxH> <path>", last "LOOKSHOT END <view>
##         shots=<n> errors=<n>".
##  diff:  <godot> --headless --path . -s tools/look_shots.gd -- --diff=<base dir>,<lane dir>,<out dir>
##         per base PNG: <out>/<name>.png = the lane shot greyed and dimmed with every changed pixel magenta.
##         Line: "LOOKSHOT <view> <WxH> changed=<pct>% px=<n> max=<step> over2=<n>" (a pixel counts if any RGB channel differs at all);
##         last "LOOKSHOT DIFF END shots=<n> changed_shots=<n> missing=<n>".
## Determinism pins (so base == base gives 0 changed pixels): --fixed-fps 30 (process delta and shader TIME advance a
## fixed 1/30 s per frame), seed(77) for the global RNG, the sim paused after setup (nothing walks), chunks generated
## on the main thread (async_gen off: the same chunks are on screen at the same frame on every run), a fixed number of
## frames before every shot, and a fresh user data dir per run (cloud script) so no saved prefs or worlds leak in.

const Defs = preload("res://sim/defs.gd")
const Bench = preload("res://game/bench.gd")

const SIZES := "1280x720,1920x1080,393x852,320x568"
const SETTLE := 45               # frames after a resize before the shot (1.5 s at the fixed 30 fps)
const BOOT := 20                 # frames after main is up before the view is set up
const VIEWS := ["town_noon", "town_night", "industry", "map", "title", "outpost", "civ_noon", "civ_night", "port_noon",
	"port_night", "air_noon", "air_night", "town_dawn", "campfire", "ui_dock", "ui_army", "ui_sleep_army", "ui_econ",
	"ui_board_dock", "ui_thought", "ui_command", "shore_night", "town_dusk", "map_sun", "wx_rain", "wx_snow", "wx_fog",
	"map_z1", "map_z2", "map_z4", "map_z8", "storm_night", "lamps_dusk", "lamps_night", "lamps_dusk_wide",
	"map_wx", "map_both", "map_seam"]
## lane sun-l5: town_dusk / map_sun turn the real sun on (sim.sun_on) and put the camera's (map centre's) LOCAL time
## mid-dusk, at the widest world zoom / map zoom, so the screen's two edges (the terminator) differ. wx_* = noon by
## home with today's storm on; a tree with game/weather_view.gd forces that kind on screen (base: rain for all three).
## wave-b: lamps_dusk / lamps_night = the shore_night town, its buildings L1 to L6, under the real sun at the camera's
## local dusk / midnight; lamps_dusk_wide the same dusk at the widest world zoom.
## lane draw-speed: map_wx = the map at noon with live weather and four forced storms round home, map_both = the same at
## dusk with the sun on, map_seam = map_both with the map centred on the world's east-west seam (storms there too).
## Their zoom is the -z<px per tile> part of the name (map_both-z0.5; 2 without one).
const SUN_VIEWS := ["map_both", "map_seam", "town_dusk", "map_sun", "lamps_dusk", "lamps_night", "lamps_dusk_wide"]
const NIGHT_VIEWS := ["town_night", "storm_night", "civ_night", "port_night", "air_night", "ui_sleep_army", "shore_night"]

class Cap extends Logger:
	var mu := Mutex.new()
	var errors := 0
	var first_err := ""
	func _log_message(_msg: String, _error: bool) -> void:
		pass
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			mu.lock()
			errors += 1
			if first_err == "":
				first_err = "%s:%d: %s" % [file, line, why if why != "" else code]
			mu.unlock()

var cap := Cap.new()
var view := ""
var shot := ""                   # the view's name as asked for (with its -z<zoom>): the PNG's name
var zoom := 2.0
var out := "artifacts/look_shots/shots"
var sizes: Array = []
var main

func _initialize() -> void:
	seed(77)
	OS.add_logger(cap)
	var diff := ""
	var sz := SIZES
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--view="):
			shot = a.trim_prefix("--view=")
			view = shot.get_slice("-z", 0)
			if shot.contains("-z"):
				zoom = shot.get_slice("-z", 1).to_float()
		elif a.begins_with("--out="):
			out = a.trim_prefix("--out=")
		elif a.begins_with("--sizes="):
			sz = a.trim_prefix("--sizes=")
		elif a.begins_with("--diff="):
			diff = a.trim_prefix("--diff=")
	for s in sz.split(",", false):
		var p := s.split("x")
		sizes.append(Vector2i(p[0].to_int(), p[1].to_int()))
	if diff != "":
		var d := diff.split(",")
		quit(_diff_all(d[0], d[1], d[2]))
		return
	if not view in VIEWS:
		print("LOOKSHOT bad view '%s' (%s)" % [view, " ".join(VIEWS)])
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _run() -> void:
	await _frames(2)
	if main.chunks != null:
		main.chunks.async_gen = false          # chunks on the main thread: the same frame shows the same ground every run
	await _frames(BOOT)
	if view != "title":
		var s = main.sim
		Bench.build_colony(s, 12, 0)
		s.step()                               # build_colony's staffing and stock land
		var h: Vector2i = s.colony.home
		var at := h + Vector2i(2, 2)
		if view == "industry":
			var b = Bench.new()                # never added to the tree: only its stage 3 block recipe runs
			b.main = main
			b._s3_setup(s)
			s.step()                           # run its queued road + /tp now, so the camera spot below wins
			s.events.clear()                   # and no "Teleported" cheat toast in the shot
			at = b._s3_base + Vector2i(3, 2)       # between smelter (0,0) and generator (4,0): the furnace in frame at every size
			b.free()
		elif view == "outpost":
			at = _outpost_near(s, h)
		elif view in ["civ_noon", "civ_night"]:
			at = _civ_town(s, h)
		elif view in ["port_noon", "port_night"]:
			at = _port_town(s, h)
		elif view in ["air_noon", "air_night"]:
			at = _port_town(s, h, true)
		elif view == "shore_night":
			at = _port_town(s, h)
			_raise_town(s, at)
		elif view.begins_with("lamps_"):
			at = _port_town(s, h)
			_raise_town(s, at, 1)
		elif view == "town_dawn" or view == "ui_dock":
			at = _port_town(s, h)
		elif view == "campfire":
			at = _campfires_near(s, h + Vector2i(2, 2))
		elif view.begins_with("map"):
			var sid := _near_sid(s)
			if sid >= 0:
				var st: Dictionary = s.civs.sets[sid]
				_trip(s, h, Vector2i(int(st.x), int(st.y)))
				_trip(s, Vector2i(int(st.x), int(st.y)), h)
		_hero_to(s, at)
		main.set_hand("")
		s.day_time = Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2 if view in NIGHT_VIEWS else Defs.NIGHT_START / 2
		if view == "town_dawn":
			s.day_time = int(Defs.DAY_TICKS * 0.03)        # 18 s after sunrise: the dark has faded (15 s), mist still full
		elif view == "campfire":
			s.day_time = Defs.NIGHT_START - 300            # 10 s before nightfall
		if view in SUN_VIEWS:
			s.sun_on = true
			var cx: int = 0 if view == "map_seam" else (h.x if view.begins_with("map") else at.x)
			s.day_time = 0
			var want := Defs.NIGHT_START - 450
			if view == "lamps_night":
				want = (Defs.NIGHT_START + Defs.DAY_TICKS) / 2
			s.day_time = posmod(want - s.local_time_at(cx), Defs.DAY_TICKS)
			print("LOOKSHOT sun %s centre_x=%d local_t=%d (dusk ramp %d..%d)" % [view, cx, s.local_time_at(cx),
				Defs.NIGHT_START - 1200, Defs.NIGHT_START + 300])
		elif view.begins_with("wx_") or view == "storm_night":
			s.storm_t = 1000000
			if ResourceLoader.exists("res://game/weather_view.gd"):
				load("res://game/weather_view.gd").set("force", "rain" if view == "storm_night" else view.trim_prefix("wx_"))
		if view in ["map_wx", "map_both", "map_seam"]:
			_map_weather(s, Vector2i(0, h.y) if view == "map_seam" else h)
		s.paused = true                        # nothing moves from here on
		if view == "map_sun":
			main.open_map()
			main.map_view.set_zoom_index(0)    # 0.5 px per tile: the whole dusk band on screen
		elif view == "town_dusk" or view == "lamps_dusk_wide":
			main._set_zoom(0.25)
		elif view == "map":
			main.open_map()
			main.map_view.set_zoom_index(main.map_view.DEFAULT_ZI)
		elif view in ["map_wx", "map_both", "map_seam"]:
			main.open_map()
			main.map_view.set_zoom_index(main.map_view.ZOOMS.find(zoom))
		elif view.begins_with("map_z"):
			main.open_map()
			main.map_view.set_zoom_index(main.map_view.ZOOMS.find(float(view.trim_prefix("map_z"))))
		else:
			main._set_zoom(zoom)
		await _ui_view(s)
		await _frames(2)
		if "levels_view" in main.colony_view:      # every level sprite drawn now, not whenever the worker is done
			main.colony_view.levels_view.flush()
		print("LOOKSHOT setup %s home=%s camera_tile=%s day_time=%d pop=%d buildings=%d" % [view, h, at, s.day_time,
			s.colony.population(), s.colony.buildings.size()])
	var n := 0
	for sz: Vector2i in sizes:
		root.size = sz
		DisplayServer.window_set_size(sz)
		if view.begins_with("map"):
			var h2: Vector2i = main.sim.colony.home
			main.map_view.center_on(0.0 if view == "map_seam" else h2.x + 0.5, h2.y + 0.5)
		await _frames(SETTLE)
		await RenderingServer.frame_post_draw
		var img: Image = root.get_texture().get_image()
		var p := "%s/%s_%dx%d.png" % [out, shot, sz.x, sz.y]
		var err := img.save_png(p)
		print("LOOKSHOT saved %s %dx%d %s img=%dx%d err=%d" % [shot, sz.x, sz.y, p, img.get_width(), img.get_height(), err])
		if err == OK:
			n += 1
	print("LOOKSHOT END %s shots=%d errors=%d%s" % [shot, n, cap.errors, (" first: " + cap.first_err) if cap.first_err != "" else ""])
	quit(0 if n == sizes.size() else 1)

## Live weather on, and rain, snow, fog and a gale round `at`: near enough that some of each shows from 2 px per tile up.
func _map_weather(s, at: Vector2i) -> void:
	var Weather = load("res://sim/weather.gd")
	var WD = load("res://sim/weather_defs.gd")
	s._wx_start(false)
	s.step()
	var d := {WD.RAIN: Vector2i(-220, -120), WD.SNOW: Vector2i(260, -140), WD.FOG: Vector2i(-300, 260), WD.GALE: Vector2i(420, 300)}
	for k: int in d:
		Weather.force(s, k, at.x + d[k].x, at.y + d[k].y, 100000000, 3)
	s.events.clear()

## Lane look-lk5: the UI views open their screen on the paused world (no other view is touched).
func _ui_view(s) -> void:
	match view:
		"ui_dock":
			main.build_mode.enter()
			await _frames(2)
			var dk = main.build_mode.dock
			if dk != null:
				dk.refresh(s)
				dk.show_row("dock")
		"ui_army":
			_qa_world(s, load("res://sim/army/barracks.gd").KIND)
			main.army_screen.open(s)
		"ui_sleep_army":
			for a in s.colony.agents:
				a.inside = true                # the Sleep card's rule: everyone in (the sim is paused: nobody walks out)
			for b in s.colony.buildings:       # ... and the hero by a finished house
				if b.done and s.colony.is_housing_kind(b.kind):
					_hero_to(s, s.colony.center(b))
					break
			main.army_screen.open(s)
			s.paused = false                   # one Sleep-card check as a playing frame runs it (a paused world never
			main.sleep._check_t = 0.0          # offers the card), then the check is held so the paused frames that
			main.sleep._process(0.0)           # follow keep what it decided
			main.sleep._check_t = 1.0e9
			s.paused = true
		"ui_econ":
			_charter_world(s)
			main.open_econ()
		"ui_board_dock":
			var at := _port_town(s, s.colony.home)
			_hero_to(s, at)
			for b in s.colony.buildings:
				if b.done and b.kind == "dock":
					main.select_building(int(b.id))
					break
			await _frames(4)
			var pr = main.hud_colony.find_child("PortRow", true, false)
			if pr != null:
				pr.open_board()
		"ui_thought":
			for b in s.colony.buildings:
				if b.done and s.colony.is_housing_kind(b.kind):
					main.select_building(int(b.id))
					break
			await _frames(4)
			var cv = main.selection.cit_view
			cv.set_process(false)              # no hover logic: the card stays where the shot puts it
			var text := "Adult of Family 3\nPlan: build a woodcutter by the river\nWhy: logs are short and the river is near"
			process_frame.connect(func():      # re-placed each frame: the panel moves with every window size
				var r: Rect2 = main.hud_colony.panel.get_global_rect()
				if main.hud_colony.panel.is_visible_in_tree():
					cv._show_tip(text, Vector2(r.position.x - 6.0, r.position.y + 12.0), "agent:1"))
		"ui_command":
			main.open_command()

# --- diff ----------------------------------------------------------------------------------------------------------

func _diff_all(bdir: String, ldir: String, odir: String) -> int:
	DirAccess.make_dir_recursive_absolute(odir)
	var names: Array = []
	for f in DirAccess.get_files_at(bdir):
		if f.ends_with(".png"):
			names.append(f)
	names.sort()
	var changed := 0
	var missing := 0
	for f: String in names:
		var stem := f.trim_suffix(".png")
		var i := stem.rfind("_")
		var tag := "%s %s" % [stem.substr(0, i), stem.substr(i + 1)]
		var a := Image.load_from_file(bdir.path_join(f))
		var b: Image = Image.load_from_file(ldir.path_join(f)) if FileAccess.file_exists(ldir.path_join(f)) else null
		if a == null or b == null:
			missing += 1
			print("LOOKSHOT %s changed=100.000%% px=-1 (lane shot missing)" % tag)
			continue
		if a.get_size() != b.get_size():
			changed += 1
			print("LOOKSHOT %s changed=100.000%% px=-1 (size base %s lane %s)" % [tag, a.get_size(), b.get_size()])
			continue
		var r := diff_image(a, b)
		var px: int = r.px
		if px > 0:
			changed += 1
		r.img.save_png(odir.path_join(f))
		print("LOOKSHOT %s changed=%.3f%% px=%d max=%d over2=%d" % [tag,
			100.0 * px / float(a.get_width() * a.get_height()), px, r.max, r.over2])
	print("LOOKSHOT DIFF END shots=%d changed_shots=%d missing=%d" % [names.size(), changed, missing])
	return 0

## {px: changed pixel count, max: largest channel step, over2: pixels more than 2 steps off, img: the lane image greyed to 35% with every changed pixel magenta}.
static func diff_image(a: Image, b: Image) -> Dictionary:
	a = a.duplicate()
	b = b.duplicate()
	a.convert(Image.FORMAT_RGB8)
	b.convert(Image.FORMAT_RGB8)
	var da := a.get_data()
	var db := b.get_data()
	var o := PackedByteArray()
	o.resize(db.size())
	var px := 0
	var top := 0                 # the largest step any channel moved (of 255)
	var over2 := 0               # pixels with a channel that moved more than 2 steps
	for i in range(0, db.size(), 3):
		if da[i] != db[i] or da[i + 1] != db[i + 1] or da[i + 2] != db[i + 2]:
			px += 1
			var st := maxi(absi(da[i] - db[i]), maxi(absi(da[i + 1] - db[i + 1]), absi(da[i + 2] - db[i + 2])))
			top = maxi(top, st)
			over2 += int(st > 2)
			o[i] = 255
			o[i + 1] = 0
			o[i + 2] = 255
		else:
			var g := int((int(db[i]) * 77 + int(db[i + 1]) * 150 + int(db[i + 2]) * 29) >> 8) * 35 / 100
			o[i] = g
			o[i + 1] = g
			o[i + 2] = g
	return {"px": px, "max": top, "over2": over2, "img": Image.create_from_data(b.get_width(), b.get_height(), false, Image.FORMAT_RGB8, o)}

# --- camera helpers (as tools/worldview_map_bench.gd / tools/look_bench.gd) ----------------------------------------

static func _near_sid(s) -> int:
	var h: Vector2i = s.colony.home
	var best := -1
	var bd := 1 << 40
	for sid in s.civs.sets:
		var st: Dictionary = s.civs.sets[sid]
		var dx := Defs.wrap_dx(int(st.x), h.x)
		var dy := int(st.y) - h.y
		if dx * dx + dy * dy < bd:
			bd = dx * dx + dy * dy
			best = sid
	return best

## Lane look-lk2: the first legal outpost site just outside home land (Defs.COLONY_RADIUS), tried along 8 compass
## directions ring by ring (fixed order, so every run picks the same tile). Each candidate's disc is marked explored
## first (explore.reveal_disc, the no-vision reveal tests use). Placed and finished like game/bench.gd's blocks.
## Returns the camera tile (the outpost's centre).
func _outpost_near(s, h: Vector2i) -> Vector2i:
	var c = s.colony
	c.tech.unlock("logistics")                 # the outpost's own research only: the era (trading post look) stays
	var me = s.player(int(c.pid))
	var dirs := [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, 1), Vector2i(-1, 1),
		Vector2i(-1, -1), Vector2i(1, -1)]
	var errs := {}
	for r in range(Defs.COLONY_RADIUS + 2, Defs.COLONY_RADIUS + 24, 2):
		for d: Vector2i in dirs:
			var p: Vector2i = h + d * r
			if me != null and me.explore != null:
				me.explore.reveal_disc(s.world, p.x + 1, p.y + 1, 8)
			var e: String = c.placement_error("outpost", p.x, p.y)
			if e != "":
				errs[e] = int(errs.get(e, 0)) + 1
				continue
			var id: int = c.place("outpost", p.x, p.y)
			if id == 0:
				continue
			c.debug_complete(id)
			s.step()
			s.events.clear()
			print("LOOKSHOT outpost at %s (dir %s ring %d)" % [p, d, r])
			return p + Vector2i(1, 1)
	print("LOOKSHOT outpost no site (errors: %s)" % errs)
	return h + Vector2i(2, 2)

## Lane look-lk4: the nearest other civ's town, revealed round its centre; returns the camera tile (that centre).
## Lane look-lk6: three finished campfires on the first legal tiles near `p` (rings outward, every 3rd column and 2nd
## row so they stand apart), placed and finished like game/bench.gd's blocks. Returns the camera tile: just above their
## middle, so the smoke columns rise into frame.
func _campfires_near(s, p: Vector2i) -> Vector2i:
	var c = s.colony
	for i in c.stock.size():
		c.stock[i] += 200
	var got: Array[Vector2i] = []
	for off: Vector2i in c._rings(9):
		if got.size() >= 3:
			break
		if posmod(off.x, 3) != 0 or posmod(off.y, 2) != 0 or absi(off.x) > 3:
			continue
		var x: int = posmod(p.x + off.x, Defs.WORLD_W)
		var y: int = p.y + off.y
		if c.placement_error("campfire", x, y) != "":
			continue
		var id: int = c.place("campfire", x, y)
		if id > 0:
			c.debug_complete(id)
			got.append(Vector2i(x, y))
	s.step()
	s.events.clear()
	print("LOOKSHOT campfires at %s" % [got])
	if got.is_empty():
		return p
	var sum := Vector2i.ZERO
	for g in got:
		sum += g
	return sum / got.size() + Vector2i(0, -1)

func _civ_town(s, h: Vector2i) -> Vector2i:
	var sid := _near_sid(s)
	if sid < 0:
		print("LOOKSHOT civ no settlement")
		return h + Vector2i(2, 2)
	var st: Dictionary = s.civs.sets[sid]
	var p := Vector2i(int(st.x), int(st.y))
	var me = s.player(int(s.colony.pid))
	if me != null and me.explore != null:
		me.explore.reveal_disc(s.world, p.x, p.y, 18)
	_hero_to(s, p)
	s.step()
	s.events.clear()
	print("LOOKSHOT civ %s (set %d) at %s" % [String(st.get("name", "")), sid, p])
	return p

## Lane look-lk4: a harbour, a dock and an airport finished on the first legal sites nearest home (each later one
## nearest the harbour), scanned over the whole home square (Chebyshev COLONY_RADIUS) in a fixed order. When the home
## square has no shore (seed 77's start), the game's own way to a far port: one outpost on the coast nearest home
## (a coastal outpost is legal without a land path), then the ports on its land. Returns the camera tile (harbour +
## dock centre).
## air = camera on the airport terminal + tower (south end of the 3x12 runway) when one stands, else the harbour + dock as port_noon.
func _port_town(s, h: Vector2i, air := false) -> Vector2i:
	var c = s.colony
	for tid in ["logistics", "carts", "boatbuilding", "smelting", "seafaring", "combustion", "machining", "aviation"]:
		c.tech.unlock(tid)
	var me = s.player(int(c.pid))
	var ex = me.explore if me != null else null
	var spots := _ports_near(s, h, Defs.COLONY_RADIUS)
	if not spots.has("harbour") and not spots.has("dock"):
		var op := _coast_outpost(s, h)
		if op.x >= 0:
			var more := _ports_near(s, op, Defs.OUTPOST_R - 2)
			for k in more:
				spots[k] = more[k]
	s.events.clear()
	var a := h + Vector2i(2, 2)
	if air and spots.has("airport"):
		a = spots["airport"] + Vector2i(1, 9)
	elif spots.has("harbour") or spots.has("dock"):
		a = spots["harbour"] + Vector2i(2, 2) if spots.has("harbour") else spots["dock"] + Vector2i(1, 1)
		if spots.has("harbour") and spots.has("dock"):
			a = (a + spots["dock"] + Vector2i(1, 1)) / 2
	else:
		return a
	if ex != null:
		ex.reveal_disc(s.world, a.x, a.y, 40)
	return a

## shore_night: up to 14 finished buildings on the first legal lots round `at`, one tile apart, the i-th raised to
## L`first` + i % 6 where this tree has building levels (sim/levels.gd) and its lot allows.
func _raise_town(s, at: Vector2i, first := 2) -> void:
	var c = s.colony
	var lv = load("res://sim/levels.gd") if ResourceLoader.exists("res://sim/levels.gd") else null
	var cmds = load("res://sim/commands.gd")
	if lv != null:
		c.tech.levels_switch_on()
		c.tech.sandbox = true
	c.tech.unlock_all(true)
	var kinds := ["house", "sawmill", "stone_house", "machine_shop", "storage", "house", "bakery"]
	var got: Array = []
	var used: Array = []
	var n := 0
	for off: Vector2i in load("res://sim/colony.gd")._rings(16):
		if n >= 14:
			break
		var p := at + off
		var box := Rect2i(p, Vector2i(3, 3)).grow(1)
		if used.any(func(u): return u.intersects(box)):
			continue
		var kind: String = kinds[n % kinds.size()]
		if c.placement_error(kind, posmod(p.x, Defs.WORLD_W), p.y) != "":
			continue
		var id: int = c.place(kind, posmod(p.x, Defs.WORLD_W), p.y)
		if id == 0:
			continue
		c.debug_complete(id)
		used.append(Rect2i(p, Vector2i(3, 3)))
		var b = c.building(id)
		while lv != null and lv.lv(b) < first + n % 6 and lv.apply_upgrade(c, cmds.upgrade(s.tick, id, lv.lv(b) + 1)) == "":
			lv.finish_upgrade(c, b)
		if lv != null and lv.lv(b) == 6 and first + n % 6 > 6 and lv.needs_district(String(b.kind), 7):
			c.set_lv(b, 7)                      # picture hook: the level 7 rule (a tower district) is not what this shows
		got.append("%s L%d" % [kind, lv.lv(b) if lv != null else 0])
		n += 1
	s.events.clear()
	print("LOOKSHOT shore town: %d placed: %s" % [n, ", ".join(got)])

## Places a finished harbour, dock and airport on the first legal sites nearest c (offsets up to r, Chebyshev, nearest
## first, then by y, x); the dock and airport search from the harbour once it stands. Returns {kind: top-left}.
func _ports_near(s, c0: Vector2i, r: int) -> Dictionary:
	var c = s.colony
	var offs: Array = []
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			offs.append(Vector2i(dx, dy))
	offs.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := a.x * a.x + a.y * a.y
		var db := b.x * b.x + b.y * b.y
		return da < db if da != db else (a.y < b.y if a.y != b.y else a.x < b.x))
	var spots := {}
	var near := c0
	for kind in ["harbour", "dock", "airport"]:
		var errs := {}
		for o: Vector2i in offs:
			var p: Vector2i = near + o
			var e: String = c.placement_error(kind, p.x, p.y)
			if e != "":
				errs[e] = int(errs.get(e, 0)) + 1
				continue
			var id: int = c.place(kind, p.x, p.y)
			if id == 0:
				continue
			c.debug_complete(id)
			s.step()
			spots[kind] = p
			print("LOOKSHOT port %s at %s" % [kind, p])
			break
		if not spots.has(kind):
			print("LOOKSHOT port %s no site near %s (errors: %s)" % [kind, c0, errs])
		elif kind == "harbour":
			near = spots[kind]
	return spots

## One finished outpost on the coast nearest home (outside the home square): the first water tile found ring by ring
## (Chebyshev, fixed order), then the first legal outpost site round it. Returns the outpost centre, or (-1, -1).
func _coast_outpost(s, h: Vector2i) -> Vector2i:
	var c = s.colony
	var me = s.player(int(c.pid))
	var ex = me.explore if me != null else null
	var errs := {}
	var tried := 0
	for r in range(Defs.COLONY_RADIUS + 1, Defs.COLONY_RADIUS + 160):
		for i in 8 * r:
			var q := i % (2 * r)
			var o: Vector2i
			match i / (2 * r):
				0: o = Vector2i(-r + q, -r)
				1: o = Vector2i(r, -r + q)
				2: o = Vector2i(r - q, r)
				_: o = Vector2i(-r, r - q)
			var w: Vector2i = h + o
			if w.y < 2 or w.y > Defs.WORLD_H - 3 or s.world.tile(w.x, w.y) != Defs.Terrain.WATER:
				continue
			if ex != null:
				ex.reveal_disc(s.world, w.x, w.y, 12)
			for d in [Vector2i(-2, -2), Vector2i(0, -2), Vector2i(-2, 0), Vector2i(1, -2), Vector2i(-2, 1), Vector2i(1, 0),
					Vector2i(0, 1), Vector2i(1, 1), Vector2i(-3, -1), Vector2i(2, -1), Vector2i(-1, -3), Vector2i(-1, 2)]:
				var p: Vector2i = w + d
				var e: String = c.placement_error("outpost", p.x, p.y)
				if e != "":
					errs[e] = int(errs.get(e, 0)) + 1
					continue
				var id: int = c.place("outpost", p.x, p.y)
				if id == 0:
					continue
				c.debug_complete(id)
				s.step()
				print("LOOKSHOT port outpost at %s (water %s, ring %d)" % [p, w, r])
				return p + Vector2i(1, 1)
			tried += 1
			if tried >= 400:
				print("LOOKSHOT port outpost no site (errors: %s)" % errs)
				return Vector2i(-1, -1)
	print("LOOKSHOT port outpost no site (errors: %s)" % errs)
	return Vector2i(-1, -1)

func _trip(s, a: Vector2i, b: Vector2i) -> void:
	var dx := Defs.wrap_dx(b.x, a.x)
	var dy := b.y - a.y
	var n := maxi(1, int(ceil(sqrt(float(dx * dx + dy * dy)) / 24.0)))
	for i in range(1, n + 1):
		_hero_to(s, Vector2i(a.x + dx * i / n, a.y + dy * i / n))
		s.step()
		if main.minimap != null:
			main.minimap._process(0.0)

## ui_army / ui_econ: stock and research, then a finished building of `kind` by home (QA only, like
## tools/qa/army_screen_shots.gd's world). Returns its id (0 = no spot).
func _qa_world(s, kind: String) -> int:
	var c = s.colony
	for i in Defs.RES_COUNT:
		c.stock[i] = maxi(int(c.stock[i]), 500)
	if c.tech != null:
		c.tech.unlock_all(true)
	var sz: Vector2i = Defs.bdef(kind).size
	for off: Vector2i in load("res://sim/colony.gd")._rings(20):
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) != "":
			continue
		var ok := true
		for oy in range(-1, sz.y + 1):
			for ox in range(-1, sz.x + 1):
				if not c.world.passable(x + ox, y + oy):
					ok = false
		if not ok:
			continue
		var bid: int = c.place(kind, posmod(x, Defs.WORLD_W), y)
		if bid > 0:
			c.complete(c.building(bid))
		return maxi(bid, 0)
	return 0

## ui_econ: a finished Town Hall, the charter signed through its panel's own buttons, a few steps.
func _charter_world(s) -> void:
	var hid := _qa_world(s, "town_hall")
	if hid <= 0:
		return
	main.select_building(hid)
	main.hud_colony.charter.press_sign()
	main.hud_colony.charter.press_confirm()
	for i in 3:
		s.step()
	main.deselect()

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
