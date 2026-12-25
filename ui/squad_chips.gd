## Squad chips (army-ui, v0.2.0): one chip per squad I own, in a strip above the menu bar. Click a chip to select
## that squad (Shift+click adds or removes it), double-click to look at it. While the map is open the number keys
## 1-9 pick chips (in the world view they stay the menu keys). The selection lives here; ui/map_overlays.gd draws
## it on the world / map and turns right-clicks into orders. Pure reads of the sim: nothing here changes it.
## Refreshes 4x a second (only while I own a squad); chips are reused buttons, rebuilt only when a squad changed.
extends CanvasLayer

signal changed(ids: PackedInt32Array)       # the selection changed (main: ui/map_overlays.gd redraws)
signal look_at(tx: float, ty: float)        # double-click / double-tap: centre the view on the squad (tiles)
signal command(cmd: Dictionary)             # Hold / Stop / Retreat for the selected squads (main sends it to the sim)

const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Commands = preload("res://sim/commands.gd")
const OA = preload("res://sim/army/orders_army.gd")
const Air = preload("res://sim/army/air.gd")

const REFRESH := 0.25          # seconds between reads of the sim
const BUF_STRIDE := 7         # _buf ints per squad: id, size, up, op, morale, hungry, order_key
const MAX_CHIPS := 12          # chips shown; more squads show as "+N"
const DOUBLE_TAP := 0.4        # seconds: the same number key twice = look at that squad
const GAP_ART := 6.0           # art px between the strip and the menu bar
const SEL := Color(0.98, 0.82, 0.42)
const HUNGRY := Color(0.95, 0.45, 0.35)
## navy-n9b: the order word per air op (air_word)
const AIR_WORDS := {Air.OP_GO: "go", Air.OP_STRIKE: "strike", Air.OP_SCOUT: "scout", Air.OP_PATROL: "patrol"}
## Buttons shown while squads are selected: [label, army_order op, tooltip]. Hold and Retreat act where they stand.
const ACTIONS := [
	["Hold", "hold", "Hold this ground: stand and fight anyone who comes close."],
	["Stop", "stop", "Drop every order (the squad stands where it is)."],
	["Retreat", "retreat", "Fall back home, out of the fight."],
]

var me := 0
var sim = null
var selected := PackedInt32Array()     # selected squad ids, ascending
var root: Control
var shown := true: set = set_shown     # main: false while the HUD is hidden
## What the strip keeps clear of (main fills these): `above` = bars it sits above while any is shown (the hero's
## health and pack, which leave too little room under them); `beside` = cards at the right edge it stays left of
## while one reaches into its row (the map's key card, the building panel).
var above: Array[Control] = []
var beside: Array[Control] = []
## Lane fs-int (c): the menu bar's hand-name line ("Dock   (20 stone, ...)"). Its line is always kept free above the
## bar, shown or not, so the strip never covers it and never hops when the name fades in and out.
var name_line: Control = null

var _row: HFlowContainer   # navy-n13: wraps onto more lines when one line does not fit (see _place)
var _more: Label
var _acts: Array[Button] = []
var _chips: Array[Button] = []
var _ids := PackedInt32Array()         # chip i -> squad id (my squads, ascending)
var _sig := PackedInt32Array()         # what the chips were built from
var _buf := PackedInt32Array()
var _t := 0.0
var _tap_n := -1
var _tap_at := 0.0

func _init() -> void:
	layer = 6   # with the survival HUD: over the map and colony HUD (5), under the goal cards / area menu (7), full screens (8), the menu bar's hint bubble (9) and toasts (10)
	root = Control.new()
	root.name = "SquadChips"
	GameTheme.apply(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	_row = HFlowContainer.new()
	_row.name = "ChipRow"
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.alignment = FlowContainer.ALIGNMENT_CENTER
	root.add_child(_row)
	for i in MAX_CHIPS:
		var b := Button.new()
		b.name = "Chip%d" % i
		b.focus_mode = Control.FOCUS_NONE
		b.toggle_mode = true
		b.visible = false
		b.mouse_filter = Control.MOUSE_FILTER_STOP
		b.gui_input.connect(_chip_input.bind(i))
		_row.add_child(b)
		_chips.append(b)
	_more = Label.new()
	_more.visible = false
	_more.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.add_child(_more)
	for i in ACTIONS.size():
		var a := Button.new()
		a.name = "Act" + String(ACTIONS[i][0])
		a.text = ACTIONS[i][0]
		a.tooltip_text = ACTIONS[i][2]
		a.focus_mode = Control.FOCUS_NONE
		a.visible = false
		a.pressed.connect(order.bind(String(ACTIONS[i][1])))
		_row.add_child(a)
		_acts.append(a)
	root.visible = false

func _ready() -> void:
	get_viewport().size_changed.connect(_place)
	_place()

## Bottom centre, just above the menu bar's reserve, lifted over the hero's bars (`above`). navy-n13: it also keeps
## clear of the map's cards: the key card (`beside`) and the map panels in the "banner_dodge" group (ARMY, NAVY, AIR,
## the waypoint list). Before, it was one line that sat on the NAVY panel's status lines at 1280x720 and ran off the
## right edge at 1920x1080. Now it wraps (HFlowContainer) into the room left between the cards: each candidate base
## line (the menu bar's, or just above a card) is tried, and the one with the fewest lines wins, then the lowest.
## refresh calls this, so it follows the map opening, a panel showing up and the HUD's own layout.
func _place() -> void:
	if _row == null or not _row.is_inside_tree():
		return
	var vp := _row.get_viewport().get_visible_rect().size
	var gap := GAP_ART * float(GameTheme.scale_for(vp))
	var sep := 4 * GameTheme.ui_scale
	if _row.get_theme_constant(&"h_separation") != sep or _row.get_theme_constant(&"v_separation") != sep:
		_row.add_theme_constant_override(&"h_separation", sep)
		_row.add_theme_constant_override(&"v_separation", sep)
	var ws := PackedFloat32Array()
	var h := 0.0
	for c in _row.get_children():
		if c is Control and (c as Control).visible:
			var ms: Vector2 = (c as Control).get_combined_minimum_size()
			ws.append(ms.x)
			h = maxf(h, ms.y)
	if ws.is_empty():
		return
	var base := vp.y - GameMenuBar.reserve_px(vp) - gap - name_line_px()
	for i in above.size():
		var a = above[i]   # untyped on purpose: a freed bar is skipped, not an error
		if is_instance_valid(a) and a.is_visible_in_tree():
			base = minf(base, a.get_global_rect().position.y - gap)
	var obs: Array[Rect2] = []
	for i in beside.size():
		var c = beside[i]   # untyped, as above
		if is_instance_valid(c) and c.is_visible_in_tree():
			obs.append(c.get_global_rect())
	for n in get_tree().get_nodes_in_group(&"banner_dodge"):
		if n is Control and (n as Control).is_visible_in_tree() and (n as Control).size.y > 0.0:
			obs.append((n as Control).get_global_rect())
	var bottoms := [base]
	for r in obs:
		var b := r.position.y - gap
		if b < base and b - h >= vp.y * 0.35:
			bottoms.append(b)
	var best := []
	for b in bottoms:
		var c := _fit(ws, h, float(sep), b, obs, vp, gap)
		if not c.is_empty() and (best.is_empty() or c[0] < best[0] or (c[0] == best[0] and c[1] > best[1])):
			best = c
	if best.is_empty():   # no clear spot: the full width on the menu bar's line (wrapped, so never off screen)
		var ln := wrap_lines(ws, float(sep), vp.x)
		best = [int(ln.x), base, 0.0, vp.x, ln.x * h + (ln.x - 1.0) * sep]
	_row.position = Vector2(best[2], best[1] - best[4])
	_row.size = Vector2(best[3] - best[2], best[4])

## An open building card lies over the strip, as over the hero's bars: the strip is drawn in the card's own HUD, just
## under it (this layer is higher, so the buttons stood on the card's lines in a small window).
func under(card: Control) -> void:
	remove_child(root)
	card.get_parent().add_child(root)
	card.get_parent().move_child(root, card.get_index())

## Lane own-levers: the buttons of the strip on screen now (the wall card keeps off them; the row itself is as wide as
## the room it was given). Empty while the strip is hidden.
func strip_rects() -> Array[Rect2]:
	var out: Array[Rect2] = []
	for c in _row.get_children():
		if c is Control and (c as Control).is_visible_in_tree():
			out.append((c as Control).get_global_rect())
	return out

const MAX_LINES := 3

## navy-n13: the strip with its bottom at b: [lines, b, left, right, height], or [] when it can't sit there clear of
## every card in obs within MAX_LINES lines. A card it would cover narrows the room from that card's side.
func _fit(ws: PackedFloat32Array, h: float, sep: float, b: float, obs: Array[Rect2], vp: Vector2, gap: float) -> Array:
	var l := 0.0
	var r := vp.x
	var widest := 0.0
	for w in ws:
		widest = maxf(widest, w)
	for _i in 8:
		if r - l < widest:
			return []
		var ln := wrap_lines(ws, sep, r - l)
		var hh := ln.x * h + (ln.x - 1.0) * sep
		var x0 := (l + r - ln.y) * 0.5
		var moved := false
		for o in obs:
			if o.position.y < b and o.end.y > b - hh and o.position.x < x0 + ln.y + gap and o.end.x > x0 - gap:
				if o.get_center().x >= (l + r) * 0.5:
					r = minf(r, o.position.x - gap)
				else:
					l = maxf(l, o.end.x + gap)
				moved = true
		if not moved:
			if ln.x > MAX_LINES or b - hh < 0.0:
				return []
			return [int(ln.x), b, l, r, hh]
	return []

## navy-n13: items of widths ws packed greedily into lines of width wmax (as HFlowContainer does):
## Vector2(lines, widest line's width).
static func wrap_lines(ws: PackedFloat32Array, sep: float, wmax: float) -> Vector2:
	var n := 1
	var cur := -1.0
	var widest := 0.0
	for w in ws:
		if cur < 0.0:
			cur = w
		elif cur + sep + w <= wmax:
			cur += sep + w
		else:
			widest = maxf(widest, cur)
			n += 1
			cur = w
	return Vector2(n, maxf(widest, cur))

## The hand-name line's height plus the menu column's gap (0 without one): reserved whether the name shows or not.
func name_line_px() -> float:
	if not is_instance_valid(name_line):
		return 0.0
	var h := name_line.get_combined_minimum_size().y
	if h <= 0.0 or (name_line is Label and (name_line as Label).text == ""):
		h = name_line.get_theme_font(&"font").get_height(name_line.get_theme_font_size(&"font_size"))
	var col := name_line.get_parent() as BoxContainer
	return h + (float(col.get_theme_constant(&"separation")) if col != null else 0.0)

func setup(p_sim, p_me: int) -> void:
	sim = p_sim
	me = p_me
	selected.clear()
	_sig.clear()
	_ids.clear()
	refresh()

func _process(delta: float) -> void:
	if sim == null:
		return
	_t += delta
	if _t < REFRESH:
		return
	_t = 0.0
	refresh()

func _army():
	if sim == null:
		return null
	var a = sim.get("army")
	return a if a != null and a.get("squads") != null else null

## My live squads, ascending (into `out`).
func _mine(army, out: PackedInt32Array) -> void:
	out.clear()
	if army == null:
		return
	var S = army.squads
	var fac := AD.player_faction(me)
	for sq in S.n:
		if S.alive[sq] != 0 and S.faction[sq] == fac and S.members[sq].size() > 0:
			out.append(sq)

## Read the sim: rebuild the chips only when one of my squads changed; drop selected squads that are gone.
func refresh() -> void:
	var army = _army()
	_mine(army, _ids)
	_buf.clear()
	for sq in _ids:
		var m: PackedInt32Array = army.squads.members[sq]
		var up := 0
		var mor := 0
		for u in m:
			if army.state[u] != AD.St.DOWNED:
				up += 1
				mor += army.morale[u]
		_buf.append(sq)
		_buf.append(m.size())
		_buf.append(up)
		_buf.append(army.squads.op[sq])
		_buf.append(mor / maxi(1, up) / 1000)
		_buf.append(army.squads.hungry[sq])
		_buf.append(order_key(army, sq))
	var keep := PackedInt32Array()
	for sq in selected:
		if _ids.has(sq):
			keep.append(sq)
	if keep.size() != selected.size():
		selected = keep
		_sync_acts()
		changed.emit(selected)
	if _buf != _sig:
		_sig = _buf.duplicate()
		_rebuild(army)
	var on := shown and not _ids.is_empty()
	if root.visible != on:
		root.visible = on
	if on:
		_place()

func _rebuild(army) -> void:
	for i in MAX_CHIPS:
		var b: Button = _chips[i]
		if i >= _ids.size():
			b.visible = false
			continue
		var sq := _ids[i]
		var r := i * BUF_STRIDE
		b.visible = true
		b.text = chip_text(i, kind_name(army, sq), _buf[r + 2], _buf[r + 1], order_name(army, sq), _buf[r + 5] != 0)
		b.tooltip_text = "Morale %d%%. Click to select, Shift+click to add, double-click to look at it." % (_buf[r + 4] * 10)
		b.add_theme_color_override("font_color", HUNGRY if _buf[r + 5] != 0 else GameTheme.PAPER)
		b.set_pressed_no_signal(selected.has(sq))
	var extra := _ids.size() - MAX_CHIPS
	_more.visible = extra > 0
	if extra > 0:
		_more.text = "+%d" % extra

## "1  Militia 6/6  scout  hungry". `order` = order_name (the ARMY panel's word); "idle" is left out. Digit only for
## the first nine (the map's number keys).
static func chip_text(i: int, kind: String, up: int, n: int, order: String, hungry: bool) -> String:
	var s := ("%d  " % (i + 1)) if i < 9 else ""
	s += "%s %d/%d" % [kind, up, n]
	if order != "" and order != "idle":
		s += "  " + order
	if hungry:
		s += "  hungry"
	return s

## v0.2.1 polish: what the squad is doing, the ONE word both the chips and the ARMY panel (ui/army_map_panel.gd) show:
## its running queued order (sim/army/orders_army.gd: "scout", "block", "patrol", ...) or else its plain op ("idle",
## "move", "hold", ...). Before this the chips read only the op, so a scouting squad's chip said "move".
static func order_name(army, sq: int) -> String:
	var wm := wing_mission(army, sq)
	if wm >= 0:
		return air_word(wm)
	var O = army.get("orders")
	if O != null and O.queue_len(sq) > 0:
		var k: int = O.head_kind(sq)
		if k == OA.Kind.BLOCKADE:
			return "block"
		if k >= 0 and k < OA.KIND_NAMES.size():
			return String(OA.KIND_NAMES[k])
	var op: int = army.squads.op[sq]
	return op_word(op)

## A plain op as a word for the screen (the sim's own name for a barrage is "fire_area").
static func op_word(op: int) -> String:
	if op == AD.Op.FIRE_AREA:
		return "shell"
	return String(AD.OP_NAMES[op]) if op >= 0 and op < AD.OP_NAMES.size() else "idle"

## What order_name reads, as one int for the chips' rebuild signature: the queued head kind (>= 0), else -1 - op.
static func order_key(army, sq: int) -> int:
	var wm := wing_mission(army, sq)
	if wm >= 0:
		return -1000 - wm
	var O = army.get("orders")
	if O != null and O.queue_len(sq) > 0:
		return O.head_kind(sq)
	return -1 - int(army.squads.op[sq])

## navy-n9b: an air wing's lead plane's mission (the sim's vwp: op | phase << 4, 0 = parked), -1 = not a wing. Air
## orders set vwp, never the squad's ground op, so a striking wing read "idle" on the ARMY panel and its chip. The lead
## = the first based, flying-or-parked plane: the AIR panel's "Doing:" reads the same one (AirPanel.members()[0]).
static func wing_mission(army, sq: int) -> int:
	if army.get("vwp") == null:
		return -1
	for u in army.squads.members[sq]:
		if Air.based(army, u) and army.state[u] != AD.St.DOWNED and army.state[u] != AD.St.FREE:
			return int(army.vwp[u])
	return -1

## The order word for an air mission: "idle" parked, "home" flying home (a Home order or any mission's way back),
## else the order (go / strike / scout / patrol), as the AIR panel's "Doing:" names it.
static func air_word(m: int) -> String:
	if m == 0:
		return "idle"
	var op := m & 15
	if op == Air.OP_HOME or (m >> 4) == Air.PH_BACK:
		return "home"
	return String(AIR_WORDS.get(op, "flying"))

## The squad's leader's kind ("Militia"), else its first member's.
static func kind_name(army, sq: int) -> String:
	var m: PackedInt32Array = army.squads.members[sq]
	if m.is_empty():
		return "Squad"
	var u: int = army.squads.leader[sq]
	if u < 0 or not m.has(u):
		u = m[0]
	var k: int = army.kind[u]
	return String(AD.UNITS[k].id).capitalize() if k >= 0 and k < AD.UNITS.size() else "Squad"

func _chip_input(e: InputEvent, i: int) -> void:
	if not (e is InputEventMouseButton) or not e.pressed or e.button_index != MOUSE_BUTTON_LEFT:
		return
	if i >= _ids.size():
		return
	root.accept_event()
	if e.double_click:
		select_only(_ids[i])
		_look(_ids[i])
	else:
		pick(_ids[i], e.shift_pressed)

# --- Selection API (main, ui/map_overlays.gd, the Army screen) -----------------------------------------

## Select squad `sq` (add = Shift: toggle it in the selection).
func pick(sq: int, add: bool) -> void:
	if add:
		var at := selected.find(sq)
		if at >= 0:
			selected.remove_at(at)
		else:
			selected.append(sq)
			selected.sort()
	else:
		selected = PackedInt32Array([sq])
	_sync()

func select_only(sq: int) -> void:
	selected = PackedInt32Array([sq])
	_sync()

## Replace the selection (ids that are not mine are dropped).
func set_selection(ids: Array) -> void:
	var army = _army()
	_mine(army, _ids)
	var out := PackedInt32Array()
	for v in ids:
		var sq := int(v)
		if _ids.has(sq) and not out.has(sq):
			out.append(sq)
	out.sort()
	selected = out
	_sync()

func clear() -> bool:
	if selected.is_empty():
		return false
	selected = PackedInt32Array()
	_sync()
	return true

func has_selection() -> bool:
	return not selected.is_empty()

func _sync() -> void:
	for i in MAX_CHIPS:
		_chips[i].set_pressed_no_signal(i < _ids.size() and selected.has(_ids[i]))
	_sync_acts()
	changed.emit(selected)

func _sync_acts() -> void:
	var on := not selected.is_empty() and not _all_planes()
	for a in _acts:
		a.visible = on

## navy-n9: every selected squad is a plane wing (a based plane in each): Hold / Stop / Retreat are ground orders the
## sim refuses for planes (OrdersArmy.E_PLANES), so they are not offered; the map's AIR panel carries the orders.
func _all_planes() -> bool:
	var army = _army()
	if army == null or selected.is_empty():
		return false
	for s in selected:
		if s < 0 or s >= army.squads.n or not army.squads.is_live(s):
			return false
		var plane := false
		for u in army.squads.members[s]:
			if army.is_live(u) and Air.based(army, u):
				plane = true
				break
		if not plane:
			return false
	return true

## Hold / Stop / Retreat for every selected squad (a command; the sim checks they are mine).
func order(op: String) -> void:
	if selected.is_empty() or sim == null:
		return
	command.emit(Commands.army_order(int(sim.tick), Array(selected), op))

func set_shown(v: bool) -> void:
	if shown == v:
		return
	shown = v
	if root != null:
		root.visible = shown and not _ids.is_empty()

## Number keys 1-9 (main calls this while the map is open): pick chip n (1-based); Shift adds. The same key twice
## quickly = look at the squad. False when there is no chip n (the key then does what it did before).
func key_digit(n: int, shift: bool) -> bool:
	if n < 1 or n > 9 or n > _ids.size():
		return false
	var sq := _ids[n - 1]
	var now := Time.get_ticks_msec() / 1000.0
	if _tap_n == n and now - _tap_at < DOUBLE_TAP and not shift:
		_look(sq)
	else:
		pick(sq, shift)
	_tap_n = n
	_tap_at = now
	return true

## True when I own at least one squad (main: the number keys pick chips on the map only then).
func has_squads() -> bool:
	return not _ids.is_empty()

func _look(sq: int) -> void:
	var c := squad_centre(_army(), sq)
	if c.x >= 0:
		look_at.emit(c.x / float(Defs.SUB), c.y / float(Defs.SUB))

## Middle of a squad's standing members (SUB), (-1, -1) if none stand. Read only.
static func squad_centre(army, sq: int) -> Vector2i:
	if army == null or sq < 0 or sq >= army.squads.n or army.squads.alive[sq] == 0:
		return Vector2i(-1, -1)
	var rx := -1
	var sx := 0
	var sy := 0
	var c := 0
	for u in army.squads.members[sq]:
		var s: int = army.state[u]
		if s == AD.St.FREE or s == AD.St.DOWNED:
			continue
		if rx < 0:
			rx = army.x[u]
		sx += Defs.wrap_delta_sub(army.x[u], rx)
		sy += army.y[u]
		c += 1
	if c == 0:
		return Vector2i(-1, -1)
	return Vector2i(posmod(rx + sx / c, Defs.WORLD_W_SUB), sy / c)
