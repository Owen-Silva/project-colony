extends Node2D
## Lane v022-tr-views (transport plan lane H): boats and planes moving in the world, read-only over sim.transport
## (sim/transport/API.md). One node, added by colony_view.attach; each frame it pulls the camera from its parent
## (colony_view: sim, origin, cam_ux, alpha, me) and places a pooled sprite per vessel in the view:
## - boats (river barge, cargo ship) sit in the y-sorted world on the water, mirrored to their heading, with a
##   water shadow on the shadow layer;
## - planes fly the straight air leg ABOVE the world (z PLANE_Z, over the fog and selection), climbing and descending
##   over CLIMB_TILES at each end, turned to the heading, with their silhouette on the ground below; a plane on the
##   runway is drawn on the ground like a boat;
## - migrant ships (transport.arrivals) sail in from open water to the harbour over DT.ARRIVE_TICKS.
## Fog: someone else's vessel shows only where I see live (MeView.sees_live); my own always shows, and under fog it
## also gets an x-ray copy (GHOST_Z, over the fog) so I can follow it. x wraps: each vessel is drawn at the copy
## nearest the camera. Hover: a card (CanvasLayer 2, GameTooltip) naming kind, owner, what it carries (hero / N new
## arrivals / cargo), where it goes and when it gets there. Others' cards say only kind, owner and moving/docked
## (the courier rule: what a rival ships is private).
## Art: game/art/vessel_art.gd, era toys baked at 8 facings (the layer swaps the facing's textures; no rotation or
## mirroring), a wake / soft ground shadow per facing, and pooled funnel smoke on ships under way.
## Tests set the fields and call update_view directly (tests/test_vessel_layer.gd).

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Lines = preload("res://sim/transport/lines.gd")
const VesselArt = preload("res://game/art/vessel_art.gd")
const MeView = preload("res://game/me_view.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const CrewSail = preload("res://sim/crew_sail.gd")   # v0.2.3 crew boats: a sailing colonist draws as a barge
const LinesPanel = preload("res://ui/transport/lines_panel.gd")   # fs-final: eta_text in game hours
const Contract = preload("res://ui/contract.gd")

const TPX := Defs.TILE_PX
const WPX := float(Defs.WORLD_W * Defs.TILE_PX)
const VIEW_PAD := 96.0             # px round the view: a vessel just off screen is placed too (no pop-in)
const GHOST_Z := 2                 # x-ray copy of my own vessel under fog: over world_fog (z 1)
const GHOST_ALPHA := 0.62
const PLANE_Z := 3                 # a flying plane: over the world, the fog and the selection
const ALT_MAX := 40.0              # px a plane flies above its shadow at cruise
const CLIMB_TILES := 6.0           # tiles of climb after take-off and of descent before landing
const SUN := Vector2(0.45, 0.35)   # shadow offset per px of altitude (down-right, like the world's shadows)
const ARRIVE_FROM := 18            # tiles out to sea a migrant ship starts from (longest water run, capped)
const HOVER_LAYER := 2
const CREW_KEY := 1 << 28           # crew boats: key = CREW_KEY + pid * 2^20 + colonist id (vessels / arrivals stay below)

## Tests / tools: a Transport stand-in (else sim.transport).
static var transport_override = null

static func transport_of(s):
	if transport_override != null:
		return transport_override
	if s == null:
		return null
	return s.get(&"transport")

class Craft extends RefCounted:
	var node: Node2D                # boats: in ysort; planes: in this layer (z switches ground / air)
	var body: Sprite2D
	var flag: Sprite2D
	var ghost: Node2D
	var gbody: Sprite2D
	var gflag: Sprite2D
	var sh: Sprite2D                # on the shadow layer
	var air := false                # pool class: plane (layer child) or boat (ysort child)
	var kind := -1
	var pid := -1
	var stamp := 0
	var rec: Dictionary = {}        # the vessel (or arrival) record drawn this frame
	var arrival := false
	var fi := -1                    # facing 0..7 (VesselArt.facing_of; kept while docked / parked)
	var smoke: AnimatedSprite2D     # ships: funnel smoke (made with the craft, pooled with it)
	var alt := 0.0
	var hkey := -1

var cv                              # game/colony_view.gd (the parent in game; null in tests)
var main                            # game/main.gd (mouse_override, fog_hides_at), found once
var sim
var ysort: Node2D
var shadows: Node2D
var origin_x := 0.0
var origin_y := 0.0
var alpha := 1.0
var me := 0
var mouse_local := Vector2.INF      # tests: hover point in layer-local px (INF = the real mouse)

var shown_count := 0                # vessels drawn this frame
var ghost_count := 0                # x-ray copies drawn this frame
var work_frames := 0
var last_usec := 0
var worst_usec := 0

var _looks := {}                    # kind -> 8 facings of {body, flag, org, shadow, sh_org} (VesselArt.textures)
var _live := {}                     # key (vessel id, or -arrival id) -> Craft
var _free_boat: Array = []
var _free_air: Array = []
var _all: Array = []
var _frame := 0
var _view := Rect2()
var _cam_ux := 0.0
var _ghosts: Node2D
var _air: Node2D
var _from := {}                     # harbour port id -> Vector2 start tile of its migrant ships (cached)
var _hover_layer: CanvasLayer
var _hover_box: PanelContainer
var _hover_label: Label
var _hover_key := 0
var _hover_at := Vector2.INF
var _hover_sec := -1

func _ready() -> void:
	var p := get_parent()
	if p != null and &"cam_ux" in p and &"origin" in p:
		cv = p
	var n: Node = p
	while n != null:
		if n.has_method(&"fog_hides_at"):
			main = n
			break
		n = n.get_parent()

func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		if _hover_layer != null:
			_hover_layer.visible = false
		_hover_key = 0

func _exit_tree() -> void:
	for c: Craft in _all:
		for n in [c.node, c.sh]:
			if is_instance_valid(n):
				(n as Node).queue_free()

## In game: pull the camera from colony_view (main fills it just before, in main._process).
func _process(_delta: float) -> void:
	if cv == null or not is_visible_in_tree():
		return
	sim = cv.sim
	if ysort == null:
		ysort = cv.ysort
	if shadows == null:
		shadows = cv.shadows
	origin_x = cv.origin.x
	origin_y = cv.origin.y
	me = int(cv.me)
	var ct := get_global_transform_with_canvas()
	var k := ct.get_scale().x
	if k <= 0.0:
		return
	var vs := get_viewport().get_visible_rect().size
	var mid := ct.affine_inverse() * (vs * 0.5)
	update_view(float(cv.cam_ux), mid.y + origin_y, vs / k, float(cv.alpha))

## Per frame: camera centre in unwrapped world px, the view size in world px and the clock's alpha.
func update_view(cam_ux: float, cam_y: float, vp: Vector2, p_alpha: float = 1.0) -> void:
	var tr = transport_of(sim)
	var crews := _crew_cols()
	if (tr == null or (tr.vessels.is_empty() and tr.arrivals.is_empty())) and _live.is_empty() and crews.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	alpha = p_alpha
	work_frames += 1
	_frame += 1
	shown_count = 0
	ghost_count = 0
	if tr != null and ysort != null:
		if _looks.is_empty():
			_build_looks()
		_cam_ux = cam_ux
		_view = Rect2((cam_ux - vp.x * 0.5 - VIEW_PAD) / TPX, (cam_y - vp.y * 0.5 - VIEW_PAD) / TPX,
			(vp.x + VIEW_PAD * 2.0) / TPX, (vp.y + VIEW_PAD * 2.0) / TPX)
		var ex = MeView.explore(sim, me)
		var tf := float(sim.tick) - 1.0 + alpha
		for id in tr.vessels:
			var v: Dictionary = tr.vessels[id]
			var p := Vessel.pos_of(v, tf)
			var nx := _near_x(p.x * TPX)
			if not _view.has_point(Vector2(nx / TPX, p.y)):
				continue
			var mine := int(v.pid) == me
			var live := MeView.sees_live(ex, floori(p.x), floori(p.y))
			if not mine and not live:
				continue
			_show(int(id), v, false, Vector2(nx - origin_x, p.y * TPX - origin_y), _head_of(v, tf),
				_alt_of(v, tf), mine and not live)
		for a: Dictionary in tr.arrivals:
			_show_arrival(tr, a, tf, ex)
	if not crews.is_empty() and ysort != null:
		if _looks.is_empty():
			_build_looks()
		_show_crews(crews, cam_ux, cam_y, vp)
	_sweep()
	_update_hover()
	last_usec = Time.get_ticks_usec() - t0
	worst_usec = maxi(worst_usec, last_usec)

## Colonies that may have a colonist at sea (any outpost: crews only sail to island claims).
func _crew_cols() -> Array:
	var out: Array = []
	if sim == null:
		return out
	var ps = sim.get(&"players")
	if ps is Array and not ps.is_empty():
		for q in ps:
			var c = q.get(&"colony") if q is Object else null    # test fakes carry no colony
			if c != null and c.has_method(&"op_count") and c.op_count() > 0:
				out.append(c)
	else:
		var c = sim.get(&"colony")
		if c != null and c.has_method(&"op_count") and c.op_count() > 0:
			out.append(c)
	return out

## v0.2.3 crew boats (lane v023-crewsail): every colonist crossing to / from an island claim, as a small barge with
## the colonist aboard (the colonist sprite rides at the same spot). Mine always; others' where I see live.
func _show_crews(crews: Array, cam_ux: float, cam_y: float, vp: Vector2) -> void:
	_cam_ux = cam_ux
	_view = Rect2((cam_ux - vp.x * 0.5 - VIEW_PAD) / TPX, (cam_y - vp.y * 0.5 - VIEW_PAD) / TPX,
		(vp.x + VIEW_PAD * 2.0) / TPX, (vp.y + VIEW_PAD * 2.0) / TPX)
	var ex = MeView.explore(sim, me)
	var tf := float(sim.tick) - 1.0 + alpha
	for col in crews:
		var pid := int(col.pid)
		for a: Dictionary in col.agents:
			if not a.has("sv"):
				continue
			var rec := CrewSail.view_rec(a, pid)
			if rec.is_empty():
				continue
			var p := Vessel.pos_of(rec, tf)
			var nx := _near_x(p.x * TPX)
			if not _view.has_point(Vector2(nx / TPX, p.y)):
				continue
			var mine := pid == me
			var live := MeView.sees_live(ex, floori(p.x), floori(p.y))
			if not mine and not live:
				continue
			_show(CREW_KEY + (pid << 20) + int(a.id), rec, false, Vector2(nx - origin_x, p.y * TPX - origin_y),
				Vessel.heading_of(rec, tf), 0.0, mine and not live)

## Is colonist `id` of player `pid` drawn in a crew boat this frame (tests)?
func crew_shown(pid: int, id: int) -> bool:
	return _live.has(CREW_KEY + (pid << 20) + id)

## New game / load: drop every vessel (ids start over).
func reset() -> void:
	for k in _live.keys():
		_release(_live[k])
	_live.clear()
	_from.clear()
	if _hover_layer != null:
		_hover_layer.visible = false
	_hover_key = 0

func pool_size() -> int:
	return _all.size()

## Is vessel `id` drawn this frame (tests)? Arrivals use -id.
func shown(id: int) -> bool:
	return _live.has(id)

## The drawn node of vessel `id` (tests / shot tools), or null.
func node_of(id: int) -> Node2D:
	return (_live[id] as Craft).node if _live.has(id) else null

func ghost_of(id: int) -> Node2D:
	return (_live[id] as Craft).ghost if _live.has(id) else null

func shadow_of(id: int) -> Sprite2D:
	return (_live[id] as Craft).sh if _live.has(id) else null

## The x copy nearest the camera (unwrapped world px).
func _near_x(wx: float) -> float:
	return _cam_ux + fposmod(wx - _cam_ux + WPX * 0.5, WPX) - WPX * 0.5

## The heading a vessel is drawn facing: its travel over a window of 1.5 tiles each way (so a staircase of
## diagonal steps reads as one diagonal), ZERO when not sailing (keep the facing).
static func _head_of(v: Dictionary, tf: float) -> Vector2:
	var h := Vessel.heading_of(v, tf)
	if h == Vector2.ZERO:
		return h
	var win := 1.5 * maxf(1.0, float(v.tpt))
	var d := Vessel.pos_of(v, tf + win) - Vessel.pos_of(v, tf - win)
	var ww := float(Defs.WORLD_W)
	d.x = fposmod(d.x + ww * 0.5, ww) - ww * 0.5
	return d.normalized() if d.length_squared() > 1e-6 else h

## A plane's height over its shadow: climbs over the first CLIMB_TILES of the leg, lands over the last.
static func _alt_of(v: Dictionary, tf: float) -> float:
	if not VesselArt.is_air(int(v.kind)) or int(v.st) != Vessel.ST_SAILING:
		return 0.0
	var c := Vessel.cum_of(v)
	if c.is_empty():
		return 0.0
	var total := float(c[c.size() - 1])
	var tpt := maxf(1.0, float(v.tpt))
	var dt := clampf(tf - float(v.t0), 0.0, total)
	var d := minf(dt, total - dt) / tpt
	return ALT_MAX * smoothstep(0.0, CLIMB_TILES, d)

# --- Vessels ------------------------------------------------------------------------------------------------

func _show(key: int, rec: Dictionary, arrival: bool, ground: Vector2, head: Vector2, alt: float, xray: bool) -> void:
	var kind := int(rec.get("kind", DT.V_SHIP))
	var air := VesselArt.is_air(kind)
	var c: Craft = _live.get(key)
	if c != null and c.air != air:
		_release(c)
		_live.erase(key)
		c = null
	if c == null:
		c = _take(air)
		_live[key] = c
	c.stamp = _frame
	c.rec = rec
	c.arrival = arrival
	shown_count += 1
	var fi := VesselArt.facing_of(head, c.fi)
	if kind != c.kind or fi != c.fi:
		c.kind = kind
		c.fi = fi
		_skin(c)
	var pid := int(rec.pid)
	if pid != c.pid:
		c.pid = pid
		var tint := MeView.color(sim, pid)
		c.flag.modulate = tint
		c.gflag.modulate = tint
	ground = ground.round()
	if air:
		c.alt = alt
		var at := (ground - Vector2(0.0, alt)).round()
		var z := PLANE_Z if alt > 0.0 else 0
		if c.node.z_index != z:
			c.node.z_index = z
		if c.node.position != at:
			c.node.position = at
			c.ghost.position = at
		var sp := (ground + SUN * alt + Vector2(2.0, 2.0)).round()
		if c.sh.position != sp:
			c.sh.position = sp
	else:
		if c.node.position != ground:
			c.node.position = ground
			c.ghost.position = ground
			c.sh.position = ground
		if c.smoke == null and kind == DT.V_SHIP:
			c.smoke = VesselArt.smoke_sprite(c.node)
		if c.smoke != null:
			VesselArt.pose_smoke(c.smoke, kind, c.fi, head != Vector2.ZERO, key)
	if not c.node.visible or not c.sh.visible:   # a new craft's node starts visible, its shadow hidden
		c.node.visible = true
		c.sh.visible = true
	# a flying plane of mine is already over the fog; the ghost is for what the fog would hide
	var g := xray and not (air and alt > 0.0)
	if c.ghost.visible != g:
		c.ghost.visible = g
	if g:
		ghost_count += 1

## A migrant ship: sails from open water to the harbour berth over the last ARRIVE_TICKS before t1.
func _show_arrival(tr, a: Dictionary, tf: float, ex) -> void:
	var pr = tr.ports.get(int(a.port))
	if pr == null:
		return
	var berth: Vector2i = pr.berth
	var to := Vector2(float(posmod(berth.x, Defs.WORLD_W)) + 0.5, float(berth.y) + 0.5)
	var from := _arrive_from(tr, int(a.port), berth)
	var f := clampf(1.0 - (float(a.t1) - tf) / float(DT.ARRIVE_TICKS), 0.0, 1.0)
	var dx := float(Defs.wrap_dx(int(round(to.x - 0.5)), int(round(from.x - 0.5))))
	var p := Vector2(fposmod(from.x + dx * f, float(Defs.WORLD_W)), lerpf(from.y, to.y, f))
	var nx := _near_x(p.x * TPX)
	if not _view.has_point(Vector2(nx / TPX, p.y)):
		return
	var mine := int(a.pid) == me
	var live := MeView.sees_live(ex, floori(p.x), floori(p.y))
	if not mine and not live:
		return
	var head := Vector2(dx, to.y - from.y)
	_show(-int(a.id), a, true, Vector2(nx - origin_x, p.y * TPX - origin_y), head.normalized() if f < 1.0 else Vector2.ZERO,
		0.0, mine and not live)

## Where a harbour's migrant ships come from: the longest open-water run of the 8 directions (up to ARRIVE_FROM
## tiles), once per harbour. No world (tests) or no water: straight out from the south-east.
func _arrive_from(_tr, port_id: int, berth: Vector2i) -> Vector2:
	if _from.has(port_id):
		return _from[port_id]
	var best := Vector2i(1, 1)
	var best_n := -1
	var w = sim.get(&"world") if sim != null else null
	if w != null and w.has_method(&"terrain_peek"):
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1),
				Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
			var n := 0
			while n < ARRIVE_FROM:
				var t := berth + d * (n + 1)
				if int(w.terrain_peek(posmod(t.x, Defs.WORLD_W), t.y)) != Defs.Terrain.WATER:
					break
				n += 1
			if n > best_n:
				best_n = n
				best = d
	var run := ARRIVE_FROM if best_n < 0 else maxi(best_n, 4)
	var s := berth + best * run
	var out := Vector2(float(posmod(s.x, Defs.WORLD_W)) + 0.5, float(s.y) + 0.5)
	_from[port_id] = out
	return out

# --- Hover ------------------------------------------------------------------------------------------------

static func owner_text(s, pid: int, viewer: int) -> String:
	return "Your colony" if pid == viewer else "%s's colony" % MeView.label(s, pid)

## lane fs-final: a boat's time in the HUD clock's game hours ("about 3 hours"), the same words as the lines panel.
static func eta_text(ticks: int) -> String:
	return LinesPanel.eta_text(ticks)

## What a vessel carries: "your hero", "Player 2's hero", "N new arrivals", "40 bread, 20 wool"; [] = nothing.
static func cargo_parts(s, rec: Dictionary, viewer: int, arrival: bool) -> PackedStringArray:
	var out := PackedStringArray()
	if arrival:
		var n := int(rec.get("n", 0))
		out.append("%d new arrival%s" % [n, "" if n == 1 else "s"])
		return out
	var h := int(rec.get("hero", 0))
	if h > 0:
		out.append("your hero" if h - 1 == viewer else "%s's hero" % MeView.label(s, h - 1))
	var hold: Array = rec.get("hold", [])
	for i in hold.size():
		var n := int(hold[i])
		if n > 0 and i < Defs.RES_NAMES.size():
			out.append(Contract.amount(n, i))
	return out

static func port_name(tr, port_id: int) -> String:
	var pr = tr.ports.get(port_id) if tr != null else null
	return String(DT.PORT_NAMES.get(int(pr.kind), "port")) if pr != null else "port"

## The hover card's lines for vessel (or arrival) `rec` as `viewer` sees it at sim tick `tick`.
static func hover_lines(s, tr, rec: Dictionary, viewer: int, tick: int, arrival: bool) -> PackedStringArray:
	var kind := int(rec.get("kind", DT.V_SHIP))
	var vd := DT.vdef(kind)
	var nm := String(vd.get("name", "Vessel"))
	var pid := int(rec.pid)
	var mine := pid == viewer
	var out := PackedStringArray([nm, owner_text(s, pid, viewer)])
	if rec.has("crew"):        # v0.2.3 crew boats: a colonist crossing to / from an island claim
		out[0] = "Crew boat"
		if mine:
			out.append("A colonist crossing to work")
			out.append("Lands in %s" % eta_text(int(rec.t1) - tick))
		else:
			out.append("Sailing")
		return out
	var air := bool(vd.get("air", false))
	if arrival:
		out.append("Carrying %s" % ", ".join(cargo_parts(s, rec, viewer, true)) if mine else "Bringing settlers")
		out.append("Sailing to the %s" % port_name(tr, int(rec.port)))
		if mine:
			out.append("Arrives in %s" % eta_text(int(rec.t1) - tick))
		return out
	var st := int(rec.st)
	var moving := st == Vessel.ST_SAILING
	if not mine:
		out.append(("Flying" if air else "Sailing") if moving else ("On the ground" if air else "Docked"))
		return out
	var parts := cargo_parts(s, rec, viewer, false)
	out.append("Carrying %s" % ", ".join(parts) if not parts.is_empty() else "Empty")
	if moving:
		out.append("%s to the %s" % ["Flying" if air else "Sailing", port_name(tr, int(rec.get("to", 0)))])
		out.append("Arrives in %s" % eta_text(int(rec.t1) - tick))
	else:
		var here := port_name(tr, int(rec.get("at", 0)))
		match st:
			Vessel.ST_LOADING:
				out.append("Loading at the %s" % here)
			Vessel.ST_UNLOADING:
				out.append("Unloading at the %s" % here)
			_:
				out.append("Waiting at the %s" % here)
				var why := int(rec.get("wait", 0))
				if why == Lines.R_NO_CREW and tr.has_method("wait_text"):
					out.append(tr.wait_text(s, rec))   # v023-freight4: "Waiting for crew: 1 of 3" (the live count)
				elif why != 0:
					out.append(Lines.reason_text(why, kind))
	return out

func _make_hover() -> void:
	_hover_layer = CanvasLayer.new()
	_hover_layer.name = "VesselHover"
	_hover_layer.layer = HOVER_LAYER
	_hover_layer.visible = false
	add_child(_hover_layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.apply(root)
	_hover_layer.add_child(root)
	_hover_box = PanelContainer.new()
	_hover_box.theme_type_variation = &"GameTooltip"
	_hover_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_hover_box)
	_hover_label = Label.new()
	GameTheme.set_font(_hover_label, 1)
	_hover_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_box.add_child(_hover_label)

## The vessel under the mouse (front-most: flying planes, then the lowest hull) gets the card.
func _update_hover() -> void:
	if _live.is_empty():
		if _hover_layer != null and _hover_layer.visible:
			_hover_layer.visible = false
		_hover_key = 0
		return
	var vp := get_viewport()
	var scr := Vector2.ZERO
	var mp := mouse_local
	var view := vp.get_visible_rect().size if vp != null else Vector2(1e9, 1e9)   # tests: no viewport
	var can := mouse_local != Vector2.INF
	if can:
		scr = get_global_transform_with_canvas() * mouse_local
	elif main != null and main.mouse_override != null:
		scr = main.mouse_override
		can = Rect2(Vector2.ZERO, view).has_point(scr)
	elif vp != null:
		scr = vp.get_mouse_position()
		can = Rect2(Vector2.ZERO, view).has_point(scr)
	if can and mouse_local == Vector2.INF:
		mp = get_global_transform_with_canvas().affine_inverse() * scr
	var hit_key := 0
	var hit: Craft = null
	var hit_rank := -INF
	var fogged: bool = can and main != null and main.fog_hides_at(scr)
	if can:
		for key in _live:
			var c: Craft = _live[key]
			var flying := c.air and c.alt > 0.0
			if fogged and not flying and not c.ghost.visible:
				continue
			var ok := VesselArt.hit_of(c.kind, c.fi).has_point(mp - c.node.position)
			var rank := c.node.position.y + (100000.0 if flying else 0.0)
			if ok and rank > hit_rank:
				hit_rank = rank
				hit = c
				hit_key = int(key)
	if hit != null and _hover_layer == null:
		_make_hover()
	if _hover_layer == null:
		_hover_key = 0
		return
	if hit != null:
		var tick := int(sim.tick)
		var sec := tick / Defs.TICK_RATE
		var hk := int(hit.rec.get("st", 0)) * 7 + me * 131
		if hit_key != _hover_key or sec != _hover_sec or hk != hit.hkey:
			hit.hkey = hk
			_hover_sec = sec
			_hover_label.text = "\n".join(hover_lines(sim, transport_of(sim), hit.rec, me, tick, hit.arrival))
			_hover_box.reset_size()
			_hover_at = Vector2.INF
	_hover_key = hit_key
	var on := hit != null
	if _hover_layer.visible != on:
		_hover_layer.visible = on
	if on and scr != _hover_at:
		_hover_at = scr
		_hover_box.position = _hover_pos(scr, _hover_box.size, view)

static func _hover_pos(at: Vector2, sz: Vector2, view: Vector2) -> Vector2:
	var m := GameTheme.px(2)
	var p := at + Vector2(GameTheme.px(9), -sz.y - GameTheme.px(5))
	if p.y < m:
		p.y = at.y + GameTheme.px(12)
	p.x = clampf(p.x, m, maxf(m, view.x - sz.x - m))
	p.y = clampf(p.y, m, maxf(m, view.y - sz.y - m))
	return p.round()

func hover_text() -> String:
	return _hover_label.text if hover_shown() else ""

func hover_shown() -> bool:
	return _hover_layer != null and _hover_layer.visible and _hover_key != 0

# --- Pool ---------------------------------------------------------------------------------------------

func _build_looks() -> void:
	for kind: int in VesselArt.kinds():
		_looks[kind] = VesselArt.textures(kind)

func _skin(c: Craft) -> void:
	var lk: Dictionary = (_looks.get(c.kind, _looks.get(DT.V_SHIP)) as Array)[maxi(c.fi, 0)]
	var off: Vector2 = -lk.org
	for sp: Sprite2D in [c.body, c.gbody]:
		sp.texture = lk.body
		sp.offset = off
	for sp: Sprite2D in [c.flag, c.gflag]:
		sp.texture = lk.flag
		sp.offset = off
	c.sh.texture = lk.shadow
	c.sh.offset = -(lk.sh_org as Vector2)

func _take(air: bool) -> Craft:
	if _ghosts == null:
		_ghosts = Node2D.new()
		_ghosts.name = "VesselXray"
		_ghosts.z_index = GHOST_Z
		_ghosts.modulate = Color(1.0, 1.0, 1.0, GHOST_ALPHA)
		add_child(_ghosts)
		_air = Node2D.new()
		_air.name = "VesselAir"
		add_child(_air)
	var pool: Array = _free_air if air else _free_boat
	if not pool.is_empty():
		return pool.pop_back()
	var c := Craft.new()
	c.air = air
	c.node = Node2D.new()
	c.node.name = ("Plane_%d" if air else "Boat_%d") % _all.size()
	if air:
		_air.add_child(c.node)
	else:
		ysort.add_child(c.node)
	c.body = _sprite(c.node)
	c.flag = _sprite(c.node)
	c.ghost = Node2D.new()
	_ghosts.add_child(c.ghost)
	c.gbody = _sprite(c.ghost)
	c.gflag = _sprite(c.ghost)
	c.sh = Sprite2D.new()
	c.sh.centered = false
	c.sh.visible = false
	if shadows != null:
		shadows.add_child(c.sh)
	else:
		add_child(c.sh)
		move_child(c.sh, 0)
	_all.append(c)
	return c

func _sprite(parent: Node2D) -> Sprite2D:
	var sp := Sprite2D.new()
	sp.centered = false
	parent.add_child(sp)
	return sp

func _sweep() -> void:
	var gone: Array = []
	for k in _live:
		if (_live[k] as Craft).stamp != _frame:
			gone.append(k)
	for k in gone:
		_release(_live[k])
		_live.erase(k)

func _release(c: Craft) -> void:
	c.node.visible = false
	c.ghost.visible = false
	c.sh.visible = false
	c.rec = {}
	c.hkey = -1
	c.fi = -1
	c.alt = 0.0
	if c.smoke != null:
		VesselArt.pose_smoke(c.smoke, c.kind, 0, false, 0)
	(_free_air if c.air else _free_boat).append(c)
