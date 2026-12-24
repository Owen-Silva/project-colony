extends Node2D
## Army view (lane army-view): every army thing in the world, drawn from the sim READ-ONLY
## (sim/army/ARMY_CONTRACT.md: unit rows, the fx ring, walls / defences / raids read APIs; never a write).
## Soldiers, bandits and beasts by type and team colour (each player's own colour in multiplayer), squad
## banners and a pick API for the army UI, raid camps, raid columns on the march, walls / gates / towers /
## turret emplacements with damage states, shots and hits, deaths, and a raid-incoming cue.
##
## Layers: units, corpses, march figures, wall rows and camps are RenderingServer canvas items parented to
## main.ysort's canvas item, so they y-sort with trees, buildings and colonists. One item per unit draws its
## shadow (and the red hostile ring / white selection ring); a child item with the atlas team shader draws the
## sprite. This node itself draws ABOVE the world: health bars, squad banners, shots, sparks, dust, the cue.
##
## Cost: no army, no walls, no camps, no raids = one early return. With an army: one pass over unit rows (a
## transform set only for a unit that moved, a sprite redraw only when its frame / facing / colour changes);
## fx ring: new entries only; walls: rebuilt on nav_version / count change, hp scanned for damage stages every
## frame in a fight, 4x a second otherwise. No per-frame allocations (preallocated Packed*Array pools).
## Fog: a foreign unit shows only on a live vision cell of MY explore (MeView.explore(sim, me)), like caravans.
## Warships (lane navy-n2): SHIP-class rows draw from game/art/ship_skins.gd (army_art.ship_look; own textures, not
## the atlas, so no team material): the wake/shadow in the row item, hull + team-tinted flag in the sprite child, the
## night glow over the grade in a layer-2 CanvasLayer (as civ_layer's glows) and the lamps as light pools through
## colony_view.port_views[SHIP_PV] (night_overlay's port lamp list; anchors are Node2Ds in that layer).
## Warplanes (lane navy-n7b): PLANE-class rows ride the same path from game/art/air_skins.gd (army_art.air_look): a
## flying plane's sprite child is lifted _alt px (climbing / sinking at PLANE_CLIMB) at z PLANE_Z, its baked ground
## silhouette in the row item offset down-right by the height (none parked; fading at night), its glow and lamps lifted
## with it; a shot-down plane leaves its burnt facing (air_skins.wreck) as the fading corpse. Planes sharing one point
## (a squad flies as one, every plane of an airport parks on its berth) fan out in the view only: a V behind the first
## in the air; parked, three abreast on the apron row then a queue up the runway's centre (the apron's side tiles hold
## the terminal and the tower); gliding to a new slot (PLANE_GLIDE px/s at least, faster the further it is).

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Diplo = preload("res://sim/civs/diplo.gd")   # war-l6
const Walls = preload("res://sim/army/walls.gd")
const DefencesSim = preload("res://sim/army/defences.gd")   # v023-outart: TRAP_MINE (read only)
const Raids = preload("res://sim/army/raids.gd")
const ART = preload("res://game/art/army_art.gd")
const MeView = preload("res://game/me_view.gd")
const Contract = preload("res://ui/contract.gd")   # civ_title (a civ I have not met has no name yet)
const CivHosts = preload("res://game/civ_hosts.gd")   # war-l2: a civ's soldiers on their way to a player (read only)
const CivWar = preload("res://sim/civs/civ_war.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const LettersUI = preload("res://ui/letters/letters_ui.gd")   # hud_rects_of: what the HUD covers (read only)

## war-l2: the alarm over the night's dark (as the name plates), under the HUD.
class Cues extends Node2D:
	var av
	func _draw() -> void:
		av._draw_cues(self)

const TPX := Defs.TILE_PX
const WPX := float(Defs.WORLD_W * Defs.TILE_PX)
const WSUB := Defs.WORLD_W * Defs.SUB
const INV_SUB := float(Defs.TILE_PX) / float(Defs.SUB)    # px per SUB (1/8)
const VIEW_PAD := 72.0             # px round the view: units just off screen are placed too (no pop-in)
const ATTACK_TICKS := 9            # ticks an attack pose holds after a blow (3 frames at 10 fps)
const SNAP_SUB := 6 * Defs.SUB     # a step longer than this snaps (spawn, reused row, teleport)
const STEP_MAX := 3                # a non-warm row's step is drawn over at most this many ticks (a cadence row's gap)
const FOG_STRIPES := 8             # a foreign unit re-checks fog once every 8 frames (staggered by row)
const MAX_BARS := 384
const MAX_BUBS := 64                   # swim lane: drowning swimmers with a bubble puff drawn per frame
const WAIST_PX := 12                   # swim lane: a swimmer shows down to this far above its feet (art rows)
const RIPPLE_COL := Color(0.86, 0.95, 1.0, 0.85)
const WAKE_COL := Color(0.86, 0.95, 1.0, 0.35)
const MAX_MARKS := 160
const MAX_SHOTS := 192
const MAX_DEAD := 48
const DEAD_HOLD_MS := 2600.0
const DEAD_FADE_MS := 1400.0
const MARCH_FIGS := 9              # figures drawn for a raid column on the march (closed-form: no unit rows yet)
const HOST_FIGS := 16              # war-l2: figures drawn for a civ's column (a host is up to 60; one figure per ~4)
const HOST_PV := "civ_hosts"       # war-l2: our torch light in colony_view.port_views (as SHIP_PV)
const MAX_TORCH := 24
const WCH := 16                    # wall row items: one per tile row per 16-tile span
const BAND_PX := 512.0             # wrap copies / camp + wall anchors are re-placed when the camera changes band
const SHOT_N := 9                  # floats per shot: x0 y0 x1 y1 t0 travel kind hit seed
enum Shot { ARROW, BULLET, ZAP, SPARK, CLANG, DUST, BURST, FLASH }
enum Mark { BANNER, DOWNED }

const HOSTILE_RING := Color(0.95, 0.18, 0.12, 0.9)
const SELECT_RING := Color(1.0, 0.97, 0.86, 0.95)
const SHADOW_COL := Color(0.05, 0.03, 0.06, 0.30)
const BEAST_TINT := Color(0.60, 0.42, 0.20)
const BAR_BG := Color(0.07, 0.05, 0.09, 0.85)
const BAR_OWN := Color(0.42, 0.86, 0.36)
const BAR_LOW := Color(0.98, 0.78, 0.22)
const BAR_FOE := Color(0.95, 0.22, 0.16)
const RAID_RED := Color(0.96, 0.20, 0.14)
const CUE_TEXT := Color(1.0, 0.74, 0.64)          # the alarm's words: RAID_RED is too dark to read over grass
const ARROW_COL := Color(0.30, 0.20, 0.12)
const TRACER := Color(1.0, 0.92, 0.55)
const ZAP_COL := Color(0.62, 0.86, 1.0)
const DUST_COL := Color(0.62, 0.55, 0.46)
const MAX_SHIP_GLOW := 64             # navy-n2: warship night glows drawn per frame (nearest rows first in row order)
const SHIP_LAMP_SHIPS := 12           # navy-n2: warships whose lamps go to the night overlay (it keeps the 6 nearest)
const SHIP_PV := "army_ships"         # navy-n2: our key in colony_view.port_views (its own keys are int building ids)
const PLANE_ALT := 22.0               # navy-n7b: px a flying warplane draws above its ground point (about a plane's length)
const PLANE_CLIMB := 50.0             # navy-n7b: px/s it climbs after take-off and sinks onto its berth
const PLANE_Z := 3                    # navy-n7b: a flying plane's body: over the world, the fog and the selection
const PLANE_SUN := Vector2(0.6, 0.3)  # navy-n7b: its ground shadow's offset per px of height (down-right, near the plane)
const PLANE_GLIDE := 40.0             # navy-n7b: px/s a plane slides to a new formation / parking slot, at least
const PLANE_CATCH := 4.0              # navy-n7b: ... or this many times its distance per s (a turning V keeps its shape)
const PLANE_V := 1.2                  # navy-n7b: V-formation spacing per px of the plane's size (its facing-0 hit box)
const PLANE_PARK := 32.0              # navy-n7b: px between parked planes abreast (one tile of the 3-tile apron)
const PLANE_QUEUE := 40.0             # navy-n7b: px between parked planes queued up the runway (nose to tail)

var main = null
var sim = null
var ysort: Node2D = null
var me := 0
## Army UI: squad ids drawn with a white ring under every member (set_selected()).
var selected := PackedInt32Array()
var last_usec := 0
var worst_usec := 0
var units_drawn := 0
var turret_fired := 0               # turret rounds seen leave a barrel (the shot tool waits on it)

var _origin := Vector2.ZERO
var _cam_ux := 0.0
var _cam_y := 0.0
var _vx0 := 0.0
var _vx1 := 0.0
var _vy0 := 0.0
var _vy1 := 0.0
var _upp := 1.0                    # world px per screen px (1 / zoom)
var _ms := 0.0                     # ms since reset (wall clock: cosmetic effects only)
var _epoch := 0
var _frame := 0
var _alpha := 1.0
var _tex_rid := RID()
var _bake := -1                      # WorkerThreadPool task baking the army atlas (started in _ready, windowed only)
var _mat_rid := RID()
var _mod_tex: ImageTexture = null   # v0.2.1 side atlas: concrete wall + bunker / mg_nest / at_gun / landmine (lazy, main thread)
var _mod_rid := RID()
var _tints := PackedColorArray()   # per army faction
var _host := PackedByteArray()     # per army faction: 1 = hostile to me
var _tint_me := -1                 # (me, players) the tables were built for
var _rel_key := -1                # relations.matrix_key the hostile table was built for (PvP war on/off, shields)
var _myfac := 0
var _sel := PackedByteArray()      # per squad id: 1 = selected
var _busy := false                 # any army thing last frame (so an emptied world clears once)
var _drew := false                 # the overlay drew something last frame
var _k_gun := 0                    # sprite kinds looked up once
var _k_arc := 0
var _k_thug := 0
var _k_archer := 0
var _k_sapper := 0
var _k_boss := 0
var _band := -999999
var _ox := INF                     # origin the anchors were placed for
var _oy := INF

# Unit rows (view shadow of the sim's rows; index = army row id).
var _rows := 0
var _ci: Array[RID] = []           # parent item in ysort: shadow + ring
var _cs: Array[RID] = []           # child item: sprite (team shader)
var _st := PackedInt32Array()      # last state seen (St.FREE = no unit)
var _kd := PackedInt32Array()
var _fa := PackedInt32Array()
var _ax := PackedInt32Array()      # SUB: the current step runs from a to b
var _ay := PackedInt32Array()
var _bx := PackedInt32Array()
var _by := PackedInt32Array()
var _t0 := PackedInt32Array()      # sim tick the step was seen
var _dur := PackedInt32Array()     # ticks the step is drawn over: the ticks since the row's last step (1..STEP_MAX, WARM 1..WARM_K)
var _key := PackedInt32Array()     # sprite draw key, -1 none
var _ring := PackedInt32Array()    # shadow / ring draw key, -1 none
var _mod := PackedByteArray()      # 1 = drawn see-through (own concealed unit)
var _side := PackedInt32Array()    # 1 faces right, -1 left
var _fired := PackedInt32Array()   # last `fired` tick seen
var _fog := PackedByteArray()      # 0 hidden, 1 seen, 2 unknown (foreign units)
var _vis := PackedByteArray()      # 1 = shown this frame
var _lx := PackedFloat32Array()    # local px drawn this frame (pick API)
var _ly := PackedFloat32Array()
var _shp := PackedByteArray()      # navy-n2: 1 = the row draws as a warship (sprite child without the team material)
var _shh := PackedFloat32Array()   # navy-n2: a warship's hull top above its anchor (px; health bar / banner height)
var _alt := PackedFloat32Array()   # navy-n7b: a warplane's drawn height above its ground point (px; -1 = snap to it)
var _alt_ms := 0.0                 # navy-n7b: _ms at the last unit pass (the climb rate)
var _pox := PackedFloat32Array()   # navy-n7b: a plane's drawn slot offset from its point (px; INF = snap to it)
var _poy := PackedFloat32Array()
var _pslot := {}                   # navy-n7b: per frame, planes counted so far at each shared point (their slot)
var _psz := PackedFloat32Array()   # navy-n7b: per kind, a plane's size (px, 0 = not measured yet)

# Warships (lane navy-n2): per kind, 1 = SHIP class with ship_skins art (navy-n7b: 2 = PLANE class with air_skins art);
# glows / lamps of the rows drawn this frame.
var _shipk := PackedByteArray()
var _shipid: Array[String] = []
var _shu := PackedInt32Array()     # rows drawn as warships this frame (first MAX_SHIP_GLOW)
var _nship := 0
var _sg_layer: CanvasLayer = null  # glow layer (2: over the night grade at 1, under the map at 3)
var _sg_root: Node2D = null        # its transform = ysort's, so items sit at the rows' (lx, ly)
var _sgi: Array[RID] = []          # glow items (pool)
var _sgk := PackedInt32Array()     # glow item draw key (kind * 8 + facing), -1 none
var _sgn := 0                      # glow items shown last frame
var _anchors: Array[Node2D] = []   # lamp hosts (one per lit warship)
var _lsig := -1                    # lamp list signature (rows, kinds, facings)
var _lamps: Array = []             # [host, offset px, radius tiles, strength] (night_overlay port lamp shape)

# Overlay lists, rebuilt every frame into preallocated buffers.
var _bars := PackedFloat32Array()  # x, y, frac, hostile
var _nbar := 0
var _marks := PackedFloat32Array() # x, y, faction, Mark
var _nmark := 0
var _bubs := PackedFloat32Array()  # swim lane: x, y, phase of each drowning swimmer's bubble puff
var _nbub := 0

# Shots / sparks / dust: a ring of SHOT_N floats each (world px, x unwrapped near the camera at spawn).
var _shots := PackedFloat64Array()
var _snext := 0
var _slive := 0
var _fx_seen := -1

# Corpses: a ring of y-sorted items showing the DOWN frame, then fading.
var _dci: Array[RID] = []           # corpse: shadow item (no material)
var _dcs: Array[RID] = []           # corpse: sprite child (team shader)
var _dwx := PackedFloat64Array()
var _dwy := PackedFloat64Array()
var _dt := PackedFloat64Array()    # spawn ms, -1 free
var _dnext := 0
var _dlive := 0

# Walls: one item per (tile row, 16-tile span); pieces cached flat over every player's walls.
var _wsig := -1
var _wobj: Array = []              # walls object per player index (rebuild only)
var _wci: Array[RID] = []          # row item pool
var _wax := PackedFloat64Array()   # row anchor: world px x of the span's west edge
var _way := PackedFloat64Array()   # row anchor y: the row's tile centre
var _wrid := PackedInt32Array()    # row id (ty * 4096 + span)
var _wn := 0
var _pp := PackedInt32Array()      # piece: player index
var _ps := PackedInt32Array()      # piece: slot in that walls object
var _pk := PackedInt32Array()      # piece: tile key
var _prow := PackedInt32Array()    # piece: row item index
var _phm := PackedInt32Array()     # piece: max hp (milli)
var _php := PackedInt32Array()     # piece: hp last seen
var _pst := PackedByteArray()      # piece: damage stage drawn
var _popen := PackedByteArray()    # gate: drawn open
var _pn := 0
var _gates := PackedInt32Array()   # piece index of each gate
var _gate_at := {}                 # tile key (gate + 4 neighbours) -> gate list index (rebuild only)
var _gate_t := PackedInt32Array()  # frame an owner's unit last stood at / beside the gate
var _gate_own := PackedInt32Array()  # gate's owner army faction
var _wscan := 0.0
var _wdirty := PackedByteArray()   # per row item: redraw due

# Defences turrets: last shot ticks seen.
var _tr := PackedInt32Array()
var _trci: Array[RID] = []          # v023-outart: one canvas item per drawn trap (pool)
var _trn := 0                       # trap items in use
var _trsig := -1                    # traps signature at the last redraw
var _trscan := -1e9                 # _ms of the last trap check
var _trk := PackedInt32Array()

# Camps (procedural; no atlas art): one item per camp.
var _cci: Array[RID] = []
var _cdraw := PackedByteArray()    # 0 hidden, 1 alive, 2 razed
var _cscan := 0.0

# Raids: cached from raid_info() (allocates) twice a second; march figures pooled.
const RN := 15                     # ints per cached raid: pid state launch arrive fx fy ex ey units mine hx hy seen kx ky
var _raid := PackedInt32Array()
var _rn := 0
var _rsig := -1
var _rscan := 0.0
var _rkinds := PackedInt32Array()  # MARCH_FIGS sprite kinds per raid
var _rlabel: Array[String] = []
var _rsec := PackedInt32Array()    # seconds shown in the label
var _mci: Array[RID] = []          # march figure items: shadow (no material)
var _mcs: Array[RID] = []          # march figure sprite children (team shader)
var _mkey := PackedInt32Array()
var _mvis := PackedByteArray()
var _mbase := PackedByteArray()    # ground under the figure: 0 shadow, 1 big shadow (cart), 2 ripple (wading)
var _fign := 0                     # figures placed this frame (raids first, then civ hosts)

# war-l2: a civ's soldiers (sim.civ_war through civ_hosts.gd). One Dictionary per trip, rebuilt when the sim's rows
# change and twice a second (the alarm follows the squads); nothing at all while no civ has called up soldiers.
var _hosts: Array = []
var _hsig := 0
var _hscan := 0.0
var _hci: Array[RID] = []          # one tent-camp item per host slot
var _hdraw := PackedInt32Array()   # what is drawn in it (tents * 32 + faction), -1 = hidden
var _k_cart := 0
var _k_craft := -1      # war-l7: a civ's landing craft on its way (an army kind, drawn from the ship skins)
var _tci: Array[RID] = []          # torch flames in the glow layer
var _tcn := 0
var _tanch: Array[Node2D] = []     # torch light anchors in the glow layer
var _tlit := 0
var _flame := PackedVector2Array()
var _flame_in := PackedVector2Array()
var _halo := PackedVector2Array()

# Prebuilt shapes (built once; drawing never allocates).
var _shadow := PackedVector2Array()
var _shadow_big := PackedVector2Array()
var _ring_pts := PackedVector2Array()
var _ring_big := PackedVector2Array()
var _ripple := PackedVector2Array()     # swim lane: the water ring round a swimmer's waist (and its wider wake)
var _wake := PackedVector2Array()
var _c_shadow := PackedColorArray()
var _c_host := PackedColorArray()
var _c_sel := PackedColorArray()
var _pennant := PackedVector2Array()
var _tri := PackedVector2Array()
var _chev := PackedVector2Array()
var _cues: Cues = null             # war-l2: ring, chevrons, arrow and words of the alarm (made for the first party)
var _cue_layer: CanvasLayer = null
var _cue_hud: Array = []           # screen boxes (Rect2) the arrow and its words keep off: HUD, minimap, waypoint pins
var _cue_taken := 0                # how many of them are the HUD's (the rest: this frame's own arrows)
var _cue_scan := -1e9
var cue_usec := 0                  # what the alarm's last drawing took (tools/qa/warview_qa.gd)

func _ready() -> void:
	_shadow = _ellipse(9.0, 3.5, 14)
	_shadow_big = _ellipse(15.0, 5.5, 18)
	_ring_pts = _ellipse(11.0, 4.5, 18)
	_ring_pts.append(_ring_pts[0])
	_ring_big = _ellipse(17.0, 6.5, 22)
	_ring_big.append(_ring_big[0])
	_ripple = _ellipse(8.0, 3.0, 16)
	_ripple.append(_ripple[0])
	_wake = _ellipse(12.5, 4.5, 20)
	_wake.append(_wake[0])
	_c_shadow = PackedColorArray([SHADOW_COL])
	_c_host = PackedColorArray([HOSTILE_RING])
	_c_sel = PackedColorArray([SELECT_RING])
	_pennant = PackedVector2Array([Vector2(0, 0), Vector2(11, 3), Vector2(0, 7)])
	_tri = PackedVector2Array([Vector2(9, 0), Vector2(-6, -7), Vector2(-3, 0), Vector2(-6, 7)])
	_chev = PackedVector2Array([Vector2(5, 0), Vector2(-3, -6), Vector2(-1, -6), Vector2(7, 0),
		Vector2(-1, 6), Vector2(-3, 6)])
	_bars.resize(MAX_BARS * 4)
	_marks.resize(MAX_MARKS * 4)
	_bubs.resize(MAX_BUBS * 3)
	_shots.resize(MAX_SHOTS * SHOT_N)
	for i in MAX_SHOTS:
		_shots[i * SHOT_N + 6] = -1.0
	_dwx.resize(MAX_DEAD); _dwy.resize(MAX_DEAD); _dt.resize(MAX_DEAD)
	_dt.fill(-1.0)
	_epoch = Time.get_ticks_msec()
	_k_gun = ART.sprite_index("gun_turret")
	_k_arc = ART.sprite_index("arc_turret")
	_k_thug = ART.sprite_index("bandit_thug")
	_k_archer = ART.sprite_index("bandit_archer")
	_k_sapper = ART.sprite_index("bandit_sapper")
	_k_boss = ART.sprite_index("bandit_boss")
	_k_cart = ART.sprite_index("arms_cart")
	_k_craft = AD.kind_index("landing_craft")
	_flame = PackedVector2Array([Vector2(-2.5, 0), Vector2(-2, -4), Vector2(0.5, -9), Vector2(2.5, -4), Vector2(2.5, 0)])
	_flame_in = PackedVector2Array([Vector2(-1.2, 0), Vector2(0, -5), Vector2(1.2, 0)])
	_halo = _ellipse(9.0, 9.0, 14)
	_shipk.resize(AD.UNITS.size())
	for k in AD.UNITS.size():
		var sid := String(AD.UNITS[k].id)
		_shipid.append(sid)
		var cls := int(AD.UNITS[k].get("cls", -1))
		_shipk[k] = 1 if cls == AD.Cls.SHIP and ART.ShipSkins.has_kind(sid) else (2 if cls == AD.Cls.PLANE and ART.AirSkins.has_kind(sid) else 0)
	_shu.resize(MAX_SHIP_GLOW)
	_sgk.resize(MAX_SHIP_GLOW)
	_sgk.fill(-1)
	_sg_layer = CanvasLayer.new()
	_sg_layer.layer = 2
	_sg_layer.follow_viewport_enabled = true
	add_child(_sg_layer)
	_sg_root = Node2D.new()
	_sg_layer.add_child(_sg_root)
	if DisplayServer.get_name() != "headless":   # bake the atlas now, off the main thread (headless: lazily, as needed)
		_bake = WorkerThreadPool.add_task(_bake_art, false, "army atlas bake")

func _bake_art() -> void:
	ART.image()

static func _ellipse(rx: float, ry: float, n: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in n:
		var a := TAU * float(i) / float(n)
		out.append(Vector2(cos(a) * rx, sin(a) * ry))
	return out

## New game / load: drop every item and cache (the sim's rows, walls and raids are new).
func reset() -> void:
	for i in _rows:
		RenderingServer.canvas_item_set_visible(_ci[i], false)
		_st[i] = AD.St.FREE
		_key[i] = -1
		_ring[i] = -1
		_vis[i] = 0
	for i in _dci.size():
		RenderingServer.canvas_item_set_visible(_dci[i], false)
		_dt[i] = -1.0
	_dlive = 0
	for i in MAX_SHOTS:
		_shots[i * SHOT_N + 6] = -1.0
	_slive = 0
	_fx_seen = -1
	_wsig = -1
	for i in _wci.size():
		RenderingServer.canvas_item_clear(_wci[i])
	_wn = 0
	_pn = 0
	for i in _cci.size():
		RenderingServer.canvas_item_set_visible(_cci[i], false)
		_cdraw[i] = 0
	_rsig = -1
	_rn = 0
	for i in _mci.size():
		RenderingServer.canvas_item_set_visible(_mci[i], false)
		_mvis[i] = 0
	_hosts = []
	_hsig = 0
	_hosts_hide(0)
	_torch_end(0)
	_tr.resize(0); _trk.resize(0)
	for i in _trci.size():
		RenderingServer.canvas_item_clear(_trci[i])
	_trn = 0
	_trsig = -1
	_tint_me = -1
	_rel_key = -1
	_nship = 0
	_ship_pass()
	_nbar = 0
	_nmark = 0
	_busy = false
	queue_redraw()

## Army UI: draw these squads selected (white ring under each member). Empty = none.
func set_selected(squads: PackedInt32Array) -> void:
	selected = squads
	_sel.fill(0)
	for sq in squads:
		if sq >= 0:
			if sq >= _sel.size():
				_sel.resize(sq + 64)
			_sel[sq] = 1
	for i in _rows:
		_ring[i] = -1                  # rings redraw on the next frame

## Army UI pick: the unit drawn under world point `wp` (world px, the space of main's camera px: x unwrapped
## near the camera, as local + origin), -1 none. Nearest body within `radius` px; own units win ties.
func unit_at(wp: Vector2, radius: float = 14.0) -> int:
	var lx := wp.x - _origin.x
	var ly := wp.y - _origin.y
	var best := -1
	var bd := radius * radius
	for u in _rows:
		if _vis[u] == 0:
			continue
		var dx := _lx[u] - lx
		var dy := (_ly[u] - 13.0) - ly       # body centre ~13 px above the feet
		var d2 := dx * dx + dy * dy * 0.55
		if _fa[u] == _myfac:
			d2 *= 0.8
		if d2 < bd:
			bd = d2
			best = u
	return best

## Army UI pick: the squad of the unit under `wp`, -1 none.
func squad_at(wp: Vector2, radius: float = 14.0) -> int:
	var u := unit_at(wp, radius)
	if u < 0 or sim == null or sim.army == null:
		return -1
	return int(sim.army.squad[u])

## Where unit row `u` is drawn this frame (world px, x unwrapped near the camera); false visible = off screen.
func unit_world(u: int) -> Vector2:
	if u < 0 or u >= _rows or _vis[u] == 0:
		return Vector2(INF, INF)
	return Vector2(_lx[u] + _origin.x, _ly[u] + _origin.y)

## Raid camp under `wp` (world px), -1 none.
func camp_at(wp: Vector2, radius: float = 40.0) -> int:
	if sim == null or sim.raids == null:
		return -1
	var nc: int = sim.raids.camp_count()
	for c in mini(nc, _cdraw.size()):
		if _cdraw[c] == 0:
			continue
		var t: Vector2i = sim.raids.camp_xy(c)
		var cx := _near_x(float(t.x * TPX + TPX / 2))
		var cy := float(t.y * TPX + TPX / 2)
		if absf(cx - wp.x) < radius and absf(cy - wp.y) < radius:
			return c
	return -1

func _near_x(wx: float) -> float:
	return wx + WPX * roundf((_cam_ux - wx) / WPX)

# ---------------------------------------------------------------- per frame

func update_view(cam_ux: float, cam_y: float, vp: Vector2, p_alpha: float = 1.0) -> void:
	if main == null:
		return
	sim = main.sim
	if sim == null or sim.army == null or ysort == null:
		return
	var t_us := Time.get_ticks_usec()
	var army = sim.army
	var raids = sim.raids
	var defs = sim.defences
	var nplay: int = sim.players.size()
	# Empty world: nothing of the army anywhere and nothing left on screen = one early return.
	var wsig := 0
	for p in nplay:
		var pc = sim.players[p].colony
		var w = pc.walls if pc != null else null   # no colony = no walls
		if w != null and (int(w.n) > 0 or int(w.nav_version) > 0):
			wsig += (int(w.nav_version) * 1000003 + int(w.n) * 7 + 1) * (p + 1)
	var ncamp: int = raids.camp_count() if raids != null else 0
	var nraid: int = raids.raid_count() if raids != null else 0
	var nturret: int = defs.t_key.size() if defs != null else 0
	var ntrap: int = defs.r_key.size() if defs != null else 0
	var hsig := 0                         # war-l2: 0 = no civ has called up soldiers (almost always)
	if sim.civ_war != null and not sim.civ_war.rows.is_empty():
		hsig = CivHosts.sig(sim)
	if int(army.n) == 0 and wsig == 0 and ncamp == 0 and nraid == 0 and nturret == 0 and ntrap == 0 and hsig == 0 and not _busy:
		last_usec = Time.get_ticks_usec() - t_us
		return
	_frame += 1
	_ms = float(Time.get_ticks_msec() - _epoch)
	_alpha = p_alpha
	me = int(main.me)
	_origin = Vector2(main.chunks.origin_x, main.chunks.origin_y)
	_cam_ux = cam_ux
	_cam_y = cam_y
	_upp = vp.x / maxf(1.0, get_viewport_rect().size.x)
	_vx0 = cam_ux - vp.x * 0.5 - VIEW_PAD - _origin.x
	_vx1 = cam_ux + vp.x * 0.5 + VIEW_PAD - _origin.x
	_vy0 = cam_y - vp.y * 0.5 - VIEW_PAD - _origin.y
	_vy1 = cam_y + vp.y * 0.5 + VIEW_PAD + 40.0 - _origin.y
	if _tex_rid == RID():
		if _bake >= 0:
			if not WorkerThreadPool.is_task_completed(_bake):
				last_usec = Time.get_ticks_usec() - t_us   # still baking (only in the first second after boot)
				return
			WorkerThreadPool.wait_for_task_completion(_bake)
			_bake = -1
		_tex_rid = ART.texture().get_rid()
		_mat_rid = ART.material().get_rid()
	var rel = sim.relations
	var rk: int = rel.matrix_key(sim.tick) if rel != null else 0   # O(players), no allocation
	if sim._dip_wars() != 0:             # war-l2: at war with a civ = its soldiers are foes
		rk ^= int(sim._dip_wars()) * 0x9E3779B1
	if _tint_me != me * 16 + nplay or rk != _rel_key:
		_rel_key = rk
		_build_tints(nplay)
	var band := int(floorf(cam_ux / BAND_PX))
	var replace: bool = band != _band or _origin.x != _ox or _origin.y != _oy
	_band = band
	_ox = _origin.x
	_oy = _origin.y
	var ex = MeView.explore(sim, me)

	_fx_pass(army)
	_unit_pass(army, ex)
	if _nship > 0 or _sgn > 0 or not _lamps.is_empty():
		_ship_pass()
	if _dlive > 0 or replace:
		_dead_pass()
	if wsig != _wsig:
		_walls_rebuild(nplay, army)
		_wsig = wsig
		replace = true
	if _pn > 0:
		var fight: bool = int(army.n_hot) > 0
		if fight or _ms - _wscan > 250.0:
			_wscan = _ms
			_walls_scan()
		if replace:
			_walls_place()
	if nturret > 0:
		_turret_pass(defs, army)
	if ntrap > 0 or _trn > 0:
		_trap_pass(defs, ntrap, replace)
	if ncamp > 0:
		_camp_pass(raids, ncamp, ex, replace)
	if nraid > 0 or _rn > 0 or hsig != 0 or _hsig != 0:
		_fign = 0
		if nraid > 0 or _rn > 0:
			_raid_pass(raids, army, nraid, ex)
		if hsig != 0 or _hsig != 0:
			_host_pass(army, hsig, ex, replace)
		for i in range(_fign, _mci.size()):
			if _mvis[i] != 0:
				_mvis[i] = 0
				RenderingServer.canvas_item_set_visible(_mci[i], false)
	var drew: bool = _nbar > 0 or _nmark > 0 or _slive > 0 or _nbub > 0
	if drew or _drew:
		queue_redraw()
	_drew = drew
	var cue := _rn > 0
	for h: Dictionary in _hosts:
		cue = cue or h.st != CivWar.St.MUSTER
	if cue or (_cue_layer != null and _cue_layer.visible):
		_cue_show(cue)
	_busy = drew or cue or int(army.n) > 0 or _dlive > 0 or _pn > 0 or ncamp > 0 or nraid > 0 or nturret > 0 or ntrap > 0 or _trn > 0 \
		or _hsig != 0
	last_usec = Time.get_ticks_usec() - t_us
	worst_usec = maxi(worst_usec, last_usec)

func _build_tints(nplay: int) -> void:
	_tint_me = me * 16 + nplay
	_myfac = AD.player_faction(me)
	var rel = sim.relations
	var t: int = sim.tick
	_tints.resize(AD.FACTION_MAX)
	_host.resize(AD.FACTION_MAX)
	for f in AD.FACTION_MAX:
		var c: Color
		if AD.is_player(f):
			c = ART.team_tint(AD.faction_pid(f))
		elif f == AD.Faction.BANDIT:
			c = ART.team_tint(-1)
		elif f == AD.Faction.BEAST:
			c = BEAST_TINT
		elif AD.civ_of(f) >= 0 and sim.civs != null and sim.civs.civs.has(AD.civ_of(f)):
			c = CivHosts.color(sim, AD.civ_of(f))      # war-l2: a civ's soldiers wear its own colour, as its towns do
		else:
			c = Color.from_hsv(fposmod(0.07 + 0.137 * float(f), 1.0), 0.42, 0.72)
		_tints[f] = c
		# Another player's soldiers ring red only while the two of us are at war (relations.hostile = the sim's
		# own targeting table; non-player factions keep AD.hostile).
		_host[f] = 1 if (rel.hostile(f, _myfac, t) if rel != null else AD.hostile(f, _myfac)) else 0
		if AD.civ_of(f) >= 0 and sim.diplo != null and (sim.diplo.war(f, _myfac) or sim._dip_wars() & Diplo._bit(AD.civ_of(f), AD.faction_pid(_myfac)) != 0):
			_host[f] = 1
	for i in _rows:
		_key[i] = -1
		_ring[i] = -1

func _grow(nr: int) -> void:
	var to := (nr + 63) & ~63
	var parent := ysort.get_canvas_item()
	var was := _rows
	_st.resize(to); _kd.resize(to); _fa.resize(to); _ax.resize(to); _ay.resize(to); _bx.resize(to)
	_by.resize(to); _t0.resize(to); _dur.resize(to); _key.resize(to); _ring.resize(to); _mod.resize(to)
	_side.resize(to); _fired.resize(to); _fog.resize(to); _vis.resize(to); _lx.resize(to); _ly.resize(to)
	_shp.resize(to); _shh.resize(to); _alt.resize(to); _pox.resize(to); _poy.resize(to)
	for u in range(was, to):
		var ci := RenderingServer.canvas_item_create()
		RenderingServer.canvas_item_set_parent(ci, parent)
		RenderingServer.canvas_item_set_visible(ci, false)
		var cs := RenderingServer.canvas_item_create()
		RenderingServer.canvas_item_set_parent(cs, ci)
		RenderingServer.canvas_item_set_material(cs, _mat_rid)
		_ci.append(ci)
		_cs.append(cs)
		_st[u] = AD.St.FREE
		_key[u] = -1
		_ring[u] = -1
		_mod[u] = 0
		_side[u] = 1
		_dur[u] = 1
		_vis[u] = 0
		_shp[u] = 0
		_alt[u] = 0.0
		_pox[u] = INF
	_rows = to

func _exit_tree() -> void:
	if _bake >= 0:
		WorkerThreadPool.wait_for_task_completion(_bake)
		_bake = -1
	for r in _cs:
		RenderingServer.free_rid(r)    # children first, then their parents
	for r in _dcs:
		RenderingServer.free_rid(r)
	for r in _mcs:
		RenderingServer.free_rid(r)
	for r in _ci:
		RenderingServer.free_rid(r)
	for r in _dci:
		RenderingServer.free_rid(r)
	for r in _wci:
		RenderingServer.free_rid(r)
	for r in _cci:
		RenderingServer.free_rid(r)
	for r in _mci:
		RenderingServer.free_rid(r)
	for r in _sgi:
		RenderingServer.free_rid(r)
	for r in _hci:
		RenderingServer.free_rid(r)
	for r in _tci:
		RenderingServer.free_rid(r)
	_hci.clear(); _tci.clear()
	_sgi.clear()
	_sgn = 0
	_ci.clear(); _cs.clear(); _dci.clear(); _dcs.clear(); _wci.clear(); _cci.clear(); _mci.clear(); _mcs.clear()
	_rows = 0

# ---------------------------------------------------------------- units

func _unit_pass(army, ex) -> void:
	var nrow: int = army.n
	if nrow > _rows:
		_grow(nrow)
	_nbar = 0
	_nmark = 0
	_nbub = 0
	_nship = 0
	units_drawn = 0
	var anywet: bool = army._swim_live           # swim lane: no wet reads at all while nobody swims
	var ride: Dictionary = army.ships.riding     # navy-n2: soldiers aboard a landing craft are not drawn
	var riding := not ride.is_empty()
	var wet_a: PackedInt32Array = army.wet
	var air_a: PackedInt32Array = army.air
	var air_full := Defs.ARMY_BREATH_TICKS * Defs.BREATH_REFILL_TICKS
	var tick: int = sim.tick
	var now: int = army.now
	var st_a: PackedInt32Array = army.state
	var kd_a: PackedInt32Array = army.kind
	var fa_a: PackedInt32Array = army.faction
	var sq_a: PackedInt32Array = army.squad
	var x_a: PackedInt32Array = army.x
	var y_a: PackedInt32Array = army.y
	var face_a: PackedInt32Array = army.face
	var hp_a: PackedInt32Array = army.hp
	var hpm_a: PackedInt32Array = army.hpmax
	var fl_a: PackedInt32Array = army.flags
	var fired_a: PackedInt32Array = army.fired
	var lod_a: PackedInt32Array = army.lod
	var tg_a: PackedInt32Array = army.target
	var conc_a: PackedInt32Array = army.conc
	var tk_a: PackedInt32Array = army.tk
	var lead_a: PackedInt32Array = army.squads.leader
	var nlead := lead_a.size()
	var nsel := _sel.size()
	var gates := _gates.size() > 0
	var alpha := _alpha
	var ms := _ms
	var cam := _cam_ux
	var adt := clampf((ms - _alt_ms) * 0.001, 0.0, 0.1)   # navy-n7b: seconds since the last pass (plane climb)
	_alt_ms = ms
	if not _pslot.is_empty():
		_pslot.clear()
	var nsh := 0                                          # navy-n7b: night 0..3: plane ground shadows fade in the dark
	var ntv = main.get("night") if main != null else null
	if ntv != null:
		nsh = int(roundf(smoothstep(0.05, 0.5, float(ntv.get("darkness"))) * 3.0))
	for u in nrow:
		var st := st_a[u]
		if st == AD.St.FREE:
			if _st[u] != AD.St.FREE:
				_gone(u, hp_a[u] <= 0 or _st[u] == AD.St.DOWNED)
			continue
		var k := kd_a[u]
		var f := fa_a[u]
		var xu := x_a[u]
		var yu := y_a[u]
		if _st[u] == AD.St.FREE or k != _kd[u] or f != _fa[u]:
			if _st[u] != AD.St.FREE:
				_gone(u, _st[u] == AD.St.DOWNED or _st[u] == AD.St.FIGHT)   # row reused within one frame
			_kd[u] = k
			_fa[u] = f
			_ax[u] = xu; _ay[u] = yu; _bx[u] = xu; _by[u] = yu
			_t0[u] = tick - 1000
			_dur[u] = 1
			_key[u] = -1
			_ring[u] = -1
			_fired[u] = fired_a[u]
			_fog[u] = 2
			_side[u] = 1 if (f & 1) == 0 else -1
			var sk := _shipk[k] if k < _shipk.size() else 0
			if sk != _shp[u]:
				_shp[u] = sk                 # navy-n2: a warship (navy-n7b: or warplane) draws its own textures (no team material)
				RenderingServer.canvas_item_set_material(_cs[u], RID() if sk != 0 else _mat_rid)
			if sk == 2 or _alt[u] != 0.0:    # navy-n7b: a plane snaps to its height when first drawn; others sit on the ground
				_alt[u] = -1.0 if sk == 2 else 0.0
				_pox[u] = INF
				RenderingServer.canvas_item_set_transform(_cs[u], Transform2D())
				RenderingServer.canvas_item_set_z_index(_cs[u], 0)
		_st[u] = st
		if xu != _bx[u] or yu != _by[u]:
			var sdx := xu - _bx[u]
			if sdx > WSUB / 2:
				sdx -= WSUB
			elif sdx < -WSUB / 2:
				sdx += WSUB
			# v021-armyview: a step is drawn over the ticks since the row's last one, so a row that walks k ticks' worth
			# every k-th tick (warm rows: WARM_K; closing rows: 3, army.gd CLOSE_K) moves evenly, never lagging
			# or jumping; a row that steps every tick still gets 1. A non-warm row caps at STEP_MAX (a hot row that
			# stood a while starts walking at once).
			var gap := tick - _t0[u]
			var nd := clampi(gap, 1, AD.WARM_K) if lod_a[u] == AD.Lod.WARM else clampi(gap, 1, STEP_MAX)
			if absi(sdx) > SNAP_SUB or absi(yu - _by[u]) > SNAP_SUB:
				_ax[u] = xu; _ay[u] = yu
			elif _dur[u] > 1 and gap < _dur[u]:
				# the last step is not drawn out yet (a cadence row's skipped step, a warm row turning closing):
				# the new step starts where the row is drawn now, so it never jumps
				var f0 := float(gap) / float(_dur[u])
				var odx := _bx[u] - _ax[u]
				if odx > WSUB / 2:
					odx -= WSUB
				elif odx < -WSUB / 2:
					odx += WSUB
				_ax[u] = posmod(_ax[u] + int(roundf(float(odx) * f0)), WSUB)
				_ay[u] = _ay[u] + int(roundf(float(_by[u] - _ay[u]) * f0))
			else:
				_ax[u] = _bx[u]; _ay[u] = _by[u]
			_bx[u] = xu; _by[u] = yu
			_t0[u] = tick
			_dur[u] = nd
		# where it is drawn: the step a -> b at this frame's sub-tick, nearest east-west copy to the camera. Every step
		# starts at once and ends as the next one is due (v021-armyview2: a 1-tick step too, prev -> cur by the frame
		# alpha as the hero is drawn; it used to play over the tick after it was seen, by which time an every-tick
		# row's next step had replaced it, so a walking HOT row stood every other frame and snapped a step a tick)
		var dur := _dur[u]
		var fr := clampf((float(tick - _t0[u]) + alpha) / float(dur), 0.0, 1.0)
		var dx := _bx[u] - _ax[u]
		if dx > WSUB / 2:
			dx -= WSUB
		elif dx < -WSUB / 2:
			dx += WSUB
		var wx := (float(_ax[u]) + float(dx) * fr) * INV_SUB
		wx += WPX * roundf((cam - wx) / WPX)
		var lx := wx - _origin.x
		var ly := (float(_ay[u]) + float(_by[u] - _ay[u]) * fr) * INV_SUB - _origin.y
		var wt := wet_a[u] if anywet else 0
		if wt != 0:
			ly += roundf(sin(_ms * 0.004 + float(u)) * 1.2)   # swimming: a gentle bob
		if _shp[u] == 2:   # navy-n7b: planes at one point fan out (counted before the cull, so a slot never depends on it)
			var up := (fl_a[u] & AD.F_AIRBORNE) != 0
			var pk := Vector3i(xu, yu, 1) if up else Vector3i(xu >> 8, yu >> 8, 0)
			var sl: int = _pslot.get(pk, 0)
			_pslot[pk] = sl + 1
			var tx := 0.0
			var ty := 0.0
			if sl > 0 and up:                # a V behind the first: alternately left / right, one size further back a pair
				if k >= _psz.size():
					_psz.resize(k + 1)
				if _psz[k] == 0.0:
					var hb := ART.AirSkins.hit_of(_shipid[k], 0)
					_psz[k] = maxf(maxf(hb.size.x, hb.size.y), 8.0)
				var an := float(face_a[u] & 7) * PI * 0.25
				var fx := cos(an)
				var fy := sin(an)
				var sd := -1.0 if (sl & 1) == 1 else 1.0
				var d := float((sl + 1) >> 1) * _psz[k] * PLANE_V
				tx = roundf((-fx * 0.8 - fy * sd) * d)
				ty = roundf((-fy * 0.8 + fx * sd) * d)
			elif sl > 2:                     # parked: past three abreast on the apron row, a queue up the runway
				ty = -PLANE_QUEUE * float(sl - 2)
			elif sl > 0:
				tx = -PLANE_PARK if sl == 1 else PLANE_PARK
			if _pox[u] == INF:
				_pox[u] = tx
				_poy[u] = ty
			elif _pox[u] != tx or _poy[u] != ty:
				var po := Vector2(_pox[u], _poy[u])
				var tg := Vector2(tx, ty)
				po = po.move_toward(tg, maxf(PLANE_GLIDE, po.distance_to(tg) * PLANE_CATCH) * adt)
				_pox[u] = po.x
				_poy[u] = po.y
			lx += roundf(_pox[u])
			ly += roundf(_poy[u])
		var fired := fired_a[u]
		var shot := fired != _fired[u]
		_fired[u] = fired
		if lx < _vx0 or lx > _vx1 or ly < _vy0 or ly > _vy1 or (riding and ride.has(u)):
			if _vis[u] != 0:
				_vis[u] = 0
				RenderingServer.canvas_item_set_visible(_ci[u], false)
			continue
		var mine := f == _myfac
		var see_through := false
		if not mine:
			if _fog[u] == 2 or (u + _frame) % FOG_STRIPES == 0:
				_fog[u] = 1 if ex == null or ex.is_live(xu / Defs.SUB, yu / Defs.SUB) else 0
			var hidden: bool = conc_a[u] != 0 and now - fired > AD.REVEAL_TICKS
			if _fog[u] == 0 or hidden:
				if _vis[u] != 0:
					_vis[u] = 0
					RenderingServer.canvas_item_set_visible(_ci[u], false)
				continue
		else:
			see_through = conc_a[u] != 0 and now - fired > AD.REVEAL_TICKS
		units_drawn += 1
		var ci := _ci[u]
		if _vis[u] == 0:
			_vis[u] = 1
			RenderingServer.canvas_item_set_visible(ci, true)
			_lx[u] = INF
			if _shp[u] == 2:
				_alt[u] = -1.0                 # navy-n7b: a plane coming into view snaps to its height (no climb seen)
		if lx != _lx[u] or ly != _ly[u]:
			_lx[u] = lx
			_ly[u] = ly
			RenderingServer.canvas_item_set_transform(ci, Transform2D(0.0, Vector2(lx, ly)))
		var m := 1 if see_through else 0
		if m != _mod[u]:
			_mod[u] = m
			RenderingServer.canvas_item_set_modulate(ci, Color(1, 1, 1, 0.45 if m == 1 else 1.0))
		# shadow + ring
		var sq := sq_a[u]
		var host := _host[f]
		var big := 1 if (fl_a[u] & AD.F_BIG) != 0 else 0
		var ship := _shp[u] != 0              # navy-n7b: warplanes ride the warship path (own textures, glow, lamps)
		if ship:
			big = 1
		var alt := 0.0
		if _shp[u] == 2:                     # navy-n7b: a flying plane climbs to PLANE_ALT, a parked one sinks onto its berth
			var tgt := PLANE_ALT if (fl_a[u] & AD.F_AIRBORNE) != 0 else 0.0
			alt = _alt[u]
			if alt != tgt:
				alt = tgt if alt < 0.0 else move_toward(alt, tgt, PLANE_CLIMB * adt)
				_alt[u] = alt
				RenderingServer.canvas_item_set_transform(_cs[u], Transform2D(0.0, Vector2(0.0, -roundf(alt))))
				RenderingServer.canvas_item_set_z_index(_cs[u], PLANE_Z if alt > 0.0 else 0)
		var rk := big + (8 if wt != 0 else 0) + (16 + face_a[u] * 16 if ship else 0) + (int(alt) << 8) \
			+ (nsh << 14 if _shp[u] == 2 else 0)
		if sq >= 0 and sq < nsel and _sel[sq] == 1:
			rk += 4
		elif host == 1:
			rk += 2
		if rk != _ring[u]:
			_ring[u] = rk
			RenderingServer.canvas_item_clear(ci)
			if ship:                           # navy-n2: the hull's own dark water and bow foam, under it
				var lk: Dictionary = _look(k, face_a[u])
				var sh: Texture2D = lk.shadow
				var so: Vector2 = -(lk.sh_org as Vector2)
				if _shp[u] == 2:                 # navy-n7b: a plane's ground silhouette, down-right by its height; none parked
					so += (PLANE_SUN * alt + Vector2(2.0, 2.0)).round()
				if _shp[u] == 1 or alt > 0.5:
					RenderingServer.canvas_item_add_texture_rect(ci, Rect2(so, sh.get_size()), sh.get_rid(), false,
						Color(1.0, 1.0, 1.0, 1.0 - 0.25 * float(nsh)) if _shp[u] == 2 else Color.WHITE)
			elif wt != 0:                       # swimming: a ripple ring and a faint wake in place of the shadow
				RenderingServer.canvas_item_add_polyline(ci, _wake, PackedColorArray([WAKE_COL]), 1.0)
				RenderingServer.canvas_item_add_polyline(ci, _ripple, PackedColorArray([RIPPLE_COL]), 1.25)
			else:
				RenderingServer.canvas_item_add_polygon(ci, _shadow_big if big == 1 else _shadow, _c_shadow)
			if (rk & 7) >= 2:
				RenderingServer.canvas_item_add_polyline(ci, _ring_big if big == 1 else _ring_pts,
					_c_sel if (rk & 7) >= 4 else _c_host, 1.5 if (rk & 7) >= 4 else 1.25)
		# sprite: animation by state, facing from the octant, colour from the faction
		if ship:
			# navy-n2: hull at the row's facing (army octants are vessel_art's: 0 E, 1 SE, 2 S ... 7 NE), the flag layer
			# tinted the owner's colour; redrawn only when the facing or the faction changes
			var skey := -2 - (face_a[u] * 64 + f)
			if skey != _key[u]:
				_key[u] = skey
				_ship_sprite(u, k, face_a[u], f)
			if _nship < MAX_SHIP_GLOW:
				_shu[_nship] = u
				_nship += 1
		else:
			var fc := face_a[u]
			var side := _side[u]
			if fc == 7 or fc <= 1:
				side = 1
			elif fc >= 3 and fc <= 5:
				side = -1
			_side[u] = side
			var anim := 0
			var fi := 0
			if st == AD.St.DOWNED:
				anim = ART.Anim.DOWN
			elif fired > 0 and now - fired <= ATTACK_TICKS:
				anim = ART.Anim.ATTACK
				fi = mini((now - fired) * 10 / 30, 2)
			elif tick - _t0[u] <= dur:
				anim = ART.Anim.WALK
				fi = int(ms * 0.008) + u * 3
			else:
				fi = int(ms * 0.003) + u
			var col: int = ART.ANIM_START[anim] + posmod(fi, ART.ANIM_COUNT[anim])
			var key := (((k * 16 + col) * 2 + (1 if side < 0 else 0)) * 32 + f) * 2 + wt
			if key != _key[u]:
				_key[u] = key
				var cs := _cs[u]
				RenderingServer.canvas_item_clear(cs)
				var src := ART.frame_rect(k, anim, fi if anim != ART.Anim.ATTACK else fi, side)
				if wt != 0:                         # waist-deep: the art down to WAIST_PX above the feet, sunk to the water line
					var org := ART.sprite_origin(k)
					var keep := org.y - WAIST_PX
					src.size.y = keep
					RenderingServer.canvas_item_add_texture_rect_region(cs, Rect2(Vector2(-org.x, -keep),
						Vector2(src.size.x, keep)), _tex_rid, src, _tints[f])
				else:
					RenderingServer.canvas_item_add_texture_rect_region(cs, ART.dest_rect(k), _tex_rid, src, _tints[f])
		if wt != 0 and air_a[u] >= air_full and _nbub < MAX_BUBS:   # drowning: a bubble puff
			var bb := _nbub * 3
			_bubs[bb] = lx; _bubs[bb + 1] = ly; _bubs[bb + 2] = float(u)
			_nbub += 1
		# overlay: health bar when hurt, banner over a squad leader, a cross over a downed unit
		var hpv := hp_a[u]
		var hpm := hpm_a[u]
		var head: float = _shh[u] + alt if ship else (38.0 if big == 1 else 32.0) - (WAIST_PX if wt != 0 else 0.0)
		if st == AD.St.DOWNED:
			_mark(lx, ly - 22.0, f, Mark.DOWNED)
		elif hpv < hpm and _nbar < MAX_BARS and hpm > 0:
			var b := _nbar * 4
			_bars[b] = lx; _bars[b + 1] = ly - head; _bars[b + 2] = float(hpv) / float(hpm)
			_bars[b + 3] = float(host)
			_nbar += 1
		if sq >= 0 and sq < nlead and lead_a[sq] == u:
			_mark(lx, ly - head - 4.0, f, Mark.BANNER)
		# a gate opens for its owner's units at / beside it (checked every 4th frame per unit)
		if gates and ((u + _frame) & 3) == 0:
			var g: int = _gate_at.get(tk_a[u], -1)
			if g >= 0 and _gate_own[g] == f:
				_gate_t[g] = _frame
		# a ranged shot: projectile from the shooter to its target (the hit / miss is cosmetic, AD.NS_FX)
		if shot and (fl_a[u] & AD.F_RANGED) != 0:
			var t := tg_a[u]
			if t >= 0 and t < nrow and st_a[t] != AD.St.FREE:
				var hit := _cosmetic_hit(army, u, t, fired)
				var kindv := Shot.ARROW
				var c := int(army.cls[u])
				if c == AD.Cls.RIFLE:
					kindv = Shot.BULLET
				elif c == AD.Cls.FIXED:
					kindv = Shot.ZAP if k == _k_arc else Shot.BULLET
				var tx := float(x_a[t]) * INV_SUB
				tx += WPX * roundf((cam - tx) / WPX)
				var muzzle := 22.0 if c == AD.Cls.FIXED else 16.0
				_spawn(kindv, wx, ly + _origin.y - muzzle, tx, float(y_a[t]) * INV_SUB - 12.0, hit)

func _cosmetic_hit(army, u: int, v: int, t: int) -> bool:
	var bp := clampi(int(army.hitb[u]) + int(army.rank[u]) * AD.RANK_HIT, AD.HIT_MIN, AD.HIT_MAX)
	return AD.ihash(AD.NS_FX, t, u, v) % 10000 < bp

func _mark(x: float, y: float, f: int, what: int) -> void:
	if _nmark >= MAX_MARKS:
		return
	var b := _nmark * 4
	_marks[b] = x; _marks[b + 1] = y; _marks[b + 2] = float(f); _marks[b + 3] = float(what)
	_nmark += 1

## Row u's unit is gone: hide it; a death leaves a fading body where it stood.
func _gone(u: int, died: bool) -> void:
	var was_vis := _vis[u] != 0
	var fc := ((-2 - _key[u]) >> 6) & 7 if _key[u] <= -2 else 0   # navy-n7b: a warship / warplane row's drawn facing
	_st[u] = AD.St.FREE
	_key[u] = -1
	_ring[u] = -1
	if was_vis:
		_vis[u] = 0
		RenderingServer.canvas_item_set_visible(_ci[u], false)
		if died and _shp[u] == 1:          # navy-n2: a warship goes down in a burst (the sim keeps its wreck)
			var wx := _lx[u] + _origin.x
			var wy := _ly[u] + _origin.y
			_spawn(Shot.BURST, wx, wy - 10.0, wx, wy - 10.0, true)
			_spawn(Shot.FLASH, wx, wy - 6.0, wx, wy - 6.0, true)
		elif died and _shp[u] == 2:        # navy-n7b: a warplane shot down: a flash where it flew, its burnt wreck below
			var px := _lx[u] + _origin.x
			var py := _ly[u] + _origin.y
			var pa := maxf(_alt[u], 0.0)
			_spawn(Shot.FLASH, px, py - pa - 4.0, px, py - pa - 4.0, true)
			_corpse(px, py, _kd[u], _fa[u], _side[u], fc)
		elif died:
			_corpse(_lx[u] + _origin.x, _ly[u] + _origin.y, _kd[u], _fa[u], _side[u])

# ---------------------------------------------------------------- warships (lane navy-n2)

## A warship row's sprite child: hull at -org, the flag layer over it tinted the owner's colour (no material).
func _ship_sprite(u: int, k: int, fc: int, f: int) -> void:
	var cs := _cs[u]
	RenderingServer.canvas_item_clear(cs)
	var lk: Dictionary = _look(k, fc)
	var org: Vector2 = lk.org
	var body: Texture2D = lk.body
	var flag: Texture2D = lk.flag
	RenderingServer.canvas_item_add_texture_rect(cs, Rect2(-org, body.get_size()), body.get_rid())
	RenderingServer.canvas_item_add_texture_rect(cs, Rect2(-org, flag.get_size()), flag.get_rid(), false,
		_tints[f] if f >= 0 and f < _tints.size() else ART.NEUTRAL_TINT)
	_shh[u] = org.y + 4.0

## navy-n7b: a warship or warplane kind's baked look at a facing (ship_skins / air_skins textures) and its lamps.
func _look(k: int, fc: int) -> Dictionary:
	return ART.air_look(_shipid[k], fc) if _shipk[k] == 2 else ART.ship_look(_shipid[k], fc)

func _lights(k: int, fc: int) -> Array:
	return ART.AirSkins.night_lights(_shipid[k], fc) if _shipk[k] == 2 else ART.ShipSkins.night_lights(_shipid[k], fc)

## Night: the warships drawn this frame get their glow layer (alpha = the grade's darkness, as the port glows) over
## the night grade, and their lamps go to the night overlay as port lamp pools. By day / with none: all hidden.
func _ship_pass() -> void:
	var dk := 0.0
	var nt = main.get("night") if main != null else null
	if nt != null:
		dk = smoothstep(0.05, 0.5, float(nt.get("darkness")))
	var ng := 0
	if dk > 0.001 and _nship > 0 and ysort != null:
		_sg_root.transform = ysort.get_global_transform()
		var parent := _sg_root.get_canvas_item()
		for i in _nship:
			var u := _shu[i]
			if i == _sgi.size():
				var it := RenderingServer.canvas_item_create()
				RenderingServer.canvas_item_set_parent(it, parent)
				_sgi.append(it)
			var gi := _sgi[i]
			var gk := _kd[u] * 8 + int(sim.army.face[u])
			if gk != _sgk[i]:
				_sgk[i] = gk
				RenderingServer.canvas_item_clear(gi)
				var lk: Dictionary = _look(_kd[u], gk & 7)
				var g: Texture2D = lk.glow
				RenderingServer.canvas_item_add_texture_rect(gi, Rect2(-(lk.org as Vector2), g.get_size()), g.get_rid())
			RenderingServer.canvas_item_set_transform(gi, Transform2D(0.0, Vector2(_lx[u], _ly[u] - roundf(_alt[u]))))
			RenderingServer.canvas_item_set_modulate(gi, Color(1, 1, 1, dk * (0.45 if _mod[u] == 1 else 1.0)))
			if i >= _sgn:
				RenderingServer.canvas_item_set_visible(gi, true)
			ng += 1
	for j in range(ng, _sgn):
		RenderingServer.canvas_item_set_visible(_sgi[j], false)
	_sgn = ng
	# lamps: one anchor per lit warship (moved every frame); the list is rebuilt only when the ships or facings change
	var nl := mini(ng, SHIP_LAMP_SHIPS)
	var sig := 0 if nl > 0 else -1
	for i in nl:
		var u := _shu[i]
		sig = (sig * 31 + (u * 64 + _kd[u]) * 8 + int(sim.army.face[u])) & 0x3fffffff
		if i == _anchors.size():
			var an := Node2D.new()
			_sg_root.add_child(an)
			_anchors.append(an)
		_anchors[i].position = Vector2(_lx[u], _ly[u] - roundf(_alt[u]))
	if sig == _lsig:
		return
	_lsig = sig
	_lamps = []
	for i in nl:
		var u := _shu[i]
		for l: Array in _lights(_kd[u], int(sim.army.face[u])):
			_lamps.append([_anchors[i], l[0], l[1], l[2]])
	var cv = main.get("colony_view") if main != null else null
	var pv = cv.get("port_views") if cv != null else null
	if pv is Dictionary:
		if _lamps.is_empty():
			pv.erase(SHIP_PV)
		else:
			pv[SHIP_PV] = {"glows": [], "lamps": _lamps}

# ---------------------------------------------------------------- deaths

func _corpse(wx: float, wy: float, k: int, f: int, side: int, fc: int = -1) -> void:
	if _dci.size() < MAX_DEAD:
		var it := RenderingServer.canvas_item_create()
		RenderingServer.canvas_item_set_parent(it, ysort.get_canvas_item())
		var its := RenderingServer.canvas_item_create()
		RenderingServer.canvas_item_set_parent(its, it)
		RenderingServer.canvas_item_set_material(its, _mat_rid)
		_dci.append(it)
		_dcs.append(its)
	var i := _dnext % _dci.size()
	_dnext = (i + 1) % MAX_DEAD
	var it2 := _dci[i]
	if _dt[i] < 0.0:
		_dlive += 1
	_dt[i] = _ms
	_dwx[i] = wx
	_dwy[i] = wy
	var its2 := _dcs[i]
	RenderingServer.canvas_item_clear(it2)
	RenderingServer.canvas_item_add_polygon(it2, _shadow, _c_shadow)
	RenderingServer.canvas_item_clear(its2)
	if fc >= 0:                        # navy-n7b: a warplane: its own facing burnt to the vehicle wreck tones (no material)
		var wr: Dictionary = ART.AirSkins.wreck(_shipid[k], fc)
		var wtx: Texture2D = wr.tex
		RenderingServer.canvas_item_add_texture_rect(it2, Rect2(-(wr.org as Vector2), wtx.get_size()), wtx.get_rid())
	else:
		RenderingServer.canvas_item_add_texture_rect_region(its2, ART.dest_rect(k),
			_tex_rid, ART.frame_rect(k, ART.Anim.DOWN, 0, side), _tints[f] if f >= 0 and f < _tints.size() else ART.NEUTRAL_TINT)
	RenderingServer.canvas_item_set_modulate(it2, Color(1, 1, 1, 1))
	RenderingServer.canvas_item_set_transform(it2, Transform2D(0.0, Vector2(_near_x(wx) - _origin.x, wy - _origin.y)))
	RenderingServer.canvas_item_set_visible(it2, true)
	_spawn(Shot.BURST, wx, wy - 8.0, wx, wy - 8.0, true)

func _dead_pass() -> void:
	for i in _dci.size():
		var t := _dt[i]
		if t < 0.0:
			continue
		var age := _ms - t
		var it := _dci[i]
		if age > DEAD_HOLD_MS + DEAD_FADE_MS:
			_dt[i] = -1.0
			_dlive -= 1
			RenderingServer.canvas_item_set_visible(it, false)
			continue
		RenderingServer.canvas_item_set_transform(it, Transform2D(0.0, Vector2(_near_x(_dwx[i]) - _origin.x, _dwy[i] - _origin.y)))
		if age > DEAD_HOLD_MS:
			RenderingServer.canvas_item_set_modulate(it, Color(1, 1, 1, 1.0 - (age - DEAD_HOLD_MS) / DEAD_FADE_MS))

# ---------------------------------------------------------------- shots, hits, dust

func _spawn(kind: int, x0: float, y0: float, x1: float, y1: float, hit: bool) -> void:
	var lx0 := _near_x(x0) - _origin.x
	var lx1 := _near_x(x1) - _origin.x
	var ly0 := y0 - _origin.y
	var ly1 := y1 - _origin.y
	if (lx0 < _vx0 or lx0 > _vx1 or ly0 < _vy0 or ly0 > _vy1) and (lx1 < _vx0 or lx1 > _vx1 or ly1 < _vy0 or ly1 > _vy1):
		return                         # neither end on screen
	var i := _snext
	_snext = (_snext + 1) % MAX_SHOTS
	var b := i * SHOT_N
	if _shots[b + 6] < 0.0:
		_slive += 1
	var d := Vector2(x1 - x0, y1 - y0).length()
	var travel := 0.0
	match kind:
		Shot.ARROW:
			travel = clampf(d * 1.6, 120.0, 420.0)
		Shot.BULLET:
			travel = clampf(d * 0.35, 40.0, 120.0)
		Shot.ZAP:
			travel = 0.0
	_shots[b] = x0; _shots[b + 1] = y0; _shots[b + 2] = x1; _shots[b + 3] = y1
	_shots[b + 4] = _ms; _shots[b + 5] = travel; _shots[b + 6] = float(kind); _shots[b + 7] = 1.0 if hit else 0.0
	_shots[b + 8] = float((i * 7919 + int(_ms)) % 997)

## New fx ring entries (melee blows that landed): a spark on the target.
func _fx_pass(army) -> void:
	var head: int = army.fx_head
	if _fx_seen < 0 or head < _fx_seen:
		_fx_seen = head
		return
	if head == _fx_seen:
		return
	var fx: PackedInt32Array = army.fx
	var ring := fx.size() / 4
	if ring == 0:
		_fx_seen = head
		return
	var nrow: int = army.n
	var fl_a: PackedInt32Array = army.flags
	var st_a: PackedInt32Array = army.state
	var x_a: PackedInt32Array = army.x
	var y_a: PackedInt32Array = army.y
	for h in range(maxi(_fx_seen, head - ring), head):
		var i := (h % ring) * 4
		var a := fx[i + 1]
		var v := fx[i + 2]
		if a < 0 or a >= nrow or v < 0 or v >= nrow or st_a[v] == AD.St.FREE:
			continue
		if (fl_a[a] & AD.F_RANGED) != 0:
			continue                     # ranged hits show when the projectile lands
		var hit := _cosmetic_hit(army, a, v, fx[i])
		var vx := float(x_a[v]) * INV_SUB
		var vy := float(y_a[v]) * INV_SUB - 14.0
		_spawn(Shot.SPARK if hit else Shot.CLANG, vx, vy, vx, vy, hit)
	_fx_seen = head

func _turret_pass(defs, army) -> void:
	var keys: PackedInt32Array = defs.t_key
	var rdy: PackedInt32Array = defs.t_ready
	var tgt: PackedInt32Array = defs.t_tgt
	var nt := keys.size()
	if _tr.size() != nt:
		_tr = rdy.duplicate()
		_trk = keys.duplicate()
		return
	var nrow: int = army.n
	var st_a: PackedInt32Array = army.state
	for i in nt:
		if rdy[i] == _tr[i]:
			continue
		var same := keys[i] == _trk[i]
		_tr[i] = rdy[i]
		_trk[i] = keys[i]
		var v := tgt[i]
		if not same or v < 0 or v >= nrow or st_a[v] == AD.St.FREE:
			continue
		var tx := float((keys[i] % Defs.WORLD_W) * TPX + TPX / 2)
		var ty := float((keys[i] / Defs.WORLD_W) * TPX + TPX / 2) - 22.0
		var vx := float(army.x[v]) * INV_SUB
		var vy := float(army.y[v]) * INV_SUB - 12.0
		turret_fired += 1
		_spawn(Shot.FLASH, tx, ty, tx, ty, true)
		_spawn(Shot.BULLET, tx, ty, vx, vy, _cosmetic_turret(i, v, rdy[i]))

## v023-outart traps (sim.defences r_*: spike pits and landmines, one per tile). Who sees what (lead's rule): the owner
## sees their own mines and spikes; nobody else ever sees a mine (armed or sprung); everyone sees spike traps (no fog
## check, like walls). Sprung (r_armed 0) = the stage 1 sprite. Traps lie flush with the ground, so each item sorts at
## its tile's north edge: anything standing on or south of the tile draws over it. Rescanned every 250 ms or on a
## camera band / origin change; redrawn only when the set changed.
func _trap_pass(defs, n: int, replace: bool) -> void:
	if not replace and _ms - _trscan < 250.0:
		return
	_trscan = _ms
	var keys: PackedInt32Array = defs.r_key
	var pids: PackedInt32Array = defs.r_pid
	var armed: PackedInt32Array = defs.r_armed
	var kinds: PackedInt32Array = defs.r_kind
	var nk := kinds.size()
	var sig := n * 7919 + me * 131
	for i in n:
		sig = (sig * 31 + keys[i] * 8 + armed[i] * 4 + (kinds[i] if i < nk else 0) * 2 + pids[i] * 977) & 0x3fffffff
	if sig == _trsig and not replace:
		return
	_trsig = sig
	_mod_ensure()
	var used := 0
	var org := Vector2(ART.WALL_ORIGIN)
	var size := Vector2(ART.WALL_SIZE)
	for i in n:
		var mine := i < nk and kinds[i] == DefencesSim.TRAP_MINE
		if mine and pids[i] != me:
			continue
		if used >= _trci.size():
			var it := RenderingServer.canvas_item_create()
			RenderingServer.canvas_item_set_parent(it, ysort.get_canvas_item())
			RenderingServer.canvas_item_set_material(it, _mat_rid)
			_trci.append(it)
		var ci: RID = _trci[used]
		used += 1
		RenderingServer.canvas_item_clear(ci)
		var tx := keys[i] % Defs.WORLD_W
		var ty := keys[i] / Defs.WORLD_W
		var wx := _near_x(float(tx * TPX + TPX / 2)) - _origin.x
		var top := float(ty * TPX) - 1.0 - _origin.y
		RenderingServer.canvas_item_set_transform(ci, Transform2D(0.0, Vector2(wx, top)))
		var st := 0 if armed[i] == 1 else 1
		var src := mod_rect(KD_MINE if mine else KD_SPIKE, 0, st)
		RenderingServer.canvas_item_add_texture_rect_region(ci, Rect2(Vector2(0.0, float(TPX / 2) + 1.0) - org, size), _mod_rid, src, ART.team_tint(pids[i]))
	for j in range(used, _trn):
		RenderingServer.canvas_item_clear(_trci[j])
	_trn = used

func _cosmetic_turret(i: int, v: int, t: int) -> bool:
	return AD.ihash(AD.NS_FX, t, 100000 + i, v) % 10000 < 6500

# ---------------------------------------------------------------- walls, gates, towers, emplacements

func _walls_rebuild(nplay: int, army) -> void:
	# Old pieces that vanished at low hp broke: a burst of rubble where they stood.
	var old := {}
	for c in _pn:
		old[_pk[c]] = 1 if _php[c] * 3 < _phm[c] * 2 else 0
	_wobj.clear()
	_pn = 0
	_gate_at.clear()
	_gates.resize(0)
	_gate_own.resize(0)
	var rows := {}
	var tw := Defs.WORLD_W
	for p in nplay:
		var pc = sim.players[p].colony
		var w = pc.walls if pc != null else null   # no colony = no walls
		_wobj.append(w)
		if w == null:
			continue
		var wn: int = w.n
		for s in wn:
			var key: int = w.key[s]
			var c := _pn
			_pn += 1
			if _pp.size() < _pn:
				var to := _pn + 64
				_pp.resize(to); _ps.resize(to); _pk.resize(to); _prow.resize(to); _phm.resize(to)
				_php.resize(to); _pst.resize(to); _popen.resize(to)
			var tx := key % tw
			var ty := key / tw
			_pp[c] = p
			_ps[c] = s
			_pk[c] = key
			_phm[c] = maxi(1, int(w.hpmax_at(tx, ty)))
			var hpv: int = w.hp[s]
			_php[c] = hpv
			_pst[c] = 1 if hpv * 2 < _phm[c] else 0
			_popen[c] = 0
			old.erase(key)
			var rid := ty * 4096 + tx / WCH
			var r: int = rows.get(rid, -1)
			if r < 0:
				r = rows.size()
				rows[rid] = r
				if _wci.size() <= r:
					var it := RenderingServer.canvas_item_create()
					RenderingServer.canvas_item_set_parent(it, ysort.get_canvas_item())
					RenderingServer.canvas_item_set_material(it, _mat_rid)
					_wci.append(it)
				if _wrid.size() <= r:
					_wrid.resize(r + 32); _wax.resize(r + 32); _way.resize(r + 32); _wdirty.resize(r + 32)
				_wrid[r] = rid
				_wax[r] = float((tx / WCH) * WCH * TPX)
				_way[r] = float(ty * TPX + TPX / 2)
			_prow[c] = r
			var kd := int(w.kind[s])
			if kd == Walls.GATE or kd == Walls.STONE_GATE:
				var g := _gates.size()
				_gates.append(c)
				_gate_own.append(int(w.own[s]))
				_gate_at[key] = g
				_gate_at[Defs.tkey(tx + 1, ty)] = g
				_gate_at[Defs.tkey(tx - 1, ty)] = g
				_gate_at[Defs.tkey(tx, ty + 1)] = g
				_gate_at[Defs.tkey(tx, ty - 1)] = g
	_gate_t.resize(_gates.size())
	_gate_t.fill(-100)
	var nr := rows.size()
	for r in _wci.size():
		RenderingServer.canvas_item_clear(_wci[r])
	_wn = nr
	for r in nr:
		_wdirty[r] = 1
	_walls_draw()
	_walls_place()
	for key in old:
		if int(old[key]) == 1:
			var bx := float((int(key) % tw) * TPX + TPX / 2)
			var by := float((int(key) / tw) * TPX + TPX / 2)
			_spawn(Shot.BURST, bx, by - 10.0, bx, by - 10.0, false)
			_spawn(Shot.DUST, bx, by - 4.0, bx, by - 4.0, false)

## Redraw every dirty row item from the cached pieces.
func _walls_draw() -> void:
	for r in _wn:
		if _wdirty[r] == 1:
			RenderingServer.canvas_item_clear(_wci[r])
	for c in _pn:
		var r := _prow[c]
		if _wdirty[r] == 1:
			_draw_piece(c)
	for r in _wn:
		_wdirty[r] = 0

func _draw_piece(c: int) -> void:
	var w = _wobj[_pp[c]]
	var s := _ps[c]
	var key := _pk[c]
	var tw := Defs.WORLD_W
	var tx := key % tw
	var ty := key / tw
	var r := _prow[c]
	var kd := int(w.kind[s])
	var stage := int(_pst[c])
	var tint := ART.team_tint(int(w.pid[s]))
	if (int(w.flags[s]) & Walls.F_SITE) != 0:
		tint.a = 0.5
	var mask := 0
	if _joins(w, tx, ty - 1):
		mask |= 1
	if _joins(w, tx + 1, ty):
		mask |= 2
	if _joins(w, tx, ty + 1):
		mask |= 4
	if _joins(w, tx - 1, ty):
		mask |= 8
	var ox := float(tx * TPX + TPX / 2) - _wax[r]
	var src: Rect2
	var org: Vector2
	var size: Vector2
	if kd == Walls.GATE or kd == Walls.STONE_GATE:
		var axis := 1 if (mask & 10) == 0 and (mask & 5) != 0 else 0
		src = ART.gate_rect(axis, _popen[c] == 1, stage)
		org = ART.WALL_ORIGIN
		size = Vector2(ART.WALL_SIZE)
	elif kd == Walls.TOWER:
		src = ART.tower_rect(mask, stage)
		org = ART.TOWER_ORIGIN
		size = Vector2(ART.TOWER_SIZE)
	elif kd == Walls.TURRET:
		src = ART.frame_rect(_k_gun, ART.Anim.IDLE, 0, 1)
		org = ART.UNIT_ORIGIN
		size = Vector2(ART.CELL, ART.CELL)
		if stage == 1:
			tint = tint.darkened(0.3)
	elif kd >= Walls.CONCRETE:
		# v0.2.1 kinds (6-9) live in a small side atlas (same detail | fill split, so the shared material fits).
		_mod_ensure()
		src = mod_rect(kd, mask, stage)
		org = ART.WALL_ORIGIN
		size = Vector2(ART.WALL_SIZE)
		RenderingServer.canvas_item_add_texture_rect_region(_wci[r], Rect2(Vector2(ox, 0.0) - org, size), _mod_rid, src, tint)
		return
	else:
		src = ART.wall_rect(ART.wall_kind(Walls.kind_name(kd)), mask, stage)
		org = ART.WALL_ORIGIN
		size = Vector2(ART.WALL_SIZE)
	RenderingServer.canvas_item_add_texture_rect_region(_wci[r], Rect2(Vector2(ox, 0.0) - org, size), _tex_rid, src, tint)

func _joins(w, tx: int, ty: int) -> bool:
	var k: int = w.kind_at(tx, ty)
	return k >= 0 and not Walls.is_gun(k)

## v0.2.1 side atlas layout: MOD_COLS cells per row, each ART.WALL_SIZE padded to MOD_PX x MOD_PY. Cells 0-31 =
## concrete wall (stage * 16 + mask); 32 + d * 2 + stage = defence d (0 bunker, 1 mg_nest, 2 at_gun, 3 landmine,
## 4 spike trap: v023-outart, kd -2; navy-n5: 5 aa_gun, 6 coastal_gun, 7 radar_post = Walls 10-12, navy-n4 art;
## orbit-6: 8 sky_launcher = Walls 13).
const MOD_COLS := 20
const MOD_PX := 34
const MOD_PY := 58
const MOD_CELLS := 50
const MOD_DEFS := ["bunker", "mg_nest", "at_gun", "landmine", "spike_trap", "aa_gun", "coastal_gun", "radar_post", "sky_launcher"]
const KD_MINE := -1                  # mod_cell kd for a trap (no Walls kind): landmine / spike trap
const KD_SPIKE := -2

static func mod_cell(kd: int, mask: int, stage: int) -> int:
	var st := clampi(stage, 0, 1)
	if kd == Walls.CONCRETE:
		return st * 16 + (mask & 15)
	var d := 3                       # landmine (callers pass KD_MINE = -1 for a mine)
	if kd == KD_SPIKE:
		d = 4
	elif kd == Walls.BUNKER:
		d = 0
	elif kd == Walls.MG_NEST:
		d = 1
	elif kd == Walls.AT_GUN:
		d = 2
	elif kd == Walls.AA_GUN:
		d = 5
	elif kd == Walls.COASTAL_GUN:
		d = 6
	elif kd == Walls.RADAR:
		d = 7
	elif kd == Walls.SKY_LAUNCHER:
		d = 8
	return 32 + d * 2 + st

static func mod_rect(kd: int, mask: int, stage: int) -> Rect2:
	var i := mod_cell(kd, mask, stage)
	return Rect2(float((i % MOD_COLS) * MOD_PX), float((i / MOD_COLS) * MOD_PY), float(ART.WALL_SIZE.x), float(ART.WALL_SIZE.y))

## The side atlas image: detail on the left half, white fill mask at x + half width (fill_offset 0.5, like ART).
static func mod_image() -> Image:
	var walls = load(ART.WALLS_PATH)
	var hw := MOD_COLS * MOD_PX
	var rows := (MOD_CELLS + MOD_COLS - 1) / MOD_COLS
	var im := Image.create(2 * hw, rows * MOD_PY, false, Image.FORMAT_RGBA8)
	for i in MOD_CELLS:
		var src: Image
		if i < 32:
			src = walls.wall("concrete_wall", i % 16, i / 16)
		else:
			src = walls.defence(MOD_DEFS[(i - 32) / 2], (i - 32) % 2)
		var p: Array = ART._split(src, false)
		var det: Image = p[0]
		var full := Rect2i(Vector2i.ZERO, det.get_size())
		var x := (i % MOD_COLS) * MOD_PX
		var y := (i / MOD_COLS) * MOD_PY
		im.blit_rect(det, full, Vector2i(x, y))
		im.blit_rect(p[1], full, Vector2i(x + hw, y))
	return im

func _mod_ensure() -> void:
	if _mod_tex == null:
		_mod_tex = ImageTexture.create_from_image(mod_image())
		_mod_rid = _mod_tex.get_rid()

## Row anchors -> local px at the nearest east-west copy (on an origin shift / camera band change only).
func _walls_place() -> void:
	for r in _wn:
		RenderingServer.canvas_item_set_transform(_wci[r],
			Transform2D(0.0, Vector2(_near_x(_wax[r] + WCH * TPX * 0.5) - WCH * TPX * 0.5 - _origin.x, _way[r] - _origin.y)))

## hp scan: damage stages (redraw that row), hits (dust), gates opening for their owner's units.
func _walls_scan() -> void:
	var any := false
	var tw := Defs.WORLD_W
	for c in _pn:
		var w = _wobj[_pp[c]]
		var s := _ps[c]
		var hpv: int = w.hp[s]
		if hpv != _php[c]:
			if hpv < _php[c]:
				var bx := float((_pk[c] % tw) * TPX + TPX / 2)
				var by := float((_pk[c] / tw) * TPX + TPX / 2)
				_spawn(Shot.DUST, bx, by - 14.0, bx, by - 14.0, true)
			_php[c] = hpv
			var stg := 1 if hpv * 2 < _phm[c] else 0
			if stg != _pst[c]:
				_pst[c] = stg
				_wdirty[_prow[c]] = 1
				any = true
	for g in _gates.size():
		var c := _gates[g]
		var w = _wobj[_pp[c]]
		var locked: bool = (int(w.flags[_ps[c]]) & Walls.F_LOCKED) != 0
		var op := 1 if not locked and _frame - _gate_t[g] < 24 else 0
		if op != _popen[c]:
			_popen[c] = op
			_wdirty[_prow[c]] = 1
			any = true
	if any:
		_walls_draw()

# ---------------------------------------------------------------- raid camps

func _camp_pass(raids, nc: int, ex, replace: bool) -> void:
	var grew := false
	while _cci.size() < nc:
		var it := RenderingServer.canvas_item_create()
		RenderingServer.canvas_item_set_parent(it, ysort.get_canvas_item())
		RenderingServer.canvas_item_set_visible(it, false)
		_cci.append(it)
		_cdraw.append(0)
		grew = true
	if not grew and not replace and _ms - _cscan < 500.0:
		return
	_cscan = _ms
	for c in nc:
		var t: Vector2i = raids.camp_xy(c)
		var want := 0
		if ex == null or ex.tile_state(t.x, t.y) > 0:
			want = 1 if raids.camp_alive(c) else 2
		var it2 := _cci[c]
		if want != _cdraw[c]:
			_cdraw[c] = want
			RenderingServer.canvas_item_clear(it2)
			if want == 0:
				RenderingServer.canvas_item_set_visible(it2, false)
				continue
			_draw_camp(it2, want == 2)
			RenderingServer.canvas_item_set_visible(it2, true)
		if want != 0:
			var wx := float(t.x * TPX + TPX / 2)
			RenderingServer.canvas_item_set_transform(it2, Transform2D(0.0,
				Vector2(_near_x(wx) - _origin.x, float(t.y * TPX + TPX) - _origin.y)))

## A bandit camp, drawn in code (no atlas art): hide tents round a fire, a stake fence, a red war banner.
## Razed: ash, charred stakes, a torn banner. Origin = the camp's front edge (y-sorts with the world).
func _draw_camp(it: RID, razed: bool) -> void:
	var ash := Color(0.18, 0.15, 0.14, 0.55)
	RenderingServer.canvas_item_add_polygon(it, _ellipse_at(Vector2(0, -16), 44.0, 20.0, 20), PackedColorArray([ash if razed else Color(0.30, 0.24, 0.16, 0.35)]))
	var stake := Color(0.22, 0.15, 0.10) if razed else Color(0.42, 0.29, 0.17)
	for i in 13:
		var a := PI * 0.95 + float(i) / 12.0 * PI * 1.1
		var p := Vector2(cos(a) * 46.0, -16.0 + sin(a) * 22.0)
		var hgt := 6.0 if razed and i % 3 != 0 else 12.0
		RenderingServer.canvas_item_add_line(it, p, p + Vector2(0, -hgt), stake, 2.0)
	if razed:
		for i in 3:
			var p2 := Vector2(-22.0 + i * 22.0, -24.0 + (i % 2) * 8.0)
			RenderingServer.canvas_item_add_polygon(it, _ellipse_at(p2, 9.0, 4.0, 10), PackedColorArray([Color(0.08, 0.07, 0.07, 0.8)]))
		RenderingServer.canvas_item_add_line(it, Vector2(26, -8), Vector2(26, -40), Color(0.15, 0.11, 0.09), 2.0)
		RenderingServer.canvas_item_add_polygon(it, PackedVector2Array([Vector2(27, -40), Vector2(36, -37), Vector2(31, -34), Vector2(27, -33)]),
			PackedColorArray([Color(0.40, 0.10, 0.10)]))
		return
	var hide := Color(0.48, 0.30, 0.20)
	var hide_dk := Color(0.32, 0.19, 0.13)
	for b: Vector2 in [Vector2(-24, -26), Vector2(20, -30), Vector2(-4, -6)]:
		_camp_tent(it, b, hide, hide_dk)
	_camp_fire(it, Vector2(6, -16))
	# war banner: tall pole, red cloth with a black notch, team-less (bandits)
	var pole := Vector2(30, -10)
	_camp_banner(it, pole, ART.NEUTRAL_TINT.lightened(0.15))
	RenderingServer.canvas_item_add_polygon(it, _ellipse_at(pole + Vector2(6, -36), 2.5, 2.5, 8), PackedColorArray([Color(0.08, 0.05, 0.06)]))

func _camp_tent(it: RID, b: Vector2, hide: Color, hide_dk: Color) -> void:
	RenderingServer.canvas_item_add_polygon(it, _ellipse_at(b + Vector2(0, 1), 12.0, 3.5, 10), _c_shadow)
	RenderingServer.canvas_item_add_polygon(it, PackedVector2Array([b + Vector2(-12, 0), b + Vector2(0, -18), b + Vector2(0, 0)]), PackedColorArray([hide_dk]))
	RenderingServer.canvas_item_add_polygon(it, PackedVector2Array([b + Vector2(0, -18), b + Vector2(12, 0), b + Vector2(0, 0)]), PackedColorArray([hide]))
	RenderingServer.canvas_item_add_polygon(it, PackedVector2Array([b + Vector2(-3, 0), b + Vector2(0, -8), b + Vector2(3, 0)]), PackedColorArray([Color(0.10, 0.07, 0.06)]))
	RenderingServer.canvas_item_add_line(it, b + Vector2(0, -18), b + Vector2(-3, -22), hide_dk, 1.0)
	RenderingServer.canvas_item_add_line(it, b + Vector2(0, -18), b + Vector2(3, -22), hide_dk, 1.0)

## Fire: stones, logs, flames (static; the banner carries the colour).
func _camp_fire(it: RID, fp: Vector2) -> void:
	RenderingServer.canvas_item_add_polygon(it, _ellipse_at(fp, 6.0, 2.5, 10), PackedColorArray([Color(0.35, 0.33, 0.32)]))
	RenderingServer.canvas_item_add_polygon(it, PackedVector2Array([fp + Vector2(-4, 0), fp + Vector2(0, -9), fp + Vector2(4, 0)]), PackedColorArray([Color(0.98, 0.55, 0.15)]))
	RenderingServer.canvas_item_add_polygon(it, PackedVector2Array([fp + Vector2(-2, 0), fp + Vector2(0, -5), fp + Vector2(2, 0)]), PackedColorArray([Color(1.0, 0.88, 0.45)]))

func _camp_banner(it: RID, pole: Vector2, cloth: Color) -> void:
	RenderingServer.canvas_item_add_line(it, pole, pole + Vector2(0, -44), Color(0.20, 0.13, 0.08), 2.0)
	RenderingServer.canvas_item_add_polygon(it, PackedVector2Array([pole + Vector2(1, -44), pole + Vector2(16, -40), pole + Vector2(10, -35), pole + Vector2(16, -30), pole + Vector2(1, -28)]),
		PackedColorArray([cloth]))

static func _ellipse_at(c: Vector2, rx: float, ry: float, n: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in n:
		var a := TAU * float(i) / float(n)
		out.append(c + Vector2(cos(a) * rx, sin(a) * ry))
	return out

# ---------------------------------------------------------------- raids: columns on the march + the cue

func _raid_pass(raids, army, nraid: int, ex) -> void:
	var sig: int = nraid * 1000003 + int(raids.next_raid_id) * 131 + int(raids.launched)
	if sig != _rsig or _ms - _rscan > 500.0:
		_rsig = sig
		_rscan = _ms
		_raid_cache(raids, army, nraid)
	var tick: int = sim.tick
	for r in _rn:
		var b := r * RN
		var st := _raid[b + 1]
		var hx: float
		var hy: float
		if st == Raids.RS_MARCH:
			var span := maxi(1, _raid[b + 3] - _raid[b + 2])
			var f := clampf((float(tick - _raid[b + 2]) - 1.0 + _alpha) / float(span), 0.0, 1.0)
			var ddx := _raid[b + 6] - _raid[b + 4]
			if ddx > Defs.WORLD_W / 2:
				ddx -= Defs.WORLD_W
			elif ddx < -Defs.WORLD_W / 2:
				ddx += Defs.WORLD_W
			hx = (float(_raid[b + 4]) + float(ddx) * f) * TPX + TPX * 0.5
			hy = (float(_raid[b + 5]) + float(_raid[b + 7] - _raid[b + 5]) * f) * TPX + TPX * 0.5
			# march column: figures trail behind the head, two files, walking
			var dir := Vector2(float(ddx), float(_raid[b + 7] - _raid[b + 5])).normalized()
			if dir == Vector2.ZERO:
				dir = Vector2.RIGHT
			var side := 1 if dir.x >= 0.0 else -1
			var nfig := mini(MARCH_FIGS, _raid[b + 8])
			var seen: bool = ex == null or ex.is_live(int(floorf(hx / TPX)), int(floorf(hy / TPX)))
			for i in nfig:
				var off := float(i / 2) * 15.0 + float(i % 2) * 7.0
				var perp := Vector2(-dir.y, dir.x) * (5.0 if i % 2 == 0 else -5.0)
				var p := Vector2(hx, hy) - dir * off + perp
				_march_fig(_fign, p, _rkinds[r * MARCH_FIGS + i], side, seen, i)
				_fign += 1
		else:
			hx = float(_raid[b + 10])
			hy = float(_raid[b + 11])
		_raid[b + 10] = int(hx)
		_raid[b + 11] = int(hy)
		_raid[b + 12] = 1 if ex == null or ex.is_live(int(floorf(hx / TPX)), int(floorf(hy / TPX))) else 0
	# labels: once a second (strings allocate)
	for r in _rn:
		var b2 := r * RN
		var secs := maxi(0, (_raid[b2 + 3] - tick) / 30) if _raid[b2 + 1] == Raids.RS_MARCH else -1
		if secs != _rsec[r]:
			_rsec[r] = secs
			_rlabel[r] = ("Bandits  %s" % Contract.game_span(_raid[b2 + 3] - tick)) if secs >= 0 else "Bandits!"   # never the words of a civ's army (row 23)

func _raid_cache(raids, army, nraid: int) -> void:
	_rn = 0
	var need := nraid * RN
	if _raid.size() < need:
		_raid.resize(need)
		_rkinds.resize(nraid * MARCH_FIGS)
	while _rlabel.size() < nraid:
		_rlabel.append("")
		_rsec.append(-2)
	var rows: PackedInt64Array = raids.raids
	for r in nraid:
		var rid := int(rows[r * Raids.R_N + Raids.R_ID])
		var info: Dictionary = raids.raid_info(rid)
		if info.is_empty():
			continue
		var b := _rn * RN
		var pid: int = info.pid
		var st: int = info.state
		if st == Raids.RS_LEAVING:
			continue
		var from: Array = info.from
		var edge: Array = info.edge
		_raid[b] = pid
		_raid[b + 1] = st
		_raid[b + 2] = info.launch
		_raid[b + 3] = info.arrive
		_raid[b + 4] = from[0]; _raid[b + 5] = from[1]
		_raid[b + 6] = edge[0]; _raid[b + 7] = edge[1]
		_raid[b + 8] = info.units
		_raid[b + 9] = 1 if pid == me else 0
		var kt: Array = info.target
		_raid[b + 12] = 0
		_raid[b + 13] = kt[0]
		_raid[b + 14] = kt[1]
		if st != Raids.RS_MARCH:
			# assault: the cue follows the party's squads (their leaders' mean position)
			var sqs: PackedInt32Array = raids.party_squads(rid)
			var sx := 0.0
			var sy := 0.0
			var cnt := 0
			var ax0 := -1.0
			for sq in sqs:
				var u: int = army.squads.leader[sq] if sq >= 0 and sq < army.squads.leader.size() else -1
				if u < 0 or u >= int(army.n) or int(army.state[u]) == AD.St.FREE:
					continue
				var ux := float(army.x[u]) * INV_SUB
				if ax0 < 0.0:
					ax0 = ux
				ux = ax0 + float(Defs.wrap_delta_sub(int(army.x[u]), int(ax0 / INV_SUB))) * INV_SUB
				sx += ux
				sy += float(army.y[u]) * INV_SUB
				cnt += 1
			if cnt == 0:
				_raid[b + 10] = edge[0] * TPX + TPX / 2      # arrived, rows not spawned yet: the edge point
				_raid[b + 11] = edge[1] * TPX + TPX / 2
			else:
				_raid[b + 10] = int(sx / cnt)
				_raid[b + 11] = int(sy / cnt)
		var kinds: Dictionary = info.kinds
		var seq := PackedInt32Array()
		for i in int(kinds.get("bandit_boss", 0)):
			seq.append(_k_boss)
		for i in int(kinds.get("bandit_thug", 0)):
			seq.append(_k_thug)
		for i in int(kinds.get("bandit_archer", 0)):
			seq.append(_k_archer)
		for i in int(kinds.get("bandit_sapper", 0)):
			seq.append(_k_sapper)
		var thug := _k_thug
		for i in MARCH_FIGS:
			_rkinds[_rn * MARCH_FIGS + i] = seq[i * seq.size() / MARCH_FIGS] if seq.size() > 0 else thug
		_rsec[_rn] = -2
		_rn += 1

## One pooled figure at world point p: sprite kind k in faction `fac`'s colour. Raiders and marching soldiers walk; `anim`
## + `fi` pose a drilling one. In water it is drawn to the waist (a cart whole), as the swimming units are.
func _march_fig(i: int, p: Vector2, k: int, side: int, seen: bool, n: int, fac: int = AD.Faction.BANDIT,
		anim: int = ART.Anim.WALK, fi: int = -1) -> void:
	while _mci.size() <= i:
		var ci := RenderingServer.canvas_item_create()
		RenderingServer.canvas_item_set_parent(ci, ysort.get_canvas_item())
		RenderingServer.canvas_item_set_visible(ci, false)
		RenderingServer.canvas_item_add_polygon(ci, _shadow, _c_shadow)
		var cs := RenderingServer.canvas_item_create()
		RenderingServer.canvas_item_set_parent(cs, ci)
		RenderingServer.canvas_item_set_material(cs, _mat_rid)
		_mci.append(ci)
		_mcs.append(cs)
		_mkey.append(-1)
		_mvis.append(0)
		_mbase.append(0)
	var lx := _near_x(p.x) - _origin.x
	var ly := p.y - _origin.y
	var on := seen and lx >= _vx0 and lx <= _vx1 and ly >= _vy0 and ly <= _vy1
	var it := _mci[i]
	if not on:
		if _mvis[i] != 0:
			_mvis[i] = 0
			RenderingServer.canvas_item_set_visible(it, false)
		return
	if _mvis[i] == 0:
		_mvis[i] = 1
		RenderingServer.canvas_item_set_visible(it, true)
	RenderingServer.canvas_item_set_transform(it, Transform2D(0.0, Vector2(lx, ly)))
	if k == _k_craft:                      # war-l7: a civ's landing craft at sea; `side` is its facing (octant)
		if _mbase[i] != 3:
			_mbase[i] = 3
			RenderingServer.canvas_item_set_material(_mcs[i], RID())
		if _mkey[i] != -2 - (side * 64 + fac):
			_mkey[i] = -2 - (side * 64 + fac)
			var lk: Dictionary = _look(k, side)
			RenderingServer.canvas_item_clear(it)
			RenderingServer.canvas_item_add_texture_rect(it, Rect2(-(lk.sh_org as Vector2), lk.shadow.get_size()), lk.shadow.get_rid())
			RenderingServer.canvas_item_clear(_mcs[i])
			RenderingServer.canvas_item_add_texture_rect(_mcs[i], Rect2(-(lk.org as Vector2), lk.body.get_size()), lk.body.get_rid())
			RenderingServer.canvas_item_add_texture_rect(_mcs[i], Rect2(-(lk.org as Vector2), lk.flag.get_size()), lk.flag.get_rid(), false, _tints[fac])
		return
	if _mbase[i] == 3:
		RenderingServer.canvas_item_set_material(_mcs[i], _mat_rid)
	if fi < 0:
		fi = int(_ms * 0.008) + n * 3
	var base := 1 if ART.is_vehicle(k) else 0
	var wade: bool = base == 0 and sim.world.terrain_peek(int(floorf(p.x / TPX)), int(floorf(p.y / TPX))) == Defs.Terrain.WATER
	if wade:
		base = 2
	if base != _mbase[i]:
		_mbase[i] = base
		RenderingServer.canvas_item_clear(it)
		if base == 2:
			RenderingServer.canvas_item_add_polyline(it, _ripple, PackedColorArray([RIPPLE_COL]), 1.25)
		else:
			RenderingServer.canvas_item_add_polygon(it, _shadow_big if base == 1 else _shadow, _c_shadow)
	var col: int = ART.ANIM_START[anim] + posmod(fi, ART.ANIM_COUNT[anim])
	var key := (((k * 16 + col) * 2 + (1 if side < 0 else 0)) * 32 + fac) * 2 + (1 if wade else 0)
	if key != _mkey[i]:
		_mkey[i] = key
		var its := _mcs[i]
		RenderingServer.canvas_item_clear(its)
		var src := ART.frame_rect(k, anim, fi, side)
		var dst := ART.dest_rect(k)
		if wade:
			var org := ART.sprite_origin(k)
			src.size.y = org.y - WAIST_PX
			dst = Rect2(Vector2(-org.x, -src.size.y), src.size)
		RenderingServer.canvas_item_add_texture_rect_region(its, dst, _tex_rid, src, _tints[fac])

# ---------------------------------------------------------------- a civ's soldiers (war-l2)

## MUSTER: tents and drilling soldiers beside their town. MARCH / HOME: a column on the road town -> edge of the target
## colony. HERE / LEAVE: real unit rows (_unit_pass draws them), so only the alarm is ours. All read from sim.civ_war.
func _host_pass(army, hsig: int, ex, replace: bool) -> void:
	var fresh := hsig != _hsig or _ms - _hscan > 500.0
	if fresh:
		_hsig = hsig
		_hscan = _ms
		_host_cache(army)
	var tick: int = sim.tick
	var now := float(tick) - 1.0 + _alpha
	var dk := 0.0
	var nt = main.get("night")
	if nt != null:
		dk = smoothstep(0.05, 0.5, float(nt.get("darkness")))
	var torch := 0
	_tlit = 0
	if dk > 0.001:
		_sg_root.transform = ysort.get_global_transform()
	for i in _hosts.size():
		var h: Dictionary = _hosts[i]
		var st: int = h.st
		if st == CivWar.St.MUSTER:
			torch = _host_camp(i, h, ex, fresh or replace, dk, torch)
			continue
		if st == CivWar.St.MARCH or st == CivWar.St.HOME:
			torch = _host_column(h, ex, now, dk, torch)
		var tx := int(floorf(h.hx / TPX))
		var ty := int(floorf(h.hy / TPX))
		h.seen = ex == null or ex.is_live(tx, ty)
		var secs := -1                     # labels: once a second (strings allocate)
		if st == CivWar.St.MARCH or st == CivWar.St.HOME:
			secs = maxi(0, (int(h.arrive) - tick) / AD.TPS)
		if secs != h.sec:
			h.sec = secs
			match st:
				CivWar.St.MARCH: h.label = "%s  %s" % [h.name, CivWar._march_time(int(h.arrive) - tick)]   # the letter's own words
				CivWar.St.HOME: h.label = "%s  home in %s" % [h.name, CivWar._march_time(int(h.arrive) - tick)]
				_: h.label = "%s attacks!" % h.name
	_torch_end(torch)

func _host_cache(army) -> void:
	var out: Array = []
	for info: Dictionary in CivHosts.trips(sim):
		var cid := int(info.civ)
		var st := int(info.state)
		var from: Array = info.from
		var edge: Array = info.edge
		var tgt: Array = info.target
		var fac := AD.Faction.CIV_FIRST + cid
		var h := {"cid": cid, "st": st, "launch": int(info.launch), "since": int(info.since), "arrive": int(info.arrive),
			"walk": CivHosts.full_walk(info), "fx": int(from[0]), "fy": int(from[1]),
			"dx": Defs.wrap_dx(int(edge[0]), int(from[0])), "dy": int(edge[1]) - int(from[1]),
			"tx": int(tgt[0]), "ty": int(tgt[1]), "n": int(info.soldiers), "mine": int(info.pid) == me, "fac": fac,
			"cart": not info.loot.is_empty(), "name": Contract.civ_title(sim, cid, MeView.trade(sim, me)), "label": "", "sec": -2,
			"hx": float(int(edge[0]) * TPX + TPX / 2), "hy": float(int(edge[1]) * TPX + TPX / 2), "seen": false,
			"kinds": PackedInt32Array(), "camp": Vector2i(-1, -1)}
		if info.has("sea"):                    # war-l7: town -> their coast on foot, coast -> open water off mine by craft
			var c: Array = info.sea.coast
			var s: Array = info.sea.start
			h["sea"] = float(info.sea.walk) / float(h.walk)
			h["cx"] = Defs.wrap_dx(int(c[0]), h.fx)
			h["cy"] = int(c[1]) - h.fy
			h["dx"] = h.cx + Defs.wrap_dx(int(s[0]), int(c[0]))
			h["dy"] = int(s[1]) - h.fy
		for o: Dictionary in _hosts:           # the same trip in the same state: keep what costs something to work out
			if o.cid == cid and o.st == st and o.launch == h.launch and o.name == h.name:
				h.label = o.label
				h.sec = o.sec
				h.camp = o.camp
		var total := 0
		for id in info.kinds:
			total += int(info.kinds[id])
		var seq := PackedInt32Array()
		for id in info.kinds:
			var k := ART.sprite_index(String(id))
			for j in int(info.kinds[id]):
				seq.append(k)
		var figs := mini(HOST_FIGS, int(info.soldiers))
		for j in figs:
			h.kinds.append(seq[j * total / figs] if total > 0 else _k_thug)
		if st == CivWar.St.MUSTER and h.camp.x < 0:
			h.camp = _camp_spot(cid, Vector2i(h.fx, h.fy), Vector2i(h.tx, h.ty))
		elif st == CivWar.St.HERE or st == CivWar.St.LEAVE:
			_host_at_squads(h, army, info.squads)
		out.append(h)
	_hosts = out
	_hosts_hide(0 if out.is_empty() else out.size())
	for i in mini(out.size(), _hdraw.size()):
		if out[i].st != CivWar.St.MUSTER and _hdraw[i] >= 0:
			_hdraw[i] = -1
			RenderingServer.canvas_item_set_visible(_hci[i], false)

## The alarm at the town follows the party: its squad leaders' mean position (as a raid's).
func _host_at_squads(h: Dictionary, army, squads: Array) -> void:
	var sx := 0.0
	var sy := 0.0
	var cnt := 0
	var ax0 := 0.0
	for sq: int in squads:
		var u: int = army.squads.leader[sq] if sq >= 0 and sq < army.squads.leader.size() else -1
		if u < 0 or u >= int(army.n) or int(army.state[u]) == AD.St.FREE:
			continue
		var ux := float(army.x[u]) * INV_SUB
		if cnt == 0:
			ax0 = ux
		sx += ux + WPX * roundf((ax0 - ux) / WPX)
		sy += float(army.y[u]) * INV_SUB
		cnt += 1
	if cnt > 0:
		h.hx = sx / cnt
		h.hy = sy / cnt

func _hosts_hide(from: int) -> void:
	for i in range(from, _hci.size()):
		if _hdraw[i] >= 0:
			_hdraw[i] = -1
			RenderingServer.canvas_item_set_visible(_hci[i], false)

## Free ground for the tents: just outside the town, on the side the soldiers will leave by, else round it.
func _camp_spot(cid: int, town: Vector2i, goal: Vector2i) -> Vector2i:
	var r := 10
	for sid in sim.civs.settlements_in_rect(town.x - 1, town.y - 1, 3, 3):
		var s: Dictionary = sim.civs.sets[sid]
		if int(s.civ) == cid:
			r = int(s.r)
	var a0 := Vector2(Defs.wrap_dx(goal.x, town.x), goal.y - town.y).angle()
	var best := town + Vector2i(r + 3, 0)
	var least := 999
	for ring in 3:
		for turn: int in [0, 1, -1, 2, -2, 3, -3, 4, -4, 5, -5, 6]:
			var v := Vector2.from_angle(a0 + float(turn) * PI / 6.0) * float(r + 3 + ring * 3)
			var c := Vector2i(posmod(town.x + roundi(v.x), Defs.WORLD_W), town.y + roundi(v.y))
			var bad := 0
			for y in range(-3, 4):
				for x in range(-3, 4):
					var tt: int = sim.world.terrain_peek(c.x + x, c.y + y)
					if not Defs.is_passable(tt):
						bad += 4
					elif tt == Defs.Terrain.FOREST or tt == Defs.Terrain.BOULDER or tt == Defs.Terrain.ROCK or sim.world.blocked.has(Defs.tkey(c.x + x, c.y + y)):
						bad += 1
			if bad < least:
				least = bad
				best = c
				if bad == 0:
					return best
	return best

static func camp_tents(soldiers: int) -> int:
	return clampi(2 + soldiers / 9, 2, 8)

static func camp_drillers(soldiers: int) -> int:
	return clampi(soldiers / 4, mini(soldiers, 3), 15)

func _host_camp(i: int, h: Dictionary, ex, place: bool, dk: float, torch: int) -> int:
	while _hci.size() <= i:
		var ci := RenderingServer.canvas_item_create()
		RenderingServer.canvas_item_set_parent(ci, ysort.get_canvas_item())
		RenderingServer.canvas_item_set_visible(ci, false)
		_hci.append(ci)
		_hdraw.append(-1)
		place = true
	var c: Vector2i = h.camp
	var known: bool = ex == null or ex.tile_state(c.x, c.y) > 0
	var want := camp_tents(h.n) * 32 + int(h.fac) if known else -1
	var it := _hci[i]
	if want != _hdraw[i]:
		if want >= 0:
			RenderingServer.canvas_item_clear(it)
			_draw_muster(it, want / 32, _tints[h.fac])
			place = true
		_hdraw[i] = want
		RenderingServer.canvas_item_set_visible(it, want >= 0)
	if want < 0:
		return torch
	var wx := float(c.x * TPX + TPX / 2)
	var wy := float(c.y * TPX + TPX / 2)
	var lx := _near_x(wx) - _origin.x
	var ly := wy - _origin.y
	if place:
		RenderingServer.canvas_item_set_transform(it, Transform2D(0.0, Vector2(lx, ly)))
	if lx < _vx0 - 120.0 or lx > _vx1 + 120.0 or ly < _vy0 - 120.0 or ly > _vy1 + 120.0:
		return torch
	# drill in front of the tents: ranks of five strike together on the sergeant's beat, one rank after the other
	var n := mini(camp_drillers(h.n), h.kinds.size())
	for j in n:
		var rank := j / 5
		var inrank := mini(5, n - rank * 5)
		var p := Vector2(wx + (float(j % 5) - float(inrank - 1) * 0.5) * 24.0 - 8.0, wy + 32.0 + float(rank) * 25.0)
		var beat := fposmod(_ms * 0.001 - float(rank) * 0.35, 2.2)
		var k: int = h.kinds[j * h.kinds.size() / n]
		if beat < 0.42:
			_march_fig(_fign, p, k, 1, true, j, h.fac, ART.Anim.ATTACK, mini(int(beat * 10.0), 2))
		else:
			_march_fig(_fign, p, k, 1, true, j, h.fac, ART.Anim.IDLE, int(_ms * 0.003) + rank)
		_fign += 1
	if n >= 3:
		_march_fig(_fign, Vector2(wx + 76.0, wy + 44.0), h.kinds[0], -1, true, 0, h.fac, ART.Anim.IDLE, int(_ms * 0.002))
		_fign += 1
	if dk > 0.001:
		torch = _torch(torch, Vector2(lx + 2.0, ly - 9.0), dk, 1.5)
		_torch_light(Vector2(lx, ly - 12.0), 5.5, 1.0)
		if n >= 3:                       # they drill by the light of the leader's torch
			torch = _torch(torch, Vector2(lx + 68.0, ly + 20.0), dk, 1.0)
			_torch_light(Vector2(lx, ly + 48.0), 4.5, 0.9)
	return torch

## The tents of a civ's soldiers: linen with a band in the civ's colour, a fire, the civ's banner. Origin = the front edge.
func _draw_muster(it: RID, tents: int, col: Color) -> void:
	RenderingServer.canvas_item_add_polygon(it, _ellipse_at(Vector2(0, -14), 34.0 + 5.0 * tents, 20.0, 24),
		PackedColorArray([Color(0.36, 0.28, 0.17, 0.32)]))
	var linen := Color(0.90, 0.85, 0.72).lerp(col, 0.12)
	var shade := linen.darkened(0.30)
	var back := (tents + 1) / 2
	for i in tents:
		var row := 0 if i < back else 1
		var cnt := back if row == 0 else tents - back
		var j := i if row == 0 else i - back
		var x := (float(j) - float(cnt - 1) * 0.5) * 28.0 - (0.0 if row == 0 else 6.0)
		if row == 1 and absf(x) < 13.0:
			x += -15.0 if x < 0.0 else 15.0      # room for the fire
		var b := Vector2(x, -28.0 if row == 0 else -5.0)
		_camp_tent(it, b, linen, shade)
		# the colour: a band over both sides of the roof and a small streamer
		RenderingServer.canvas_item_add_polygon(it, PackedVector2Array([b + Vector2(-9, -4.5), b + Vector2(-6, -9), b + Vector2(0, -9), b + Vector2(0, -4.5)]),
			PackedColorArray([col.darkened(0.25)]))
		RenderingServer.canvas_item_add_polygon(it, PackedVector2Array([b + Vector2(0, -9), b + Vector2(6, -9), b + Vector2(9, -4.5), b + Vector2(0, -4.5)]),
			PackedColorArray([col]))
		RenderingServer.canvas_item_add_polygon(it, PackedVector2Array([b + Vector2(-3, 0), b + Vector2(0, -8), b + Vector2(3, 0)]), PackedColorArray([Color(0.16, 0.11, 0.09)]))
	_camp_fire(it, Vector2(2, -9))
	_camp_banner(it, Vector2(-20.0 - 8.0 * back, -12), col)

func _host_column(h: Dictionary, ex, now: float, dk: float, torch: int) -> int:
	var f := CivHosts.along(h.st, h.launch, h.since, h.arrive, h.walk, now)
	var way := Vector2(h.dx, h.dy)
	var at := way * f
	var sail := false
	if h.has("sea"):
		var coast := Vector2(h.cx, h.cy)
		sail = f > h.sea
		at = coast + (way - coast) * ((f - h.sea) / maxf(0.0001, 1.0 - h.sea)) if sail else coast * (f / maxf(0.0001, h.sea))
		way = way - coast if sail else coast
	h.hx = (float(h.fx) + at.x) * TPX + TPX * 0.5
	h.hy = (float(h.fy) + at.y) * TPX + TPX * 0.5
	var lx := _near_x(h.hx) - _origin.x
	var ly: float = h.hy - _origin.y
	if lx < _vx0 - 200.0 or lx > _vx1 + 200.0 or ly < _vy0 - 200.0 or ly > _vy1 + 200.0:
		return torch                       # the whole column is off screen: no figure to place
	var dir := way.normalized()
	if h.st == CivWar.St.HOME:
		dir = -dir
	if dir == Vector2.ZERO:
		dir = Vector2.RIGHT
	var side := 1 if dir.x >= 0.0 else -1
	var perp := Vector2(-dir.y, dir.x)
	if sail:                               # a landing craft for every twelve, abreast; never drawn over land on the way
		var boats := (int(h.n) + AD.SQUAD_MAX - 1) / AD.SQUAD_MAX
		for i in boats:
			var b := Vector2(h.hx, h.hy) + perp * (float(i) - float(boats - 1) * 0.5) * 72.0
			var bx := int(floorf(b.x / TPX))
			var by := int(floorf(b.y / TPX))
			_march_fig(_fign, b, _k_craft, posmod(roundi(dir.angle() / (PI / 4.0)), 8),
				(ex == null or ex.is_live(bx, by)) and sim.world.terrain_peek(posmod(bx, Defs.WORLD_W), by) == Defs.Terrain.WATER, i, h.fac)
			_fign += 1
		return torch
	var n: int = h.kinds.size()
	var lit := 0
	for i in n + (1 if h.cart else 0):
		var cart := i == n
		var p := Vector2(h.hx, h.hy)
		if cart:
			p -= dir * (float((n + 1) / 2) * 19.0 + 24.0)
		else:
			p += perp * (7.0 if i % 2 == 0 else -7.0) - dir * (float(i / 2) * 19.0 + float(i % 2) * 9.0)
		var seen: bool = ex == null or ex.is_live(int(floorf(p.x / TPX)), int(floorf(p.y / TPX)))
		_march_fig(_fign, p, _k_cart if cart else h.kinds[i], side, seen, i, h.fac)
		_fign += 1
		if seen and dk > 0.001 and (i % 4 == 0 or cart):   # every fourth carries a torch at night
			var lp := Vector2(_near_x(p.x) - _origin.x, p.y - _origin.y)
			torch = _torch(torch, lp + Vector2(7.0 * side, -24.0), dk, 1.0)
			if lit < 2 and i % 8 == 0:
				lit += 1
				_torch_light(lp - dir * 20.0, 4.5, 0.9)
	return torch

## A torch flame in the glow layer (over the night, as the ships' lamps), flickering. `at` = local px.
func _torch(i: int, at: Vector2, dk: float, size: float) -> int:
	if i >= MAX_TORCH:
		return i
	if i == _tci.size():
		var it := RenderingServer.canvas_item_create()
		RenderingServer.canvas_item_set_parent(it, _sg_root.get_canvas_item())
		RenderingServer.canvas_item_add_polygon(it, _halo, PackedColorArray([Color(1.0, 0.62, 0.22, 0.16)]))
		RenderingServer.canvas_item_add_polygon(it, _flame, PackedColorArray([Color(0.98, 0.55, 0.15)]))
		RenderingServer.canvas_item_add_polygon(it, _flame_in, PackedColorArray([Color(1.0, 0.90, 0.50)]))
		_tci.append(it)
	var fl := 1.0 + 0.12 * sin(_ms * 0.013 + float(i) * 2.1)
	RenderingServer.canvas_item_set_transform(_tci[i], Transform2D(0.0, Vector2(size, size * fl), 0.0, at))
	RenderingServer.canvas_item_set_modulate(_tci[i], Color(1, 1, 1, dk))
	if i >= _tcn:
		RenderingServer.canvas_item_set_visible(_tci[i], true)
	return i + 1

func _torch_light(at: Vector2, radius: float, strength: float) -> void:
	if _tlit == _tanch.size():
		var an := Node2D.new()
		an.set_meta(&"lamp", [an, Vector2.ZERO, radius, strength])
		_sg_root.add_child(an)
		_tanch.append(an)
	_tanch[_tlit].position = at
	var l: Array = _tanch[_tlit].get_meta(&"lamp")
	l[2] = radius
	l[3] = strength
	_tlit += 1

var _tlit_was := 0
func _torch_end(n: int) -> void:
	for j in range(n, _tcn):
		RenderingServer.canvas_item_set_visible(_tci[j], false)
	_tcn = n
	if n == 0:
		_tlit = 0
	if _tlit == _tlit_was:
		return
	_tlit_was = _tlit
	var cv = main.get("colony_view") if main != null else null
	var pv = cv.get("port_views") if cv != null else null
	if pv is Dictionary:
		if _tlit == 0:
			pv.erase(HOST_PV)
		else:
			var lamps := []
			for j in _tlit:
				lamps.append(_tanch[j].get_meta(&"lamp"))
			pv[HOST_PV] = {"glows": [], "lamps": lamps}

# ---------------------------------------------------------------- overlay (above the world)

func _draw() -> void:
	var ox := _origin.x
	var oy := _origin.y
	# shots, sparks, dust
	if _slive > 0:
		for i in MAX_SHOTS:
			var b := i * SHOT_N
			var kind := int(_shots[b + 6])
			if kind < 0:
				continue
			var age := _ms - _shots[b + 4]
			var travel := _shots[b + 5]
			var life := travel + (520.0 if kind == Shot.DUST or kind == Shot.BURST else 240.0)
			if age > life or age < -50.0:
				_shots[b + 6] = -1.0
				_slive -= 1
				continue
			var a := Vector2(_near_x(_shots[b]) - ox, _shots[b + 1] - oy)
			var z := Vector2(_near_x(_shots[b + 2]) - ox, _shots[b + 3] - oy)
			var hit := _shots[b + 7] > 0.5
			var sd := _shots[b + 8]
			if kind == Shot.FLASH:
				var k1 := 1.0 - clampf(age / 90.0, 0.0, 1.0)
				if k1 > 0.0:
					draw_circle(a, 2.0 + 4.0 * k1, Color(1.0, 0.85, 0.4, k1))
				continue
			if kind == Shot.ZAP:
				if age < 160.0:
					var ka := 1.0 - age / 160.0
					var prev := a
					for s in 5:
						var t := float(s + 1) / 5.0
						var j := 0.0 if s == 4 else sin(sd + float(s) * 2.3 + age * 0.05) * 6.0
						var nxt := a.lerp(z, t) + Vector2(-(z - a).y, (z - a).x).normalized() * j
						draw_line(prev, nxt, Color(ZAP_COL, ka), 2.0)
						draw_line(prev, nxt, Color(1, 1, 1, ka), 1.0)
						prev = nxt
				if hit:
					_draw_spark(z, age, Color(0.7, 0.9, 1.0), 1.0)
				continue
			if kind == Shot.ARROW or kind == Shot.BULLET:
				if age < travel:
					var t2 := age / travel
					var p := a.lerp(z, t2)
					if kind == Shot.ARROW:
						var h := a.distance_to(z) * 0.18
						p.y -= 4.0 * h * t2 * (1.0 - t2)
						var dv := (z - a) + Vector2(0.0, -4.0 * h * (1.0 - 2.0 * t2))
						var dn := dv.normalized()
						draw_line(p - dn * 8.0, p, ARROW_COL, 1.5)
						draw_line(p - dn * 1.5, p, Color(0.85, 0.85, 0.9), 1.5)
						draw_line(p - dn * 8.0, p - dn * 6.0, Color(0.92, 0.9, 0.8), 2.0)
					else:
						var dn2 := (z - a).normalized()
						draw_line(p - dn2 * 14.0, p, Color(TRACER, 0.85), 1.5)
						if age < 50.0:
							draw_circle(a, 3.0, Color(1.0, 0.85, 0.4, 1.0 - age / 50.0))
					continue
				var hage := age - travel
				if hit:
					_draw_spark(z, hage, Color(1.0, 0.45, 0.25), 1.0)
				else:
					var mz := z + Vector2(sin(sd) * 10.0, 6.0 + cos(sd) * 4.0)
					_draw_puff(mz, hage, 240.0, 3.0, DUST_COL)
				continue
			if kind == Shot.SPARK:
				_draw_spark(z, age, Color(1.0, 0.42, 0.22), 1.0)
			elif kind == Shot.CLANG:
				_draw_spark(z, age, Color(0.95, 0.95, 1.0), 0.6)
			elif kind == Shot.DUST:
				_draw_puff(z + Vector2(-5, 0), age, 520.0, 5.0, DUST_COL)
				_draw_puff(z + Vector2(5, -3), age - 60.0, 460.0, 4.0, DUST_COL)
				var kc := clampf(age / 300.0, 0.0, 1.0)
				for c in 3:
					var dirc := Vector2(cos(sd + c * 2.1), -0.6 - 0.4 * sin(sd + c))
					draw_rect(Rect2(z + dirc * (4.0 + 14.0 * kc) + Vector2(0.0, 18.0 * kc * kc), Vector2(2, 2)),
						Color(0.45, 0.38, 0.30, 1.0 - kc))
			elif kind == Shot.BURST:
				_draw_puff(z, age, 520.0, 7.0, Color(0.55, 0.50, 0.45) if not hit else Color(0.50, 0.30, 0.25))
	# drowning swimmers: bubbles rising from the water line (swim lane)
	for i in _nbub:
		var b1 := i * 3
		var p1 := Vector2(_bubs[b1], _bubs[b1 + 1])
		for j in 3:
			var ph := fposmod(_ms * 0.0012 + _bubs[b1 + 2] * 0.37 + float(j) / 3.0, 1.0)
			var q := p1 + Vector2(-5.0 + 5.0 * j + sin(ph * 9.0 + j) * 1.5, -2.0 - 14.0 * ph)
			draw_arc(q, 1.2 + 1.3 * ph, 0.0, TAU, 8, Color(0.9, 0.97, 1.0, 0.9 * (1.0 - ph)), 1.0)
	# health bars
	for i in _nbar:
		var b2 := i * 4
		var p2 := Vector2(_bars[b2] - 8.0, _bars[b2 + 1])
		var fr := clampf(_bars[b2 + 2], 0.0, 1.0)
		draw_rect(Rect2(p2 - Vector2(1, 1), Vector2(18, 4)), BAR_BG)
		var c2 := BAR_FOE if _bars[b2 + 3] > 0.5 else (BAR_OWN if fr > 0.5 else BAR_LOW)
		draw_rect(Rect2(p2, Vector2(16.0 * fr, 2)), c2)
	# squad banners and downed crosses
	for i in _nmark:
		var b3 := i * 4
		var p3 := Vector2(_marks[b3], _marks[b3 + 1])
		var f := int(_marks[b3 + 2])
		if int(_marks[b3 + 3]) == Mark.DOWNED:
			var pulse := 0.6 + 0.4 * sin(_ms * 0.006)
			draw_rect(Rect2(p3 + Vector2(-1.5, -4.5), Vector2(3, 9)), Color(0.95, 0.2, 0.2, pulse))
			draw_rect(Rect2(p3 + Vector2(-4.5, -1.5), Vector2(9, 3)), Color(0.95, 0.2, 0.2, pulse))
			continue
		var tint := _tints[f] if f >= 0 and f < _tints.size() else ART.NEUTRAL_TINT
		var foe := f >= 0 and f < _host.size() and _host[f] == 1
		draw_line(p3, p3 + Vector2(0, -12), Color(0.16, 0.11, 0.08), 1.5)
		draw_set_transform(p3 + Vector2(0.5, -12))
		draw_colored_polygon(_pennant, RAID_RED if foe and AD.civ_of(f) < 0 else tint.lightened(0.1))   # war-l2: a civ's own
		if foe:
			draw_rect(Rect2(Vector2(2, 2), Vector2(3, 3)), Color(0.08, 0.05, 0.06))
		draw_set_transform(Vector2.ZERO)

# ---------------------------------------------------------------- the alarm (over the night, under the HUD)
func _cue_show(on: bool) -> void:
	if _cues == null:
		_cue_layer = CanvasLayer.new()
		_cue_layer.name = "ArmyAlarm"
		_cue_layer.layer = 2
		_cue_layer.follow_viewport_enabled = true
		add_child(_cue_layer)
		_cues = Cues.new()
		_cues.av = self
		_cue_layer.add_child(_cues)
	on = on and is_visible_in_tree()                 # a CanvasLayer does not inherit the world's visibility
	if _cue_layer.visible != on:
		_cue_layer.visible = on
	if on:
		_cues.transform = get_global_transform()
		_cues.queue_redraw()

## A raid's party, or a civ's soldiers coming or here: a pulsing ring and chevrons, an arrow at the screen edge when it
## is out of sight. A civ's soldiers going home = their name only.
func _draw_cues(ci: CanvasItem) -> void:
	var t_us := Time.get_ticks_usec()
	if _ms - _cue_scan > 250.0:
		_cue_scan = _ms
		_cue_hud = LettersUI.hud_rects_of(main)
		var mm = main.get("minimap") if main != null else null
		if mm is Control and mm.is_visible_in_tree():
			_cue_hud.append(mm.get_global_rect())
		var hud = main.get("hud") if main != null else null
		if hud != null and hud.has_method("session_line_avoid"):
			_cue_hud.append_array(hud.session_line_avoid())
		if hud != null and hud.has_method("army_banner_rect") and hud.army_banner_rect().has_area():
			_cue_hud.append(hud.army_banner_rect())
		var wp = main.get("wp_markers") if main != null else null
		if wp != null:
			_cue_hud.append_array(wp.mark_rects())
		_cue_taken = _cue_hud.size()
	_cue_hud.resize(_cue_taken)
	for r in _rn:
		var b := r * RN
		_cue(ci, float(_raid[b + 10]), float(_raid[b + 11]), _raid[b + 13], _raid[b + 14], _raid[b + 9] == 1,
			_raid[b + 12] == 1, _rlabel[r], float(_raid[b + 14] * TPX) - float(_raid[b + 11]) > 64.0)
	for h: Dictionary in _hosts:
		if h.st == CivWar.St.MARCH or h.st == CivWar.St.HERE:
			_cue(ci, h.hx, h.hy, h.tx, h.ty, h.mine, h.seen, h.label, h.st == CivWar.St.MARCH and h.dy > 0)
		elif h.st == CivWar.St.HOME and h.seen:
			var at := _cue_screen(h.hx, h.hy)
			if Rect2(Vector2.ZERO, get_viewport_rect().size).has_point(at):
				var box := _cue_by(at, h.label, h.dy < 0)
				if box.has_area():
					_cue_words(ci, box, h.label, _tints[h.fac].lerp(Color.WHITE, 0.7))
	cue_usec = Time.get_ticks_usec() - t_us

## nits-1224: the alarm's own labels and arrows as last drawn (screen px): the build tip and the land note step off them.
func cue_rects() -> Array:
	return _cue_hud.slice(_cue_taken) if _cue_layer != null and _cue_layer.visible else []

func _cue_screen(wx: float, wy: float) -> Vector2:
	return Vector2(_near_x(wx) - _cam_ux, wy - _cam_y) / _upp + get_viewport_rect().size * 0.5

func _cue_local(scr: Vector2) -> Vector2:
	return (scr - get_viewport_rect().size * 0.5) * _upp + Vector2(_cam_ux, _cam_y) - _origin

## The box of the words by a party's head at screen point `scr`: over it, or under it when the column behind it is above
## (`below`); on the other side when a panel is there. Empty = no room. Later words keep off it.
func _cue_by(scr: Vector2, label: String, below: bool) -> Rect2:
	var over := _cue_box(scr - Vector2(0.0, 44.0 / _upp), label)
	var under := _cue_box(scr + Vector2(0.0, 30.0 / _upp + 9.0 * GameTheme.ui_scale), label)
	for box: Rect2 in ([under, over] if below else [over, under]):
		if _cue_free(box):
			_cue_hud.append(box)
			return box
	return Rect2()

## The alarm for a party at (wx, wy) world px heading for tile (tx, ty): `mine` = it comes for me, `below` = its words go
## under the ring.
func _cue(ci: CanvasItem, wx: float, wy: float, tx: int, ty: int, mine: bool, seen: bool, label: String, below: bool) -> void:
	var view := get_viewport_rect().size
	var pulse2 := 0.55 + 0.45 * sin(_ms * 0.008)
	var scr := _cue_screen(wx, wy)
	var shown := (mine or seen) and Rect2(Vector2.ZERO, view).has_point(scr)
	if shown:
		var hp4 := _cue_local(scr)
		ci.draw_arc(hp4, 22.0 + 4.0 * pulse2, 0.0, TAU, 28, Color(RAID_RED, 0.35 + 0.4 * pulse2), 2.0)
		if mine:
			var dir := Vector2(_near_x(float(tx * TPX + TPX / 2)), float(ty * TPX + TPX / 2)) - _origin - hp4
			if dir.length() < 8.0:
				dir = Vector2.RIGHT
			var ang := dir.angle()
			for k2 in 3:
				var q := hp4 + Vector2.from_angle(ang) * (34.0 + 16.0 * k2)
				ci.draw_set_transform(q, ang, Vector2.ONE)
				ci.draw_colored_polygon(_chev, Color(RAID_RED, clampf(pulse2 - 0.25 * k2 + 0.3, 0.15, 1.0)))
			ci.draw_set_transform(Vector2.ZERO)
	if shown and _cue_free(Rect2(scr, Vector2.ZERO).grow(4.0)):
		var box := _cue_by(scr, label, below)
		if box.has_area():
			_cue_words(ci, box, label, CUE_TEXT)
			return
	if mine:
		_cue_arrow(ci, scr - view * 0.5, label, pulse2)

## The screen point of the arrow for a party `d` screen px from the middle, and the box of its words on the inner side: as
## far out as it goes without covering (or hiding under) a panel.
func _cue_spot(d: Vector2, label: String) -> Array:
	var k := float(GameTheme.ui_scale)
	var mid := get_viewport_rect().size * 0.5
	var dn := d.normalized() if d.length() > 1.0 else Vector2.DOWN
	var s := minf((mid.x - 12.0 * k) / maxf(absf(dn.x), 0.001), (mid.y - 12.0 * k) / maxf(absf(dn.y), 0.001))
	var sz := _cue_box(mid, label).size
	var back := dn * (14.0 * k + absf(dn.x) * sz.x * 0.5 + absf(dn.y) * sz.y * 0.5)
	while true:
		var ep := mid + dn * s
		var box := _cue_box(ep - back + Vector2(0.0, sz.y * 0.5), label)
		if s < 60.0 * k or (_cue_free(Rect2(ep, Vector2.ZERO).grow(10.0 * k)) and _cue_free(box)):
			return [ep, box]
		s -= 6.0 * k
	return []

func _cue_arrow(ci: CanvasItem, d: Vector2, label: String, pulse2: float) -> void:
	var k := float(GameTheme.ui_scale)
	var spot := _cue_spot(d, label)
	var ep: Vector2 = spot[0]
	var box: Rect2 = spot[1]
	var dn := d.normalized() if d.length() > 1.0 else Vector2.DOWN
	_cue_hud.append(Rect2(ep, Vector2.ZERO).grow(10.0 * k))
	_cue_hud.append(box)
	var at := _cue_local(ep)
	var sc := _upp * k * (0.85 + 0.12 * pulse2)
	ci.draw_set_transform(at, dn.angle(), Vector2(sc, sc) * 1.35)
	ci.draw_colored_polygon(_tri, Color(0.08, 0.04, 0.05, 0.8))
	ci.draw_set_transform(at, dn.angle(), Vector2(sc, sc))
	ci.draw_colored_polygon(_tri, RAID_RED)
	ci.draw_set_transform(Vector2.ZERO)
	_cue_words(ci, box, label, CUE_TEXT)

func _cue_free(box: Rect2) -> bool:
	for r: Rect2 in _cue_hud:
		if r.intersects(box):
			return false
	return true

## The words' screen box: centred on at.x, standing on at.y, whole on the screen.
func _cue_box(at: Vector2, text: String) -> Rect2:
	var k := GameTheme.ui_scale
	var view := get_viewport_rect().size
	var sz := Vector2(PixelFont.get_font_outlined().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, PixelFont.size_for(k)).x, 9.0 * k)
	var p := Vector2(at.x - sz.x * 0.5, at.y - sz.y)
	return Rect2(p.clamp(Vector2(4 * k, 4 * k), (view - sz - Vector2(4 * k, 4 * k)).max(Vector2(4 * k, 4 * k))).round(), sz)

func _cue_words(ci: CanvasItem, box: Rect2, text: String, col: Color) -> void:
	var k := GameTheme.ui_scale
	ci.draw_set_transform(_cue_local(box.position + Vector2(0.0, PixelFont.ASCENT * k)), 0.0, Vector2(_upp, _upp))
	ci.draw_string(PixelFont.get_font_outlined(), Vector2.ZERO, text, HORIZONTAL_ALIGNMENT_LEFT, -1, PixelFont.size_for(k), col)
	ci.draw_set_transform(Vector2.ZERO)

func _draw_spark(p: Vector2, age: float, col: Color, size: float) -> void:
	var k := clampf(age / 200.0, 0.0, 1.0)
	if k >= 1.0:
		return
	var r0 := 2.0 + 5.0 * k * size
	var r1 := r0 + 4.0 * size * (1.0 - k)
	var c := Color(col, 1.0 - k)
	for i in 4:
		var a := float(i) * PI * 0.5 + 0.6
		var dv := Vector2(cos(a), sin(a))
		draw_line(p + dv * r0, p + dv * r1, c, 1.5)
	if k < 0.4:
		draw_circle(p, 2.5 * size * (1.0 - k * 2.0), Color(1, 1, 0.9, 1.0 - k * 2.0))

func _draw_puff(p: Vector2, age: float, life: float, r: float, col: Color) -> void:
	if age < 0.0 or age > life:
		return
	var k := age / life
	draw_circle(p + Vector2(0, -6.0 * k), r * (0.6 + 1.2 * k), Color(col, 0.55 * (1.0 - k)))
