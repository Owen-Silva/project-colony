extends Node
## Stage 1B: the run is at NIGHT (starts at dusk) on Hard with 3 shelters + 3 campfires lit,
## grazer herds, natural night stalkers, a storm from 35% to ~68%, and the map view open from
## 55% to 70% (panning, zooming). --shot saves night/storm/creature/map/title screenshots.
## --bench[=seconds]: a scripted colony on the east-west seam (storage, woodcutter, quarry,
## forager, sawmill, all staffed, 12 colonists) running at 3x. The hero watches it for the
## first half, then walks the old streaming route (east, zoomed out) while the colony keeps
## running. Prints one BENCH line (FPS, 1%-low, worst frame, worst/avg sim tick, production)
## and quits. --shot also saves a screenshot of the colony and one zoomed out (causes a hitch:
## don't use --shot for the numbers). Setup goes through commands like a player; only the
## construction is finished instantly (debug_complete) so the chain runs from the start.
## --bench-s3: the same run plus a powered stage 3 block next to the colony (smelter, coal generator,
## machine shop, 2 wind turbines, 4 power poles, a mine on the nearest deposit, a road), staffed by 6 extra
## colonists with inputs seeded and the generator fuelled; the hero is parked on it for the whole run at a
## fixed 2x (no walk, no map phase). Runs at NOON, not dusk (at night every colonist shelters, so nothing in
## the block would work); the storm still comes. Prints a BENCH s3 line; --shot adds bench_s3.png early.
## --bench-off=industry: colony_view's industry view stopped (reset, hidden, detached) and the chunk ground
## layers (deposit decals + roads) hidden, kept hidden as chunks stream in.
## Sun and weather (lane sun-l7; every flag also works with the sun and the weather off, so one tree benches both sides):
##   --bench-sun             the real sun on from the first tick (the home's LOCAL clock starts at the bench's hour)
##   --bench-wx              live weather on from the first tick (natural systems)
##   --bench-local=HOUR      day | dusk | midnight at the home (default: the run's own hour, dusk)
##   --bench-sky=SKY         clear | rain | snow | fog | fogsnow over the home for the whole run instead of the storm at
##                           35% (weather off: every sky but clear is today's storm)
##   --bench-mapopen         the map view open for the whole measured run (panning), the hero parked
##   --bench-stay            the hero parked at home, no map phase
## They add one line, "BENCH scen: ...": the flags, the median and mean frame ms, and the tick ms.
## Multiplayer (--mp-players=N, --me=K; lane mp-view-d): the scripted colony is MY colony (main.me), every other
## player's colony gets the same scripted build (so the view draws N full colonies), and the stalker / result line
## read my hero and colony. Setup commands for player K carry "by" = K (cheats: the "pid" arg), exactly as a
## lockstep bundle would. N=1: every line below runs exactly as before (pid 0, no "by").

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const ChunkR = preload("res://game/chunk_renderer.gd")
const MeView = preload("res://game/me_view.gd")
const Levels = preload("res://sim/levels.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")
const Sun = preload("res://sim/sun.gd")
const LevelsAtlas = preload("res://game/art/levels_atlas.gd")
const T = Defs.Terrain

var main
var me := 0                      # my pid (main.me; main._push_me sets it too). 0 in single player.
var seconds := 40.0
var shot := false
var _proc_ms := 0.0
var _draws := 0.0
var _rcpu := 0.0                # ms: render CPU (viewport + frame setup), summed
var _rgpu := 0.0                # ms: render GPU, summed
var _canvas := 0.0
var off := PackedStringArray()   # --bench-off=night,chunks,ysort,...: hide these main members (find the frame cost)
var ab := ""                     # --bench-ab=<node>: hide it every other second; prints avg frame ms shown vs hidden
var _ab_ms := [0.0, 0.0]
var _ab_n := [0, 0]
var _ab_gpu := [0.0, 0.0]
var fixed_zoom := 0.0          # --bench-zoom=Z: whole run at one zoom, no map phase (per-zoom FPS)
var _t := 0.0
var _deltas := PackedFloat32Array()
var _start_laps := 0
var _crossed := false
var _ids := {}
var hudcheck := ""               # --bench-hudcheck=DIR: compare the cached colony HUD with live drawing (pixels + PNGs)
var _hc_step := 0
var _hc_wait := 0
var _hc_img: Image
var badgecheck := ""             # --bench-badge=DIR: top-right badge vs minimap / resource bar / panel at 720, 768, 1080
var _bc_step := 0
const BADGE_SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080)]
var terraincheck := ""           # --bench-terraincheck=DIR: art-resolution terrain buffer vs direct drawing
var _tc_step := 0
var _tc_img: Image
var s3 := false                  # --bench-s3 (read here: main does not pass it)
var _s3 := {}                    # stage 3 block: kind -> [building ids]
var _s3_base := Vector2i.ZERO
var _s3_work := {}               # kind -> [samples working, samples] (measured part of the run)
var _s3_n := 0
var _ind_off := false            # --bench-off=industry
var _ind                         # colony_view.industry while it is off (detached)
var downtown := 0                # --bench-downtown[=N] (v0.2.4 LV-E): N finished towers at L5-L7 (bare = 200)
var dt_day := false              # --bench-downtown-day: the run at noon (else dusk: the whole run is night)
var dt_flat := false             # --bench-downtown-flat: the same lots, each left at its kind's own level (A/B)
var dt_mid := false              # --bench-downtown-midnight: the run at midnight, every light on (dusk only starts them)
var dt_lo := 5                   # --bench-levels=lo-hi (towers-t3): the downtown's levels (default 5-7); under L6 their cards stay unresearched
var dt_hi := 7
var _dt: Array = []              # downtown building ids
var _dt_center := Vector2i.ZERO
var _sprites = null              # --bench-sprites: game/sprite_probe.gd
var _dt_warm := false
var _dt_holes := false
var sun := false                 # --bench-sun
var wx := false                  # --bench-wx
var sky := ""                    # --bench-sky
var local_hour := ""             # --bench-local
var map_open := false            # --bench-mapopen
var stay := false                # --bench-stay
var _gnd_sig := -1
var _gnd_n := 0

func _tc_hide(a: float) -> void:
	for c in main.world_root.get_children():
		if c is CanvasItem and c != main.chunks and c.name != "TerrainView":
			c.modulate.a = a
# Spike hunt: one record per measured frame (the delta that ended it + main._process parts of the frame before).
var _rec: Array = []
# Frame phases: an early and a late process node bracket every _process call of the frame; the gap from
# the late stamp to the next early stamp = redraw flush (_draw callbacks) + physics + render + swap.
class Stamp extends Node:
	var t := 0
	var t_flush := 0                     # late stamp only: end of the deferred-call flush (redraws) after it
	var flush := false
	func _process(_d: float) -> void:
		t = Time.get_ticks_usec()
		if flush:
			_after_flush.call_deferred()
	func t_flush_start() -> int:
		return t
	func _after_flush() -> void:
		t_flush = Time.get_ticks_usec()
var _early: Stamp
var _late: Stamp
var _last_late := 0
var _ph_proc := 0.0
var _ph_post := 0.0
var _ph_n := 0
var _ph_flush := 0.0
var draws_probe := false         # --bench-draws: which CanvasItems redraw each frame and roughly how long (gap since the previous draw signal)
var _dp_hooked := false
var _dp_last := 0
var _dp_cost := {}               # path -> [usec, count]
var _prev_prof := {}
var _prev_built := 0
var _prev_obj := 0
var _prev_static := 0.0

const WARMUP := 2.0
const COLONISTS := 12

## (fraction of the run, move dir, zoom)
const ROUTE := [
	[0.00, Vector2i(0, 0), 3],
	[0.25, Vector2i(0, 0), 2],      # colony in view, zoomed out a step
	[0.70, Vector2i(1, 0), 2],      # (after the map view) walk east at 3x, colony keeps running
	[0.80, Vector2i(1, -1), 1],     # zoomed all the way out: most chunks on screen
	[0.90, Vector2i(-1, 1), 1],
	[1.00, Vector2i(0, 0), 1],
]
const MAP_FROM := 0.55
const MAP_TO := 0.70
const STORM_AT := 0.35
const SHOTS := [[0.30, "bench_night"], [0.45, "bench_storm"], [0.53, "bench_creature"], [0.66, "bench_map"], [0.985, "bench_title"]]
var _shots_done := {}
var _storm_done := false
var _stalker_done := false
var _max_creatures := 0
var _max_stalkers := 0
var _max_lights := 0
var _map_frames := 0
var _storm_frames := 0

func _ready() -> void:
	_start_laps = main.laps
	for a in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if a == "--bench-s3":
			s3 = true
		if a.begins_with("--bench-farperiod="):     # lane v021-farzoom: fixed water refresh period (frames)
			main.chunks.far_period_fixed = int(a.trim_prefix("--bench-farperiod="))
		if a.begins_with("--bench-fartile="):
			main.chunks.far_tile = int(a.trim_prefix("--bench-fartile="))
		if a.begins_with("--bench-farshots=") and ResourceLoader.exists("res://tools/farzoom_shots.gd"):   # lane v021-farzoom
			var fs = load("res://tools/farzoom_shots.gd").new()
			fs.main = main
			fs.out_dir = a.trim_prefix("--bench-farshots=")
			main.add_child(fs)
			set_process(false)                     # the shot tool drives the run and quits
			return
	var dt := _flag("bench-downtown")
	if dt != "":
		downtown = 200 if dt == "1" else maxi(0, dt.to_int())
		dt_day = _flag("bench-downtown-day") != ""
		dt_flat = _flag("bench-downtown-flat") != ""
		dt_mid = _flag("bench-downtown-midnight") != ""
		var lr := _flag("bench-levels").split("-", false)
		if lr.size() == 2:
			dt_lo = clampi(lr[0].to_int(), 1, 7)
			dt_hi = clampi(lr[1].to_int(), dt_lo, 7)
	if (s3 or downtown > 0) and fixed_zoom <= 0.0:
		fixed_zoom = 2.0
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	_early = Stamp.new()
	_early.process_priority = -1000000
	_late = Stamp.new()
	_late.process_priority = 1000000
	_late.flush = true
	main.add_child(_early)
	main.add_child(_late)
	for n in off:
		var node = main.get(n)
		if n == "hud_hidden":
			main.hud_hidden = true
		if n.ends_with(".root") and main.get(n.trim_suffix(".root")) != null:
			main.get(n.trim_suffix(".root")).root.visible = false
		if n.contains(":"):
			var parts := n.split(":")
			main.get(parts[0]).get(parts[1]).visible = false
		if n == "async_gen":
			main.chunks.async_gen = false
		if n == "terrainbuf":
			main.chunks.offscreen_on = false
			main.chunks._set_offscreen(false)
		if n == "hudcache":
			main.hud_colony.set_cache(false)
		if n == "farcache":                        # lane v021-farzoom: draw direct below 1x (the before)
			main.chunks.farcache_on = false
			main.chunks._set_far(false)
		if n == "minimap_off":
			main.prefs.minimap = false
		if n == "industry":
			_industry_off()
		if node is CanvasItem or node is CanvasLayer:
			node.visible = false
			print("BENCH off: " + n)
	var sim = main.sim
	_add_players(sim, clampi(_flag("mp-players").to_int(), 0, 6))
	var mp: bool = MeView.is_mp(sim)
	if mp and "me" in main:
		me = int(main.me)
	var c = MeView.colony(sim, me) if mp else sim.colony
	var h: Vector2i = c.home
	sim.enqueue(Commands.set_difficulty(sim.tick, Defs.Difficulty.HARD))
	_ids = build_colony(sim, COLONISTS, me)
	if mp:
		for p in sim.players:
			if p.pid != me:
				build_colony(sim, COLONISTS, p.pid)
		print("BENCH mp: players=%d me=%d homes=%s" % [sim.players.size(), me, str(sim.players.map(func(q): return q.colony.home))])
		for p in sim.players:   # proof each colony is full: buildings + colonists per player after the scripted build
			print("BENCH mp colony: pid=%d home=%s buildings=%d colonists=%d" % [p.pid, p.colony.home, p.colony.buildings.size(), p.colony.population()])
	sim.enqueue(Commands.set_speed(sim.tick, 3))
	sim.day_time = Defs.NIGHT_START - 30 * 12          # dusk: the whole run is night
	var gp := _nearest(sim, [T.GRASS], h + Vector2i(10, -8))
	for i in 3:                                      # two herds close by (on top of natural ones)
		sim.creatures.spawn(Defs.Creature.GRAZER, gp + Vector2i(i, 0))
		sim.creatures.spawn(Defs.Creature.GRAZER, gp + Vector2i(-12 + i, 14))
	if s3:
		_s3_setup(sim)
	if downtown > 0:
		_downtown_setup(sim, c)
	var crowd := _flag("bench-crowd").to_int()        # lane sprite-spikes: --bench-crowd=N, this many colonists in all
	if crowd > 0:
		c.add_colonists(maxi(0, crowd - c.population()))
		print("BENCH crowd: %d colonists" % c.population())
	_sky_setup(sim, h)
	if _flag("bench-sprites") != "" and main.colony_view != null:   # --bench-sprites: the pieces of prof "sprites"
		_sprites = load("res://game/sprite_probe.gd").new()
		main.colony_view.probe = _sprites
		main.colony_view.levels_view.probe = _sprites
		main.colony_view.levels_view.fade.probe = _sprites
	print("BENCH start: %.0f s, renderer %s, colony %s at home %s" % [seconds, main.renderer_name(), _ids.keys(), h])

## The sun / weather flags (header). Off = nothing here touches the sim.
func _sky_setup(sim, h: Vector2i) -> void:
	sun = _flag("bench-sun") != ""
	wx = _flag("bench-wx") != ""
	sky = _flag("bench-sky")
	local_hour = _flag("bench-local")
	map_open = _flag("bench-mapopen") != ""
	stay = _flag("bench-stay") != ""
	if (map_open or stay) and fixed_zoom <= 0.0:
		fixed_zoom = 2.0                           # no map phase, no zoom steps
	match local_hour:
		"day": sim.day_time = Defs.NIGHT_START / 2
		"dusk": sim.day_time = Defs.NIGHT_START - 30 * 12
		"midnight": sim.day_time = Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2
	if local_hour != "":                           # the night's age too, as if it had been played up to here: with the
		sim.creatures.night_ticks = maxi(sim.day_time - Defs.NIGHT_START, 0)   # sun on it is read off the clock
	if sun:
		sim.sun_on = true
		sim.sun_since = sim.tick
		sim.day_time = posmod(sim.day_time - Sun.offset(h.x), Defs.DAY_TICKS)   # the same hour at home as with it off
	if wx:
		sim._wx_start(false)
	if sky != "":
		_storm_done = true                         # not the storm at 35%
		const LONG := 100000000
		if sky != "clear" and not wx:
			sim.debug_storm(LONG)
		elif sky == "rain":
			Weather.force(sim, Weather.RAIN, h.x, h.y, LONG, WD.STORM_LEVEL)
		elif sky == "snow":
			Weather.force(sim, Weather.SNOW, h.x, h.y, LONG, WD.STORM_LEVEL)
		elif sky == "fog":
			Weather.force(sim, Weather.FOG, h.x, h.y, LONG, WD.FORCE_LEVEL)
		elif sky == "fogsnow":
			Weather.force(sim, Weather.FOG, h.x + WD.FORCE_RADIUS, h.y, LONG, WD.FORCE_LEVEL)
			Weather.force(sim, Weather.SNOW, h.x, h.y, LONG, WD.STORM_LEVEL)

func _sky_report(sorted: PackedFloat32Array, total: float) -> void:
	if not (sun or wx or map_open or stay or sky != "" or local_hour != ""):
		return
	var sim = main.sim
	var hx: int = sim.colony.home.x
	var clk = main.clock
	print("BENCH scen: sun=%s wx=%s local=%s sky=%s map=%s stay=%s p50_ms=%.3f p90_ms=%.3f mean_ms=%.3f tick_ms=%.4f frames=%d ticks=%d local_now=%d home_sky=%d systems=%d" % [
		sim.sun_on, sim.weather_on, local_hour, sky, map_open, stay, sorted[sorted.size() / 2] * 1000.0,
		sorted[sorted.size() * 9 / 10] * 1000.0, total * 1000.0 / sorted.size(),
		clk.step_usec_total / 1000.0 / maxi(1, clk.steps_total), sorted.size(), clk.steps_total,
		sim.local_time_at(hx), Weather.kind_at(sim, hx, sim.colony.home.y),
		Weather.live(sim).size() / Weather.V_N if sim.weather_on else 0])

## --bench-off=industry: the stage 3 view does nothing (no FX nodes, no wires, no glows; night_overlay
## takes a null industry) and the per-chunk ground layers are hidden.
func _industry_off() -> void:
	var cv = main.colony_view
	_ind = cv.industry if cv != null else null
	if _ind == null:
		print("BENCH warning: off industry: no colony_view.industry")
		return
	_ind.reset()
	_ind.visible = false
	cv.industry = null
	_ind_off = true
	_hide_ground()
	print("BENCH off: industry (industry view stopped + hidden, chunk ground layers hidden)")

## Hide every live chunk's Ground layers (deposits, roads). The renderer turns one back on when its items
## change (new chunk, road, used-up deposit): _process re-hides on those signals, and every 30 frames anyway.
func _hide_ground() -> void:
	var lv: Dictionary = main.chunks._live
	for k in lv:
		var spr: Node = lv[k]
		for i in mini(2, spr.get_child_count()):
			var g := spr.get_child(i)
			if g is ChunkR.Ground and g.visible:
				g.visible = false

## Stage 3 block layout (offsets from the block's top-left), as in the s3b view shots.
const S3_LAYOUT := [["smelter", Vector2i(0, 0)], ["coal_generator", Vector2i(4, 0)], ["power_pole", Vector2i(7, 2)],
	["machine_shop", Vector2i(9, 0)], ["power_pole", Vector2i(12, 4)], ["wind_turbine", Vector2i(14, 1)],
	["wind_turbine", Vector2i(16, 3)], ["power_pole", Vector2i(2, 4)], ["power_pole", Vector2i(18, 6)]]
const S3_STAFF := {"smelter": 2, "coal_generator": 1, "machine_shop": 2, "mine": 1}

## The block between home and the nearest deposit, a mine on that deposit, 6 extra colonists staffing it,
## inputs and fuel seeded, a road along the block, the hero parked in the middle. Sim-side setup, like
## build_colony (place + debug_complete); runs after build_colony's queued commands are applied.
func _s3_setup(sim) -> void:
	sim.step()                                     # apply build_colony's staffing + stock first
	var c = sim.colony
	c.tech.unlock_all(true)
	var home: Vector2i = c.home
	var deps: Array = sim.world.deposits_in_rect(home.x - 40, home.y - 40, 80, 80)
	deps.sort_custom(func(a, b): return Vector2(a.cx - home.x, a.cy - home.y).length() < Vector2(b.cx - home.x, b.cy - home.y).length())
	var near: Vector2i = home if deps.is_empty() else Vector2i(int(deps[0].cx), int(deps[0].cy))
	var mid := (home + near) / 2
	var base := Vector2i(-9999, 0)
	for r in 30:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r or base.x != -9999:
					continue
				if _s3_fits(c, mid + Vector2i(dx - 8, dy - 2)):
					base = mid + Vector2i(dx - 8, dy - 2)
	if base.x == -9999:
		print("BENCH warning: s3: no room for the block")
		base = mid
	_s3_base = base
	for e in S3_LAYOUT:
		var id: int = c.place(e[0], base.x + e[1].x, base.y + e[1].y)
		if id == 0:
			print("BENCH warning: s3: place %s failed: %s" % [e[0], c.placement_error(e[0], base.x + e[1].x, base.y + e[1].y)])
			continue
		c.debug_complete(id)
		if not _s3.has(e[0]):
			_s3[e[0]] = []
		_s3[e[0]].append(id)
	# mine: the deposit tile nearest the block where the mine fits (the 3 nearest deposits)
	var best := 1 << 30
	var at := Vector2i.ZERO
	for d in deps.slice(0, 3):
		for tl: Vector2i in d.tiles:
			for oy in [-1, 0]:
				for ox in [-1, 0]:
					var p: Vector2i = tl + Vector2i(ox, oy)
					var dd := absi(p.x - (base.x + 6)) + absi(p.y - (base.y + 2))
					if dd < best and c.placement_error("mine", p.x, p.y) == "":
						best = dd
						at = p
	if best < (1 << 30):
		var mid_id: int = c.place("mine", at.x, at.y)
		if mid_id != 0:
			c.debug_complete(mid_id)
			_s3["mine"] = [mid_id]
	c.add_colonists(6)
	for k in S3_STAFF:
		for id in _s3.get(k, []):
			c.set_workers(id, S3_STAFF[k])
	for id in _s3.get("smelter", []):
		var b = c.building(id)
		b.inp[Defs.Res.IRON_ORE] = 20
		b.inp[Defs.Res.COAL] = 20
	for id in _s3.get("machine_shop", []):
		c.building(id).inp[Defs.Res.IRON] = 20
	for id in _s3.get("coal_generator", []):
		c.building(id).fuel = Defs.GEN_FUEL_MAX
	for r in [Defs.Res.COAL, Defs.Res.IRON_ORE, Defs.Res.IRON, Defs.Res.STONE]:
		c.stock[r] = maxi(int(c.stock[r]), 40)
	# a road under the block (an L: along it, then up to the generator's row); blocked tiles are skipped
	sim.enqueue(Commands.road(sim.tick, base.x - 2, base.y + 8, base.x + 12, base.y + 6))
	sim.enqueue(Commands.cheat(sim.tick, "tp", [base.x + 9, base.y + 3]))
	sim.day_time = Defs.NIGHT_START / 2              # noon: at night every colonist shelters and no crafter works
	c.power.refresh(c)
	print("BENCH s3 setup: base %s, nearest deposit %s, placed %s, mine %s, colonists %d, links %d" % [
		base, near, JSON.stringify(_s3), "at %s" % at if _s3.has("mine") else "no", c.population(), c.power.links.size()])

## --bench-downtown[=N] (v0.2.4 LV-E render gate): N finished towers on a grid of 3x3 lots with 1-tile streets, away
## from the scripted colony (every lot at least DT_GAP tiles from home and inside the colony radius), cycling DT_KINDS
## and L5 / L6 / L7 (10 kinds x 3 levels: every pairing shows). Each is placed at its kind's own level, finished, then
## raised one step at a time through the sim's own upgrade path (Levels.apply_upgrade + finish_upgrade: the lot grows,
## family kinds switch) with every tech unlocked. The hero is parked in the downtown's centre street; the level sprites
## are built at 0.3 s, inside the warm-up. Fewer than N when the land runs out (the BENCH downtown setup line says so).
const DT_KINDS := ["stone_house", "warehouse", "sawmill", "research_hut", "coal_generator", "bakery", "stone_house",
	"weaver", "mason", "smelter"]
const DT_GAP := 14

func _downtown_setup(sim, c) -> void:
	sim.step()                                     # apply build_colony's commands first
	c.tech.levels_switch_on()                      # the level techs live and every stage open: L5-L7 sit past stage 4
	c.tech.sandbox = true
	c.tech.unlock_all(true)
	var kinds: Array = DT_KINDS.filter(func(k): return Defs.has_kind(k))   # placeable kinds only (a refused kind would stall the cycle)
	var home: Vector2i = c.home
	var reach := Defs.COLONY_RADIUS - 4
	var best_n := -1
	for i in 8:                                    # the centre: of 8 headings 30 tiles out, the one with the most open lots
		var a := TAU * float(i) / 8.0
		var at := home + Vector2i(roundi(cos(a) * 30.0), roundi(sin(a) * 30.0))
		var n := 0
		for gy in range(-5, 6):
			for gx in range(-5, 6):
				if _dt_open(sim, home, at + Vector2i(gx * 4, gy * 4), reach):
					n += 1
		if n > best_n:
			best_n = n
			_dt_center = at
	var ctr := _dt_center
	var lots: Array = []
	for gy in range(-16, 17):
		for gx in range(-16, 17):
			var p := ctr + Vector2i(gx * 4, gy * 4)
			if _dt_open(sim, home, p, reach):
				lots.append(p)
	lots.sort_custom(_dt_less)
	var fails := {}
	var got := {}
	for p: Vector2i in lots:
		if _dt.size() >= downtown:
			break
		var kind: String = kinds[_dt.size() % kinds.size()]
		var target: int = Levels.base_level(kind) if dt_flat else dt_lo + _dt.size() % (dt_hi - dt_lo + 1)
		var x := posmod(p.x, Defs.WORLD_W)
		var pe: String = c.placement_error(kind, x, p.y)
		if pe != "":
			fails[pe] = int(fails.get(pe, 0)) + 1
			continue
		var id: int = c.place(kind, x, p.y)
		if id == 0:
			fails["place"] = int(fails.get("place", 0)) + 1
			continue
		c.debug_complete(id)
		var b = c.building(id)
		while Levels.lv(b) < target:
			if Levels.needs_district(String(b.kind), Levels.lv(b) + 1):
				c.set_lv(b, Levels.lv(b) + 1)            # no economy here, so no tower district to paint: set by hand
				continue
			var e := Levels.apply_upgrade(c, Commands.upgrade(sim.tick, id, Levels.lv(b) + 1))
			if e != "":
				fails[e] = int(fails.get(e, 0)) + 1
				break
			Levels.finish_upgrade(c, b)
		var k := "%s_%d" % [Levels.family(String(b.kind)), Levels.lv(b)]
		got[k] = int(got.get(k, 0)) + 1
		_dt.append(id)
	if dt_flat or dt_hi < 6:                       # as in play: nobody loads L6 / L7 art before its card is started
		c.tech.done.erase("skyscrapers")
		c.tech.done.erase("arcologies")
	sim.enqueue(Commands.cheat(sim.tick, "tp", [posmod(ctr.x + 3, Defs.WORLD_W), ctr.y + 3]))
	sim.day_time = Defs.NIGHT_START / 2 if dt_day else Defs.NIGHT_START - 30 * 12
	if dt_mid:
		sim.day_time = Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2
	print("BENCH downtown setup: centre %s, open lots %d, placed %d of %d%s, levels %s, refused %s, %s, colony buildings %d" % [
		ctr, lots.size(), _dt.size(), downtown, " (flat)" if dt_flat else "", JSON.stringify(got), JSON.stringify(fails),
		"midnight" if dt_mid else ("noon" if dt_day else "dusk"),
		c.buildings.size()])

## Lots nearest the downtown centre first (ties by row, then column: deterministic).
func _dt_less(a: Vector2i, b: Vector2i) -> bool:
	var da := (a - _dt_center).length_squared()
	var db := (b - _dt_center).length_squared()
	return da < db or (da == db and (a.y < b.y or (a.y == b.y and a.x < b.x)))

## A 3x3 lot with its top-left at p: open land, nobody's building, inside `reach` of home, DT_GAP clear of it.
static func _dt_open(sim, home: Vector2i, p: Vector2i, reach: int) -> bool:
	if Defs.tile_dist(Vector2i(posmod(p.x, Defs.WORLD_W), p.y), home) < DT_GAP:
		return false
	for oy in 3:
		for ox in 3:
			var x := posmod(p.x + ox, Defs.WORLD_W)
			var y := p.y + oy
			if Defs.tile_dist(Vector2i(x, y), home) > reach:
				return false
			if not sim.world.passable(x, y) or sim.world.blocked.has(Defs.tkey(x, y)):
				return false
	return true

## --bench-holes=N (towers-t3): a person's see-through hole behind each of the N tall towers nearest the screen centre, all
## run long (game/tall_fade.gd stand_ins). The scripted colonists seldom stand behind one, so without it no hole is measured.
func _downtown_holes(n: int) -> void:
	var lvv = main.colony_view.levels_view if main.colony_view != null else null
	if n <= 0 or lvv == null or lvv.fade == null:
		return
	var cc: Vector2 = lvv.fade.get_canvas_transform().affine_inverse() * (main.get_viewport().get_visible_rect().size * 0.5)
	var feet: Array = []
	for id in lvv._tall:
		var e: Dictionary = lvv._tall[id]
		if e.s != null and is_instance_valid(e.s):
			var p: Vector2 = e.s.global_position
			feet.append([p.distance_squared_to(cc), p])
	feet.sort()
	lvv.fade.stand_ins.clear()
	for i in mini(n, feet.size()):
		var p: Vector2 = feet[i][1]
		lvv.fade.stand_ins.append(Vector4(p.x, p.y - 24.0, 10.0, 13.0))
	print("BENCH downtown holes: %d of %d asked, %d tall towers" % [lvv.fade.stand_ins.size(), n, feet.size()])

## 0.3 s in: every downtown tower's level sprite drawn and adopted now (one hitch, before the warm-up ends).
func _downtown_warm() -> void:
	_dt_warm = true
	var lvv = main.colony_view.levels_view if main.colony_view != null else null
	if lvv == null or lvv.atlas == null:
		print("BENCH warning: downtown: no level atlas")
		return
	if _flag("bench-people") != "":                # towers-t3: how many colonists may open a hole (game/tall_fade.gd people)
		lvv.fade.people = _flag("bench-people").to_int()
	var sim = main.sim
	var c = MeView.colony(sim, me) if MeView.is_mp(sim) else sim.colony
	var t0 := Time.get_ticks_usec()
	for id in _dt:
		var b = c.building(id)
		if b != null:
			lvv.atlas.request(LevelsAtlas.wanted(Levels.family(String(b.kind)), Levels.lv(b), String(b.kind)))
	lvv.flush()
	var ms: Dictionary = lvv.atlas.ms
	print("BENCH downtown warm: adopted %d level sprites in %.0f ms (draw %.0f, pack %.0f, adopt %.0f, rebase %.0f), atlas %s" % [
		lvv.atlas.adopted, (Time.get_ticks_usec() - t0) / 1000.0, ms.draw, ms.pack, ms.adopt, ms.rebase,
		lvv.art.atlas_image.get_size()])

func _s3_fits(c, base: Vector2i) -> bool:
	for e in S3_LAYOUT:
		if c.placement_error(e[0], base.x + e[1].x, base.y + e[1].y) != "":
			return false
	return true

## Working now, per stage 3 kind: crafters = a colonist crafting there this tick (as industry_view counts
## it), generators / turbines = output > 0.
func _s3_sample() -> void:
	var c = main.sim.colony
	var crafting := {}
	for a in c.agents:
		var t = a.task
		if t is Dictionary and t.get("k", "") == "craft" and t.get("w", false):
			crafting[int(t.b)] = true
	for k in _s3:
		if k == "power_pole":
			continue
		var w := 0
		for id in _s3[k]:
			var b = c.building(id)
			if b == null:
				continue
			if k == "coal_generator" or k == "wind_turbine":
				w += 1 if int(b.get("pw", 0)) > 0 else 0
			else:
				w += 1 if crafting.has(id) else 0
		var cur: Array = _s3_work.get(k, [0, 0])
		_s3_work[k] = [cur[0] + w, cur[1] + _s3[k].size()]
	_s3_n += 1

func _s3_report() -> void:
	var c = main.sim.colony
	var nb := 0
	for k in _s3:
		nb += _s3[k].size()
	var nets := []
	for n in c.power.networks:
		nets.append("%d/%d %d%%" % [int(n.supply), int(n.demand), int(n.ratio)])
	var work := {}
	for k in _s3_work:
		work[k] = snappedf(float(_s3_work[k][0]) / maxf(1.0, _s3_work[k][1]), 0.01)
	var iv = _ind if _ind_off else main.colony_view.industry
	print("BENCH s3: buildings %d (colony %d), links %d, networks [%s], working %s (share of %d samples), mine %s, road tiles %d, wires %d, glows %d, industry_off=%s" % [
		nb, c.buildings.size(), c.power.links.size(), ", ".join(nets), JSON.stringify(work), _s3_n,
		"yes" if _s3.has("mine") else "no", c.roads.size(), iv.wire_count if iv != null else -1,
		iv.glow_n if iv != null else -1, str(_ind_off)])

## Nearest tile of any of these terrains within 40 tiles (else `from`).
## The stage 2 bench colony (also used by tools/game_shots.gd): every building kind, finished,
## staffed (2 workers where it takes any), stocked for every production chain, a herd in the ranch.
## Returns kind -> building id for the staffed ones.
## pid: whose colony (0 = today's call, no "by"); kinds: only these building kinds ([] = the whole plan).
static func build_colony(sim, colonists: int, pid := 0, kinds: Array = []) -> Dictionary:
	var c = sim.colony if pid == 0 else sim.players[pid].colony
	var h: Vector2i = c.home
	var ids := {}
	var plan := [
		["storage", h], ["warehouse", h],
		["shelter", h], ["shelter", h], ["house", h], ["house", h], ["stone_house", h],
		["campfire", h], ["campfire", h + Vector2i(8, 4)], ["campfire", h + Vector2i(-6, -6)],
		["sawmill", h], ["mill", h], ["bakery", h], ["weaver", h], ["mason", h],
		["farm", h + Vector2i(-8, 6)], ["ranch", h + Vector2i(10, -6)],
		["woodcutter", _nearest(sim, [T.FOREST], h)],
		["quarry", _nearest(sim, [T.ROCK, T.BOULDER], h)],
		["forager", _nearest(sim, [T.BUSH], h)],
	]
	for e in plan:
		if not kinds.is_empty() and not kinds.has(e[0]):
			continue
		var p := _spot(sim, e[0], e[1], pid)
		if p.x < 0:
			print("BENCH warning: no spot for ", e[0])
			continue
		var id: int = c.next_id
		sim.enqueue(_by(Commands.place(sim.tick, e[0], p.x, p.y), pid))
		sim.step()
		var b = c.building(id)
		if b != null:
			c.debug_complete(id)
			if int(Defs.bdef(e[0]).get("cap", 0)) > 0 and not ids.has(e[0]):
				ids[e[0]] = id
			if e[0] == "ranch":
				b.herd = 7                             # a flock in the pen from the start (view + wool)
	c.add_colonists(colonists - c.population())
	for k in ids:
		sim.enqueue(_by(Commands.set_workers(sim.tick, ids[k], 2), pid))
	for g in [["wheat", 30], ["wool", 20], ["flour", 10], ["planks", 40], ["stone", 40], ["logs", 40], ["food", 40]]:
		sim.enqueue(Commands.cheat(sim.tick, "give", g, pid))
	return ids

## --mp-players=N without lane M's main.gd hook: tops the world up to N colonies with main's own
## add_debug_players (one offset table, MP_DEBUG_OFFSETS: lands 160 tiles apart, so every colony is full).
## With the hook main already added them before the first attach, so this adds nothing. N <= 1 (no flag):
## nothing, the single-player bench.
static func _add_players(sim, want: int) -> void:
	if want > 1 and sim.players.size() < want:
		load("res://game/main.gd").add_debug_players(sim, want)
	if want > 1 and sim.players.size() < want:
		print("BENCH mp warning: only %d of %d players found a landing site" % [sim.players.size(), want])

## The value of --name=value on the command line ("1" for a bare --name, "" when absent).
static func _flag(name: String) -> String:
	for a in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if a == "--" + name:
			return "1"
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return ""

## A PLAYER command as player `pid` sends it (the lockstep's "by"); pid 0 = unchanged (single player).
static func _by(cmd: Dictionary, pid: int) -> Dictionary:
	if pid != 0:
		cmd["by"] = pid
	return cmd

static func _nearest(sim, types: Array, from: Vector2i) -> Vector2i:
	for r in 40:
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) == r and types.has(sim.world.tile(from.x + ox, from.y + oy)):
					return Vector2i(posmod(from.x + ox, Defs.WORLD_W), from.y + oy)
	return from

## A valid spot near `near` with a free walkway ring around the footprint.
## mp-fog item 5: with several players a spot on another player's land is skipped by a cheap test first, the same
## test as the sim's (Sim._land_error: a footprint tile within Defs.COLONY_RADIUS of another player's home). The sim
## runs its own colony checks first (reachability floods, about 1 ms a spot), so the old crowded --mp-players colonies
## (homes 32 tiles apart, radius 64) spent ~3,500 of those per building that finds no spot: N=6 never finished its
## setup inside the bench timeout (homes are 160 apart since mp-bench; the test still guards a crowded world). Same
## spots as before (a skipped spot always failed the sim's land check); one player: no extra test.
static func _spot(sim, kind: String, near: Vector2i, pid := 0) -> Vector2i:
	var sz: Vector2i = Defs.bdef(kind).size
	var homes: Array = []   # other players' homes (empty with one player)
	if sim.players.size() > 1:
		for p in sim.players:
			if int(p.pid) != pid and p.colony != null:
				homes.append(p.colony.home)
	for r in range(2, 30):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var x := posmod(near.x + ox, Defs.WORLD_W)
				var y := near.y + oy
				if not homes.is_empty() and _on_other_land(homes, x, y, sz):
					continue
				if (sim.placement_error(kind, x, y) if pid == 0 else sim.placement_error_for(kind, x, y, pid)) != "":
					continue
				var ok := true
				for ry in range(-1, sz.y + 1):
					for rx in range(-1, sz.x + 1):
						if sim.world.blocked.has(Defs.tkey(x + rx, y + ry)) or not sim.world.passable(x + rx, y + ry):
							ok = false
				if ok:
					return Vector2i(x, y)
	return Vector2i(-1, -1)

## True if a footprint tile of size sz at (x, y) lies within Defs.COLONY_RADIUS of one of these homes (the sim's
## other-player land test, Sim._land_error, without its colony checks in front of it).
static func _on_other_land(homes: Array, x: int, y: int, sz: Vector2i) -> bool:
	for home: Vector2i in homes:
		for oy in sz.y:
			for ox in sz.x:
				if Defs.tile_dist(Vector2i(posmod(x + ox, Defs.WORLD_W), y + oy), home) <= Defs.COLONY_RADIUS:
					return true
	return false

func _ab_node():
	if ab.begins_with("~"):                 # ~member: toggled by modulate alpha 0 (main resets .visible every frame)
		return main.get(ab.substr(1))
	if ab.contains(":"):
		var parts := ab.split(":")
		return main.get(parts[0]).get(parts[1])
	if ab.ends_with(".root"):
		return main.get(ab.trim_suffix(".root")).root
	return main.get(ab)

func _t_meas() -> float:
	var t := 0.0
	for d in _deltas:
		t += d
	return t

func _process(delta: float) -> void:
	_t += delta
	if _t > WARMUP:
		if _sprites != null:
			_sprites.on = true
		_deltas.append(delta)
		if ab == "hudcache" or ab == "terrainbuf" or ab == "farcache":   # A/B of a perf path: shown = on, hidden = off
			var on: bool = main.hud_colony.cache_on if ab == "hudcache" else (main.chunks.far if ab == "farcache" else main.chunks.offscreen)
			var bin_c := 0 if on else 1
			_ab_ms[bin_c] += delta * 1000.0
			_ab_n[bin_c] += 1
			_ab_gpu[bin_c] += RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())
			var want := int(_t * 2.0) % 2 == 0
			if on != want:
				if ab == "hudcache":
					main.hud_colony.set_cache(want)
				elif ab == "farcache":
					main.chunks.farcache_on = want
					main.chunks._set_far(want and main.zoom < main.chunks.FAR_ZOOM)
				else:
					main.chunks._set_offscreen(want)
		elif ab != "":
			var node = _ab_node()
			if node != null:
				var by_alpha := ab.begins_with("~")
				var shown: bool = node.modulate.a > 0.0 if by_alpha else node.visible
				var bin := 0 if shown else 1                   # the state the frame just timed was drawn in
				_ab_ms[bin] += delta * 1000.0
				_ab_n[bin] += 1
				_ab_gpu[bin] += RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())
				var want := int(_t * 2.0) % 2 == 0             # flip every half second
				if by_alpha:
					node.modulate.a = 1.0 if want else 0.0
				else:
					node.visible = want
		_proc_ms += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		_draws += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		var vp := get_viewport().get_viewport_rid()
		_rcpu += RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu()
		_rgpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		_canvas += Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)
		_record(delta)
		if draws_probe and not _dp_hooked:
			_dp_hooked = true
			_hook_draws(get_tree().root)
	var f := _t / seconds
	for step in ROUTE:
		if f >= step[0]:
			main.move_override = _unstick(step[1], delta)
			var z: float = fixed_zoom if fixed_zoom > 0.0 else float(step[2])
			if main.zoom != z:
				main._set_zoom(z)
	var sim = main.sim
	if s3:
		main.move_override = Vector2i.ZERO             # parked on the block the whole run
		if _t > WARMUP and Engine.get_process_frames() % 15 == 0:
			_s3_sample()
		if shot and f >= 0.12 and not _shots_done.has("bench_s3"):
			_shots_done["bench_s3"] = true
			_save_shot("bench_s3")
	if downtown > 0:
		main.move_override = Vector2i.ZERO             # parked on the downtown the whole run
		if not _dt_warm and _t > 0.3:
			_downtown_warm()
		if not _dt_holes and _t > 0.6:
			_dt_holes = true
			_downtown_holes(_flag("bench-holes").to_int())
		if shot and f >= 0.12 and not _shots_done.has("bench_downtown"):
			_shots_done["bench_downtown"] = true
			_save_shot("bench_downtown_%s_z%s" % ["midnight" if dt_mid else ("day" if dt_day else "night"), str(main.zoom).replace(".", "_")])
	if map_open or stay:
		main.move_override = Vector2i.ZERO
		if map_open and not main.map_view.visible:
			main.open_map()
	if _ind_off:
		if not sim.fx.is_empty():
			sim.fx.clear()                             # nobody drains the view-only effects while the view is off
		var sig: int = main.chunks.built_total + 7919 * sim.colony.roads.size() + 104729 * sim.world.blocked.size()
		_gnd_n += 1
		if sig != _gnd_sig or _gnd_n >= 30:
			_gnd_sig = sig
			_gnd_n = 0
			_hide_ground()
	if not _storm_done and f >= STORM_AT:
		_storm_done = true
		sim.debug_storm(30 * 40)                       # 40 game s = ~13 s at 3x
	if not _stalker_done and f >= 0.5:
		_stalker_done = true                           # one guaranteed on screen for the shot
		var ht: Vector2i = MeView.hero_tile(sim, me) if MeView.is_mp(sim) else sim.hero_tile()
		sim.creatures.spawn(Defs.Creature.STALKER, _nearest(sim, [T.GRASS, T.FOREST], ht + Vector2i(9, -3)))
	if fixed_zoom <= 0.0 and f >= MAP_FROM and f < MAP_TO and not main.map_view.visible:
		main.open_map()
	if f >= MAP_TO and main.map_view.visible and not map_open:
		main.close_map()
	if main.map_view.visible:
		_map_frames += 1
		main.map_view.drag(Vector2(-40.0 * delta, 12.0 * delta))
		if f >= 0.62 and main.map_view.ppt > 2.0 and not map_open:
			main.map_view.zoom_at(main.map_view.size * 0.5, -1)
	var ht: Vector2i = sim.hero_tile()
	if sim.storm_t > 0 or (sim.weather_on and Weather.stormy(Weather.cell_at(sim, ht.x, ht.y))):
		_storm_frames += 1
	_max_creatures = maxi(_max_creatures, sim.creatures.list.size())
	_max_stalkers = maxi(_max_stalkers, sim.creatures.count(Defs.Creature.STALKER))
	_max_lights = maxi(_max_lights, main.night.light_count)
	if shot:
		for e in SHOTS:
			if f >= e[0] and not _shots_done.has(e[1]):
				_shots_done[e[1]] = true
				if e[1] == "bench_title":
					main.title.open()
					main.playing = false
					continue
				_save_shot(e[1])
		if _shots_done.has("bench_title") and not _shots_done.has("bench_title_saved") and f >= 0.995:
			_shots_done["bench_title_saved"] = true
			_save_shot("bench_title")
	if hudcheck != "" and f >= 0.3:
		_hud_check()
	elif badgecheck != "" and f >= 0.3:
		_badge_check()
	elif terraincheck != "" and f >= 0.3:
		_terrain_check()
	if main.laps != _start_laps:
		_crossed = true
	if _t >= seconds:
		_finish()

## Cached vs live colony HUD, same frame content: world + grade hidden and the sim paused (so nothing
## behind or inside the HUD moves), 4 frames each way, then the two images are compared pixel by pixel.
func _hud_check() -> void:
	var hc = main.hud_colony
	if _hc_wait > 0:
		_hc_wait -= 1
		return
	match _hc_step:
		0:
			var full := get_viewport().get_texture().get_image()
			full.save_png(hudcheck.path_join("hud_ingame_cached.png"))
			main.sim.paused = true
			main.world_root.modulate.a = 0.0
			main.night.visible = false
			hc.set_cache(true)
			_hc_wait = 4
		1:
			_hc_img = get_viewport().get_texture().get_image()
			print("BENCH hudcheck draws cached=%d" % Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
			hc._cache_view.visible = false
			_hc_wait = 3
		2:
			get_viewport().get_texture().get_image().save_png(hudcheck.path_join("hud_cached_viewhidden.png"))
			print("BENCH hudcheck draws view_hidden=%d" % Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
			hc.set_cache(false)
			_hc_wait = 4
		3:
			print("BENCH hudcheck draws live=%d" % Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
			var live := get_viewport().get_texture().get_image()
			var diff := 0
			var maxd := 0.0
			for y in live.get_height():
				for x in live.get_width():
					var a := _hc_img.get_pixel(x, y)
					var b := live.get_pixel(x, y)
					var d := maxf(maxf(absf(a.r - b.r), absf(a.g - b.g)), absf(a.b - b.b)) * 255.0
					if d > 0.5:
						diff += 1
						maxd = maxf(maxd, d)
			_hc_img.save_png(hudcheck.path_join("hud_cached.png"))
			live.save_png(hudcheck.path_join("hud_live.png"))
			print("BENCH hudcheck: size=%dx%d differing_px=%d max_channel_diff=%.0f/255 cache_renders=%d" % [
				live.get_width(), live.get_height(), diff, maxd, hc.cache_renders])
			hc.set_cache(true)
			main.sim.paused = false
			main.world_root.modulate.a = 1.0
			main.night.visible = true
			hudcheck = ""
	_hc_step += 1

func _badge_check() -> void:
	if _hc_wait > 0:
		_hc_wait -= 1
		return
	var i := _bc_step / 2
	if i >= BADGE_SIZES.size():
		DisplayServer.window_set_size(BADGE_SIZES[0])
		badgecheck = ""
		return
	if _bc_step % 2 == 0:
		DisplayServer.window_set_size(BADGE_SIZES[i])
		var c = main.sim.colony
		if not c.buildings.is_empty():
			main.select_building(int(c.buildings[c.buildings.size() - 1].id))
		_hc_wait = 8
	else:
		var sz: Vector2i = BADGE_SIZES[i]
		var img := get_viewport().get_texture().get_image()
		img.save_png(badgecheck.path_join("badge_%dx%d.png" % [sz.x, sz.y]))
		var badge: Rect2 = main.hud.status_label.get_global_rect()
		var rects := {"minimap": main.minimap.get_global_rect() if main.minimap != null and main.minimap.visible else Rect2(),
			"resource_bar": main.hud_colony._res_bar.get_global_rect(),
			"panel": main.hud_colony.panel.get_global_rect() if main.hud_colony.panel.visible else Rect2()}
		var hits := PackedStringArray()
		for k in rects:
			if rects[k].has_area() and badge.intersects(rects[k]):
				hits.append(k)
		var vr := get_viewport().get_visible_rect()
		print("BENCH badge %dx%d: viewport=%s badge=%s minimap=%s panel=%s on_screen=%s overlaps=%s" % [sz.x, sz.y, str(vr.size),
			str(badge), str(rects.minimap), str(rects.panel), str(vr.encloses(badge)), ",".join(hits) if not hits.is_empty() else "none"])
	_bc_step += 1

## Terrain only (objects, characters, grade and HUD hidden; sim paused): offscreen buffer vs direct.
## Animated water still moves between the two captures, so diffs are also reported outside water colours.
func _terrain_check() -> void:
	if _hc_wait > 0:
		_hc_wait -= 1
		return
	var ch = main.chunks
	match _tc_step:
		0:
			main.sim.paused = true
			_tc_hide(0.0)
			main.hud_hidden = true
			main.night.visible = false
			main.target.visible = false
			_hc_wait = 4
		1:
			_tc_img = get_viewport().get_texture().get_image()
			print("BENCH terraincheck offscreen=%s draws=%d" % [str(ch.offscreen), Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)])
			ch._set_offscreen(false)
			_hc_wait = 4
		2:
			var b := get_viewport().get_texture().get_image()
			var mask := Image.create(b.get_width(), b.get_height(), false, Image.FORMAT_RGB8)
			var diff := 0
			var land := 0
			var maxd := 0.0
			for y in b.get_height():
				for x in b.get_width():
					var ca := _tc_img.get_pixel(x, y)
					var cb := b.get_pixel(x, y)
					var d := maxf(maxf(absf(ca.r - cb.r), absf(ca.g - cb.g)), absf(ca.b - cb.b)) * 255.0
					if d > 0.5:
						diff += 1
						maxd = maxf(maxd, d)
						var watery := cb.b > cb.r + 0.08 or ca.b > ca.r + 0.08      # water / foam / glints
						if not watery:
							land += 1
						mask.set_pixel(x, y, Color(1, 0, 0) if not watery else Color(0, 0.5, 1))
			_tc_img.save_png(terraincheck.path_join("terrain_offscreen.png"))
			b.save_png(terraincheck.path_join("terrain_direct.png"))
			mask.save_png(terraincheck.path_join("terrain_diff_mask.png"))
			print("BENCH terraincheck: zoom=%s differing_px=%d non_water_px=%d max_channel_diff=%.0f/255" % [str(main.zoom), diff, land, maxd])
			ch._set_offscreen(ch.offscreen_on and main.zoom >= ch.OFFSCREEN_ZOOM)
			main.sim.paused = false
			_tc_hide(1.0)
			main.hud_hidden = false
			main.night.visible = true
			terraincheck = ""
	_tc_step += 1

func _save_shot(name: String) -> void:
	var p := "user://%s.png" % name
	get_viewport().get_texture().get_image().save_png(p)
	print("BENCH screenshot: " + ProjectSettings.globalize_path(p))

## If the hero is stuck against a building/water/mountain, turn (8 headings) so the walk
## keeps streaming new chunks instead of standing still.
var _turn := 0
var _stuck_t := 0.0
var _last_px := Vector2.ZERO
func _unstick(dir: Vector2i, delta: float) -> Vector2i:
	if dir == Vector2i.ZERO:
		return dir
	var dirs := [Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1)]
	if main.render_px.distance_to(_last_px) < 0.5:
		_stuck_t += delta
		if _stuck_t > 0.3:
			_stuck_t = 0.0
			_turn += 1
	else:
		_stuck_t = 0.0
	_last_px = main.render_px
	return dirs[(dirs.find(dir) + _turn) % 8]

static func _kinds(c) -> Dictionary:
	var out := {}
	for b in c.buildings:
		out[b.kind] = int(out.get(b.kind, 0)) + 1
	return out

func _hook_draws(n: Node) -> void:
	if n is CanvasItem and n != self:
		var path := str(main.get_path_to(n)) if main.is_ancestor_of(n) else str(n.get_path())
		n.draw.connect(func():
			var now := Time.get_ticks_usec()
			var gap := now - _dp_last if _dp_last >= _late.t else now - _late.t_flush_start()
			_dp_last = now
			var e: Array = _dp_cost.get(path, [0, 0])
			e[0] += gap
			e[1] += 1
			_dp_cost[path] = e)
	for c in n.get_children():
		_hook_draws(c)

## Per frame: which parts of main._process ran long (usec since the last frame), chunk / object builds, process + render ms.
func _record(delta: float) -> void:
	var parts := {}
	for k in main.prof:
		var v: int = int(main.prof[k]) - int(_prev_prof.get(k, 0))
		if v > 500:
			parts[k] = v
	_prev_prof = main.prof.duplicate()
	var built: int = main.chunks.built_total
	var obj: int = int(main.objects.get("rebuilds")) if main.objects.get("rebuilds") != null else 0
	var mem := Performance.get_monitor(Performance.MEMORY_STATIC)
	var proc_ms := 0.0
	if _last_late > 0:                          # _late.t is still last frame's stamp here (it runs after us)
		proc_ms = (_late.t - _last_late) / 1000.0   # last frame's process phase (_last_late = its early stamp)
		var post := (_early.t - _late.t) / 1000.0   # last frame's flush + render + swap
		_ph_proc += proc_ms
		_ph_post += post
		_ph_flush += maxf(0.0, (_late.t_flush - _late.t) / 1000.0)
		_ph_n += 1
	_last_late = _early.t
	_rec.append([delta * 1000.0, proc_ms,
		RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()),
		built - _prev_built, obj - _prev_obj, parts, (mem - _prev_static) / 1024.0, main.chunks._task >= 0])
	_prev_built = built
	_prev_obj = obj
	_prev_static = mem

## Frame-time distribution (percentiles + buckets) and the 12 worst frames with what ran in the frame before them.
func _print_spikes() -> void:
	var ms := PackedFloat32Array()
	for r in _rec:
		ms.append(r[0])
	var s := ms.duplicate()
	s.sort()
	var n := s.size()
	if n == 0:
		return
	var pc := func(p: float) -> float: return s[clampi(int(p * n), 0, n - 1)]
	print("BENCH dist ms: p50=%.2f p90=%.2f p99=%.2f p99.9=%.2f max=%.2f" % [pc.call(0.5), pc.call(0.9), pc.call(0.99), pc.call(0.999), s[n - 1]])
	var ch = main.chunks                           # lane v021-farzoom: the far-view cache's state for the table
	print("BENCH far: zoom=%s p50=%.2f p95=%.2f far=%s farcache_on=%s tiles=%d renders=%d (%.2f/frame) drops=%d period=%d avg_draw_calls=%.0f" % [
		str(main.zoom), pc.call(0.5), pc.call(0.95), str(ch.far), str(ch.farcache_on), ch._ftiles.size(), ch.far_renders,
		ch.far_renders / maxf(1.0, n), ch.far_drops, ch.far_period(), _draws / maxf(1.0, _deltas.size())])
	var edges := [4.0, 5.0, 6.0, 8.0, 10.0, 12.0, 16.0, 20.0, 33.0, 1e9]
	var cnt := []
	cnt.resize(edges.size())
	cnt.fill(0)
	for v in s:
		for i in edges.size():
			if v < edges[i]:
				cnt[i] += 1
				break
	var parts := PackedStringArray()
	var lo := 0.0
	for i in edges.size():
		parts.append("%s-%s:%d" % [str(lo), "inf" if edges[i] > 1e8 else str(edges[i]), cnt[i]])
		lo = edges[i]
	print("BENCH hist ms: " + " ".join(parts))
	var tn := 0
	var tslow := 0
	var slow := 0
	for r in _rec:
		var bad: bool = r[0] > 10.0
		slow += int(bad)
		if r[7]:
			tn += 1
			tslow += int(bad)
	print("BENCH async gen: frames with a gen task running %d of %d; frames > 10 ms: %d with task, %d total" % [tn, n, tslow, slow])
	var idx := range(n)
	idx.sort_custom(func(a, b): return ms[a] > ms[b])
	for j in mini(12, n):
		var i: int = idx[j]
		var r: Array = _rec[i]
		var before: Array = _rec[i - 1] if i > 0 else r
		print("BENCH spike #%d frame=%d dt=%.2f ms | prev: proc=%.2f gpu=%.2f chunks+%d obj+%d parts_us=%s | this: proc=%.2f gpu=%.2f chunks+%d obj+%d parts_us=%s mem_kb=%+.0f" % [
			j + 1, i, r[0], before[1], before[2], before[3], before[4], JSON.stringify(before[5]),
			r[1], r[2], r[3], r[4], JSON.stringify(r[5]), r[6]])

func _finish() -> void:
	_print_spikes()
	if _sprites != null:
		_sprites.report()
	if downtown > 0:
		var lvv = main.colony_view.levels_view if main.colony_view != null else null
		if lvv != null:
			print("BENCH downtown end: lv_sprites_drawn=%d fading=%d cut=%d shadow_recs=%d shadow_rebuilds=%d scaffolds=%d adopted=%d atlas=%s" % [
				lvv.count(), lvv.fade.fading, lvv.fade.cut_count, lvv.shade.recs.size(), lvv.shade.rebuilds, lvv.scaffolds,
				lvv.atlas.adopted if lvv.atlas != null else -1, str(lvv.art.atlas_image.get_size()) if lvv.art != null else "?"])
	if draws_probe:
		var keys := _dp_cost.keys()
		keys.sort_custom(func(a, b): return _dp_cost[a][0] > _dp_cost[b][0])
		var nf := maxf(1.0, _deltas.size())
		for k in keys.slice(0, 12):
			print("BENCH draws %s: %.3f ms/frame, %.2f redraws/frame" % [k, _dp_cost[k][0] / 1000.0 / nf, _dp_cost[k][1] / nf])
	set_process(false)
	var n := _deltas.size()
	var total := 0.0
	for d in _deltas:
		total += d
	var sorted := _deltas.duplicate()
	sorted.sort()
	var k := maxi(1, n / 100)
	var worst_sum := 0.0
	for i in range(n - k, n):
		worst_sum += sorted[i]
	var mp: bool = MeView.is_mp(main.sim)
	var t: Vector2i = MeView.hero_tile(main.sim, me) if mp else main.sim.hero_tile()
	var c = MeView.colony(main.sim, me) if mp else main.sim.colony
	var clk = main.clock
	print("BENCH result: renderer=%s avg_fps=%.1f low1_fps=%.1f worst_frame_ms=%.2f worst_tick_ms=%.2f avg_tick_ms=%.3f ticks=%d worst_chunk_gen_ms=%.2f worst_chunk_build_ms=%.2f chunks_built=%d frames=%d seam_crossed=%s hero_tile=%d,%d" % [
		main.renderer_name(), n / total, k / worst_sum, sorted[n - 1] * 1000.0,
		clk.worst_step_usec / 1000.0, clk.step_usec_total / 1000.0 / maxi(1, clk.steps_total), clk.steps_total,
		main.chunks.worst_gen_ms, main.chunks.worst_build_ms, main.chunks.built_total, n,
		str(_crossed), t.x, t.y])
	print("BENCH colony: colonists=%d buildings=%d produced logs=%d stone=%d food=%d planks=%d stock=%s hunger=%d diffs=%d" % [
		c.population(), c.buildings.size(), c.produced[0], c.produced[1], c.produced[2], c.produced[3],
		str(c.stock), c.hunger, main.sim.world.diff_count()])
	_sky_report(sorted, total)
	var art = load("res://game/art/art.gd").get_set()
	var ch = main.chunks
	var nf := maxf(1.0, _deltas.size())
	var pr := {}
	for pk in main.prof:
		pr[pk] = snappedf(main.prof[pk] / 1000.0 / nf, 0.001)
	pr["render_cpu"] = snappedf(_rcpu / nf, 0.001)
	pr["render_gpu"] = snappedf(_rgpu / nf, 0.001)
	pr["frame"] = snappedf(1000.0 * _t_meas() / nf, 0.001)
	pr["all_process"] = snappedf(_ph_proc / maxf(1, _ph_n), 0.001)
	pr["flush_render_swap"] = snappedf(_ph_post / maxf(1, _ph_n), 0.001)
	pr["flush_redraws"] = snappedf(_ph_flush / maxf(1, _ph_n), 0.001)
	print("BENCH prof (ms per frame): " + JSON.stringify(pr))
	if ab != "":
		print("BENCH ab %s: shown %.3f ms (%d frames), hidden %.3f ms (%d frames); gpu shown %.3f hidden %.3f ms" % [ab, _ab_ms[0] / maxf(1, _ab_n[0]), _ab_n[0],
			_ab_ms[1] / maxf(1, _ab_n[1]), _ab_n[1], _ab_gpu[0] / maxf(1, _ab_n[0]), _ab_gpu[1] / maxf(1, _ab_n[1])])
	print("BENCH art2: zoom=%s art_build_ms=%.0f objects_drawn=%d worst_object_chunk_ms=%.2f avg_terrain_chunk_ms=%.2f avg_process_ms=%.2f avg_draw_calls=%.0f buildings=%s" % [
		str(main.zoom), float(art.ms.get("total", 0.0)), main.objects.objects_drawn, main.objects.worst_build_ms,
		ch.build_ms_total / maxf(1.0, ch.built_total), _proc_ms / nf, _draws / nf, JSON.stringify(_kinds(c))])
	print("BENCH 1B: lights_mode=%s max_lights=%d max_creatures=%d max_stalkers=%d storm_frames=%d map_frames=%d map_chunks=%d night=%s colonists=%d sheltered=%d downed=%d hero_hp=%d" % [
		main.night.mode, _max_lights, _max_creatures, _max_stalkers, _storm_frames, _map_frames, main.map_view.chunks_built,
		str(main.sim.is_night()), c.population(), c.sheltered_count(), c.downed_count(), MeView.hero_hp(main.sim, me) if mp else main.sim.hero_hp])
	if s3:
		_s3_report()
	get_tree().quit()
