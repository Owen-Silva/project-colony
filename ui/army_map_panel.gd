extends Control
## v0.2.1 map-command: the army panel on the M map (top right, under the speed badge, above the key card).
## A wooden frame drawn in code (no image assets, Tiny Swords-style chunky ink outlines): a header with my squad
## count and a fold button, one row per squad of mine (class icon, name, standing / total, current order), and the
## order buttons with their hotkeys. Click a row = select that squad, Shift-click = add / remove it; the buttons arm
## the map overlay's order tools (ui/map_overlays.gd start_tool). Only my squads are listed: other players' squads
## are never selectable. Reads the sim; every order is a command the overlay (or the chips) emits.

const AD = preload("res://sim/army/army_defs.gd")
const SquadChips = preload("res://ui/squad_chips.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const W_ART := 156                 # panel width in art px (x ui_scale)
const PAD := 4
const HEAD := 15
const ROW := 12
const BTN := 14
const COLS := 3
const MAX_ROWS := 12
const HINT_ART := 60               # reach-3: what the tool's hint takes above the squad strip in a narrow window
const TOP_ART := 26                # below the HUD's speed / zoom badge
## [tool id, label, hotkey]; "hold" / "retreat" act at once, "all" selects every squad of mine, the rest arm a tool.
const TOOLS := [["move", "Move", "G"], ["attack", "Attack", "F"], ["scout", "Scout", "E"],
	["blockade", "Block", "B"], ["patrol", "Patrol", "R"], ["hold", "Hold", "H"],
	["retreat", "Home", "X"], ["shell", "Shell", "K"], ["all", "All", "^A"]]

const INK := Color(0.07, 0.05, 0.07)
const WOOD := Color(0.47, 0.30, 0.17)
const WOOD_HI := Color(0.66, 0.45, 0.25)
const WOOD_DK := Color(0.29, 0.18, 0.11)
const INSET := Color(0.20, 0.13, 0.09)
const PAPER := Color(1.0, 0.96, 0.88)
const DIM := Color(1.0, 0.96, 0.88, 0.55)
const AMBER := Color(0.93, 0.66, 0.29)
const SEL := Color(0.93, 0.66, 0.29, 0.55)
const KEY := Color(0.98, 0.82, 0.42)
const STEEL := Color(0.80, 0.84, 0.90)
const RED := Color(0.86, 0.25, 0.22)

var ov = null                      # ui/map_overlays.gd
var rows: Array = []               # [sq, name, standing, total, cls, order name] per squad of mine, ascending
var collapsed := false
var more := 0                      # squads not shown (past MAX_ROWS or the room left)
var _hits: Array = []              # [Rect2 (local), id String]: "fold", "row:<i>", "tool:<id>"
var _t := 0.0
var _font: Font
var _k := 2.0

func _init() -> void:
	name = "ArmyMapPanel"
	add_to_group(&"banner_dodge")    # the STORAGE FULL banner keeps clear of it (ui/survival_hud.gd _banner_inputs)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false

func _process(delta: float) -> void:
	_t -= delta
	if _t > 0.0:
		return
	_t = 0.2
	refresh()

## Re-read my squads and lay the panel out (main's map open, the HUD shown, at least one squad of mine).
func refresh() -> void:
	var on: bool = ov != null and ov.panel_on()
	if visible != on:
		visible = on
	if not on:
		return
	rows = squad_rows(ov._army(), ov.me)
	_layout()
	queue_redraw()

# --- Read (static: tests) -----------------------------------------------------------------------------------

## One row per live squad of player `me` (ascending): [sq, name, standing, total, cls, order].
static func squad_rows(army, me: int) -> Array:
	var out: Array = []
	if army == null:
		return out
	var S = army.squads
	var fac := AD.player_faction(me)
	for sq in S.n:
		if S.alive[sq] == 0 or S.faction[sq] != fac:
			continue
		var m: PackedInt32Array = S.members[sq]
		if m.is_empty():
			continue
		var up := 0
		for u in m:
			var st: int = army.state[u]
			if st != AD.St.FREE and st != AD.St.DOWNED:
				up += 1
		out.append([sq, SquadChips.kind_name(army, sq), up, m.size(), lead_cls(army, sq), order_name(army, sq)])
	return out

## The squad's leader's class (AD.Cls), else its first member's; -1 unknown.
static func lead_cls(army, sq: int) -> int:
	var m: PackedInt32Array = army.squads.members[sq]
	if m.is_empty():
		return -1
	var u: int = army.squads.leader[sq]
	if u < 0 or not m.has(u):
		u = m[0]
	var k: int = army.kind[u]
	return int(AD.UNITS[k].cls) if k >= 0 and k < AD.UNITS.size() else -1

## navy-n6: the squad name cut to fit `w` px (`width` measures a string): whole when it fits, else the longest
## prefix that ends on a letter plus "." ("Landing Craft" -> "Landing Cr." or "Landing.", never "Landing ."); a later
## word keeps at least 2 letters or goes; the first word cut to 1 letter + "." at worst.
static func fit_name(nm: String, w: float, width: Callable) -> String:
	if float(width.call(nm)) <= w:
		return nm
	for cut in range(nm.length() - 1, 0, -1):
		var c := nm.substr(0, cut).strip_edges(false, true)
		if c.length() < cut:
			continue   # the cut ends on a space: the shorter cut with that word whole comes later
		var sp := c.rfind(" ")
		if sp >= 0 and c.length() - sp - 1 < 2 and nm[cut] != " ":
			continue   # one letter of a later word ("Patrol B.") reads worse than the words before it
		if float(width.call(c + ".")) <= w:
			return c + "."
	return nm.substr(0, 1) + "."

## What the squad is doing: SquadChips.order_name, the same word the squad's chip shows (one source of truth).
static func order_name(army, sq: int) -> String:
	return SquadChips.order_name(army, sq)

# --- Layout -------------------------------------------------------------------------------------------------

## Where the top right column's first map panel stands: [right edge, top], screen px. Alone: the screen's edge, under the
## badge. With a building panel open in that column (ui-left 2: it covered most of the ARMY panel): under it when `need`
## px fit there above the map's key card, else left of it, below the resource box and the STORAGE FULL banner.
static func corner(main, w: float, need: float, vp: Vector2, k: float) -> Vector2:
	var at := Vector2(vp.x - 6.0 * k, TOP_ART * k)
	var hc = main.get("hud_colony") if main != null else null
	if GameTheme.narrow(vp):   # reach-3: under the goods bar, and under the power legend when that reaches this far right
		var over: Array = [hc.top_rect()] if hc != null and is_instance_valid(hc) else []
		var mv = main.get("map_view") if main != null else null
		var pb = mv.get("_power_box") if mv != null else null
		if pb is Control and (pb as Control).is_visible_in_tree() and (pb as Control).get_global_rect().end.x > at.x - w:
			over.append((pb as Control).get_global_rect())
		for r: Rect2 in over:
			if r.has_area():
				at.y = maxf(at.y, r.end.y + 4.0 * k)
	elif hc != null and is_instance_valid(hc):   # A16: at 1024 the goods bar reaches this column and hid the ARMY title
		var bar: Rect2 = hc.top_rect()
		if bar.has_area() and bar.end.x > at.x - w and bar.end.y > at.y:
			if bar.end.x <= vp.x - 2.0 * k - w:
				at.x = vp.x - 2.0 * k   # a few px over (568 x 320): a step to the edge is enough
			else:
				at.y = bar.end.y + 4.0 * k
	var bp = hc.get("panel") if hc != null and is_instance_valid(hc) else null
	if not (bp is Control and (bp as Control).is_visible_in_tree()):
		return at
	var r: Rect2 = (bp as Control).get_global_rect()
	if r.end.x <= at.x - w or r.end.y <= at.y:
		return at
	if r.end.y + 4.0 * k + need <= column_end(main, at.x - w, at.x, at.y, vp, k):
		return Vector2(at.x, r.end.y + 4.0 * k)
	if r.position.x - 4.0 * k - w < 4.0 * k:
		return at
	at.x = r.position.x - 4.0 * k
	var tops: Array = [hc.top_rect()]
	var sh = main.get("hud_survival")
	if sh != null and is_instance_valid(sh) and sh.has_method("banner_rect"):
		tops.append(sh.banner_rect())
	for b: Rect2 in tops:
		if b.has_area():
			at.y = maxf(at.y, b.end.y + 4.0 * k)
	return at

## The lowest px a map panel between x0 and x1 may reach: above the map's key card when that stands in its column.
static func column_end(main, x0: float, x1: float, top: float, vp: Vector2, k: float) -> float:
	var end := vp.y - 6.0 * k
	var mv = main.get("map_view") if main != null else null
	var keys = mv.find_child("MapKeys", true, false) if mv is Node else null
	if keys is Control and keys.is_visible_in_tree():
		var kr: Rect2 = keys.get_global_rect()
		if kr.end.x > x0 and kr.position.x < x1 and kr.position.y > top:
			end = minf(end, kr.position.y - 4.0 * k)
	if GameTheme.narrow(vp):   # reach-3: the squad strip and the tool's hint above it keep their place
		var sc = main.get("squad_chips") if main != null else null
		if sc != null and is_instance_valid(sc):
			for r: Rect2 in sc.strip_rects():
				if r.position.y > top:
					end = minf(end, r.position.y - HINT_ART * k)
	return end

## Px the NAVY and AIR panels take under the ARMY panel (they stack below it).
func _stack_px(k: float) -> float:
	var px := 0.0
	var nav = ov.get("navy")
	for p in [nav.get("panel") if nav != null else null, ov.get("air")]:
		if p is Control and (p as Control).visible and (p as Control).size.y > 0.0:
			px += (p as Control).size.y + 4.0 * k
	return px

func _layout() -> void:
	_k = float(GameTheme.ui_scale)
	var k := _k
	var vp := get_viewport_rect().size if is_inside_tree() else Vector2(1280, 720)
	var w := W_ART * k
	var tools_px := float((TOOLS.size() + COLS - 1) / COLS * (BTN + 2) + PAD + 1) * k
	var need := float(PAD * 2 + HEAD) * k
	if not collapsed:
		need += mini(rows.size(), 3) * ROW * k + tools_px
	var at := corner(ov.main, w, need + _stack_px(k), vp, k)
	var top := at.y
	var bottom := column_end(ov.main, at.x - w, at.x, top, vp, k)
	_hits.clear()
	var y := PAD * k
	_hits.append([Rect2(w - (PAD + 13) * k, y, 13 * k, 11 * k), "fold"])
	y += HEAD * k
	var shown := 0
	more = 0
	if not collapsed:
		var tool_rows := (TOOLS.size() + COLS - 1) / COLS
		var tools_h := (tool_rows * BTN + (tool_rows - 1) * 2 + PAD + 3) * k
		var room := maxi(1, int((bottom - top - y - tools_h - PAD * k) / (ROW * k)))
		shown = mini(rows.size(), mini(MAX_ROWS, room))
		more = rows.size() - shown
		for i in shown:
			_hits.append([Rect2(PAD * k, y + i * ROW * k, w - 2 * PAD * k, ROW * k), "row:%d" % i])
		y += (shown + (1 if more > 0 else 0)) * ROW * k + 3 * k
		var bw := (w - 2 * PAD * k - (COLS - 1) * 2 * k) / COLS
		for i in TOOLS.size():
			var c := i % COLS
			var r := i / COLS
			_hits.append([Rect2(PAD * k + c * (bw + 2 * k), y + r * (BTN + 2) * k, bw, BTN * k), "tool:" + String(TOOLS[i][0])])
		y += tool_rows * (BTN + 2) * k - 2 * k
	var h := y + PAD * k
	size = Vector2(w, h)
	position = Vector2(at.x - w, top)

## The hit id under a local point ("" none).
func hit_at(p: Vector2) -> String:
	for h in _hits:
		if (h[0] as Rect2).has_point(p):
			return h[1]
	return ""

func hit_rect(id: String) -> Rect2:
	for h in _hits:
		if h[1] == id:
			return h[0]
	return Rect2()

# --- Input --------------------------------------------------------------------------------------------------

func _gui_input(e: InputEvent) -> void:
	if not (e is InputEventMouseButton) or not e.pressed or e.button_index != MOUSE_BUTTON_LEFT:
		if e is InputEventMouseButton and (e.button_index == MOUSE_BUTTON_LEFT or e.button_index == MOUSE_BUTTON_RIGHT):
			accept_event()   # a click on the panel never reaches the map under it
		return
	click(hit_at(e.position), e.shift_pressed)
	accept_event()

## A press on hit `id` (tests call it directly).
func click(id: String, shift: bool) -> void:
	if ov == null or id == "":
		return
	if id == "fold":
		collapsed = not collapsed
	elif id.begins_with("row:"):
		var i := int(id.substr(4))
		if i >= 0 and i < rows.size():
			ov.chips.pick(int(rows[i][0]), shift)
	elif id.begins_with("tool:"):
		ov.start_tool(id.substr(5))
	_layout()
	queue_redraw()

# --- Draw ---------------------------------------------------------------------------------------------------

func _draw() -> void:
	if ov == null or not visible:
		return
	if _font == null:
		_font = PixelFont.get_font_outlined()
	var k := _k
	var fs := PixelFont.size_for(GameTheme.ui_scale)
	var r := Rect2(Vector2.ZERO, size)
	# frame: ink outline, wood body, a light top bevel and a dark bottom lip
	draw_rect(r, INK)
	draw_rect(r.grow(-k), WOOD)
	draw_rect(Rect2(k, k, size.x - 2 * k, k), WOOD_HI)
	draw_rect(Rect2(k, size.y - 2 * k, size.x - 2 * k, k), WOOD_DK)
	# header: title ribbon + fold button
	var n := rows.size()
	var title := "ARMY  %d squad%s" % [n, "" if n == 1 else "s"]
	draw_string(_font, Vector2(PAD * k + k, PAD * k + 9 * k), title, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, PAPER)
	var fr := hit_rect("fold")
	_button(fr, false, true)
	draw_string(_font, fr.position + Vector2(4 * k, 9 * k), "+" if collapsed else "-", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, PAPER)
	if collapsed:
		return
	var sel: PackedInt32Array = ov.chips.selected if ov.chips != null else PackedInt32Array()
	var y0 := (PAD + HEAD) * k
	var shown := n - more
	draw_rect(Rect2(PAD * k - k, y0 - k, size.x - 2 * PAD * k + 2 * k, (shown + (1 if more > 0 else 0)) * ROW * k + 2 * k), INSET)
	for i in shown:
		var row: Array = rows[i]
		var rr := hit_rect("row:%d" % i)
		if sel.has(int(row[0])):
			draw_rect(rr, SEL)
			draw_rect(Rect2(rr.position, Vector2(k, rr.size.y)), AMBER)
		var base := rr.position + Vector2(0, 10 * k)
		draw_class_icon(self, rr.position + Vector2(2 * k, 1.5 * k), k, int(row[4]))
		var nm := fit_name(String(row[1]), (72 - 14 - 3) * k, func(t: String) -> float:
			return _font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
		draw_string(_font, base + Vector2(14 * k, 0), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, PAPER)
		draw_string(_font, base + Vector2(72 * k, 0), "%d/%d" % [row[2], row[3]], HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			PAPER if int(row[2]) == int(row[3]) else KEY)
		var od := String(row[5])
		draw_string(_font, base + Vector2(104 * k, 0), od.substr(0, 7), HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			DIM if od == "idle" else PAPER)
	if more > 0:
		draw_string(_font, Vector2(PAD * k + 14 * k, y0 + shown * ROW * k + 10 * k), "+%d more" % more,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, DIM)
	var has_sel: bool = not sel.is_empty() and not ov.planes_picked()   # navy-n9: planes get the air panel's orders
	var guns: bool = has_sel and not ov.gun_squads().is_empty()        # reach-2: Shell needs a big gun in the selection
	var armed: String = ov.active_tool()
	for t in TOOLS:
		var id := String(t[0])
		var br := hit_rect("tool:" + id)
		var on := id == "all" or (guns if id == "shell" else has_sel)
		_button(br, id == armed, on)
		var col := PAPER if on else DIM
		var kw := _font.get_string_size(String(t[2]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var lw := _font.get_string_size(String(t[1]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var by := br.position.y + 10.5 * k
		if lw + kw + 7 * k <= br.size.x:
			draw_string(_font, Vector2(br.position.x + 3 * k, by), String(t[1]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
			draw_string(_font, Vector2(br.end.x - 3 * k - kw, by), String(t[2]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
				KEY if on else DIM)
		else:
			draw_string(_font, Vector2(br.position.x + maxf(2 * k, (br.size.x - lw) * 0.5), by), String(t[1]),
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)

## A wooden plank button: ink outline, lighter top edge; amber when its tool is armed, darker when it can't act.
func _button(r: Rect2, armed: bool, on: bool) -> void:
	var k := _k
	draw_rect(r, INK)
	var face := AMBER if armed else (WOOD_HI if on else WOOD_DK)
	draw_rect(r.grow(-k), face)
	draw_rect(Rect2(r.position + Vector2(k, k), Vector2(r.size.x - 2 * k, k)), face.lightened(0.25))
	draw_rect(Rect2(r.position + Vector2(k, r.size.y - 2 * k), Vector2(r.size.x - 2 * k, k)), face.darkened(0.3))

## A 9x9 (art px) class glyph at `at` on canvas item `ci`, drawn in lines with an ink under-stroke.
static func draw_class_icon(ci: CanvasItem, at: Vector2, k: float, cls: int) -> void:
	var p := func(x: float, y: float) -> Vector2: return at + Vector2(x, y) * k
	var segs: Array = []        # [from, to, colour]
	match cls:
		AD.Cls.SPEAR, AD.Cls.AT:
			segs = [[p.call(1, 8), p.call(7, 2), WOOD_HI], [p.call(6, 1), p.call(8, 3), STEEL], [p.call(8, 1), p.call(6.5, 1.5), STEEL]]
		AD.Cls.BLADE:
			segs = [[p.call(2, 7), p.call(8, 1), STEEL], [p.call(1, 5), p.call(4, 8), AMBER], [p.call(1, 8), p.call(2, 7), WOOD_HI]]
		AD.Cls.ARCHER:
			segs = [[p.call(2, 1), p.call(5, 2), WOOD_HI], [p.call(5, 2), p.call(6, 4.5), WOOD_HI], [p.call(6, 4.5), p.call(5, 7), WOOD_HI],
				[p.call(5, 7), p.call(2, 8), WOOD_HI], [p.call(2, 1), p.call(2, 8), PAPER], [p.call(1, 4.5), p.call(8, 4.5), STEEL]]
		AD.Cls.RIFLE, AD.Cls.ARTY:
			segs = [[p.call(1, 4), p.call(8, 4), STEEL], [p.call(1, 4), p.call(1, 7), WOOD_HI], [p.call(1, 6), p.call(4, 5), WOOD_HI]]
		AD.Cls.CAVALRY:
			segs = [[p.call(2, 1), p.call(2, 6), STEEL], [p.call(2, 6), p.call(4.5, 8), STEEL], [p.call(4.5, 8), p.call(7, 6), STEEL],
				[p.call(7, 6), p.call(7, 1), STEEL]]
		AD.Cls.MEDIC:
			segs = [[p.call(4.5, 1), p.call(4.5, 8), RED], [p.call(1, 4.5), p.call(8, 4.5), RED]]
		_:
			segs = [[p.call(1, 1), p.call(8, 1), STEEL], [p.call(8, 1), p.call(8, 5), STEEL], [p.call(8, 5), p.call(4.5, 8), STEEL],
				[p.call(4.5, 8), p.call(1, 5), STEEL], [p.call(1, 5), p.call(1, 1), STEEL]]
	for s in segs:
		ci.draw_line(s[0], s[1], INK, 3.0 * k)
	for s in segs:
		ci.draw_line(s[0], s[1], s[2], 1.2 * k)
