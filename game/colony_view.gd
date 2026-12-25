extends Node2D
## Draws the colony with the art atlas: buildings + construction sites (sprites with shadows), the
## campfire flame and embers, mill sails, ranch sheep in the pen (one per head of the herd), colonists
## (walk / chop / carry / idle by task, downed, cold), the hero (idle / walk / attack), creatures (sheep,
## night stalker), ambient life (butterflies, falling leaves, embers). Sprites live in the world's shared
## y-sort parent (`ysort`) so they sort against trees and each other by their foot point; shadows go in
## `shadows` (under every y-sorted thing). This node's own _draw is the overlay on top: build/supply bars,
## health bars, the hero's gather bar and swing arc, the selection, work radius and the placement ghost.
## Visual only: reads the sim, never writes it. Positions are against the floating origin and drawn at
## the copy of each wrapped x that is nearest the camera (seam-safe). Nodes are pooled by sim id.

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const Ambient = preload("res://game/art/ambient.gd")
const IndustryView = preload("res://game/industry_view.gd")
const MeView = preload("res://game/me_view.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const P = preload("res://game/art/palette.gd")
const OwnerArt = preload("res://game/art/owner_art.gd")
const FamilyArt = preload("res://game/art/family_art.gd")
const CitArt = preload("res://game/art/citizens_art.gd")
const OwnershipView = preload("res://game/ownership_view.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")
const IndArt = preload("res://game/art/recipes/industry.gd")
const CivicJobsArt = preload("res://game/art/recipes/civic_jobs.gd")   # lane v021-J4: school / university / clinic poles
const TBA = preload("res://game/art/transport_building_art.gd")   # v0.2.3 transport: port art per water side, flags, lights
const HeroPredict = preload("res://game/hero_predict.gd")   # lane v021-mp-lag: MY hero drawn ahead of the input delay
const Lockstep = preload("res://net/lockstep.gd")
const Weather = preload("res://sim/weather.gd")
const Tech = preload("res://sim/tech.gd")   # v023-art-civ: the town's homes + public buildings age with the era
const Levels = preload("res://sim/levels.gd")   # v0.2.4 wire: the ghost of a building held at a level
const LevelsLadder = preload("res://game/art/levels_ladder.gd")
const SpaceView = preload("res://game/space_view.gd")     # SPACE: the launch pad and the rocket on it
const LevelsView = preload("res://game/levels_view.gd")   # v0.2.4 LV-E: level sprites, long shadows, scaffolds, tall fade
const TPX := Defs.TILE_PX
const SUB_PER_PX := Defs.SUB / Defs.TILE_PX
const WPX := float(Defs.WORLD_W * Defs.TILE_PX)
const PEN_DEFAULT := Rect2(10, 44, 76, 44)   # ranch pen interior (art px from the footprint's top-left); buildings.gd RANCH_PEN wins
const PEN_MAX_SHOWN := 12
const HEAVY_LOADS := [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.IRON_ORE, Defs.Res.COAL, Defs.Res.CUT_STONE, Defs.Res.IRON]   # = ground_items_layer HEAVY
const CHILD_SHADOW := 0.62   # lane families: a child's ground shadow scale

var sim
var origin := Vector2.ZERO       # floating origin (px), same as the chunk renderer's
var cam_ux := 0.0                # camera centre x in unwrapped world px
var alpha := 1.0                 # interpolation between the last two ticks
var zoom := 2.0
var ghost_kind := ""
var ghost_lv := -1            # v0.2.4 wire: the level held (-1 = the kind's base): the ghost's lot and sprite
var ghost_tile := Vector2i.ZERO
var ghost_ok := false
## v021-ownerflags (Owen 12-11: "i dont need to see whoe owns each building from here i should just see it if i press
## the building"): owner flags fly only on the selected building, or on every building while the Owners view is on
## (main's O key). Both setters bump owner_rev and make the next frame re-check the flags: once per change, never per frame.
var selected_id := 0:
	set(v):
		if v != selected_id:
			selected_id = v
			_owner_marks_changed()
var owners_on := false:          # the Owners view (O): off by default, never saved
	set(v):
		if v != owners_on:
			owners_on = v
			_owner_marks_changed()
var owner_rev := 0               # bumped on a selection / Owners view change (citizen_view re-syncs its marks then)
var hero_pos := Vector2.ZERO     # hero position (local px), set by main every frame
var hero_face := Vector2.RIGHT   # last direction the hero moved/aimed (swing arc, facing)
var _pred = HeroPredict.new()     # lane v021-mp-lag: view-only prediction of MY hero (multiplayer only)
var _pred_px := Vector2.ZERO     # its draw offset this frame (px); always zero in single player
var objects                      # game/object_layer.gd (falling-leaf sources) or null
var industry                     # game/industry_view.gd: stage 3 FX, power wires, sim.fx (made in attach)

var art
var hero_node: AnimatedSprite2D
var ysort: Node2D
var shadows: Node2D
var ambient
var _hero_shadow: Sprite2D
var _bld := {}                   # building id -> {"s": Sprite2D, "sh": Sprite2D, "key": String, "fx": Array, "pn": int, "pen": Sprite2D}
## v023-art-civ: the town ages with the colony. _age = the look stage (look-lk1: 0..2 = Art.stage_of_era(Tech.era_of))
## of the colony whose buildings are being updated (Art.aged_key); _age_gen bumps when any colony's stage flips, so each
## building re-checks its sprite key once per flip (one int compare a frame otherwise). View only: no sim or save state.
var _age := 0
var _age_gen := 0
var _ages := {}                  # colony key (player id; -1 single-player) -> last age seen
## v0.2.3 transport: finished ports' night parts, read by game/night_overlay.gd. id -> {"glows": [[host Node2D, art
## name, blink], ...], "lamps": [[host, offset px from the host, radius tiles, strength], ...]} (_add_port).
var port_views := {}
var _pen_t := 0.0                # v0.2.1 arms2: seconds to the next pennant check (2x/s, not every frame)
var pennants := 0                # family pennants made (tests)
var _ags := {}                   # agent id -> {"n": AnimatedSprite2D, "sh": Sprite2D, "ico": Sprite2D, "last": Vector2}
var _crs := {}                   # creature id -> {"n": AnimatedSprite2D, "sh": Sprite2D, "last": Vector2}
var _amb_t := 0.0
var _amb_anchor := Vector2.INF   # unwrapped world px the ambient node's local (0,0) stands for
var _mill_hub = null             # Vector2i from buildings.gd MILL_HUB (art lane) or null
var _pen := PEN_DEFAULT
var _seen := {}
var _hero_left := false
# MP-VIEW (lane mp-view-a): everything below is touched only when MeView.is_mp(sim) (two or more players). At N=1
# none of it is allocated or read, and every hero read is the compat field it always was.
var me := 0                      # MY pid (main._push_me sets it; never derived here; 0 in single player)
var _others: Array = []          # pooled rigs of the other heroes {"n","sh","left","p","on","hp","down","swing"}; grows to players-1
var _hv := PackedInt32Array()    # scratch: one hero's values (HV_* order), filled by _read_hero (no per-frame allocation)
var _names = null                # HeroNames (on its own CanvasLayer): every present hero's name in its owner colour
var _names_layer: CanvasLayer = null
var wp_markers = null            # lane letters-int: game/waypoint_markers.gd (main sets it); name plates step off its pins/labels
var _flags := {}                 # pid -> Sprite2D: the owner standard planted behind that colony's landing crate
var _mp_shown := false           # any MP extra is up (so leaving MP parks them once, and N=1 never looks)
var _name_n := 0                 # name plates this frame
var _name_pos := PackedVector2Array()
var _name_col := PackedColorArray()
var _name_w := PackedFloat32Array()   # text width in font px (plain face), per pid
var _name_src := PackedStringArray()  # the player name each cached label was made from, per pid
var _name_txt := PackedStringArray()  # the cached label (MeView.label), per pid
var _name_pid := PackedInt32Array()   # plate -> pid
# PvP fog (lead decision 2026-12-09; MP only): a rival's buildings, standard, embers and building marks draw only on
# tiles I have explored (MeView.sees_built); its colonists and hero only inside my live vision (MeView.sees_live).
# Explored land never shrinks, so a rival thing once found explored stays drawn; one still in fog is re-checked only
# when my explore's version moves (or for an id not seen yet): a dict lookup per rival building per frame, no
# allocation once warm. A fogged rival colonist keeps its pooled rig, hidden (no node churn at the vision edge).
var _fog_ex = null               # MY explore this frame (MeView.explore(sim, me)); null = sees everything
var _fog_b := {}                 # key (building id, or -1 - pid for a standard) -> -1 explored, else the version it was fogged at
var _fog_ver := -1               # _fog_ex.version this frame
var _fog_me := -1                # me / explore the cache was taken for (a change starts it over)
var _fog_exo = null
var _fog_mine := 0               # the pid drawn as mine this frame (me, or 0 when me is out of range, as MeView does)
var fog_gen := 0                 # bumped whenever a rival building comes out of fog (industry_view re-lists wires on it)
const FOG_CACHE_MAX := 8192      # _fog_b entries before it starts over (ids of gone buildings)
const HV_X := 0
const HV_Y := 1
const HV_PX := 2
const HV_PY := 3
const HV_DOWN := 4
const HV_SWING := 5
const HV_WORK := 6
const HV_GATHER := 7
const HV_COLD := 8
const HV_HP := 9
const HV_N := 10
const NAME_LIFT := 46.0          # world px above a hero's foot where its name plate's baseline sits (over the hp bar at -40)
const FLAG_AT := Vector2(3, 12)  # owner standard's foot from the crate tile's top-left: behind the crate's back-left corner

var space_view                   # SPACE: game/space_view.gd
var levels_view                  # v0.2.4 LV-E: game/levels_view.gd

func _init() -> void:
	art = Art.get_set()
	levels_view = LevelsView.new(self)
	space_view = SpaceView.new(levels_view.mask, port_views)
	hero_node = _anim("hero", "idle")
	_hero_shadow = art.make_sprite("shadow/m")
	var consts: Dictionary = load("res://game/art/recipes/buildings.gd").get_script_constant_map()
	if consts.has("MILL_HUB") and art.has("fx/mill_sails"):
		_mill_hub = consts["MILL_HUB"]
	if consts.has("RANCH_PEN"):
		_pen = Rect2(consts["RANCH_PEN"])

## Wire the shared world layers (main): sprites go into `p_ysort`, shadows into `p_shadows`,
## ambient life into `p_ambient_parent` (above the y-sorted world, under this overlay); the dawn mist just under
## `p_ysort` (lane look-lk6-mist: roofs, trees and cranes rise out of it).
func attach(p_ysort: Node2D, p_shadows: Node2D, p_ambient_parent: Node2D) -> void:
	ysort = p_ysort
	shadows = p_shadows
	levels_view.attach(p_shadows)
	ysort.add_child(hero_node)
	shadows.add_child(_hero_shadow)
	ambient = Ambient.new()
	ambient.setup(art, 11)
	p_ambient_parent.add_child(ambient)
	ambient.mist_under(p_ysort)
	industry = IndustryView.new()
	industry.setup(self)
	add_child(industry)
	add_child(preload("res://game/vessel_layer.gd").new())   # lane v022-tr-views: boats + planes (reads sim.transport)

## Drop every pooled sprite (new game / load: sim ids start over).
func reset() -> void:
	owners_on = false             # v021-ownerflags: a new game / load starts with the Owners view off
	_ages.clear()                 # v023-art-civ: ages are re-read from the loaded colonies
	_age_gen += 1
	_fog_b.clear()
	_fog_me = -1
	for id in _bld.keys():
		_free_building(id)
	levels_view.reset()
	for id in _ags.keys():
		_free_entry(_ags, id)
	for id in _crs.keys():
		_free_entry(_crs, id)
	_amb_anchor = Vector2.INF
	if industry != null:
		industry.reset()
	if _mp_shown:
		_hide_mp()

func set_zoom(z: float) -> void:
	if z == zoom:
		return
	zoom = z
	for id in _bld:                  # a zoom change only (not a frame): every family pennant's scale
		var f = _bld[id].get("pen")
		if f != null:
			_pennant_scale(f, int(_bld[id].side))

## Unwrapped px nearest the camera for a wrapped world px x.
func near_x(wx: float) -> float:
	var d := fposmod(wx - fposmod(cam_ux, WPX) + WPX * 0.5, WPX) - WPX * 0.5
	return cam_ux + d

func _tile_pos(tx: int, ty: int) -> Vector2:
	return Vector2(near_x(float(tx * TPX)) - origin.x, float(ty * TPX) - origin.y)

# --- Sprite helpers --------------------------------------------------------------------------------

func _anim(kind: String, start: String) -> AnimatedSprite2D:
	var n: AnimatedSprite2D = art.make_anim(kind, start)
	n.set_meta("kind", kind)
	return n

func _play(n: AnimatedSprite2D, a: String) -> void:
	if n.animation != a and n.sprite_frames.has_animation(a):
		n.play(a)

## Face left/right; flipping must also mirror the foot-point offset.
func _face(n: AnimatedSprite2D, left: bool) -> void:
	var key := StringName(String(n.animation) + ("<" if left else ">"))
	if n.get_meta("face", &"") == key:
		return                                   # unchanged since last frame (the common case)
	n.set_meta("face", key)
	var name := "%s/%s" % [n.get_meta("kind"), n.animation]
	if not art.has(name):
		return
	n.flip_h = left
	n.offset.x = -(art.size(name).x - art.origin(name).x) if left else -float(art.origin(name).x)

func _shadow(size: String) -> Sprite2D:
	var s: Sprite2D = art.make_sprite("shadow/" + size)
	shadows.add_child(s)
	return s

## Sprite name for a building (or its construction site).
func building_sprite_name(kind: String, done: bool) -> String:
	if done:
		return Art.building_sprite(kind)
	var sz: Vector2i = Defs.bdef(kind).size
	var site := "site/%dx%d" % [sz.x, sz.y]
	return site if art.has(site) else "site/2x2"

## Window-glass boxes of the finished lit buildings (art.windows), in canvas px, with the building kind:
## [[kind, Rect2], ...]. game/night_overlay.gd makes those pixels glow at night.
func lit_windows() -> Array:
	var out: Array = []
	if art == null:
		return out
	for id in _bld:
		var e: Dictionary = _bld[id]
		if e.s == null or not art.windows.has(e.key):
			continue
		var r: Rect2i = art.windows[e.key]
		out.append([String(e.key).trim_prefix("building/").trim_suffix(Art.MODERN_SUFFIX), Rect2(e.s.global_position + Vector2(r.position), Vector2(r.size))])
	return out

## Foot point (local px) of a building: bottom centre of its footprint.
func _building_foot(b: Dictionary) -> Vector2:
	return _tile_pos(b.x, b.y) + Vector2(b.w * TPX * 0.5, b.h * TPX - 1)

# --- Frame -------------------------------------------------------------------------------------------

## Called by main every frame (before queue_redraw): moves/pools every sprite.
func update_sprites(delta: float) -> void:
	if sim == null or ysort == null:
		return
	var c = sim.colony
	var mp := MeView.is_mp(sim)
	_seen.clear()
	_foot_check()
	levels_view.begin()
	var pen_due := _pennants_due(delta)
	if mp:   # MP: every player's colony (building and agent ids are world-unique, so _bld / _ags keys stay valid)
		_fog_begin()
		for pid in sim.players.size():
			var pc = sim.players[pid].colony
			if pc == null:
				continue
			if pen_due:
				_check_pennants(pc)
			_set_age(pid, pc)
			if pid == _fog_mine:
				for b in pc.buildings:
					_update_building(b)
			else:
				for b in pc.buildings:   # PvP fog: a rival building on land I have not explored is not drawn (swept below)
					if _fog_tile(b.id, b.x + b.w / 2, b.y + b.h / 2):
						_update_building(b)
	elif c != null:
		if pen_due:
			_check_pennants(c)
		_set_age(-1, c)
		for b in c.buildings:
			_update_building(b)
	for id in _bld.keys():
		if not _seen.has(id):
			_free_building(id)
	_seen.clear()
	if mp:
		for pid in sim.players.size():
			var pc = sim.players[pid].colony
			if pc == null:
				continue
			if pid == _fog_mine:
				for a in pc.agents:
					_update_agent(a)
			else:
				for a in pc.agents:   # PvP fog: a rival colonist draws only inside my live vision
					if MeView.sees_live(_fog_ex, a.x / Defs.SUB, a.y / Defs.SUB):
						_update_agent(a)
					else:
						_fog_agent(a)
	elif c != null:
		for a in c.agents:
			_update_agent(a)
	for id in _ags.keys():
		if not _seen.has(id):
			_free_entry(_ags, id)
	_seen.clear()
	for cr in sim.creatures.list:
		_update_creature(cr)
	for id in _crs.keys():
		if not _seen.has(id):
			_free_entry(_crs, id)
	if industry != null:
		industry.update(delta)
	_update_hero(delta)
	if mp:
		_update_others()
		_update_flags()
	elif _mp_shown:
		_hide_mp()                               # back to a one-player world: park the MP extras (kept for reuse)
	_update_ambient(delta)
	_update_canopy_fade()
	levels_view.end(delta)

## Feed the trees' canopy fade: the hero, then (>= 1x zoom) the colonists closest to the hero within
## FADE_RANGE px, all as canvas-px foot points (the nodes are placed by their foot).
const FADE_RANGE := 260.0
## MP: my explore, its version and the pid drawn as mine, for this frame's fog checks (see _fog_b).
func _fog_begin() -> void:
	_fog_ex = MeView.explore(sim, me)
	_fog_mine = me if me >= 0 and me < sim.players.size() else 0
	if me != _fog_me or _fog_ex != _fog_exo or _fog_b.size() > FOG_CACHE_MAX:
		_fog_me = me
		_fog_exo = _fog_ex
		_fog_b.clear()
		fog_gen += 1
	_fog_ver = int(_fog_ex.version) if _fog_ex != null else 0

## PvP fog, built things: is tile (tx, ty) explored by me? Cached per key (explored stays explored; a fogged key is
## looked up again only when my explore's version moved).
func _fog_tile(key: int, tx: int, ty: int) -> bool:
	var v: int = _fog_b.get(key, -2)
	if v == -1:
		return true
	if v == _fog_ver:
		return false
	if MeView.sees_built(_fog_ex, tx, ty):
		_fog_b[key] = -1
		fog_gen += 1
		return true
	_fog_b[key] = _fog_ver
	return false

## PvP fog: a rival colonist out of my live vision keeps its rig (if it has one), hidden; nothing new is made.
func _fog_agent(a: Dictionary) -> void:
	_seen[a.id] = true
	var e = _ags.get(a.id)
	if e != null and e.n.visible:
		e.n.visible = false
		e.sh.visible = false
		if e.ico != null:
			e.ico.visible = false
		e.last = Vector2.INF      # back in view: no walk / facing from the jump

func _update_canopy_fade() -> void:
	if objects == null or not objects.has_method("set_fade_points") or hero_node == null:
		return
	var hp := hero_node.global_position
	var pts: Array = [hp] if hero_node.visible else []
	if zoom >= 1.0:
		var near: Array = []
		for id in _ags:
			var n: Node2D = _ags[id].n
			var d := n.global_position.distance_squared_to(hp)
			if n.visible and d < FADE_RANGE * FADE_RANGE:
				near.append([d, n.global_position])
		near.sort_custom(func(a, b): return a[0] < b[0])
		for e in near:
			pts.append(e[1])
	objects.set_fade_points(pts)

## v023-art-civ: sets _age for the colony whose buildings update next (ck = player id, -1 single-player).
## Look-lk1: _age is the look stage 0..2 (Art.stage_of_era(Tech.era_of)), no longer a 0/1 modern flag.
func _set_age(ck: int, colony) -> void:
	var a := Art.stage_of_era(Tech.era_of(colony))
	_age = a
	if int(_ages.get(ck, 0)) != a:
		_ages[ck] = a
		_age_gen += 1

## The sprite a building draws now: a port's water-side look, a finished aged kind's look for the colony's stage
## (_age; Art.AGED + AGED_MORE: Art.is_aged) and the home variant its tile picks (Art.aged_key), else
## building_sprite_name.
func _sprite_key(b: Dictionary) -> String:
	if b.done and TBA.SIZE.has(b.kind):
		return port_key(b)
	var lk: String = levels_view.key(b)   # v0.2.4 LV-E: a level with its own art (else the plain look below)
	if lk != "":
		return lk
	var key := building_sprite_name(b.kind, b.done)
	if b.done and Art.is_aged(b.kind):
		return Art.aged_key(art, key, b.kind, _age, int(b.get("x", 0)), int(b.get("y", 0)))
	return key

## lv-port-2: feet are placed again only when the floating origin moved or the camera went FOOT_SLACK px along the wrap
## (near_x flips a building half a world away, so being late by that much is far off any screen).
const FOOT_SLACK := 256.0
var _foot_gen := 0
var _foot_org := Vector2.INF
var _foot_cam := 0.0

func _foot_check() -> void:
	if origin != _foot_org or absf(cam_ux - _foot_cam) > FOOT_SLACK:
		_foot_org = origin
		_foot_cam = cam_ux
		_foot_gen += 1

func _update_building(b: Dictionary) -> void:
	var known = _bld.get(b.id)
	# Most buildings, most frames: same look, same place, no upgrade, nothing waited for ("live") = nothing to do.
	if known != null and known.fg == _foot_gen and not known.live and known.done == b.done and known.ag == _age_gen \
			and known.lr == b.get("lv") and not b.has("up") and not b.has("eup"):
		_seen[b.id] = true
		return
	if b.has("ax"):
		return   # v0.2.2: bridges are drawn by game/bridge_layer.gd (no sprite here)
	_seen[b.id] = true
	var e: Dictionary = known if known != null else {}
	var stale: bool = e.is_empty() or e.done != b.done
	if not stale and int(e.lk) >= 0 and levels_view.stale(b, e):   # v0.2.4 LV-E: level changed / its sprite is ready
		stale = true
	if not stale and e.ag != _age_gen:   # v023-art-civ: some colony changed era; an aged kind may need its other look
		e.ag = _age_gen
		stale = b.done and Art.is_aged(b.kind) and _sprite_key(b) != e.key
	if stale:
		var old_lk := -1
		var was_up := false
		if not e.is_empty():
			old_lk = int(e.lk)
			was_up = e.sc != null
			_free_building(b.id)
		var key := _sprite_key(b)
		e = {"key": key, "done": b.done, "ag": _age_gen, "s": null, "sh": null, "fx": [], "sheep": [], "pn": 0, "pen": null, "pole": null,
			"side": maxi(int(b.w), int(b.h)), "lk": -1, "wt": "", "sc": null, "cut": null, "oy": 0, "tall": 0,
			"fg": -1, "lr": null, "live": true}
		var lvk := key.begins_with("lv/")
		if SpaceView.draws(b.kind):
			space_view.made(b, e, ysort, shadows)
		elif art.has(key):
			e.s = art.make_sprite(key)
			ysort.add_child(e.s)
			if art.has(key + ".shadow"):
				e.sh = art.make_sprite(key + ".shadow")
				shadows.add_child(e.sh)
		if b.done and b.kind == "campfire" and art.has("fx/flame") and e.s != null:
			var f: AnimatedSprite2D = AnimatedSprite2D.new()
			f.sprite_frames = art.sprite_frames({"burn": "fx/flame"})
			f.centered = false
			f.offset = -Vector2(art.origin("fx/flame"))
			f.position = Vector2(0, -15)
			f.play("burn")
			e.s.add_child(f)
			e.fx.append(f)
		if b.done and b.kind == "mill" and _mill_hub != null and e.s != null \
				and (not lvk or key == "lv/works_1:mill"):   # LV-E: L2+ art has its own sails; the L1 mill turns these
			var m: AnimatedSprite2D = AnimatedSprite2D.new()
			m.sprite_frames = art.sprite_frames({"turn": "fx/mill_sails"})
			m.centered = false
			m.offset = -Vector2(art.origin("fx/mill_sails"))
			m.position = Vector2(_mill_hub)
			m.play("turn")
			e.s.add_child(m)
			e.fx.append(m)
		if e.s != null:
			_add_pennant(b, e)
			if b.done and TBA.SIZE.has(b.kind):
				_add_port(b, e)
		_bld[b.id] = e
		levels_view.made(b, e, old_lk, was_up, _building_foot(b))
	var foot := _building_foot(b)
	if e.s != null and e.s.position != foot:   # perf-city: write only on a change (a building moves only with the origin)
		e.s.position = foot
		if SpaceView.draws(b.kind):
			space_view.moved(b.id)
	if e.sh != null and e.sh.position != foot:
		e.sh.position = foot
	var live := false             # needs a look every frame: a herd on show, a scaffold, a level sprite on its way
	if b.kind == "ranch" and b.done and not String(e.key).begins_with("lv/"):   # LV-E: L2+ ranch art has its own herd
		_update_pen(b, e, foot)
		live = true
	if int(e.lk) >= 0:
		levels_view.track(b, e, foot)
		live = live or e.sc != null or String(e.wt) != ""
	if SpaceView.draws(b.kind):   # SPACE: the site and the rocket grow; a look each frame costs a few integers
		space_view.track(b, sim.tick)
		live = true
	e.live = live
	e.lr = b.get("lv")
	e.fg = _foot_gen

## v0.2.3 transport (lane v023-art-tr): the art of a finished dock / harbour faces its water, picked like the sim picked
## the site (TBA.water_side); the airport has one look.
func port_key(b: Dictionary) -> String:
	var w = sim.world if sim != null else null
	return TBA.key_for(String(b.kind), TBA.water_side(w, int(b.x), int(b.y), Vector2i(int(b.w), int(b.h))))

## A finished port's extra parts, made once with its sprites: the airport's runway pieces (children of its .shadow
## sprite, so they lie under everything like the apron) and port_views[id], the night glows (lit panes, lanterns,
## runway lights, the tower beacon) and lamp light pools game/night_overlay.gd shows after dark.
func _add_port(b: Dictionary, e: Dictionary) -> void:
	var key: String = e.key
	var pv := {"glows": [], "lamps": []}
	if art.has(key + ".glow"):
		pv.glows.append([e.s, key + ".glow", false])
	if art.has(key + ".beacon"):
		pv.glows.append([e.s, key + ".beacon", true])
	for l: Array in TBA.lamps(key):
		pv.lamps.append([e.s, l[0], l[1], l[2]])
	if b.kind == "airport" and e.sh != null:
		for rp: Array in TBA.runway_parts():
			if not art.has(rp[0]):
				continue
			var s: Sprite2D = art.make_sprite(rp[0])
			s.position = TBA.runway_pos(int(rp[1]))
			e.sh.add_child(s)
			if art.has(rp[0] + ".glow"):
				pv.glows.append([s, rp[0] + ".glow", false])
	port_views[b.id] = pv

## v0.2.1 arms2 + pennant (Owen: "an obvious thing so you can tell public stuff from private stuff"): with citizens
## off a family's building (v021-ownerflags: while selected or in the Owners view, owner_shown) flies its flag (OwnMarks.family_flag: the big swallowtail in its crest colour with its
## number) from the top of a pole above its roofline (flag_spot), the same mark and spot as citizen_view uses with
## citizens on (then pn is 0 here). A public building gets none. Children of the building sprite, made with it: no
## work per frame.
func _add_pennant(b: Dictionary, e: Dictionary) -> void:
	e.pn = _want_pn(b)
	if e.pn <= 0:
		return
	var spot := flag_spot(b)
	if int(spot[1]) > 0:
		e.pole = OwnershipView.make_pole(spot[0], int(spot[1]))
		e.s.add_child(e.pole)
	var f := Sprite2D.new()
	f.name = "FamilyPennant"
	f.texture = OwnMarks.family_flag(e.pn)
	f.position = OwnershipView.pin_flag(f, spot[0])
	_pennant_scale(f, int(e.side))
	e.s.add_child(f)
	e.pen = f
	pennants += 1

## Where b's ownership flag flies, in building-local px (foot = 0, 0): [pole top, height of a pole to plant]. A
## finished workshop has its own bare pole in the art (IndustryArt.FLAG_POLE: height 0), as do the school, university
## and clinic (CivicJobsArt.FLAG_POLE, same convention; lane v021-J4). Other art gets a pole at
## the footprint's front-left corner reaching 4 px under its canvas top, so the flag clears the roofline.
func flag_spot(b: Dictionary) -> Array:
	var kind := String(b.kind)
	var done := bool(b.get("done", false))
	if done:   # works-art: level art has no bare pole of its own, so its flag gets the plain one at the front left
		var lk := _sprite_key(b)
		if lk.begins_with("lv/"):
			var lh := clampi((art.origin(lk).y - 3) if art.has(lk) else 0, 24, 96)
			return [Vector2(-int(b.w) * TPX * 0.5 + 5.0, float(1 - lh)), lh]
	if done and IndArt.FLAG_POLE.has(kind) and art.has(building_sprite_name(kind, true)):
		return [Vector2(IndArt.FLAG_POLE[kind]), 0]
	if done and CivicJobsArt.FLAG_POLE.has(kind) and art.has(building_sprite_name(kind, true)):
		return [Vector2(CivicJobsArt.FLAG_POLE[kind]), 0]
	if done and TBA.SIZE.has(kind):   # v0.2.3 transport: each port's art has its own bare pole (TBA.flag_pole)
		var pk := port_key(b)
		if art.has(pk):
			return [Vector2(TBA.flag_pole(pk)), 0]
	var key := building_sprite_name(kind, done)
	var h := maxi(24, (art.origin(key).y - 3) if art.has(key) else 0)
	return [Vector2(-int(b.w) * TPX * 0.5 + 5.0, float(1 - h)), h]

## Zoomed out it grows (OwnershipView.mark_k, as the citizens marks) so it still reads; crisp on whole screen pixels.
func _pennant_scale(f: Sprite2D, side: int) -> void:
	var k := OwnershipView.mark_k(zoom, side)
	f.scale = Vector2(k, k)
	f.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if zoom * k >= 0.99 else CanvasItem.TEXTURE_FILTER_PARENT_NODE

## 2x a second (not every frame): is a pennant check due?
func _pennants_due(delta: float) -> bool:
	_pen_t -= delta
	if _pen_t > 0.0:
		return false
	_pen_t = 0.5
	return true

## A building of colony c whose pennant should change (a new owner, citizens switched, selected, the Owners view):
## its flag (and planted pole) is swapped in place; the building sprite stays.
func _check_pennants(c) -> void:
	for b in c.buildings:
		var e = _bld.get(b.id)
		if e != null and e.s != null and int(e.pn) != _want_pn(b):
			for k in ["pen", "pole"]:
				if e[k] != null and is_instance_valid(e[k]):
					if e[k].get_parent() != null:
						e[k].get_parent().remove_child(e[k])   # out now: the new flag keeps its own name
					e[k].queue_free()
				e[k] = null
			_add_pennant(b, e)

## v021-ownerflags: is b's owner mark up? Only on the selected building, or on all while the Owners view is on.
func owner_shown(id: int) -> bool:
	return owners_on or (id != 0 and id == selected_id)

## The pennant b should fly now (0 = none): its family's (OwnershipView.pennant_n) when owner_shown, else none.
func _want_pn(b: Dictionary) -> int:
	return OwnershipView.pennant_n(sim, b) if owner_shown(int(b.id)) else 0

## A selection / Owners view change: the next frame re-checks every pennant (one pass) and citizen_view its marks.
func _owner_marks_changed() -> void:
	owner_rev += 1
	_pen_t = 0.0

## Penned sheep: one sprite per head (up to PEN_MAX_SHOWN), placed on a stable jittered grid. They are
## children of the ranch sprite (drawn right after it): as y-sorted siblings they sorted BEHIND the ranch,
## whose foot line is the footprint's bottom edge, so the opaque pen floor hid the whole flock.
func _update_pen(b: Dictionary, e: Dictionary, foot: Vector2) -> void:
	var want := mini(int(b.get("herd", 0)), PEN_MAX_SHOWN)
	var flock: Array = e.sheep
	while flock.size() < want:
		var i := flock.size()
		var n := _anim("sheep", "graze" if i % 3 != 1 else "idle")
		n.speed_scale = 0.8 + 0.1 * (i % 4)
		n.frame = (i * 2) % 6
		e.s.add_child(n)
		_face(n, (b.id + i) % 2 == 0)
		flock.append(n)
	while flock.size() > want:
		(flock.pop_back() as Node).queue_free()
	var top_left := foot - Vector2(b.w * TPX * 0.5, b.h * TPX - 1)
	for i in flock.size():
		# rows of up to 4, spread over the whole pen (a small flock fills it instead of bunching at the barn)
		var rows := ceili(flock.size() / 4.0)
		var col := i % 4
		var row := i / 4
		var in_row := mini(4, flock.size() - row * 4)
		var h: int = (b.id * 7919 + i * 104729) % 1000
		var p := Vector2(_pen.position.x + 8 + (col + 0.5) * (_pen.size.x - 16) / in_row + (h % 7) - 3,
				_pen.position.y + 18 + (row + 0.5) * (_pen.size.y - 22) / rows + ((h / 10) % 5) - 2)
		(flock[i] as Node2D).position = (top_left + p).round() - foot   # local to the ranch sprite (at foot)

func _free_building(id: int) -> void:
	var e: Dictionary = _bld[id]
	if e.s != null:
		e.s.queue_free()
	if e.sh != null:
		e.sh.queue_free()
	for n in e.get("sheep", []):
		n.queue_free()
	port_views.erase(id)
	space_view.freed(id)
	levels_view.freed(id)
	_bld.erase(id)

func _free_entry(d: Dictionary, id: int) -> void:
	var e: Dictionary = d[id]
	e.n.queue_free()
	e.sh.queue_free()
	if e.has("ico") and e.ico != null:
		e.ico.queue_free()
	d.erase(id)

## Anim for a colonist by what it's doing.
static func colonist_anim(a: Dictionary, moving: bool) -> String:
	var k: String = a.task.get("k", "") if a.task is Dictionary else ""
	if moving:
		return "walk" if a.carry < 0 or (a.task is Dictionary and a.task.get("cart", false) and k == "haul") else "carry"   # lane hauling: cart pushers walk
	if a.task is Dictionary and a.task.get("w", false) and k != "shelter" and k != "wander":
		return "chop"
	return "idle"

func _update_agent(a: Dictionary) -> void:
	_seen[a.id] = true
	var e: Dictionary = _ags.get(a.id, {})
	if e.is_empty():
		e = {"n": _anim("colonist", "idle"), "sh": _shadow("m"), "ico": null, "last": Vector2.INF, "left": a.id % 2 == 0, "still": 0.0,
			"ls": -1, "an": "", "fa": &"", "fl": false}
		ysort.add_child(e.n)
		_ags[a.id] = e
	var n: AnimatedSprite2D = e.n
	# perf-city: the per-frame node writes below happen only when the value changed (the same picture: a node's
	# position / rotation / animation / facing only ever come from here). 420 colonists cost ~10 us each before.
	var ls := int(a.get("ls", 0))
	if ls != e.ls:
		FamilyArt.dress(art, n, a)   # lane families: child / elder look from a.ls (no-op unless it changed)
		if n.get_meta("kind", "") == FamilyArt.KINDS[clampi(ls, 0, 2)]:
			e.ls = ls                # dressed (else asked again next frame, as before)
		e.an = ""                    # dress may have replayed the animation and cleared the facing
		e.fa = &""
	var vis: bool = not a.inside
	n.visible = vis
	e.sh.visible = vis and not a.down
	if not vis:
		if e.ico != null:
			e.ico.visible = false
		return
	var p := _lerp_pos(a).round()
	var last: Vector2 = e.last
	var moving := last != Vector2.INF and p.distance_squared_to(last) > 0.01
	if last != Vector2.INF and absf(p.x - last.x) > 0.01:
		e.left = p.x < last.x
	e.last = p
	# hold "moving" for a few frames so walking doesn't flicker between ticks at high FPS
	e.still = 0.0 if moving else e.still + 1.0
	if n.position != p:
		n.position = p
		e.sh.position = p
	var shs: float = CHILD_SHADOW if int(a.get("ls", 0)) == 1 else 1.0   # lane families: child-size shadow (ls 1 = Families.CHILD)
	if e.sh.scale.x != shs:
		e.sh.scale = Vector2(shs, shs)
	var anim := "idle"
	if a.down:
		if n.rotation != PI * 0.5:
			n.rotation = PI * 0.5
		n.modulate = Color(1.0, 0.6, 0.6)
	else:
		if n.rotation != 0.0:
			n.rotation = 0.0
		anim = colonist_anim(a, e.still < 6.0)
		n.modulate = Color(0.72, 0.86, 1.0) if a.cold > 0 else Color.WHITE
	if anim != e.an:
		_play(n, anim)
		if n.animation == StringName(anim):
			e.an = anim              # playing it (else tried again next frame, as before)
	if n.animation != e.fa or e.left != e.fl:
		_face(n, e.left)
		e.fa = n.animation
		e.fl = e.left
	# goods other than logs ride above the head as their icon (the carry pose holds a log)
	var show_ico: bool = not a.down and a.carry >= 0 and not HEAVY_LOADS.has(a.carry)   # lane hauling: the pile layer draws heavy loads
	if show_ico:
		var icon: String = "icon/" + Defs.RES_NAMES[a.carry]
		if e.ico == null or e.ico.get_meta("icon", "") != icon:
			if e.ico != null:
				e.ico.queue_free()
			e.ico = art.make_sprite(icon) if art.has(icon) else null
			if e.ico != null:
				e.ico.set_meta("icon", icon)
				e.ico.offset = Vector2(-8, -8)
				e.ico.centered = false
				ysort.add_child(e.ico)
		if e.ico != null:
			e.ico.visible = true
			var ip := p + Vector2(0, 0.5)                  # sorts just in front of its carrier
			if e.ico.position != ip:
				e.ico.position = ip
			e.ico.offset = Vector2(-8, -48)
	elif e.ico != null:
		e.ico.visible = false

func _update_creature(cr: Dictionary) -> void:
	_seen[cr.id] = true
	var stalker: bool = cr.k == Defs.Creature.STALKER
	var e: Dictionary = _crs.get(cr.id, {})
	if e.is_empty():
		e = {"n": _anim("stalker" if stalker else "sheep", "idle"), "sh": _shadow("m" if stalker else "s"), "still": 9.0, "left": cr.id % 2 == 0}
		ysort.add_child(e.n)
		_crs[cr.id] = e
	var n: AnimatedSprite2D = e.n
	var p := _lerp_pos(cr).round()
	var dx := Defs.wrap_delta_sub(cr.x, cr.px)
	var moving: bool = dx != 0 or cr.y != cr.py
	e.still = 0.0 if moving else e.still + 1.0
	n.position = p
	e.sh.position = p
	if e.still < 6.0:
		_play(n, "walk")
	elif not stalker:
		_play(n, "graze" if (cr.id + sim.tick / 90) % 3 != 0 else "idle")
	else:
		_play(n, "idle")
	if dx != 0:
		e.left = dx < 0
	_face(n, e.left)
	if cr.hit > 0:
		n.modulate = Color(1.0, 0.45, 0.45) if (cr.hit / 2) % 2 == 0 else Color(2.0, 2.0, 2.0)
	else:
		n.modulate = Color.WHITE

## MY hero (hero_node = main.hero_sprite). main places it (hero_pos follows my hero). At N=1 / me == 0 every value
## is the compat field it always was; a guest (me > 0) reads its own Hero (sim.players[me].hero).
func _update_hero(delta: float = 0.0) -> void:
	var n := hero_node
	# lane v021-mp-lag: in multiplayer MY hero is drawn where my sent-but-not-yet-run inputs will take it (view only;
	# game/hero_predict.gd). Single player has no running Lockstep, so the offset is zero and nothing changes.
	_pred_px = _pred.offset(sim, Lockstep.current(), me, alpha, delta, float(SUB_PER_PX))
	n.position = (hero_pos + _pred_px).round()
	_hero_shadow.position = n.position
	var h = _my_hero()
	if h == null:
		var down: bool = sim.hero_down > 0
		var moving: bool = _pred.moving if _pred.active else (sim.hero_x != sim.prev_x or sim.hero_y != sim.prev_y)
		_pose_hero(n, _hero_shadow, down, moving, sim.hero_swing > 0 or sim.hero_work > 0 and sim.hero_gather >= 0, sim.hero_cold > 0)
		_hero_wet = not down and (_in_water(_pred.pos_sub.x, _pred.pos_sub.y) if _pred.active else _in_water(sim.hero_x, sim.hero_y))
	else:
		var moving: bool = _pred.moving if _pred.active else (h.x != h.prev_x or h.y != h.prev_y)
		_pose_hero(n, _hero_shadow, h.down > 0, moving, h.swing > 0 or h.work > 0 and h.gather >= 0, h.cold > 0)
		_hero_wet = h.down <= 0 and (_in_water(_pred.pos_sub.x, _pred.pos_sub.y) if _pred.active else _in_water(h.x, h.y))
	if absf(hero_face.x) > 0.01:
		_hero_left = hero_face.x < 0
	_face(n, _hero_left)
	_wet(n, _hero_shadow, _hero_wet, 0)
	# v0.2.3 polish: a hero aboard a vessel is drawn by the vessel layer's boat, not standing at the dock it left
	# (sim.hero_riding: "views hide the hero"). Hidden after _pose_hero, which shows the shadow again.
	_hero_riding = hero_out or me >= 0 and sim.has_method("hero_riding") and sim.hero_riding(me)
	n.visible = not _hero_riding
	if _hero_riding:
		_hero_shadow.visible = false

# --- Swimming (swim lane): a hero in water shows waist-deep (the sprite clipped at the water line and sunk to it),
# bobbing gently, with a ripple ring round the waist (_hero_extras). Derived from the hero's tile, so every player
# sees every hero swim with no extra state on the wire.
const HERO_WAIST := 12.0         # art px above the feet where the water line cuts the hero
var _hero_wet := false
var hero_out := false             # SPACE: my hero is not on the planet I look at (main.hero_away)
var _hero_riding := false        # v0.2.3 polish: my hero is aboard a vessel (hidden, no extras)
static var _wet_mat: ShaderMaterial = null

static func wet_material() -> ShaderMaterial:
	if _wet_mat == null:
		var sh := Shader.new()
		sh.code = "shader_type canvas_item;\nuniform float cut = -12.0;\nvarying float wl_y;\n" \
			+ "void vertex() { wl_y = VERTEX.y; }\nvoid fragment() { if (wl_y > cut) { discard; } }\n"
		_wet_mat = ShaderMaterial.new()
		_wet_mat.shader = sh
		_wet_mat.set_shader_parameter("cut", -HERO_WAIST)
	return _wet_mat

func _in_water(x: int, y: int) -> bool:
	return sim.world.tile(x >> 8, y >> 8) == Defs.Terrain.WATER

func _wet(n: AnimatedSprite2D, sh: Sprite2D, wet: bool, phase: int) -> void:
	if wet:
		n.material = wet_material()
		n.position.y += HERO_WAIST + roundf(sin(Time.get_ticks_msec() * 0.004 + phase) * 1.2)
		sh.visible = false
	elif n.material != null:
		n.material = null

## One hero's pose (mine and every other player's: the same art and animations).
func _pose_hero(n: AnimatedSprite2D, sh: Sprite2D, down: bool, moving: bool, attacking: bool, cold: bool) -> void:
	sh.visible = not down
	if down:
		_play(n, "idle")
		n.rotation = PI * 0.5
		n.modulate = Color(0.6, 0.6, 0.6)
	else:
		n.rotation = 0.0
		if attacking:
			_play(n, "attack")
		else:
			_play(n, "walk" if moving else "idle")
		n.modulate = Color(0.75, 0.88, 1.0) if cold else Color.WHITE

## My Hero when I am not pid 0 in a shared world; null = read the compat fields (single player, or I am pid 0: they
## are player 0's live values between steps).
func _my_hero():
	return sim.players[me].hero if me > 0 and me < sim.players.size() else null

# --- MP: the other heroes, every hero's name, every colony's owner standard (lane mp-view-a) ----------------------
# Reached only from update_sprites / _draw when MeView.is_mp(sim); the pools grow once and are reused every frame.

## Every present hero's name in its owner colour, on its own CanvasLayer (2: above the night grade, under the HUD,
## follow_viewport: the same world coordinates as this overlay, like citizen_view's CitizenLabels).
class HeroNames extends Node2D:
	var cv
	func _process(_d: float) -> void:
		var on: bool = cv._name_n > 0 and cv.is_visible_in_tree()   # a CanvasLayer does not inherit world_root's visibility
		if cv._names_layer.visible != on:
			cv._names_layer.visible = on
	func _draw() -> void:
		cv._draw_names(self)

## Size the scratch and name tables to the player count; make the name layer once.
func _ensure_mp() -> void:
	if _hv.size() != HV_N:
		_hv.resize(HV_N)
	var n: int = sim.players.size()
	if _name_txt.size() < n:
		_name_pos.resize(n)
		_name_col.resize(n)
		_name_w.resize(n)
		_name_pid.resize(n)
		_name_src.resize(n)
		_name_txt.resize(n)
	if _names == null:
		_names_layer = CanvasLayer.new()
		_names_layer.name = "HeroNames"
		_names_layer.layer = 2
		_names_layer.follow_viewport_enabled = true
		add_child(_names_layer)
		_names = HeroNames.new()
		_names.cv = self
		_names_layer.add_child(_names)

## One hero's values into _hv (HV_* order). pid 0 reads the compat fields (player 0's live values, as MeView does);
## any other pid reads its Hero once.
func _read_hero(pid: int) -> void:
	if pid == 0:
		_hv[HV_X] = sim.hero_x
		_hv[HV_Y] = sim.hero_y
		_hv[HV_PX] = sim.prev_x
		_hv[HV_PY] = sim.prev_y
		_hv[HV_DOWN] = sim.hero_down
		_hv[HV_SWING] = sim.hero_swing
		_hv[HV_WORK] = sim.hero_work
		_hv[HV_GATHER] = sim.hero_gather
		_hv[HV_COLD] = sim.hero_cold
		_hv[HV_HP] = sim.hero_hp
		return
	var h = sim.players[pid].hero
	_hv[HV_X] = h.x
	_hv[HV_Y] = h.y
	_hv[HV_PX] = h.prev_x
	_hv[HV_PY] = h.prev_y
	_hv[HV_DOWN] = h.down
	_hv[HV_SWING] = h.swing
	_hv[HV_WORK] = h.work
	_hv[HV_GATHER] = h.gather
	_hv[HV_COLD] = h.cold
	_hv[HV_HP] = h.hp

## The other present heroes (same art and poses as mine), interpolated prev -> x/y by the frame alpha and wrapped
## next to the camera; offline heroes are parked. Also queues every present hero's name plate (mine first).
func _update_others() -> void:
	_ensure_mp()
	_mp_shown = true
	var n: int = sim.players.size()
	while _others.size() < n - 1:
		var nr := {"n": _anim("hero", "idle"), "sh": art.make_sprite("shadow/m"), "left": false, "p": Vector2.ZERO,
			"on": false, "hp": 0, "down": 0, "swing": 0, "wet": false}
		ysort.add_child(nr.n)
		shadows.add_child(nr.sh)
		_others.append(nr)
	_name_n = 0
	if hero_node.visible and me >= 0 and me < n:
		_plate(me, hero_node.position)
	var k := 0
	var ex = MeView.explore(sim, me)   # PvP fog: another hero draws (rig and name) only inside my live vision
	for pid in n:
		if pid == me or k >= _others.size() or not MeView.present(sim, pid):
			continue
		_read_hero(pid)
		if not MeView.sees_live(ex, _hv[HV_X] / Defs.SUB, _hv[HV_Y] / Defs.SUB):
			continue                     # its rig stays free (parked below with the unused ones)
		if sim.has_method("hero_riding") and sim.hero_riding(pid):
			continue                     # v0.2.3 polish: aboard a vessel (the boat is drawn, not the hero at the dock)
		var r: Dictionary = _others[k]
		k += 1
		var dx: int = Defs.wrap_delta_sub(_hv[HV_X], _hv[HV_PX])
		var fx: float = _hv[HV_PX] + dx * alpha
		var fy: float = lerpf(_hv[HV_PY], _hv[HV_Y], alpha)
		var p := Vector2(near_x(fx / SUB_PER_PX) - origin.x, fy / SUB_PER_PX - origin.y).round()
		var nd: AnimatedSprite2D = r.n
		var sh: Sprite2D = r.sh
		nd.position = p
		sh.position = p
		nd.visible = true
		if dx != 0:
			r.left = dx < 0
		_pose_hero(nd, sh, _hv[HV_DOWN] > 0, dx != 0 or _hv[HV_Y] != _hv[HV_PY],
			_hv[HV_SWING] > 0 or _hv[HV_WORK] > 0 and _hv[HV_GATHER] >= 0, _hv[HV_COLD] > 0)
		_face(nd, r.left)
		r.wet = _hv[HV_DOWN] <= 0 and _in_water(_hv[HV_X], _hv[HV_Y])
		_wet(nd, sh, r.wet, pid)
		r.p = p
		r.on = true
		r.hp = _hv[HV_HP]
		r.down = _hv[HV_DOWN]
		r.swing = _hv[HV_SWING]
		_plate(pid, p)
	while k < _others.size():
		_park(_others[k])
		k += 1
	_names.queue_redraw()

func _park(r: Dictionary) -> void:
	r.on = false
	r.n.visible = false
	r.sh.visible = false

## Queue a name plate over a hero's foot. The label (MeView.label) and its width are rebuilt only when the name changes.
func _plate(pid: int, foot: Vector2) -> void:
	var nm: String = sim.players[pid].name
	if _name_txt[pid] == "" or _name_src[pid] != nm:
		_name_src[pid] = nm
		_name_txt[pid] = MeView.label(sim, pid)
		_name_w[pid] = float(PixelFont.text_width(_name_txt[pid]))
	_name_pos[_name_n] = (foot + Vector2(0, -NAME_LIFT)).round()
	_name_col[_name_n] = MeView.color(sim, pid)
	_name_pid[_name_n] = pid
	_name_n += 1

## HeroNames._draw: the queued plates, outlined pixel font at a fixed screen size (like the citizen tags).
func _draw_names(ci: CanvasItem) -> void:
	if _name_n == 0:
		return
	var s := GameTheme.ui_scale
	var inv := 1.0 / maxf(zoom, 0.01)
	var fs := PixelFont.size_for(s)
	var font := PixelFont.get_font_outlined()
	var marks: Array = wp_markers.mark_rects() if wp_markers != null else []
	var xf := ci.get_global_transform_with_canvas() if not marks.is_empty() else Transform2D.IDENTITY
	for i in _name_n:
		var pid := _name_pid[i]
		var at: Vector2 = _name_pos[i]
		if not marks.is_empty():
			# Lane letters-int: a plate over a waypoint pin or its name/distance steps aside (screen px, then back).
			var sp: Vector2 = xf * at
			var w: float = _name_w[pid] * s
			var off := plate_spot(Rect2(sp.x - w * 0.5, sp.y - fs, w, fs + s), marks, 2.0 * s)
			if off != Vector2.ZERO:
				at = (xf.affine_inverse() * (sp + off)).round()
		ci.draw_set_transform(at, 0.0, Vector2(inv, inv))
		ci.draw_string(font, Vector2(-_name_w[pid] * s * 0.5, 0.0), _name_txt[pid], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, _name_col[i])
	ci.draw_set_transform(Vector2.ZERO)

## Lane letters-int: where a name plate's box (screen px) goes so it meets none of `marks`: as is, else just right
## of the marks it meets, else just left, else just above; all blocked = right. Returns the offset to add.
static func plate_spot(box: Rect2, marks: Array, gap: float) -> Vector2:
	var hit := Rect2()
	for m: Rect2 in marks:
		if m.intersects(box):
			hit = m if hit.size == Vector2.ZERO else hit.merge(m)
	if hit.size == Vector2.ZERO:
		return Vector2.ZERO
	var tries := [Vector2(hit.end.x + gap - box.position.x, 0.0), Vector2(hit.position.x - gap - box.end.x, 0.0),
		Vector2(0.0, hit.position.y - gap - box.end.y)]
	for t: Vector2 in tries:
		var b := Rect2(box.position + t, box.size)
		var free := true
		for m: Rect2 in marks:
			if m.intersects(b):
				free = false
				break
		if free:
			return t
	return tries[0]

## Each colony's owner standard (OwnerArt: a flag in the owner's colour) planted behind its landing crate. PvP fog:
## a rival's standard only once I have explored its crate's tile.
func _update_flags() -> void:
	for pid in sim.players.size():
		var c = sim.players[pid].colony
		var f = _flags.get(pid)
		if c == null or pid != _fog_mine and not _fog_tile(-1 - pid, c.home.x, c.home.y):
			if f != null:
				f.visible = false
			continue
		if f == null:
			f = Sprite2D.new()
			f.centered = false
			f.offset = -Vector2(OwnerArt.BANNER_ORIGIN)
			ysort.add_child(f)
			_flags[pid] = f
		var tex := OwnerArt.banner(MeView.color(sim, pid))
		if f.texture != tex:
			f.texture = tex
		f.position = _tile_pos(c.home.x, c.home.y) + FLAG_AT
		f.visible = true

## Leaving MP (or a reset): park every extra; the pools stay for the next shared world.
func _hide_mp() -> void:
	_mp_shown = false
	for r in _others:
		_park(r)
	for pid in _flags:
		_flags[pid].visible = false
	_name_n = 0
	if _names_layer != null:
		_names_layer.visible = false

## Embers at campfires, butterflies by day near the hero, leaves from trees in view (refreshed 2x/s).
func _update_ambient(delta: float) -> void:
	if ambient == null:
		return
	var cam_local := Vector2(cam_ux - origin.x, hero_pos.y)
	if _amb_anchor == Vector2.INF or absf(cam_ux - _amb_anchor.x) > 1200.0 or absf(hero_pos.y + origin.y - _amb_anchor.y) > 900.0:
		_amb_anchor = Vector2(cam_ux, hero_pos.y + origin.y)
		ambient.reset()
		ambient.add_butterflies(Vector2(40, -30), 2)
		ambient.add_butterflies(Vector2(-90, 50), 2)
	ambient.position = (_amb_anchor - origin).round()
	# The sun and the weather where the camera looks (sun and weather off: the shared clock and storm, as before).
	var cam_tx := floori(cam_ux / TPX)
	var stormy: bool = sim.storm_t > 0 or (sim.weather_on
		and Weather.stormy(Weather.cell_at(sim, cam_tx, floori((hero_pos.y + origin.y) / TPX))))
	ambient.night = sim.is_night_at(cam_tx) or stormy
	ambient.day_frac = float(sim.local_time_at(cam_tx)) / Defs.DAY_TICKS   # lane look-lk6: the dawn mist follows the clock
	ambient.storm = stormy
	ambient.live_weather = sim.weather_on   # lane small-10: the real weather draws its own rain and snow
	_amb_t -= delta
	if _amb_t > 0.0:
		return
	_amb_t = 0.5
	ambient.clear_sources()
	var view := Rect2(cam_local - Vector2(700, 400), Vector2(1400, 800))
	if MeView.is_mp(sim):   # MP: every colony's campfires (the view still centres on MY hero: hero_pos)
		for pid in sim.players.size():
			var pc = sim.players[pid].colony
			if pc != null:
				_add_embers(pc, view, pid != _fog_mine)
	elif sim.colony != null:
		_add_embers(sim.colony, view)
	if objects != null:
		for p in objects.canopies_in(view, 8):
			ambient.add_leaf_source(p - ambient.position, 14.0)
	if ambient.mist_target() > 0.0:
		_add_mist()
	elif not _mist_kind.is_empty():
		_mist_kind.clear()          # each dawn reads the ground afresh

## Lane look-lk6: the dawn mist's source cells in view. Each Ambient.MIST_CELL cell is classed once (cached for the
## morning) from 5 tiles: water or low open land at its centre, and whether the other one lies 2 tiles N, S, E or W.
## Unexplored cells are skipped (and not cached), so no mist hints at land the fog hides.
var _mist_kind := {}              # Vector2i world cell -> Ambient.MistKind
const MIST_LOW := [Defs.Terrain.GRASS, Defs.Terrain.SAND, Defs.Terrain.DIRT, Defs.Terrain.FARMLAND, Defs.Terrain.CROP,
	Defs.Terrain.RIPE, Defs.Terrain.STUMP, Defs.Terrain.GRAVEL]

func _add_mist() -> void:
	var r: Rect2 = ambient.view_rect()
	if r.size == Vector2.ZERO:
		return
	var o: Vector2 = ambient.position + origin          # ambient local px -> unwrapped world px
	var c := Ambient.MIST_CELL
	var ex = sim.get("explore")
	if ex != null and MeView.is_mp(sim):
		ex = MeView.explore(sim, me)
	if _mist_kind.size() > 4096:
		_mist_kind.clear()
	for cy in range(floori((r.position.y + o.y) / c), floori((r.end.y + o.y) / c) + 1):
		for cx in range(floori((r.position.x + o.x) / c), floori((r.end.x + o.x) / c) + 1):
			var cell := Vector2i(cx, cy)
			var k: int = _mist_kind.get(cell, -1)
			if k < 0:
				k = _mist_kind_at(cell, ex)
				if k < 0:
					continue
				_mist_kind[cell] = k
			if k > 0:
				ambient.add_mist_cell((Vector2(cell) + Vector2(0.5, 0.5)) * c - o, cell, k)

func _mist_kind_at(cell: Vector2i, ex) -> int:
	var tx := floori((cell.x + 0.5) * Ambient.MIST_CELL / TPX)
	var ty := floori((cell.y + 0.5) * Ambient.MIST_CELL / TPX)
	if ex != null and not ex.is_explored(tx, ty):
		return -1
	var t: int = sim.world.tile(tx, ty)
	var wet := t == Defs.Terrain.WATER
	if not wet and not MIST_LOW.has(t):
		return Ambient.MistKind.NONE
	var shore := false
	for d: Vector2i in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
		shore = shore or ((sim.world.tile(tx + d.x, ty + d.y) == Defs.Terrain.WATER) != wet)
	if wet:
		return Ambient.MistKind.SHORE_WATER if shore else Ambient.MistKind.OPEN_WATER
	return Ambient.MistKind.SHORE_LAND if shore else Ambient.MistKind.FIELD

func _add_embers(c, view: Rect2, fog := false) -> void:
	for b in c.buildings:
		if b.done and b.kind == "campfire" and not (fog and not _bld.has(b.id)):   # PvP fog: a rival fire only if drawn
			var f := _building_foot(b)
			if view.has_point(f):
				ambient.add_embers(f + Vector2(0, -14) - ambient.position)

func _lerp_pos(a: Dictionary) -> Vector2:
	var fx: float = a.px + Defs.wrap_delta_sub(a.x, a.px) * alpha
	var fy: float = lerpf(a.py, a.y, alpha)
	return Vector2(near_x(fx / SUB_PER_PX) - origin.x, fy / SUB_PER_PX - origin.y)

# --- Overlay -----------------------------------------------------------------------------------------

func _draw() -> void:
	if sim == null:
		return
	if MeView.is_mp(sim):   # MP: every colony's build bars, stocks and colonist health (a rival's under my fog)
		_fog_ex = MeView.explore(sim, me)
		var mine := me if me >= 0 and me < sim.players.size() else 0
		for pid in sim.players.size():
			var pc = sim.players[pid].colony
			if pc == null:
				continue
			if pid == mine:
				_draw_colony_marks(pc)
			else:
				_draw_rival_marks(pc)
	elif sim.colony != null:
		_draw_colony_marks(sim.colony)
	for cr in sim.creatures.list:
		var full: int = Defs.GRAZER_HP if cr.k == Defs.Creature.GRAZER else Defs.STALKER_HP
		if cr.hp < full:
			_bar(_lerp_pos(cr).round() + Vector2(0, -34), float(cr.hp) / full, Color(0.95, 0.35, 0.3))
	_draw_hero_extras()
	var h = _my_hero()   # my gather bar (null = the compat fields, as always)
	var gather: int = sim.hero_gather if h == null else h.gather
	if gather >= 0 and not hero_out:
		var t := Defs.key_tile(gather)
		var tp := _tile_pos(t.x, t.y)
		var f := float(sim.hero_work if h == null else h.work) / Defs.HERO_WORK_TICKS
		draw_rect(Rect2(tp + Vector2(2, -8), Vector2(28, 6)), Color(0.11, 0.09, 0.16, 0.8))
		draw_rect(Rect2(tp + Vector2(4, -6), Vector2(24.0 * f, 2)), Color(1.0, 0.85, 0.3))
	if ghost_kind != "":
		var d: Dictionary = Defs.bdef(ghost_kind)
		var gp := _tile_pos(ghost_tile.x, ghost_tile.y)
		var gs: Vector2i = d.size if ghost_lv < 0 else Levels.size(ghost_kind, ghost_lv)
		var size := Vector2(gs) * TPX
		if d.has("radius"):
			_draw_radius(ghost_tile, gs, int(d.radius), Color(1, 1, 1, 0.35))
		var name := ghost_sprite(ghost_kind, ghost_lv)
		if art.has(name):
			var src: Rect2 = Rect2(art.regions[name])
			var foot := gp + Vector2(size.x * 0.5, size.y - 1)
			draw_texture_rect_region(art.atlas, Rect2(foot - Vector2(art.origin(name)), src.size), src, Color(1, 1, 1, 0.6))
		elif SpaceView.draws(ghost_kind):
			var gt := SpaceView.ghost()
			if not gt.is_empty():
				draw_texture(gt[0], gp + Vector2(size.x * 0.5, size.y - 1) + gt[1], Color(1, 1, 1, 0.6))
		draw_rect(Rect2(gp, size), Color(0.3, 1.0, 0.4, 0.22) if ghost_ok else Color(1.0, 0.25, 0.2, 0.35))
		draw_rect(Rect2(gp, size), Color(0.3, 1.0, 0.4) if ghost_ok else Color(1.0, 0.3, 0.2), false, 2.0)

## v0.2.4 wire: the sprite of `kind` held at level lv (-1 = its base): the level's art (LevelsLadder.sprite_name), or
## the nearest lower level whose art is built (levels_view's atlas builds the rest lazily), never the L1 icon of a level.
func ghost_sprite(kind: String, lv: int) -> String:
	if not Levels.has_levels(kind):
		return Art.building_sprite(kind)
	var l := lv if lv >= 0 else Levels.base_level(kind)
	var want := LevelsLadder.sprite_name(Levels.look({"kind": kind, "lv": l}), kind)
	if want.begins_with("lv/") and not art.has(want) and levels_view != null and levels_view.atlas != null:
		return levels_view.atlas.resolve(Levels.family(kind), l, kind)
	return want

## One colony's building marks and its colonists' health bars.
func _draw_colony_marks(c) -> void:
	# perf-city: marks wholly off screen are not drawn (the selected building's work-area outline always is). The
	# picture on screen is the same; MARK_MARGIN covers the bars and icons drawn just outside a footprint.
	var vr := _view_rect()
	for b in c.buildings:
		if b.id == selected_id or vr.intersects(Rect2(_tile_pos(b.x, b.y), Vector2(b.w, b.h) * TPX)):
			_draw_building_marks(b)
	for a in c.agents:
		if a.inside or not a.down and a.hp >= Defs.COLONIST_HP:
			continue                     # no bar to draw (checked before the position: most colonists are well)
		var p := _lerp_pos(a).round()
		if a.down:
			_bar(p + Vector2(0, -26), float(a.hp) / Defs.COLONIST_HP, Color(0.95, 0.3, 0.25))
		elif a.hp < Defs.COLONIST_HP:
			_bar(p + Vector2(0, -34), float(a.hp) / Defs.COLONIST_HP, Color(0.4, 0.9, 0.4))

const MARK_MARGIN := 48.0

## The screen in this node's coordinates, grown by MARK_MARGIN (for culling the overlay marks).
func _view_rect() -> Rect2:
	var vr: Rect2 = get_global_transform_with_canvas().affine_inverse() * get_viewport_rect()
	return vr.grow(MARK_MARGIN)

## MP, PvP fog: a rival colony's marks, only on its drawn buildings (explored: update_sprites made them) and over its
## colonists in my live vision.
func _draw_rival_marks(c) -> void:
	for b in c.buildings:
		if _bld.has(b.id):
			_draw_building_marks(b)
	for a in c.agents:
		if a.inside or not a.down and a.hp >= Defs.COLONIST_HP:
			continue
		if not MeView.sees_live(_fog_ex, a.x / Defs.SUB, a.y / Defs.SUB):
			continue
		var p := _lerp_pos(a).round()
		if a.down:
			_bar(p + Vector2(0, -26), float(a.hp) / Defs.COLONIST_HP, Color(0.95, 0.3, 0.25))
		else:
			_bar(p + Vector2(0, -34), float(a.hp) / Defs.COLONIST_HP, Color(0.4, 0.9, 0.4))

## Small health bar centred above a point (ink frame, like the HUD).
func _bar(at: Vector2, f: float, col: Color) -> void:
	draw_rect(Rect2(at + Vector2(-12, 0), Vector2(24, 6)), Color(0.11, 0.09, 0.16, 0.85))
	draw_rect(Rect2(at + Vector2(-10, 2), Vector2(20.0 * clampf(f, 0.0, 1.0), 2)), col)

## The heroes' swing arcs and health bars: mine (compat fields at N=1 / pid 0), then the other present heroes (MP).
func _draw_hero_extras() -> void:
	var h = _my_hero()
	if _hero_riding:
		pass
	elif h == null:
		_hero_extras((hero_pos + _pred_px).round(), hero_face, sim.hero_down, sim.hero_swing, sim.hero_hp, _hero_wet)
	else:
		_hero_extras((hero_pos + _pred_px).round(), hero_face, h.down, h.swing, h.hp, _hero_wet)
	for r in _others:   # empty at N=1
		if r.on:
			_hero_extras(r.p, Vector2.LEFT if r.left else Vector2.RIGHT, r.down, r.swing, r.hp, r.wet)

func _hero_extras(at: Vector2, face: Vector2, down: int, swing: int, hp: int, wet: bool = false) -> void:
	if down > 0:
		return
	if wet:              # swimming: a ripple ring at the water line and a wake ring spreading from it
		var ph := fposmod(Time.get_ticks_msec() * 0.0009, 1.0)
		draw_set_transform(at + Vector2(0, -1), 0.0, Vector2(1.0, 0.38))
		draw_arc(Vector2.ZERO, 15.0 + 8.0 * ph, 0.0, TAU, 28, Color(0.86, 0.95, 1.0, 0.45 * (1.0 - ph)), 2.0)
		draw_arc(Vector2.ZERO, 11.0, 0.0, TAU, 24, Color(0.86, 0.95, 1.0, 0.85), 2.4)
		draw_set_transform(Vector2.ZERO)
		at.y += HERO_WAIST   # the health bar rides down with the sunk sprite
	if swing > 0:
		var f := 1.0 - float(swing) / 6.0
		var ang := face.angle()
		draw_arc(at + Vector2(0, -14), 24.0, ang - 1.1 + f * 0.6, ang + 0.5 + f * 0.6, 10, Color(1, 1, 0.85, 0.9 - f * 0.6), 3.0)
	if hp < Defs.HERO_HP:
		_bar(at + Vector2(0, -40), float(hp) / Defs.HERO_HP, Color(0.4, 0.9, 0.4))

func _draw_building_marks(b: Dictionary) -> void:
	var p := _tile_pos(b.x, b.y)
	var size := Vector2(b.w, b.h) * TPX
	var d: Dictionary = Defs.bdef(b.kind)
	if not b.done:
		var cost: Array = d.cost
		var need := 0
		var got := 0
		for r in cost.size():
			need += int(cost[r])
			got += int(b.delivered[r])
		var supply := 1.0 if need == 0 else float(got) / need
		var built := float(b.progress) / (int(d.build) * 100)
		var y := size.y + 2
		draw_rect(Rect2(p + Vector2(2, y), Vector2(size.x - 4, 10)), Color(0.11, 0.09, 0.16, 0.85))
		draw_rect(Rect2(p + Vector2(4, y + 2), Vector2((size.x - 8) * supply, 2)), Color(0.93, 0.66, 0.29))
		draw_rect(Rect2(p + Vector2(4, y + 6), Vector2((size.x - 8) * built, 2)), Color(0.45, 0.85, 0.35))
	else:
		# Output pile (right) and input stock (left): one icon per kind of good held.
		var i := 0
		for r in Defs.RES_COUNT:
			if b.out[r] > 0:
				_icon(r, p + Vector2(size.x - 18 - i * 14, size.y - 16))
				i += 1
		var j := 0
		for r in Defs.RES_COUNT:
			if b.inp[r] > 0:
				_icon(r, p + Vector2(2 + j * 14, size.y - 16))
				j += 1
	if b.id == selected_id:
		draw_rect(Rect2(p - Vector2(2, 2), size + Vector2(4, 4)), Color(1, 0.95, 0.4), false, 2.0)
		if d.has("radius"):
			_draw_radius(Vector2i(b.x, b.y), d.size, int(d.radius), Color(1, 0.95, 0.4, 0.5))

var _icon_src: Array = []        # resource index -> atlas Rect2 of its icon (or an empty Rect2)

func _icon(r: int, at: Vector2) -> void:
	if _icon_src.is_empty():
		for i in Defs.RES_COUNT:
			var name: String = "icon/" + Defs.RES_NAMES[i]
			_icon_src.append(Rect2(art.regions[name]) if art.regions.has(name) else Rect2())
	var src: Rect2 = _icon_src[r]
	if src.size.x > 0.0:
		draw_texture_rect_region(art.atlas, Rect2(at, Vector2(16, 16)), src)

## Outline of a building's work area (radius in tiles around its centre tile).
func _draw_radius(top_left: Vector2i, size: Vector2i, radius: int, col: Color) -> void:
	var cx := top_left.x + size.x / 2
	var cy := top_left.y + size.y / 2
	var p := _tile_pos(cx - radius, cy - radius)
	draw_rect(Rect2(p, Vector2(2 * radius + 1, 2 * radius + 1) * TPX), col, false, 2.0)
