extends Node2D
## Other civilizations' trade caravans walking to your storage and home again (lane trade, 2026-12-05). View
## only: reads sim.trade (caravans, version) and never writes sim state. Multiplayer: every player's caravans
## (each walks to its own colony; tracks keyed (pid << 32) + caravan id) under MY fog (MeView.explore(sim, me)).
##
## Walkers (traders with a cloak in their civ's colour, pack oxen or, for aliens, pack beetles, carts pulled
## by an ox; art: game/art/caravan_art.gd, names `caravan/...`) are pooled Node2Ds in main's y-sort parent
## (`ysort`, like colonists), placed by their foot point; their ground shadows are Sprite2Ds in THIS node
## (main adds it right after civ_layer: above terrain + decor, under the y-sorted world). A walker faces right;
## facing left = node scale.x -1 (mirrors the sprite, the ox/cart offsets and the cloak together).
##
## The column. The sim moves the caravan's head (trade.pos_of); this layer lays the walkers out behind it on
## ONE outbound clock T (0 = leaving the capital, far = at the approach point, far + near = at your storage
## door), so the column never bunches or teleports between legs: walker i stands at T_head - gap_i on the way
## in, parks at T_door - gap_i during the swap, and on the way back walks the same track the other way at
## T_door - gap_i - (time since leaving): the column turns round (the tail leads), like a real caravan.
## Gaps come from each walker's length (a cart + ox is long), not a fixed spacing. Positions on the track are
## evaluated with trade.pos_of on two cached virtual legs (the straight far road and the real path).
##
## Rules: only walkers on live vision cells are shown (`sim.explore.is_live`: the map-fog rule for foreign
## things); a walker still inside its capital (T <= 0) is hidden; x wraps east-west (nearest copy to the
## camera, like game/civ_layer.gd); walk frames advance with the distance walked, so 3x speed walks 3x faster
## and a parked caravan stands still.
## Cost: per frame, one int compare (trade.version) + per caravan a culling test of the column's span (two
## lerps on the far road, a cached box near your colony); walkers are computed only for caravans whose column
## touches the view. No caravan on screen = no node work at all.
##
## By sea / air (v0.2.3 views, lane v023-views2): a sea caravan (cv.mode, cv.sea: sim/trade.gd) walks from its
## capital to its shore (cv.sea[0], "out"), sails / flies the route ("sail", "sailb": Trade.vessel_mode), lands at
## the port's land tile and walks the usual approach ("in", "trade", "back"). On "sail" / "sailb" every walker is
## aboard (hidden) and a Ride (below: game/vessel_layer.gd's art and pose) is drawn at Trade.pos_of instead: a
## ship faces its heading (mirrored), a plane is rotated to the straight line it flies and climbs / lands like
## the vessel layer's planes (shadow under it, over the world while airborne). While the column walks the
## approach the vessel waits docked at the berth (cv.sea's last point), and walkers not yet ashore stay hidden.
## Rides follow the same rules as walkers (live vision only, x wrap, culled to the view, pooled).

const Defs = preload("res://sim/defs.gd")
const Trade = preload("res://sim/trade.gd")
const Art = preload("res://game/art/art.gd")
const P = preload("res://game/art/palette.gd")
const MeView = preload("res://game/me_view.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const VesselArt = preload("res://game/art/vessel_art.gd")

const TPX := Defs.TILE_PX
const WPX := float(Defs.WORLD_W * Defs.TILE_PX)
const VIEW_PAD := 64.0             # px round the view: walkers just off screen are placed too (no pop-in)
const GAP_PX := 5.0                # px between neighbours in the column
## Half length along the road (px) of each kind (art: trader 19 px canvas, ox / beetle 34, cart 40 + its ox).
const HALF := {"trader": 6.0, "pack": 15.0, "cart": 25.0}
## Px walked per animation frame, and frame counts.
const STRIDE := {"trader": 6.0, "pack": 5.0, "cart": 5.0}
## A cart walker: its ox stands OX_DX px ahead of the walker's foot, the cart's axle CART_DX behind (shafts
## 26 px long from the axle reach the ox's shoulders).
const OX_DX := 9.0
const CART_DX := -10.0
const TELEPORT_PX := 96.0          # a jump this big (load, seam copy change) restarts the walk cycle
const LEGS := ["out", "in", "trade", "back", "home", "sail", "sailb"]
const L_SAIL := 5                  # LEGS index of "sail" ("sailb" = 6): the column is aboard a Ride
## The head trader's pennant (drawn here in code, civ colour): a pole over the trader's back with a pennant
## streaming behind. Caravans always read as trade (pennant, pack animals, carts, civ cloaks), never as the
## migrant groups that also come from other civs (those walk as plain people). Pole foot = FLAG_FOOT from the
## trader's feet (behind the back, mirrored with the walker).
const FLAG_W := 11
const FLAG_H := 26
const FLAG_FOOT := Vector2(-3, -7)

## One pooled walker: a y-sorted node with one or two sprites, plus its shadow(s) in this layer.
class Walker extends RefCounted:
	var kind := ""
	var node: Node2D
	var body: Sprite2D             # trader / pack animal / cart
	var over: Sprite2D             # trader: cloak (civ colour); cart: the ox pulling it
	var sh: Sprite2D
	var sh2: Sprite2D              # cart: the ox's shadow
	var flag: Sprite2D             # trader: the caravan's pennant (shown on the head trader only)
	var dist := 0.0                # px walked (frame clock)
	var last := Vector2.INF
	var key := -1                  # caravan id * 64 + member index while placed
	var stamp := 0                 # frame it was last placed
	var look := ""                 # texture set key (variant, species): re-texture only on change
	var frame := -1

## A caravan's track on the outbound clock (rebuilt when trade.version moves).
class Track extends RefCounted:
	var id := 0
	var cv: Dictionary
	var far: Dictionary            # virtual leg "out": capital -> approach point, t0 0, t1 far_dur
	var near = null                # virtual leg "in": approach point -> door along the path (null while unknown)
	var pts := PackedVector2Array()   # the path's tiles (wrapped), approach point first: cached for _near_at
	var end_face := 1
	var far_dur := 1.0
	var far_box := Rect2()         # tiles, the whole far road (x unwrapped round the capital)
	var leg := 0                   # LEGS index of cv.leg (no String work per frame)
	var t0 := 0.0
	var near_dur := 1.0
	var near_box := Rect2()        # tiles, x unwrapped round the approach point
	var kinds: Array = []          # [[kind, index], ...] head first (the sim's column order)
	var gaps: PackedFloat32Array   # ticks behind the head on the outbound clock
	var looks: Array = []          # per member: [variant / pack kind, species]
	var tint := Color.WHITE        # cloak colour
	var src = null                 # MP only: the player's trade object this track reads (null = sim.trade)
	var flag_key := ""             # pennant texture key (tint)
	var ride := 0                  # sea caravan: DT.M_SHIP / M_PLANE (cv.mode), 0 = by land
	var berth := Vector2.ZERO      # sea caravan: the berth (cv.sea's last point, tile centre)
	var dock_head := Vector2.RIGHT # sea caravan: heading while docked (the route's last leg)

## A ship or plane carrying a caravan (sail legs) or a letter (game/courier_layer.gd: vessel couriers), drawn with
## the vessel layer's art and pose (game/vessel_layer.gd _show): boats in the y-sort parent at their ground point
## (mirrored to face their heading, the wake under them), planes in the host layer's air node, rotated to their
## heading, PLANE_Z over the world while airborne, shadow offset by the sun.
class Ride extends RefCounted:
	var node: Node2D
	var body: Sprite2D
	var flag: Sprite2D
	var ghost: Node2D              # x-ray copy (only with an x-ray parent: couriers)
	var gbody: Sprite2D
	var gflag: Sprite2D
	var sh: Sprite2D
	var air := false               # pool class: plane (host child) or boat (ysort child)
	var kind := -1
	var tint := Color(0, 0, 0, 0)
	var face := 1.0                # boats: 1 = right, -1 = left
	var rot := 0.0                 # planes: rotation
	var alt := 0.0
	var stamp := 0
	var hkey := -1                 # courier hover text key
	var data: Dictionary = {}      # the caravan / courier drawn this frame (sim's dict; read only)

## A pool of Rides for one layer. place() each frame (stamp = frame), then sweep().
class Rides extends RefCounted:
	const PLANE_Z := 3             # = game/vessel_layer.gd: a flying plane over the world, the fog and the selection
	const ALT_MAX := 40.0
	const CLIMB_TILES := 6.0
	const SUN := Vector2(0.45, 0.35)
	static var _looks := {}        # kind -> {body, flag, org, shadow, sh_org} (built once, shared by every layer)
	var host: Node2D
	var ysort: Node2D
	var xray: Node2D               # x-ray parent (null = no ghosts)
	var air_root: Node2D
	var live := {}                 # key -> Ride
	var free_boat: Array = []
	var free_air: Array = []
	var all: Array = []
	var frame := 0
	var shown := 0                 # rides placed this frame

	func _init(p_host: Node2D, p_ysort: Node2D, p_xray: Node2D = null) -> void:
		host = p_host
		ysort = p_ysort
		xray = p_xray

	## A plane's height over its shadow `since` ticks into a flight of `total` ticks at `tpt` ticks per tile:
	## climbs over the first CLIMB_TILES, lands over the last (vessel_layer._alt_of).
	static func alt_at(since: float, total: float, tpt: float) -> float:
		var dt := clampf(since, 0.0, total)
		return ALT_MAX * smoothstep(0.0, CLIMB_TILES, minf(dt, total - dt) / maxf(1.0, tpt))

	## Heading between two positions in tiles (x wrapped).
	static func head_of(a: Vector2, b: Vector2) -> Vector2:
		var w := float(Defs.WORLD_W)
		return Vector2(fposmod(b.x - a.x + w * 0.5, w) - w * 0.5, b.y - a.y)

	## Hover hit (layer-local px): planes a circle round the drawn plane, boats their hit box (mirrored).
	static func hits(r: Ride, p: Vector2) -> bool:
		var d := p - r.node.position
		if r.air:
			return d.length() <= VesselArt.HIT_PLANE.size.x * 0.5
		d.x *= r.face
		return VesselArt.hit_of(r.kind).has_point(d)

	## Top of the drawn vessel above its node (px, negative): where a label goes.
	static func top_of(r: Ride) -> float:
		return VesselArt.HIT_PLANE.position.y if r.air else VesselArt.hit_of(r.kind).position.y

	## Place ride `key` (vessel kind, flag tint) at `ground` (host px), heading `head` (zero = keep the last),
	## `alt` px up (planes). `ghost`: show the x-ray copy (not for an airborne plane: it is over the fog already).
	func place(key: int, kind: int, tint: Color, ground: Vector2, head: Vector2, alt: float, ghost: bool, data: Dictionary) -> Ride:
		var air := VesselArt.is_air(kind)
		var r: Ride = live.get(key)
		if r != null and r.air != air:
			_release(r)
			live.erase(key)
			r = null
		if r == null:
			r = _take(air)
			live[key] = r
		r.stamp = frame
		r.data = data
		shown += 1
		if kind != r.kind:
			r.kind = kind
			_skin(r)
		if tint != r.tint:
			r.tint = tint
			r.flag.modulate = tint
			if r.gflag != null:
				r.gflag.modulate = tint
		ground = ground.round()
		if air:
			if head != Vector2.ZERO:
				r.rot = head.angle() + PI * 0.5
			r.alt = alt
			var at := (ground - Vector2(0.0, alt)).round()
			var z := PLANE_Z if alt > 0.0 else 0
			if r.node.z_index != z:
				r.node.z_index = z
			if r.node.position != at or r.node.rotation != r.rot:
				r.node.position = at
				r.node.rotation = r.rot
				if r.ghost != null:
					r.ghost.position = at
					r.ghost.rotation = r.rot
			var sp := (ground + SUN * alt + Vector2(2.0, 2.0)).round()
			if r.sh.position != sp or r.sh.rotation != r.rot:
				r.sh.position = sp
				r.sh.rotation = r.rot
		else:
			if head.x > 0.05:
				r.face = 1.0
			elif head.x < -0.05:
				r.face = -1.0
			if r.node.position != ground or r.node.scale.x != r.face:
				r.node.position = ground
				r.node.scale.x = r.face
				r.sh.position = ground
				if r.ghost != null:
					r.ghost.position = ground
					r.ghost.scale.x = r.face
		if not r.node.visible or not r.sh.visible:
			r.node.visible = true
			r.sh.visible = true
		if r.ghost != null:
			var g := ghost and not (air and alt > 0.0)
			if r.ghost.visible != g:
				r.ghost.visible = g
		return r

	## Hide and pool the rides not placed this frame.
	func sweep() -> void:
		var gone: Array = []
		for k in live:
			if (live[k] as Ride).stamp != frame:
				gone.append(k)
		for k in gone:
			_release(live[k])
			live.erase(k)

	func clear() -> void:
		for k in live:
			_release(live[k])
		live.clear()

	## The host is leaving the tree: free the boats it put in the y-sort parent (planes, shadows and ghosts are
	## under the host and go with it).
	func free_nodes() -> void:
		for r: Ride in all:
			if not r.air and is_instance_valid(r.node):
				r.node.queue_free()

	static func _build_looks() -> void:
		var built := VesselArt.build()
		for kind in built:
			var lk: Dictionary = built[kind]
			var body: Image = lk.img
			var org := Vector2(lk.org)
			var air := VesselArt.is_air(int(kind))
			var sh: Image = VesselArt.shadow_of(lk) if air else VesselArt.wake(body.get_width() - 6)
			var sh_org := org if air else Vector2(sh.get_width() * 0.5, 5.0)
			_looks[int(kind)] = {"body": ImageTexture.create_from_image(body), "flag": ImageTexture.create_from_image(lk.flag),
				"org": org, "shadow": ImageTexture.create_from_image(sh), "sh_org": sh_org}

	func _skin(r: Ride) -> void:
		if _looks.is_empty():
			_build_looks()
		var lk: Dictionary = _looks.get(r.kind, _looks.get(DT.V_SHIP))
		var off: Vector2 = -lk.org
		for sp in [r.body, r.gbody]:
			if sp != null:
				sp.texture = lk.body
				sp.offset = off
		for sp in [r.flag, r.gflag]:
			if sp != null:
				sp.texture = lk.flag
				sp.offset = off
		r.sh.texture = lk.shadow
		r.sh.offset = -(lk.sh_org as Vector2)

	func _take(air: bool) -> Ride:
		if air_root == null:
			air_root = Node2D.new()
			air_root.name = "RideAir"
			host.add_child(air_root)
		var pool: Array = free_air if air else free_boat
		if not pool.is_empty():
			return pool.pop_back()
		var r := Ride.new()
		r.air = air
		r.node = Node2D.new()
		r.node.name = ("RidePlane_%d" if air else "RideBoat_%d") % all.size()
		if air:
			air_root.add_child(r.node)
		else:
			ysort.add_child(r.node)
		r.body = _sprite(r.node)
		r.flag = _sprite(r.node)
		if xray != null:
			r.ghost = Node2D.new()
			r.ghost.visible = false
			xray.add_child(r.ghost)
			r.gbody = _sprite(r.ghost)
			r.gflag = _sprite(r.ghost)
		r.sh = Sprite2D.new()
		r.sh.centered = false
		r.sh.visible = false
		host.add_child(r.sh)
		host.move_child(r.sh, 0)          # under the x-ray copies and the air node
		all.append(r)
		return r

	static func _sprite(parent: Node2D) -> Sprite2D:
		var sp := Sprite2D.new()
		sp.centered = false
		parent.add_child(sp)
		return sp

	func _release(r: Ride) -> void:
		r.node.visible = false
		r.sh.visible = false
		if r.ghost != null:
			r.ghost.visible = false
		r.data = {}
		r.hkey = -1
		r.face = 1.0
		r.rot = 0.0
		r.alt = 0.0
		(free_air if r.air else free_boat).append(r)

var main                           # game/main.gd (optional: tests set the fields below directly)
var sim
var ysort: Node2D
var origin_x := 0.0
var origin_y := 0.0
var alpha := 1.0                   # frame fraction between the last two ticks (main's clock)
var me := 0                        # MP-VIEW: my pid (pushed by main): whose fog hides walkers

# counters (bench / tests)
var caravans_drawn := 0
var walkers_shown := 0
var rides_shown := 0               # ships / planes carrying a caravan drawn this frame
var last_usec := 0
var worst_usec := 0

var _art = null
var _tex := {}                     # name -> Texture2D or null (missing art degrades to nothing)
var _tracks := {}                  # caravan id -> Track
var _ver := -1
var _trade_ref = null              # the trade object the tracks belong to (new game / load = new object)
var _live := {}                    # key -> Walker
var _free := {"trader": [], "pack": [], "cart": []}
var _all: Array = []               # every Walker ever made (pool size)
var _frame := 0
var _view := Rect2()               # view in tiles, x unwrapped (camera space)
var _cam_ux := 0.0
var _mp := false                   # this frame: two or more players (MeView.is_mp)
var _mp_ref: Array = []            # MP: per pid, the trade object the tracks were built from (empty = not built)
var _mp_ver := PackedInt64Array()  # MP: per pid, its trade.version at the last build
var _rides: Rides = null           # ships / planes of sea caravans (made on the first one)

func _exit_tree() -> void:
	for w: Walker in _all:
		if is_instance_valid(w.node):
			w.node.queue_free()
	if _rides != null:
		_rides.free_nodes()

## Pull what main knows (sim, y-sort parent, floating origin).
func _pull() -> void:
	if main == null:
		return
	sim = main.sim
	if ysort == null:
		ysort = main.ysort
	origin_x = main.chunks.origin_x
	origin_y = main.chunks.origin_y

## Per frame (main calls it next to civ_layer.update_view): camera centre in unwrapped world px, the view size
## in world px and the clock's interpolation alpha.
func update_view(cam_ux: float, cam_y: float, vp: Vector2, p_alpha: float = 1.0) -> void:
	_pull()
	alpha = p_alpha
	var t0 := Time.get_ticks_usec()
	_frame += 1
	caravans_drawn = 0
	walkers_shown = 0
	rides_shown = 0
	var tr_obj = sim.trade if sim != null else null
	var was_mp := _mp
	_mp = sim != null and MeView.is_mp(sim)
	if _mp != was_mp:
		_tracks.clear()                    # one player <-> several: tracks are keyed differently
		_ver = -1
		_trade_ref = null
		_mp_ref.clear()
	if tr_obj == null or ysort == null or ((_mp_empty() if _mp else tr_obj.caravans.is_empty()) and _live.is_empty()
			and (_rides == null or _rides.live.is_empty())):
		if not _tracks.is_empty():
			_tracks.clear()
			_ver = -1
			if _mp:
				_mp_ref.clear()
		last_usec = Time.get_ticks_usec() - t0
		return
	if _mp:
		if _mp_stale():
			_rebuild_mp()
	elif tr_obj != _trade_ref or int(tr_obj.version) != _ver:
		_rebuild(tr_obj)
	_cam_ux = cam_ux
	_view = Rect2((cam_ux - vp.x * 0.5 - VIEW_PAD) / TPX, (cam_y - vp.y * 0.5 - VIEW_PAD) / TPX,
		(vp.x + VIEW_PAD * 2.0) / TPX, (vp.y + VIEW_PAD * 2.0) / TPX)
	var tf := float(sim.tick) - 1.0 + alpha
	if _rides != null:
		_rides.frame = _frame
		_rides.shown = 0
	for id in _tracks:
		_place_caravan(_tracks[id], tf)
	_sweep()
	if _rides != null:
		_rides.sweep()
	last_usec = Time.get_ticks_usec() - t0
	worst_usec = maxi(worst_usec, last_usec)

## New game / load: drop every walker and track.
func reset() -> void:
	for key in _live.keys():
		_release(_live[key])
	_live.clear()
	if _rides != null:
		_rides.clear()
	_tracks.clear()
	_ver = -1
	_trade_ref = null
	_mp_ref.clear()

## Pool size (tests: stays bounded).
func pool_size() -> int:
	return _all.size()

## Ride pool size (tests: stays bounded).
func ride_pool_size() -> int:
	return _rides.all.size() if _rides != null else 0

## The ride node carrying caravan `cid` (tests / shot tools; single player keys), or null.
func ride_of(cid: int) -> Node2D:
	if _rides == null or not _rides.live.has(cid):
		return null
	return (_rides.live[cid] as Ride).node

## Is any walker of caravan `cid` drawn this frame (tests)?
func walkers_of(cid: int) -> int:
	var n := 0
	for key in _live:
		if int(key) / 64 == cid:
			n += 1
	return n

# --- Tracks -------------------------------------------------------------------------------------------

func _rebuild(tr_obj) -> void:
	_trade_ref = tr_obj
	_ver = int(tr_obj.version)
	var old := _tracks
	_tracks = {}
	for cv: Dictionary in tr_obj.caravans:
		if bool(cv.get("gone", false)):
			continue
		var tr: Track = old.get(int(cv.id))
		if tr == null:
			tr = Track.new()
			tr.id = int(cv.id)
			_column(tr_obj, cv, tr)
		_legs(tr_obj, cv, tr)
		_tracks[tr.id] = tr

## MP: no player has a caravan out.
func _mp_empty() -> bool:
	for p in sim.players:
		if p.trade != null and not p.trade.caravans.is_empty():
			return false
	return true

## MP: did any player's trade object or version move since the last build? (int compares, no allocation)
func _mp_stale() -> bool:
	var n: int = sim.players.size()
	if _mp_ref.size() != n:
		return true
	for pid in n:
		var t = sim.players[pid].trade
		if t != _mp_ref[pid] or (t != null and int(t.version) != _mp_ver[pid]):
			return true
	return false

## MP: every player's caravans, keyed (pid << 32) + caravan id (ids are per trade object, so they repeat
## across players); each track remembers its trade object (positions, far_ticks).
func _rebuild_mp() -> void:
	var n: int = sim.players.size()
	_mp_ref.resize(n)
	_mp_ver.resize(n)
	var old := _tracks
	_tracks = {}
	for pid in n:
		var t = MeView.trade(sim, pid)
		_mp_ref[pid] = t
		_mp_ver[pid] = int(t.version) if t != null else -1
		if t == null:
			continue
		for cv: Dictionary in t.caravans:
			if bool(cv.get("gone", false)):
				continue
			var id: int = (pid << 32) + int(cv.id)
			var tr: Track = old.get(id)
			if tr == null or tr.src != t:
				tr = Track.new()
				tr.id = id
				tr.src = t
				_column(t, cv, tr)
			_legs(t, cv, tr)
			_tracks[id] = tr

## Column order (the sim's: members()), gaps from each walker's length, looks.
func _column(tr_obj, cv: Dictionary, tr: Track) -> void:
	var cid := int(cv.civ)
	var info = sim.civs.civs.get(cid) if sim.civs != null else null
	var species := String(info.species) if info != null else "human"
	tr.tint = Color.hex((int(info.color) << 8) | 0xff) if info != null else Color(0.8, 0.7, 0.5)
	tr.flag_key = tr.tint.to_html(false)
	var px_per_tick := float(TPX) / float(Trade.FAR_TICKS_PER_TILE)   # the slower road: spacing never shrinks below GAP_PX
	var gap := 0.0
	var prev := ""
	for m in tr_obj.members(cv, float(cv.t0)):
		var kind := String(m[0])
		var idx := int(m[1])
		if prev != "":
			gap += (float(HALF[prev]) + float(HALF[kind]) + GAP_PX) / px_per_tick
		tr.kinds.append([kind, idx])
		tr.gaps.append(gap)
		var v := 2 if species != "human" else idx % 2
		tr.looks.append([v, species, "%s/%d/%s" % [kind, v, species]])
		prev = kind

## The two virtual legs of the outbound clock for the caravan's current leg.
func _legs(tr_obj, cv: Dictionary, tr: Track) -> void:
	tr.cv = cv
	var leg := String(cv.leg)
	tr.leg = maxi(0, LEGS.find(leg))
	tr.t0 = float(cv.t0)
	var from := Vector2i(int(cv.from[0]), int(cv.from[1]))
	var entry := Vector2i(int(cv.entry[0]), int(cv.entry[1]))
	var road_end := entry                  # where the far road ends: the approach entry, or their shore by sea / air
	tr.ride = int(cv.get("mode", 0)) if cv.has("sea") and not (cv.sea as Array).is_empty() else 0
	if tr.ride != 0:
		var sea: Array = cv.sea
		road_end = _tile_of(sea[0])
		var b := _tile_of(sea[sea.size() - 1])
		tr.berth = Vector2(b) + Vector2(0.5, 0.5)
		if sea.size() >= 2:
			var a := _tile_of(sea[sea.size() - 2])
			var h := Vector2(float(Defs.wrap_dx(b.x, a.x)), float(b.y - a.y))
			tr.dock_head = h if h != Vector2.ZERO else Vector2.RIGHT
	tr.far_box = Rect2(Vector2(from) + Vector2(0.5, 0.5), Vector2.ZERO).expand(
		Vector2(float(from.x + Defs.wrap_dx(road_end.x, from.x)) + 0.5, float(road_end.y) + 0.5)).grow(1.0)
	if leg == "out" or leg == "home":
		tr.far_dur = maxf(1.0, float(int(cv.t1) - int(cv.t0)))
	else:
		tr.far_dur = maxf(1.0, float(Trade.road_tiles(from, road_end) * int(tr_obj.far_ticks)))
	tr.far = {"leg": "out", "t0": 0, "t1": tr.far_dur, "from": cv.from, "entry": [road_end.x, road_end.y]}
	if leg == "out" or tr.leg >= L_SAIL:
		tr.near = null
		return
	if leg == "in" or leg == "back":
		tr.near_dur = maxf(1.0, float(int(cv.t1) - int(cv.t0)))
	else:
		tr.near_dur = float(maxi(1, Trade._path_steps(cv)) * Trade.NEAR_TICKS_PER_TILE)
	tr.near = {"leg": "in", "t0": 0, "t1": tr.near_dur, "entry": cv.entry, "path": cv.path, "door": cv.door}
	tr.pts = PackedVector2Array([Vector2(entry)])
	for k in cv.path:
		tr.pts.append(Vector2(Defs.key_tile(int(k))))
	if (cv.path as Array).is_empty():
		tr.pts.append(Vector2(float(cv.door[0]), float(cv.door[1])))
	var last := tr.pts[tr.pts.size() - 1]
	tr.end_face = 1 if Defs.wrap_dx(int(last.x), entry.x) >= 0 else -1
	var box := Rect2(Vector2(entry) + Vector2(0.5, 0.5), Vector2.ZERO)
	for p in tr.pts:
		box = box.expand(Vector2(float(entry.x + Defs.wrap_dx(int(p.x), entry.x)) + 0.5, p.y + 0.5))
	tr.near_box = box.grow(1.0)

## A route point (Vector2i, or [x, y] from a save) as a tile.
static func _tile_of(p) -> Vector2i:
	if p is Vector2i:
		return p
	if p is Vector2:
		return Vector2i(p)
	return Vector2i(int(p[0]), int(p[1]))

## Outbound clock of the head (out / in) or of the door end of the column (trade / back / home), and the sign
## the walkers' time runs with: +1 walking in (walker i at T - gap_i), -1 walking home (the column turned round).
func _clock(tr: Track, tf: float) -> Vector2:
	var since := tf - tr.t0
	var whole := tr.far_dur + tr.near_dur
	match tr.leg:
		0:
			return Vector2(clampf(since, 0.0, tr.far_dur), 1.0)
		1:
			return Vector2(tr.far_dur + clampf(since, 0.0, tr.near_dur), 1.0)
		2:
			return Vector2(whole, 0.0)
		3:
			return Vector2(whole - clampf(since, 0.0, tr.near_dur), -1.0)
		_:
			return Vector2(tr.far_dur - clampf(since, 0.0, tr.far_dur), -1.0)

## Position (tiles) and facing on the track at outbound time T.
func _at(tr_obj, tr: Track, t: float) -> Array:
	if t <= tr.far_dur or tr.near == null:
		return tr_obj.pos_of(tr.far, minf(t, tr.far_dur))
	return _near_at(tr, minf(t, tr.far_dur + tr.near_dur) - tr.far_dur)

## trade.pos_of on the "in" leg (sim/trade.gd _along: one path step per equal slice of the leg, face by the
## step's dx, straight steps by the overall direction) over the cached tiles instead of rebuilding them per
## call (that rebuild was most of the on-screen cost). tests/test_trade_view.gd checks the head against pos_of.
func _near_at(tr: Track, u: float) -> Array:
	var n := tr.pts.size()
	var sv := clampf(u / maxf(1.0, tr.near_dur), 0.0, 1.0) * float(n - 1)
	var i := mini(int(sv), n - 2)
	var a := tr.pts[i]
	var b := tr.pts[i + 1]
	var fr := sv - float(i)
	var dx := float(Defs.wrap_dx(int(b.x), int(a.x)))
	var p := Vector2(fposmod(a.x + dx * fr + 0.5, float(Defs.WORLD_W)), lerpf(a.y, b.y, fr) + 0.5)
	return [p, -1 if dx < 0.0 else (1 if dx > 0.0 else tr.end_face)]

# --- Placement ----------------------------------------------------------------------------------------

func _place_caravan(tr: Track, tf: float) -> void:
	var tr_obj = sim.trade if tr.src == null else tr.src
	var aboard := false                    # sea caravan on the approach: walkers T <= far_dur are still aboard
	if tr.ride != 0:
		if tr.leg >= L_SAIL:
			if _place_ride(tr, tr_obj, tf, false):
				caravans_drawn += 1
			return                             # the whole column is aboard
		if tr.leg >= 1 and tr.leg <= 3:
			aboard = true
			if _place_ride(tr, tr_obj, tf, true):
				caravans_drawn += 1
	var c := _clock(tr, tf)
	var head_t := c.x
	var tail_t := head_t - float(tr.gaps[tr.gaps.size() - 1])
	var lo := maxf(0.0, tail_t)
	if aboard:
		lo = maxf(lo, tr.far_dur)
	if head_t <= 0.0 or not _span_visible(tr_obj, tr, lo, head_t):
		return
	var any := false
	var ex = MeView.explore(sim, me) if _mp else sim.explore
	for i in tr.kinds.size():
		var t := head_t - float(tr.gaps[i])
		if t <= 0.0:
			continue                           # still inside (or back inside) its capital
		if aboard and t <= tr.far_dur:
			continue                           # not ashore yet (or back aboard)
		var pf: Array = _at(tr_obj, tr, t)
		var p: Vector2 = pf[0]
		var face := int(pf[1])
		if c.y < 0.0:
			face = -face
		var wx := p.x * TPX
		var nx := _cam_ux + fposmod(wx - _cam_ux + WPX * 0.5, WPX) - WPX * 0.5
		var tp := Vector2(nx / TPX, p.y)
		if not _view.has_point(tp):
			continue
		if ex != null and not ex.is_live(floori(p.x), floori(p.y)):
			continue
		var kind := String(tr.kinds[i][0])
		var key := tr.id * 64 + i
		var w: Walker = _live.get(key)
		if w == null:
			w = _take(kind)
			w.key = key
			w.dist = float(i) * 3.0          # walkers out of step
			w.last = Vector2.INF
			_live[key] = w
		w.stamp = _frame
		var pos := Vector2(nx - origin_x, p.y * TPX - origin_y).round()
		_show(w, tr, i, pos, face, c.y == 0.0)
		any = true
		walkers_shown += 1
	if any and not aboard:
		caravans_drawn += 1

## The ship / plane of a sea caravan: sailing (Trade.pos_of on "sail" / "sailb", heading from the motion) or docked
## at the berth (the route's last leg's heading, a plane on the ground). Same rules as walkers: culled to the view,
## live vision only. Key: the track id (one ride per caravan). True when drawn.
func _place_ride(tr: Track, tr_obj, tf: float, docked: bool) -> bool:
	var cv := tr.cv
	var p := tr.berth
	var head := tr.dock_head
	var alt := 0.0
	var kind := int(DT.MODE_VESSEL.get(tr.ride, DT.V_SHIP))
	if not docked:
		var pf: Array = tr_obj.pos_of(cv, tf)
		p = pf[0]
		head = Rides.head_of(p, tr_obj.pos_of(cv, tf + 1.0)[0])
		if head.length_squared() < 1e-8:
			head = Rides.head_of(tr_obj.pos_of(cv, tf - 1.0)[0], p)
		if head.length_squared() < 1e-8:
			head = Vector2(float(pf[1]), 0.0)
		if VesselArt.is_air(kind):
			var tpt := float(DT.vdef(kind).get("tpt", 3))
			alt = Rides.alt_at(tf - float(cv.t0), float(int(cv.t1) - int(cv.t0)), tpt)
	var wx := p.x * TPX
	var nx := _cam_ux + fposmod(wx - _cam_ux + WPX * 0.5, WPX) - WPX * 0.5
	if not _view.has_point(Vector2(nx / TPX, p.y)):
		return false
	var ex = MeView.explore(sim, me) if _mp else sim.explore
	if ex != null and not ex.is_live(floori(p.x), floori(p.y)):
		return false
	if _rides == null:
		_rides = Rides.new(self, ysort)
		_rides.frame = _frame
	_rides.place(tr.id, kind, tr.tint, Vector2(nx - origin_x, p.y * TPX - origin_y), head, alt, false, cv)
	rides_shown += 1
	return true

## Does the column's span of the track [t_lo, t_hi] touch the view?
func _span_visible(tr_obj, tr: Track, t_lo: float, t_hi: float) -> bool:
	if t_lo < tr.far_dur and _hits(tr.far_box):     # the whole road first: most frames stop here
		var a: Vector2 = tr_obj.pos_of(tr.far, t_lo)[0]
		var b: Vector2 = tr_obj.pos_of(tr.far, minf(t_hi, tr.far_dur))[0]
		var bx := a.x + fposmod(b.x - a.x + float(Defs.WORLD_W) * 0.5, float(Defs.WORLD_W)) - float(Defs.WORLD_W) * 0.5
		if _hits(Rect2(a, Vector2.ZERO).expand(Vector2(bx, b.y)).grow(1.0)):
			return true
	if t_hi > tr.far_dur and tr.near != null:
		return _hits(tr.near_box)
	return false

## Box (tiles, x on any copy of the world) against the view, on the copy nearest the camera.
func _hits(box: Rect2) -> bool:
	var cx := box.get_center().x
	var cam_tx := _view.get_center().x
	var nx := cam_tx + fposmod(cx - cam_tx + float(Defs.WORLD_W) * 0.5, float(Defs.WORLD_W)) - float(Defs.WORLD_W) * 0.5
	box.position.x += nx - cx
	return box.intersects(_view)

func _show(w: Walker, tr: Track, i: int, pos: Vector2, face: int, parked: bool) -> void:
	if w.last != Vector2.INF:
		var d := pos.distance_to(w.last)
		if d > TELEPORT_PX:
			w.dist = 0.0
		else:
			w.dist += d
	w.last = pos
	var sx := -1.0 if face < 0 else 1.0
	if w.node.position != pos or w.node.scale.x != sx:
		w.node.position = pos
		w.node.scale.x = sx
	w.node.visible = true
	var look: Array = tr.looks[i]
	var lk: String = look[2]
	var nf := 2 if w.kind != "pack" else 4
	var f := int(w.dist / float(STRIDE[w.kind])) % nf
	if w.kind == "cart":
		f += 2 * (int(w.dist / float(STRIDE["pack"])) % 4)   # + the ox's walk frame
	if parked:
		f = 1 if w.kind == "trader" else 0       # standing: the trader's passing pose, animals at rest
	if lk != w.look or f != w.frame:
		w.look = lk
		w.frame = f
		_texture(w, tr, int(look[0]), String(look[1]), f)
	if w.flag != null:
		w.flag.visible = i == 0
		if i == 0:
			w.flag.texture = _flag_tex(tr, 0 if parked else (int(w.dist / 9.0) % 2))
	w.sh.position = pos
	w.sh.visible = w.sh.texture != null
	if w.sh2 != null:
		w.sh2.position = pos + Vector2(OX_DX * face, 0.0)
		w.sh.position = pos + Vector2(CART_DX * face, 0.0)
		w.sh2.visible = w.sh2.texture != null

func _texture(w: Walker, tr: Track, v: int, species: String, f: int) -> void:
	match w.kind:
		"trader":
			_set_tex(w.body, "caravan/trader/%d/%d" % [v, f])
			_set_tex(w.over, "caravan/cloak/%d/%d" % [v, f])
			w.over.modulate = tr.tint
		"pack":
			_set_tex(w.body, ("caravan/beetle/%d" if species != "human" else "caravan/ox/%d") % f)
		"cart":
			_set_tex(w.body, "caravan/cart/%d" % (f % 2))
			_set_tex(w.over, "caravan/ox/%d" % (f / 2))

func _set_tex(sp: Sprite2D, name: String) -> void:
	var t: Texture2D = _tex_of(name)
	sp.texture = t
	sp.visible = t != null
	if t != null:
		sp.offset = -Vector2(_art.origin(name))

## Pennant texture for a caravan's colour, frame f 0..1 (the cloth flaps as the trader walks); cached.
func _flag_tex(tr: Track, f: int) -> Texture2D:
	var key := "%s/%d" % [tr.flag_key, f]
	if _tex.has(key):
		return _tex[key]
	var img := Image.create(FLAG_W, FLAG_H, false, Image.FORMAT_RGBA8)
	var px := FLAG_W - 1                          # the pole: right column (the cloth streams back, to the left)
	for y in range(1, FLAG_H):
		img.set_pixel(px, y, P.WOOD[1])
	img.set_pixel(px, 0, P.WOOD[3])               # finial
	var lit := tr.tint.lightened(0.15)
	var dark := tr.tint.darkened(0.3)
	for y in range(2, 9):                          # the cloth: rows 2..8, longest in the middle, a forked tail
		var half := 3 - absi(y - 5)
		var len := 3 + half * 2 + (f if y % 2 == 0 else 0)
		for x in range(px - len, px):
			var c := lit if y < 5 else (tr.tint if y < 7 else dark)
			if x == px - len or y == 2 or y == 8 or (y == 5 and x <= px - len + 1):
				c = P.INK
			img.set_pixel(x, y, c)
	var t := ImageTexture.create_from_image(img)
	_tex[key] = t
	return t

func _tex_of(name: String) -> Texture2D:
	if _tex.has(name):
		return _tex[name]
	if _art == null:
		_art = Art.get_set()
	var t: Texture2D = _art.tex(name) if _art != null and _art.has(name) else null
	_tex[name] = t
	return t

# --- Pool ---------------------------------------------------------------------------------------------

func _take(kind: String) -> Walker:
	var fl: Array = _free[kind]
	if not fl.is_empty():
		return fl.pop_back()
	var w := Walker.new()
	w.kind = kind
	w.node = Node2D.new()
	w.node.name = "Caravan_%s_%d" % [kind, _all.size()]
	ysort.add_child(w.node)
	w.body = _sprite(w.node)
	if kind == "cart":
		w.over = _sprite(w.node)          # the ox, ahead of the cart (drawn first: the shafts lie over its flanks)
		w.node.move_child(w.over, 0)
		w.over.position.x = OX_DX
		w.body.position.x = CART_DX
		w.sh = _shadow("l")
		w.sh2 = _shadow("m")
	else:
		if kind == "trader":
			w.over = _sprite(w.node)
			w.flag = _sprite(w.node)          # behind the trader: the pole rises over its back
			w.node.move_child(w.flag, 0)
			w.flag.offset = FLAG_FOOT - Vector2(FLAG_W - 1, FLAG_H - 1)
			w.flag.visible = false
		w.sh = _shadow("s" if kind == "trader" else "m")
	_all.append(w)
	return w

func _sprite(parent: Node2D) -> Sprite2D:
	var sp := Sprite2D.new()
	sp.centered = false
	parent.add_child(sp)
	return sp

func _shadow(size: String) -> Sprite2D:
	var sp := Sprite2D.new()
	sp.centered = false
	var name := "caravan/shadow/" + size
	var t: Texture2D = _tex_of(name)
	if t == null:
		name = "shadow/" + size                 # the colony's shadows until the caravan art lands
		t = _tex_of(name)
	sp.texture = t
	if t != null:
		sp.offset = -Vector2(_art.origin(name))
	add_child(sp)
	return sp

## Hide and pool the walkers not placed this frame.
func _sweep() -> void:
	var gone: Array = []
	for key in _live:
		var w: Walker = _live[key]
		if w.stamp != _frame:
			gone.append(key)
	for key in gone:
		_release(_live[key])
		_live.erase(key)

func _release(w: Walker) -> void:
	w.node.visible = false
	w.sh.visible = false
	if w.sh2 != null:
		w.sh2.visible = false
	w.key = -1
	w.last = Vector2.INF
	w.look = ""
	(_free[w.kind] as Array).append(w)
