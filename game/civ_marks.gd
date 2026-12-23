extends RefCounted
## Other civilizations on the M map and the minimap (lane worldview, 2026-12-08). DESIGN "Map: explored only"
## (the map shows only what you have explored, as it looked the last time you saw it), "Everything exists from
## day 1" and "Civilizations" (found by exploring).
##
## MEMORY. One CivMarks per Sim (`CivMarks.of(sim)`, kept as the sim's metadata: view only, never hashed, gone
## with the sim). `update(sim)` looks at each settlement site's vision cells (the same cells
## sim/trade.gd's contact scan uses): a site with no explored cell has no mark at all; while any cell of it is in
## live vision its state is copied (settlement(sid): size, ruins, people, mood) with the tick; once out of sight
## the copy stays as it was: the LAST-SEEN state, never live info. Each copy also goes to sim.explore.civ_seen
## (lane worldview2: saved with the map as the optional "civ_seen" key, never hashed), so after a load the marks
## come back as last seen. A site explored but with no saved copy (a save from before worldview2) has a mark
## with its static facts only (place, name, its people's look) and "known": false; it is drawn faded and its note
## says it has not been seen since the world was loaded.
## Cost: update() returns at once unless explore.version moved or REFRESH_TICKS passed; a pass is a few
## dictionary lookups per settlement (6-10 civs, 1-4 settlements each), settlement() only for sites in sight,
## at most once per REFRESH_TICKS each. `version` bumps only when something drawn changed (the minimap's redraw
## signature uses it).
##
## ART. Code-drawn pixel bitmaps (same scheme as the waypoint pins in map_view.gd): '#' INK outline, 'c' the
## civ's map colour (CivDefs STYLES[].map), 's' / 'h' that colour shaded / lit, 'w' 'W' plaster walls, 'd' doors,
## 'g' 'G' ruin stone. Humans: a tent (camp), two / three houses (village / town), three houses behind a wall
## (city); aliens: one to three domes; ruins: broken stone shells; a capital flies a pennant in its colour.
## One atlas, built once: per sprite a white fill mask (tinted) and its detail layer (untinted) beside it.

const Defs = preload("res://sim/defs.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const Explore = preload("res://sim/explore.gd")
const P = preload("res://game/art/palette.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const MeView = preload("res://game/me_view.gd")
const Contract = preload("res://ui/contract.gd")   # lane ui-words: civ_title
const PixelFont = preload("res://ui/theme/pixel_font.gd")

const META := &"civ_marks"
const REFRESH_TICKS := 60             # sites in sight are copied again at most this often (2 s at 1x)
const LABEL_COL := Color("#fbf1d8")   # = map_view.WP_LABEL_COL (the waypoint names)
const PAPER := Color("#e9d8b4")       # the map's parchment: faded marks lean toward it
const HIT_GROW := 3.0                 # screen px round the icon that still count as hovering it

var holders := {}                      # war-l6: settlement id -> the player who keeps it
var version := 0                      # bumps when a drawn mark changed (new, size, ruins, seen state)
var marks := {}                       # sid -> mark dict (see _static_mark / _snap)
var passes := 0                       # update passes that did work (tests, bench)
var _ex_ver := -1
var _tick := -(1 << 40)
var _civs_id := 0
var _ex_id := 0                       # MP-VIEW: the explore the marks were made from (my pid's; a new one = start over)
var _cells := {}                      # sid -> [[explore chunk key, cell bits]] of the site
var _snapped := {}                    # sid -> tick of the last copy

## The memory of this sim (made on first use).
static func of(sim):
	if sim == null:
		return null
	if sim.has_meta(META):
		return sim.get_meta(META)
	var m = load("res://game/civ_marks.gd").new()
	sim.set_meta(META, m)
	return m

## [[chunk key, cell bits]] covering one settlement site (as Trade._site_masks, one site).
static func site_cells(s: Dictionary) -> Array:
	var acc := {}
	var r := int(s.r)
	var c0x := floori(float(int(s.x) - r) / Explore.CELL)
	var c1x := floori(float(int(s.x) + r) / Explore.CELL)
	var c0y := maxi(0, (int(s.y) - r) / Explore.CELL)
	var c1y := mini(Defs.WORLD_H / Explore.CELL - 1, (int(s.y) + r) / Explore.CELL)
	for cy in range(c0y, c1y + 1):
		for cx in range(c0x, c1x + 1):
			var ck := Explore.chunk_of_cell(posmod(cx, Explore.CELLS_W), cy)
			acc[ck] = int(acc.get(ck, 0)) | Explore.cell_bit(posmod(cx, Explore.CELLS_W), cy)
	var out: Array = []
	for k in acc:
		out.append([k, acc[k]])
	return out

## Look at the sites again (cheap when nothing moved). Call once a frame while a map or the minimap shows.
## MP-VIEW: `me` = my pid; in a shared world the marks come from MY explore (my fog, my civ_seen memory).
func update(sim, me: int = 0) -> void:
	if sim == null or sim.get("civs") == null or sim.get("explore") == null:
		return
	var civs = sim.civs
	var ex = sim.explore
	var ps = sim.get("players")
	var ex_id := 0                              # N = 1: not compared (as before)
	if ps != null and ps.size() > 1:
		ex = MeView.explore(sim, me)
		ex_id = ex.get_instance_id()
	if civs.get_instance_id() != _civs_id or ex_id != _ex_id:   # a new world / load / (MP) my explore: start over
		_civs_id = civs.get_instance_id()
		_ex_id = ex_id
		marks.clear()
		_cells.clear()
		_snapped.clear()
		_ex_ver = -1
		version += 1
	var t := int(sim.tick)
	if int(ex.version) == _ex_ver and t - _tick < REFRESH_TICKS and t >= _tick:
		return
	_ex_ver = int(ex.version)
	_tick = t
	passes += 1
	var now := {}                                # war-l6: who keeps which town (everybody hears of it)
	if sim.get("held_towns") != null:
		for sid in sim.held_towns.rows:
			now[sid] = sim.held_towns.holder(sid)
	if now != holders:
		holders = now
		version += 1
	for sid in civs.sets:
		if not _cells.has(sid):
			_cells[sid] = site_cells(civs.sets[sid])
		var explored := false
		var live := false
		for e in _cells[sid]:
			var ck: int = e[0]
			var bits: int = e[1]
			if Explore._mask(ex.masks.get(ck, 0)) & bits != 0:
				explored = true
				if int(ex.live.get(ck, 0)) & bits != 0:
					live = true
					break
		if not explored:
			if marks.has(sid):                   # cannot happen in play (explored never shrinks); tests / tools
				marks.erase(sid)
				version += 1
			continue
		var m = marks.get(sid)
		if live:
			if m == null or not m.live or t - int(_snapped.get(sid, -(1 << 40))) >= REFRESH_TICKS or t < int(_snapped.get(sid, 0)):
				_snap(civs, ex, sid, t)
			else:
				m.seen = t
				var mem = ex.civ_seen.get(sid)
				if mem != null:
					mem[6] = t
		elif m == null:
			marks[sid] = _restored(_static_mark(civs, sid), ex.civ_seen.get(sid))
			version += 1
		elif m.live:
			m.live = false                       # out of sight: the copy stays as it was
			version += 1

## Static facts only (a loaded save's site not seen since): place, names, look; no size, people or ruins.
static func _static_mark(civs, sid: int) -> Dictionary:
	var s: Dictionary = civs.sets[sid]
	var c: Dictionary = civs.civs[int(s.civ)]
	return {"sid": sid, "civ": int(s.civ), "x": int(s.x), "y": int(s.y), "r": int(s.r), "name": String(s.name),
		"civ_name": String(c.name), "color": int(c.color), "alien": String(c.species) == "alien",
		"capital": int(civs.civs[s.civ].capital) == sid, "known": false, "size": 1, "ruins": false, "pop": -1, "size_name": "",
		"mood": "", "cause": "", "seen": -1, "live": false}

## lane worldview2: a mark made at load from the saved memory (sim/explore.gd civ_seen; null = none: static only).
static func _restored(m: Dictionary, mem) -> Dictionary:
	if typeof(mem) != TYPE_ARRAY or (mem as Array).size() < 7:
		return m
	m.known = true
	m.size = int(mem[0])
	m.ruins = bool(mem[1])
	m.pop = int(mem[2])
	m.size_name = String(mem[3])
	m.mood = String(mem[4])
	m.cause = String(mem[5])
	m.seen = int(mem[6])
	return m

func _snap(civs, ex, sid: int, t: int) -> void:
	var st: Dictionary = civs.settlement(sid)
	if st.is_empty():
		return
	var m: Dictionary = marks.get(sid, {})
	if m.is_empty():
		m = _static_mark(civs, sid)
	var old := [m.known, m.size, m.ruins, m.live]
	m.known = true
	m.size = clampi(int(st.size), 0, 3)
	m.ruins = bool(st.ruins)
	m.pop = int(st.pop)
	m.size_name = String(st.size_name)
	m.mood = String(st.mood)
	m.cause = String(st.cause)
	m.seen = t
	m.live = true
	marks[sid] = m
	ex.civ_seen[sid] = [m.size, m.ruins, m.pop, m.size_name, m.mood, m.cause, t]   # lane worldview2: saved with the map
	_snapped[sid] = t
	if old != [m.known, m.size, m.ruins, m.live]:
		version += 1

## Marks in a stable order (settlement id).
func list() -> Array:
	var ids := marks.keys()
	ids.sort()
	var out: Array = []
	for sid in ids:
		out.append(marks[sid])
	return out

# --- Hover note --------------------------------------------------------------------------------

## The note for one mark: name and people, what was seen, when. Never live info for a site out of sight.
static func note(sim, m: Dictionary, me := 0) -> String:
	var who := Contract.civ_title(sim, int(m.civ))
	if who == Contract.FAR_NATION:
		who = who.to_lower()
	var head := "%s (%s)" % [m.name, who]
	if m.capital:
		head = "%s, capital of %s" % [m.name, who]
	if sim.get("held_towns") != null and sim.held_towns.holder(int(m.get("sid", -1))) >= 0:   # war-l6
		var pid: int = sim.held_towns.holder(int(m.get("sid", -1)))
		head = "%s, your town" % m.name if pid == me else "%s, held by %s" % [m.name, sim.held_towns._player(sim, pid)]
	if not m.known:
		return "%s\nNot seen since this world was loaded" % head
	var what: String
	if m.ruins:
		what = "Ruins"
	else:
		what = "%s, %d people" % [_cap(String(m.size_name)), int(m.pop)]
		if String(m.mood) != "":
			what += ". %s" % _cap(String(m.mood))
	var when := "In sight now" if m.live else "Last seen %s" % seen_text(sim, int(m.seen))
	return "%s\n%s\n%s" % [head, what, when]

## "Day 3  14:20" of a past tick (as the Trade screen's deal times: my home's local time while the sun is on).
static func seen_text(sim, tick: int) -> String:
	var now := (int(sim.day) - 1) * Defs.DAY_TICKS + int(sim.day_time)
	var a := maxi(0, now - (int(sim.tick) - tick))
	if sim.sun_on:
		return load("res://ui/survival_hud.gd").clock_then(sim, a / Defs.DAY_TICKS + 1, a % Defs.DAY_TICKS, int(Contract.colony(sim).home.x))
	return clock_text(a / Defs.DAY_TICKS + 1, a % Defs.DAY_TICKS)

static func clock_text(day: int, t: int) -> String:
	return load("res://ui/survival_hud.gd").clock_text(day, t)

static func _cap(s: String) -> String:
	return s.substr(0, 1).to_upper() + s.substr(1) if s != "" else s

# --- Drawing -------------------------------------------------------------------------------------

const TENT := ["....#....", "...#h#...", "..#hcs#..", ".#hccss#.", "#hccdcss#", "#ccdddss#", "#########"]
const HOUSE := ["...#...", "..#h#..", ".#hcs#.", "#hccss#", "#wwwWW#", "#wdwWW#", "#######"]
const DOME := ["...###...", ".##hcc##.", "#hhccccs#", "#hccccss#", "#cccdcss#", "#ccdddss#", "#########"]
const WALL := ["#.#.#.#.#.#.#.#", "#wWwWwWwWwWwWw#", "###############"]
const RUIN := [".#......", "#g#..#..", "#gG##g#.", "#gGGgG#.", "#gGgGgG#", "########"]
const FLAG := ["##...", "#c##.", "#ccc#", "#c##.", "#....", "#...."]
## Sprite -> [bitmap, x, y] stamps, back to front.
const SPRITES := {
	"h0": [[TENT, 0, 0]],
	"h1": [[HOUSE, 0, 0], [HOUSE, 5, 2]],
	"h2": [[HOUSE, 0, 1], [HOUSE, 6, 0], [HOUSE, 3, 3]],
	"h3": [[HOUSE, 0, 1], [HOUSE, 8, 0], [HOUSE, 4, 3], [WALL, 0, 9]],
	"a0": [[DOME, 0, 0]],
	"a1": [[DOME, 0, 0], [DOME, 6, 2]],
	"a2": [[DOME, 0, 1], [DOME, 7, 0], [DOME, 3, 3]],
	"a3": [[DOME, 4, 0], [DOME, 0, 3], [DOME, 8, 3]],
	"r0": [[RUIN, 0, 0]],
	"r1": [[RUIN, 0, 0], [RUIN, 5, 2]],
	"flag": [[FLAG, 0, 0]],
}
static var _tex: ImageTexture
static var _src := {}                 # sprite -> [fill Rect2, detail Rect2]

static func sprite_of(m: Dictionary) -> String:
	if m.ruins:
		return "r1" if int(m.size) >= 1 else "r0"
	return ("a" if m.alien else "h") + str(clampi(int(m.size), 0, 3))

static func _size_of(stamps: Array) -> Vector2i:
	var w := 0
	var h := 0
	for st in stamps:
		w = maxi(w, int(st[1]) + String(st[0][0]).length())
		h = maxi(h, int(st[2]) + (st[0] as Array).size())
	return Vector2i(w, h)

static func atlas() -> ImageTexture:
	if _tex != null:
		return _tex
	var keys := SPRITES.keys()
	var iw := 0
	var ih := 0
	for k in keys:
		var sz := _size_of(SPRITES[k])
		iw += 2 * (sz.x + 1)
		ih = maxi(ih, sz.y)
	var img := Image.create(iw, ih, false, Image.FORMAT_RGBA8)
	var x := 0
	for k in keys:
		var sz := _size_of(SPRITES[k])
		for st in SPRITES[k]:
			var bm: Array = st[0]
			for yy in bm.size():
				var row: String = bm[yy]
				for xx in row.length():
					var ch := row[xx]
					if ch == ".":
						continue
					var px := x + int(st[1]) + xx
					var py := int(st[2]) + yy
					var tinted := ch == "c" or ch == "s" or ch == "h"
					img.set_pixel(px, py, Color.WHITE if tinted else Color(0, 0, 0, 0))
					img.set_pixel(px + sz.x + 1, py, _detail(ch))
		_src[k] = [Rect2(x, 0, sz.x, sz.y), Rect2(x + sz.x + 1, 0, sz.x, sz.y)]
		x += 2 * (sz.x + 1)
	_tex = ImageTexture.create_from_image(img)
	return _tex

static func _detail(ch: String) -> Color:
	match ch:
		"#": return P.INK
		"s": return Color(0, 0, 0, 0.28)
		"h": return Color(P.WHITE, 0.38)
		"w": return P.CANVAS[3]
		"W": return P.CANVAS[2]
		"d": return P.INK_SOFT
		"g": return P.GRAVEL[3]
		"G": return P.GRAVEL[2]
	return Color(0, 0, 0, 0)

## Screen rect of a mark's icon (centred on the site centre) at px screen px per art px.
static func icon_rect(v, m: Dictionary, px: int) -> Rect2:
	atlas()
	var sz: Vector2 = (_src[sprite_of(m)][0] as Rect2).size * float(maxi(1, px))
	var p: Vector2 = v.tile_pos_to_screen(float(m.x) + 0.5, float(m.y) + 0.5)
	return Rect2((p - sz * 0.5).round(), sz)

## Draw every remembered settlement (map and minimap: `v` has tile_pos_to_screen, ppt). labels: names under
## the icons in the HUD font at label_k. Faded: not seen since load (static facts only).
static func draw(o, v, sim, px: int = 1, labels: bool = false, label_k: int = 0) -> void:
	var cm = of(sim)
	if cm == null:
		return
	cm.update(sim)
	if cm.marks.is_empty():
		return
	var tex := atlas()
	var s := float(maxi(1, px))
	var view := Rect2(-64, -64, 1e9, 1e9)
	if o is Control:
		view = Rect2(Vector2.ZERO, (o as Control).size).grow(40.0 * s)
	var font: Font = null
	var fs := 0
	var lk := maxi(maxi(1, px), label_k)
	if labels:
		font = GameTheme.get_theme(lk).get_font(&"font", &"HudLabel")
		fs = PixelFont.size_for(lk)
	for m in cm.list():
		var r := icon_rect(v, m, px)
		if not view.intersects(r):
			continue
		var held: int = cm.holders.get(int(m.sid), -1)
		var col := Color.hex(int(m.color) << 8 | 0xff) if held < 0 else MeView.color(sim, held)   # war-l6
		var a := 1.0
		if not m.known:
			col = col.lerp(PAPER, 0.45)
			a = 0.7
		elif not m.live:
			col = col.lerp(PAPER, 0.15)
		var src: Array = _src[sprite_of(m)]
		o.draw_texture_rect_region(tex, r, src[0], Color(col, a))
		o.draw_texture_rect_region(tex, r, src[1], Color(1, 1, 1, a))
		if (m.capital or held >= 0) and not m.ruins:
			var fsrc: Array = _src["flag"]
			var fr := Rect2((Vector2(r.get_center().x - s, r.position.y - (fsrc[0] as Rect2).size.y * s + s)).round(), (fsrc[0] as Rect2).size * s)
			o.draw_texture_rect_region(tex, fr, fsrc[0], Color(col, a))
			o.draw_texture_rect_region(tex, fr, fsrc[1], Color(1, 1, 1, a))
		if font != null:
			var w := font.get_string_size(m.name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			var bp := Vector2(roundf(r.get_center().x - w * 0.5), roundf(r.end.y + 2.0 * lk + 7.0 * lk))
			o.draw_string(font, bp, m.name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(LABEL_COL, a))

## The mark under screen point sp (icon rect grown HIT_GROW px, or inside the site's circle when zoomed in),
## nearest centre first; {} if none.
static func mark_at(v, sim, sp: Vector2, px: int = 1) -> Dictionary:
	var cm = of(sim)
	if cm == null:
		return {}
	cm.update(sim)
	var best: Dictionary = {}
	var bd := INF
	var ppt: float = v.ppt
	for m in cm.list():
		var r := icon_rect(v, m, px)
		var c := r.get_center()
		var d := c.distance_to(sp)
		var hit := r.grow(HIT_GROW).has_point(sp) or d <= float(m.r) * ppt
		if hit and d < bd:
			bd = d
			best = m
	return best
