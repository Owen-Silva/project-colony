extends RefCounted
## Power overlay for the map view (stage 3; P toggles it in the map, part B binds the key). Drawn on
## top of the map marks: the world dims, every power network is coloured by supply against demand
## (green = enough, amber = brownout, red = no supply), wires are drawn pole-pole and pole-building
## (sim `colony.power.links`), members get a ring in their network's colour, generators show their
## output (+N) and consumers their draw (-N), each network gets a "supply / demand" chip on its first
## pole, and consumers off every network or browned out get a flag (red "!" / amber "~").
## Visual only: reads colony.power (derived, rebuilt every second by the sim). `v` is the view (has
## `ppt` and `tile_pos_to_screen(tx, ty)`), `o` the CanvasItem being drawn (inside its _draw).

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Power = preload("res://sim/power.gd")
const Contract = preload("res://ui/contract.gd")   # MP-UI: MY colony (pid 0 in single player)
const P = preload("res://game/art/palette.gd")
const MeView = preload("res://game/me_view.gd")

const OK_COL := Color("#6fd27c")       # enough power (palette STAMINA, a touch brighter for the dark map)
const LOW_COL := Color("#ffd86b")      # brownout (BRASS[3])
const OFF_COL := Color("#ff6a5a")      # no supply / not connected (HEALTH)
const IDLE_COL := Color("#c9d2df")     # a network with no demand yet (METAL[3])
const DIM := Color(0.04, 0.03, 0.07, 0.5)

## Network colour by its supply/demand ratio (percent; demand 0 = idle).
static func net_color(net: Dictionary) -> Color:
	if int(net.get("demand", 0)) <= 0:
		return OK_COL if int(net.get("supply", 0)) > 0 else IDLE_COL
	var r := int(net.get("ratio", 0))
	if r >= 100:
		return OK_COL
	return LOW_COL if r > 0 else OFF_COL

## Finished consumers that don't run at full power: Array of [building, "no power" | "low power"].
## MP-VIEW: `me` = my pid (the view's `me`); in a shared world the overlay shows MY colony's power.
## `me` < 0 (the default, a caller that has no pushed pid): MP-UI's Contract.me(sim).
static func flags(sim, me: int = -1) -> Array:
	var c = _colony(sim, me)
	var out: Array = []
	if c == null:
		return out
	for b in c.buildings:
		if not b.done or not Power.is_consumer(b):
			continue
		var nid: int = c.power.net_of(b.id)
		if nid == 0:
			out.append([b, "no power"])
			continue
		var n: Dictionary = c.power.network(nid)
		var demand := int(n.get("demand", 0))
		var r := int(n.get("ratio", 100))
		if demand > 0 and r <= 0:
			out.append([b, "no power"])
		elif demand > 0 and r < 100:
			out.append([b, "low power"])
	return out

## One-line summary for the map's legend chip.
static func summary(sim, me: int = -1) -> String:
	var c = _colony(sim, me)
	if c == null:
		return "POWER  " + Contract.NO_COLONY
	var sup := 0
	var dem := 0
	for n in c.power.networks:
		sup += int(n.supply)
		dem += int(n.demand)
	var fl := flags(sim, me)
	var s := "POWER  %d network%s   supply %d / demand %d" % [c.power.networks.size(),
		"" if c.power.networks.size() == 1 else "s", sup, dem]
	if not fl.is_empty():
		s += "   %d machine%s short" % [fl.size(), "" if fl.size() == 1 else "s"]
	return s + "   (green enough, amber brownout, red none)"

static func centre(v, b: Dictionary) -> Vector2:
	return v.tile_pos_to_screen(b.x + b.w * 0.5, b.y + b.h * 0.5)

## MP-VIEW + MP-UI: my colony = MeView.colony(sim, me) in a shared world, `me` < 0 = Contract.me(sim) (the live
## session's my_pid, or a test's me_override); N = 1 (or a stand-in sim): sim.colony, as before.
static func _colony(sim, me: int = -1):
	var ps = sim.get(&"players")
	if ps == null or ps.size() <= 1:
		return sim.colony
	return MeView.colony(sim, me if me >= 0 else Contract.me(sim))

static func draw(o: CanvasItem, v, sim, view_size: Vector2, font: Font = null, font_size: int = 16, me: int = -1) -> void:
	var c = _colony(sim, me)
	var ppt: float = v.ppt
	o.draw_rect(Rect2(Vector2.ZERO, view_size), DIM)
	if c == null:
		return
	var colour := {}                      # network id -> Color
	for n in c.power.networks:
		colour[int(n.id)] = net_color(n)
	var max_len := 48.0 * ppt             # longer = drawn across the world seam: skip
	var lw := clampf(ppt * 0.35, 1.0, 3.0)
	# reach of each pole (only when zoomed in enough to plan with it)
	if ppt >= 3.0:
		var reach := float(Power.reach_range(c))
		for b in c.buildings:
			if b.done and Power.is_pole(b):
				var col: Color = colour.get(c.power.net_of(b.id), IDLE_COL)
				o.draw_circle(centre(v, b), (reach + 0.5) * ppt, Color(col, 0.07))
	# wires
	for l in c.power.links:
		var a = c.building(int(l[0]))
		var b = c.building(int(l[1]))
		if a == null or b == null:
			continue
		var pa := centre(v, a)
		var pb := centre(v, b)
		if pa.distance_to(pb) > max_len:
			continue
		var col: Color = colour.get(c.power.net_of(a.id), IDLE_COL)
		o.draw_line(pa, pb, P.INK, lw + 2.0)
		o.draw_line(pa, pb, col, lw)
	# Text never runs into other text: the network chips and the short-machine flags are placed first, then each
	# +N / -N goes above its building, else below it, else is left out (its network's chip still sums it up).
	var fl := flags(sim, me)
	var chips: Array = _chips(v, c, colour, font, font_size) if font != null and ppt >= 1.0 else []
	var taken: Array = []                  # screen rects already holding text, a chip or a flag
	for ch in chips:
		taken.append(ch[3])
	# member rings + generator / consumer numbers
	var nums: Array = []                   # [building rect, text, colour, generator?]
	for b in c.buildings:
		if not b.done or not Power.is_node(b):
			continue
		var rect: Rect2 = _rect(v, b)
		var nid: int = c.power.net_of(b.id)
		var col: Color = colour.get(nid, OFF_COL if Power.is_consumer(b) else IDLE_COL)
		o.draw_rect(rect.grow(1.0), P.INK, false, lw + 2.0)
		o.draw_rect(rect.grow(1.0), col, false, lw)
		if font != null and ppt >= 6.0:
			var t := ""
			if Power.is_generator(b):
				t = "+%d" % c.power.output_of(b)
			elif Power.is_consumer(b):
				t = "-%d" % int(Levels.row(b).get("power_use", 0))
			if t != "":
				nums.append([rect, t, col, Power.is_generator(b)])
	# flags on consumers that are short
	for f in fl:
		var b: Dictionary = f[0]
		var rect: Rect2 = _rect(v, b)
		var col := OFF_COL if f[1] == "no power" else LOW_COL
		var p := rect.end                      # bottom-right corner: clear of the -N label above
		var r := maxf(4.0, minf(rect.size.x, rect.size.y) * 0.22)
		o.draw_circle(p, r + 1.5, P.INK)
		o.draw_circle(p, r, col)
		taken.append(Rect2(p - Vector2(r + 1.5, r + 1.5), Vector2(r + 1.5, r + 1.5) * 2.0))
		if font != null and r >= 5.0:
			_text(o, font, font_size, p + Vector2(0, font_size * 0.35), "!" if f[1] == "no power" else "~", P.INK, false)
	for gen: bool in [true, false]:        # generators claim their spot first
		for n in nums:
			if n[3] != gen:
				continue
			var rect: Rect2 = n[0]
			for at: Vector2 in [Vector2(rect.get_center().x, rect.position.y - 3.0),
					Vector2(rect.get_center().x, rect.end.y + 3.0 + font.get_ascent(font_size))]:
				var tr := text_rect(font, font_size, at, n[1])
				if not taken.any(func(q: Rect2) -> bool: return q.intersects(tr)):
					_text(o, font, font_size, at, n[1], n[2])
					taken.append(tr)
					break
	# supply / demand chip per network, centred under the box round all its members
	for ch in chips:
		o.draw_rect(ch[3], Color(P.INK, 0.85))
		_text(o, font, font_size, ch[0], ch[1], ch[2], false)

## One chip per network: [baseline centre, "supply / demand", colour, its rect], under the box round all its members.
static func _chips(v, c, colour: Dictionary, font: Font, font_size: int) -> Array:
	var out: Array = []
	for n in c.power.networks:
		var box := Rect2()
		var first := true
		for mid in n.members + n.poles:
			var mb = c.building(int(mid))
			if mb == null:
				continue
			var r2: Rect2 = _rect(v, mb)
			box = r2 if first else box.merge(r2)
			first = false
		if first:
			continue
		var at := Vector2(box.get_center().x, box.end.y + font_size + 2.0)
		var t := "%d / %d" % [int(n.supply), int(n.demand)]
		var w := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		out.append([at, t, colour.get(int(n.id), IDLE_COL),
			Rect2(at - Vector2(w * 0.5 + 3.0, font_size * 0.85), Vector2(w + 6.0, font_size * 1.1))])
	return out

## Screen rect of `_text(.., at, t)` incl. its outline (baseline at at.y, centred on at.x).
static func text_rect(font: Font, size: int, at: Vector2, t: String) -> Rect2:
	var w := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var pad := maxf(2.0, size / 6.0) * 0.5
	return Rect2(at.x - w * 0.5 - pad, at.y - font.get_ascent(size) - pad, w + pad * 2.0,
		font.get_ascent(size) + font.get_descent(size) + pad * 2.0)

static func _rect(v, b: Dictionary) -> Rect2:
	var p: Vector2 = v.tile_pos_to_screen(b.x, b.y)
	var s := Vector2(b.w, b.h) * float(v.ppt)
	if s.x < 5.0:
		var cc := p + s * 0.5
		return Rect2(cc - Vector2(2.5, 2.5), Vector2(5, 5))
	return Rect2(p, s)

## Centred text with an INK outline (reads on the dimmed map).
static func _text(o: CanvasItem, font: Font, size: int, at: Vector2, t: String, col: Color, outline := true) -> void:
	var w := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var p := (at - Vector2(w * 0.5, 0)).round()
	if outline:
		o.draw_string_outline(font, p, t, HORIZONTAL_ALIGNMENT_LEFT, -1, size, maxi(2, size / 6), P.INK)
	o.draw_string(font, p, t, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)
