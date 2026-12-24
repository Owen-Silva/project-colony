extends Control
## navy-n8: the navy panel on the M map, shown while a squad of mine with a ship is selected (left of the army
## panel, the same code-drawn wooden frame, ink outlines and plank buttons: ui/army_map_panel.gd). It lists the
## squad's ships with a fuel bar each (the sim's fuel / fuelmax columns), the three ship orders (Sail, Unload for a
## landing craft, Return to port) and, while one is armed, Send (Enter) and Cancel (Esc). The status line under them
## is the route's state: the sim's own reason text when the route is refused (game/navy_route_view.gd checks it with
## WaterRoute.validate), or the sim's own "Can't order that: ..." event after a send. Reads the sim only.

const AMP = preload("res://ui/army_map_panel.gd")
const SquadChips = preload("res://ui/squad_chips.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const W_ART := 150
## navy-n14: the Load troops button reads "Load" (pairs with Unload) so "Aboard: N of M" fits beside it in 150 art px.
const LOAD_LABEL := "Load"
## navy-n14: the Aboard text last drawn beside Load troops, and where it ends (QA reads both).
var aboard_drawn := ""
var aboard_end_x := 0.0
const EVT := "Can't order that: "     # the sim's refusal line (sim.gd), as game/navy_route_view.gd reads it
const PAD := 4
const HEAD := 15
const ROW := 12
const BTN := 14
const MAX_SHIPS := 6
const TOP_ART := 26
const LOW_FUEL := 0.25            # a tank under this share draws red
const ORDERS := [["sail", "Sail"], ["unload", "Unload"], ["return", "Return"]]
const GREEN := Color(0.45, 0.85, 0.45)

var nav = null                    # game/navy_route_view.gd
var sq := -1
var title := ""
var rows: Array = []              # [name, fuel, fuelmax, landing] per ship
var more := 0
var lines := PackedStringArray()  # the status line, wrapped
var status_col := AMP.PAPER
var _hits: Array = []             # [Rect2 (local), id]: "sail", "unload", "return", "send", "cancel"
var _t := 0.0
var _font: Font
var _k := 2.0

func _init() -> void:
	name = "NavyPanel"
	add_to_group(&"banner_dodge")
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false

func _process(delta: float) -> void:
	_t -= delta
	if _t > 0.0 and not (nav != null and nav.mode != ""):
		return
	_t = 0.2
	refresh()

func refresh() -> void:
	var on: bool = nav != null and nav.on()
	if visible != on:
		visible = on
	if not on:
		return
	sq = nav.ship_squad()
	var army = nav.ov._army()
	title = "NAVY  " + SquadChips.kind_name(army, sq)
	rows = nav.ship_rows(sq)
	if nav.mode != "":
		drop_stale(nav.ov.main, EVT + nav.why + "." if nav.why != "" else "")
	_layout()
	queue_redraw()

## navy-n9 step 5: an armed order has a newer route result than the last refusal toast (navyqa navy_05_unload_beach:
## "Route blocked" from the step before stayed up while the panel said "Route clear"): an order refusal toast that is
## not the one the panel shows now is dropped. Other toasts (news, saves) are left alone.
static func drop_stale(main, cur: String) -> void:
	var h = main.get("hud") if main is Object else null
	if h == null or not (h is Object) or not h.has_method("toast_text"):
		return
	var tt: String = h.toast_text()
	if tt.begins_with(EVT) and tt != cur:
		h.drop_toast(tt)
	if h.has_method("drop_waiting"):
		h.drop_waiting(EVT, cur)

## The status line: [text, colour].
func status() -> Array:
	if nav.refusal != "":
		return [nav.refusal, AMP.RED.lightened(0.35)]
	if nav.mode != "":
		if nav.why != "":
			return [nav.why, AMP.RED.lightened(0.35)]
		if nav.can_send():
			return [("Water way found. " if nav.planned else "Route clear. ") + nav.hint_text(), GREEN]
		return [nav.hint_text(), AMP.PAPER]
	if nav.sent != "" and nav._watch > 0.0:
		return ["Order sent.", GREEN]
	var army = nav.ov._army()
	var od := String(AMP.order_name(army, sq)) if army != null and sq >= 0 else ""
	return ["Now: %s. Pick an order." % od if od != "" else "Pick an order.", AMP.DIM]

func _layout() -> void:
	_k = float(GameTheme.ui_scale)
	var k := _k
	if _font == null:
		_font = PixelFont.get_font_outlined()
	var fs := PixelFont.size_for(GameTheme.ui_scale)
	var vp := get_viewport_rect().size if is_inside_tree() else Vector2(1280, 720)
	var w := W_ART * k
	_hits.clear()
	var y := (PAD + HEAD) * k
	var shown := mini(rows.size(), MAX_SHIPS)
	more = rows.size() - shown
	y += (shown + (1 if more > 0 else 0)) * ROW * k + 3 * k
	var bw := (w - 2 * PAD * k - 2 * 2 * k) / 3.0
	for i in ORDERS.size():
		_hits.append([Rect2(PAD * k + i * (bw + 2 * k), y, bw, BTN * k), String(ORDERS[i][0])])
	y += (BTN + 2) * k
	if nav.has_landing(sq) and nav.mode == "":     # navy-n14: Load troops + "Aboard: N of M" beside it (hidden while a
		var lbw := _font.get_string_size(LOAD_LABEL, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + 8 * k   # route is planned:
		_hits.append([Rect2(PAD * k, y, lbw, BTN * k), "load"])  # the button fits its label so Aboard has room; the
		y += (BTN + 2) * k                                     # Send / Cancel row keeps its place, clear of the chips)
	if nav.mode != "":
		var hw := (w - 2 * PAD * k - 2 * k) / 2.0
		_hits.append([Rect2(PAD * k, y, hw, BTN * k), "send"])
		_hits.append([Rect2(PAD * k + hw + 2 * k, y, hw, BTN * k), "cancel"])
		y += (BTN + 2) * k
	var st := status()
	lines = nav.ov.wrap_text(_font, String(st[0]), fs, w - 2 * PAD * k - 2 * k)
	status_col = st[1]
	y += 2 * k + lines.size() * (float(fs) + 2.0 * k)
	size = Vector2(w, y + PAD * k)
	# under the ARMY panel (right-aligned with it): left of it the HUD's resource bar would cover the title
	var amp = nav.ov.panel
	if amp != null and amp.visible and amp.size.y > 0.0:
		position = Vector2(amp.position.x + amp.size.x - w, amp.position.y + amp.size.y + 4.0 * k)
	else:
		position = AMP.corner(nav.ov.main, w, size.y, vp, k) - Vector2(w, 0)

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

## The button `id` can act now.
func enabled(id: String) -> bool:
	match id:
		"unload":
			return nav.has_landing(sq)
		"load":
			return nav.has_landing(sq)
		"send":
			return nav.can_send()
	return true

# --- Input --------------------------------------------------------------------------------------------------

func _gui_input(e: InputEvent) -> void:
	if not (e is InputEventMouseButton) or not e.pressed or e.button_index != MOUSE_BUTTON_LEFT:
		if e is InputEventMouseButton and (e.button_index == MOUSE_BUTTON_LEFT or e.button_index == MOUSE_BUTTON_RIGHT):
			accept_event()   # a click on the panel never reaches the map under it
		return
	click(hit_at(e.position))
	accept_event()

## A press on button `id` (tests call it directly).
func click(id: String) -> void:
	if nav == null or id == "" or not enabled(id):
		return
	match id:
		"send":
			nav.send()
		"cancel":
			nav.cancel()
		"load":
			nav.load_troops()
		_:
			nav.start(id)
	refresh()

# --- Draw ---------------------------------------------------------------------------------------------------

func _draw() -> void:
	if nav == null or not visible:
		return
	if _font == null:
		_font = PixelFont.get_font_outlined()
	var k := _k
	var fs := PixelFont.size_for(GameTheme.ui_scale)
	var r := Rect2(Vector2.ZERO, size)
	draw_rect(r, AMP.INK)
	draw_rect(r.grow(-k), AMP.WOOD)
	draw_rect(Rect2(k, k, size.x - 2 * k, k), AMP.WOOD_HI)
	draw_rect(Rect2(k, size.y - 2 * k, size.x - 2 * k, k), AMP.WOOD_DK)
	draw_string(_font, Vector2(PAD * k + k, PAD * k + 9 * k), _fit(title, size.x - 2 * PAD * k, fs),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AMP.PAPER)
	var y0 := (PAD + HEAD) * k
	var shown := rows.size() - more
	draw_rect(Rect2(PAD * k - k, y0 - k, size.x - 2 * PAD * k + 2 * k, (shown + (1 if more > 0 else 0)) * ROW * k + 2 * k),
		AMP.INSET)
	var bar_w := 56.0 * k
	for i in shown:
		var row: Array = rows[i]
		var top := y0 + i * ROW * k
		var base := Vector2(PAD * k + 2 * k, top + 10 * k)
		draw_string(_font, base, _fit(String(row[0]), size.x - 2 * PAD * k - bar_w - 8 * k, fs),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AMP.PAPER)
		var br := Rect2(size.x - PAD * k - 2 * k - bar_w, top + 2 * k, bar_w, ROW * k - 4 * k)
		var fmax: int = row[2]
		var f: int = row[1]
		var share := clampf(float(f) / float(fmax), 0.0, 1.0) if fmax > 0 else 1.0
		draw_rect(br, AMP.INK)
		draw_rect(br.grow(-k), AMP.WOOD_DK)
		var fill := Rect2(br.position + Vector2(k, k), Vector2((br.size.x - 2 * k) * share, br.size.y - 2 * k))
		var col := AMP.RED if share < LOW_FUEL else AMP.AMBER
		draw_rect(fill, col)
		draw_rect(Rect2(fill.position, Vector2(fill.size.x, k)), col.lightened(0.3))
		var txt := "%d%%" % roundi(share * 100.0) if fmax > 0 else "-"
		var tw := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(_font, Vector2(br.position.x + (br.size.x - tw) * 0.5, top + 10 * k), txt,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AMP.PAPER)
	if more > 0:
		draw_string(_font, Vector2(PAD * k + 2 * k, y0 + shown * ROW * k + 10 * k), "+%d more" % more,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AMP.DIM)
	for o in ORDERS:
		_label_button(String(o[0]), String(o[1]), nav.mode == String(o[0]))
	if hit_rect("load").size.x > 0.0:     # navy-n14
		_label_button("load", LOAD_LABEL, false)
		var ab: Vector2i = nav.aboard(sq)
		var lr: Rect2 = hit_rect("load")
		var ax := lr.end.x + 4 * k
		aboard_drawn = "Aboard: %d of %d" % [ab.x, ab.y]   # short form only if a big count can't fit the panel
		if _font.get_string_size(aboard_drawn, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > size.x - PAD * k - ax:
			aboard_drawn = "%d of %d" % [ab.x, ab.y]
		aboard_end_x = ax + _font.get_string_size(aboard_drawn, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(_font, Vector2(ax, lr.position.y + 10.5 * k), aboard_drawn, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AMP.PAPER)
	if nav.mode != "":
		_label_button("send", "Send (Enter)", false)
		_label_button("cancel", "Cancel (Esc)", false)
	var y := hit_rect("sail").end.y + 2 * k
	if nav.mode != "":
		y = hit_rect("send").end.y + 2 * k
	if hit_rect("load").size.x > 0.0:     # navy-n14: under the Load troops row
		y = hit_rect("load").end.y + 2 * k
	for ln in lines:
		y += float(fs) + 2.0 * k
		draw_string(_font, Vector2(PAD * k + k, y - 2 * k), ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, status_col)

func _label_button(id: String, label: String, armed: bool) -> void:
	var k := _k
	var fs := PixelFont.size_for(GameTheme.ui_scale)
	var br := hit_rect(id)
	var on := enabled(id)
	_button(br, armed, on)
	var lw := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(_font, Vector2(br.position.x + maxf(2 * k, (br.size.x - lw) * 0.5), br.position.y + 10.5 * k), label,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AMP.PAPER if on else AMP.DIM)

## The ArmyMapPanel plank button (amber when armed, darker when it can't act).
func _button(r: Rect2, armed: bool, on: bool) -> void:
	var k := _k
	draw_rect(r, AMP.INK)
	var face := AMP.AMBER if armed else (AMP.WOOD_HI if on else AMP.WOOD_DK)
	draw_rect(r.grow(-k), face)
	draw_rect(Rect2(r.position + Vector2(k, k), Vector2(r.size.x - 2 * k, k)), face.lightened(0.25))
	draw_rect(Rect2(r.position + Vector2(k, r.size.y - 2 * k), Vector2(r.size.x - 2 * k, k)), face.darkened(0.3))

func _fit(s: String, maxw: float, fs: int) -> String:
	if _font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= maxw:
		return s
	while s.length() > 1 and _font.get_string_size(s + ".", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > maxw:
		s = s.substr(0, s.length() - 1)
	return s + "."
