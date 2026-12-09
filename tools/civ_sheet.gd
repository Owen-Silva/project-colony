extends SceneTree
## Civilization art preview (lane civs): contact sheets of game/art/civ_art.gd, headless.
##   <console> --headless --path . -s tools/civ_sheet.gd -- --out=DIR [--dump=0,1] [--scale=2]
## Default (no --dump): two hand-composed sample sheets, composed at 32 px/tile then scaled --scale x:
##   style_sample.png       rows timber, stone, hive, crystal; columns stone-age camp (tech 0),
##                          iron-age village (tech 2, palisade, fields), kingdom town (tech 3, stone wall,
##                          corner towers, paved roads, plaza, fields outside).
##   style_sample_more.png  rows brick, adobe, spore; columns tech 0..4: hut, hall, temple + a wall run.
## Ground tiles first, then every sprite y-sorted by its origin and alpha-blended (baked shadows show).
## Prints build ms per style, building-footprint overlaps / missing streets, and sprites clipped by
## their cell (layout problems), and any sprite name the art does not have yet (skipped).
## --dump=STYLES writes every sprite of those styles (one sheet per style) instead of the sample sheets.
## --ruins[=STYLES] (lane civs2, reworked lane ruins) writes ruins_<id>.png per style (default all). The
## derelict sprites live in their own per-(style, tech) atlas (CA.build_derelict), so the sheet renders from
## two atlases: live sprites from build_style, derelict ones carry their own image. Per style it prints the
## live build ms, then per tech "DERELICT <id> tech <t>: ms, atlas WxH, MB (mipmapped RGBA8 bytes), sprites";
## at the end "DERELICT SUMMARY: n sets, ms min/max, MB min/max". Rows:
##   one per (role, tech): intact | a | r0..r(RUIN_SHAPES-1) | rb0..rb(RUIN_BURNT-1) side by side, one slot
##     (footprint + 1) tiles wide each, on a common baseline;
##   from the first built tech's set: one per wall kind (h h hr hr h | rubble | v over v, vr over v | post,
##     postr | prop/rubble), then debris + weeds (prop/debris/* then prop/weeds/* on a road strip);
##   ground wear, one per road | road2 | plaza: live tile | w0.. | o0.., each tiled 3x3 on grass (gaps in the
##     worn tiles show the grass).
## --roles=a,b (role names, "walls" for the wall + debris rows, "ground" for the wear rows) and --techs=0,2
## narrow it (zoomed detail views with --scale=2).

const CA = preload("res://game/art/civ_art.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const Px = preload("res://game/art/px.gd")
const P = preload("res://game/art/palette.gd")
const PF = preload("res://ui/theme/pixel_font.gd")

const T := 32                    # px per tile
const LABEL_H := 11              # dark label strip above each cell
const GAP := 2                   # dark gutter between cells
const STRIP := Color("#1d1728")  # P.INK
const TEXT := Color("#fbf1d8")   # P.UI_TEXT_LIGHT

var _style := {}                 # current style: {"img": Image (no mipmaps), "sprites": {...}}
var _missing := {}               # sprite names the art does not have (reported once)
var _grass_cache := {}           # Vector2i size -> Image

func _init() -> void:
	var out := "res://_shots/civs"
	var dump: PackedStringArray = []
	var ruins := ""
	var roles: PackedStringArray = []
	var techs: PackedStringArray = []
	var k := 2
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--dump="): dump = a.substr(7).split(",", false)
		elif a.begins_with("--scale="): k = int(a.substr(8))
		elif a == "--ruins": ruins = "all"
		elif a.begins_with("--ruins="): ruins = a.substr(8)
		elif a.begins_with("--roles="): roles = a.substr(8).split(",", false)
		elif a.begins_with("--techs="): techs = a.substr(8).split(",", false)
	if out.begins_with("res://") or out.begins_with("user://"):
		out = ProjectSettings.globalize_path(out)
	DirAccess.make_dir_recursive_absolute(out)
	if ruins != "":
		var sts: Array = range(CD.STYLES.size()) if ruins == "all" else Array(ruins.split(",", false)).map(func(v): return int(v))
		for st: int in sts:
			_ruin_sheet(st, out, k, roles, techs)
		_derelict_summary()
		quit(0)
		return
	if not dump.is_empty():
		for s in dump:
			_dump(int(s), out, k)
		quit(0)
		return
	_samples(out, k)
	quit(0)

## Every sprite of one style on a grass sheet, in name order, 10 per row.
func _dump(style: int, out: String, k: int) -> void:
	var d := CA.build_style(style)
	var img: Image = d["image"]
	print("style %d %s: %.1f ms, atlas %dx%d, %d sprites" % [style, CD.STYLES[style]["id"], d["ms"], img.get_width(), img.get_height(), d["sprites"].size()])
	var names: Array = d["sprites"].keys()
	names.sort()
	var frames: Array = []
	for n: String in names:
		var r: Rect2i = d["sprites"][n]["rect"]
		frames.append(img.get_region(r))
	var sheet := Px.sheet(frames, 10, 6, Color("#6fae4c"))
	var path := out.path_join("dump_%s.png" % CD.STYLES[style]["id"])
	Px.scaled(sheet, k).save_png(path)
	print("wrote ", path)

# --- Sample sheets ------------------------------------------------------------------------------

func _samples(out: String, k: int) -> void:
	# Sheet 1: rows = styles, columns = camp / village / town. Cells are 10.5 tiles tall: the town's
	# corner towers rise ~3 tiles above the top wall and the ring needs 6 interior rows.
	var rows1 := [0, 1, 4, 5]
	var grid1: Array = []
	for st: int in rows1:
		_use(st)
		var id: String = CD.STYLES[st]["id"]
		grid1.append([
			_render(_camp(), "%s - %s" % [id, CD.TECH_NAMES[0]]),
			_render(_village(), "%s - %s" % [id, CD.TECH_NAMES[2]]),
			_render(_town(), "%s - %s" % [id, CD.TECH_NAMES[3]]),
		])
	_save(_assemble(grid1), out.path_join("style_sample.png"), k)
	# Sheet 2: rows = styles, columns = tech 0..4.
	var rows2 := [2, 3, 6]
	var grid2: Array = []
	for st: int in rows2:
		_use(st)
		var row: Array = []
		for t in CD.TECH_MAX + 1:
			row.append(_render(_tier(t), "%s - %s" % [CD.STYLES[st]["id"], CD.TECH_NAMES[t]]))
		grid2.append(row)
	_save(_assemble(grid2), out.path_join("style_sample_more.png"), k)
	if not _missing.is_empty():
		print("missing sprites (skipped): ", ", ".join(PackedStringArray(_missing.keys())))

## Makes style `st` current (atlas copy without mipmaps); returns build_style's dict (mipmapped image).
func _use(st: int) -> Dictionary:
	var d := CA.build_style(st)
	var img: Image = (d["image"] as Image).duplicate()
	img.clear_mipmaps()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	_style = {"img": img, "sprites": d["sprites"], "id": CD.STYLES[st]["id"]}
	print("style %d %s: build %.1f ms, %d sprites" % [st, CD.STYLES[st]["id"], d["ms"], d["sprites"].size()])
	return d

func _save(sheet: Image, path: String, k: int) -> void:
	var im := Px.scaled(sheet, k) if k > 1 else sheet
	im.save_png(path)
	print("wrote %s (%dx%d)" % [path, im.get_width(), im.get_height()])

## Grid of labelled cells (rows of equal-height cells; widths may differ per column) on a dark sheet.
func _assemble(grid: Array) -> Image:
	var col_w: Array = []
	var row_h: Array = []
	for row: Array in grid:
		var h := 0
		for c in row.size():
			var im: Image = row[c]
			if col_w.size() <= c: col_w.append(0)
			col_w[c] = maxi(col_w[c], im.get_width())
			h = maxi(h, im.get_height())
		row_h.append(h)
	var w := GAP
	for cw: int in col_w: w += cw + GAP
	var h2 := GAP
	for rh: int in row_h: h2 += rh + GAP
	var sheet := Image.create_empty(w, h2, false, Image.FORMAT_RGBA8)
	sheet.fill(STRIP)
	var y := GAP
	for r in grid.size():
		var x := GAP
		for c in grid[r].size():
			var im: Image = grid[r][c]
			sheet.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(x, y))
			x += col_w[c] + GAP
		y += row_h[r] + GAP
	return sheet

# --- Cell model ---------------------------------------------------------------------------------
## A cell: {"w": tiles, "hpx": content px height, "ox"/"oy": px offset of tile (0, 0), "ground": [[name,
## tx, ty]], "draw": [{"name", "at": origin px (cell tile space), "half": "" | "w" | "e", "seq"}],
## "foot": [[name, Rect2i]] building footprints, "wall": {Vector2i: true} ring tiles}.

func _cell(w: int, hpx: int, ox: int = 0, oy: int = 0) -> Dictionary:
	return {"w": w, "hpx": hpx, "ox": ox, "oy": oy, "ground": [], "draw": [], "foot": [], "wall": {}}

func _g(c: Dictionary, name: String, tx: int, ty: int, w: int = 1, h: int = 1) -> void:
	for y in range(ty, ty + h):
		for x in range(tx, tx + w):
			c["ground"].append([name, x, y])

## One 4x3 field (CD.FIELD_SIZE); crop stage per row, hashed so neighbouring fields differ.
func _field(c: Dictionary, tx: int, ty: int, seed: int) -> void:
	var fs: Vector2i = CD.FIELD_SIZE
	var stage := Px.hash3(tx, ty, seed) % 3
	for y in fs.y:
		_g(c, "ground/field/%d" % stage, tx, ty + y, fs.x, 1)

func _put(c: Dictionary, name: String, at: Vector2i, half: String = "") -> void:
	c["draw"].append({"name": name, "at": at, "half": half, "seq": c["draw"].size()})

## Building of `role` at tech `t` whose footprint's top-left tile is (tx, ty); origin = bottom-centre.
func _b(c: Dictionary, role: String, t: int, tx: int, ty: int) -> void:
	var sz: Vector2i = CD.ROLE_SIZE[role]
	var fp := Rect2i(tx, ty, sz.x, sz.y)
	var name := "%s/%d" % [role, t]
	for f: Array in c["foot"]:
		var o: Rect2i = f[1]
		if o.intersects(fp):
			print("  LAYOUT %s: %s footprint %s overlaps %s %s" % [_style["id"], name, fp, f[0], o])
		elif o.grow(1).intersects(fp) and not _corner_only(o, fp):
			print("  LAYOUT %s: no street between %s %s and %s %s" % [_style["id"], name, fp, f[0], o])
	for y in range(ty, ty + sz.y):
		for x in range(tx, tx + sz.x):
			if c["wall"].has(Vector2i(x, y)):
				print("  LAYOUT %s: %s footprint %s sits on the wall ring" % [_style["id"], name, fp])
	if fp.position.x < 0 or fp.position.y < 0 or fp.end.x > c["w"]:
		print("  LAYOUT %s: %s footprint %s leaves the cell" % [_style["id"], name, fp])
	c["foot"].append([name, fp])
	_put(c, name, Vector2i(tx * T + sz.x * T / 2, (ty + sz.y) * T))

## Footprints that only touch diagonally (a street still runs between them).
func _corner_only(a: Rect2i, b: Rect2i) -> bool:
	var gx := b.position.x >= a.end.x or a.position.x >= b.end.x
	var gy := b.position.y >= a.end.y or a.position.y >= b.end.y
	return gx and gy

## 1x1 prop on tile (tx, ty).
func _p(c: Dictionary, prop: String, tx: int, ty: int) -> void:
	_put(c, "prop/" + prop, Vector2i(tx * T + T / 2, (ty + 1) * T))

## Person (variant v, frame f) standing at tile-space px (x, y) (feet).
func _man(c: Dictionary, v: int, f: int, x: int, y: int) -> void:
	_put(c, "person/%d/%d" % [v, f], Vector2i(x, y))

## One wall piece on tile (tx, ty); half "w" / "e" draws only that half of an h tile.
func _w(c: Dictionary, kind: int, part: String, tx: int, ty: int, half: String = "") -> void:
	c["wall"][Vector2i(tx, ty)] = true
	_put(c, "wall/%d/%s" % [kind, part], Vector2i(tx * T + T / 2, (ty + 1) * T), half)

## Wall ring on the tile rectangle (x0, y0)-(x1, y1) inclusive: h along the top and bottom rows, v down
## the side columns, a post (plus the half h toward the run) at each corner and at both gate ends; a
## 2-tile gate at gx, gx + 1 in the bottom row. tower_t >= 0: a tower centred on each corner tile.
func _ring(c: Dictionary, kind: int, x0: int, y0: int, x1: int, y1: int, gx: int, tower_t: int) -> void:
	for x in range(x0 + 1, x1):
		_w(c, kind, "h", x, y0)
		if x == gx or x == gx + 1:
			c["wall"][Vector2i(x, y1)] = true
			continue
		if x == gx - 1:
			_w(c, kind, "h", x, y1, "w")
			_w(c, kind, "post", x, y1)
		elif x == gx + 2:
			_w(c, kind, "h", x, y1, "e")
			_w(c, kind, "post", x, y1)
		else:
			_w(c, kind, "h", x, y1)
	for y in range(y0 + 1, y1):
		_w(c, kind, "v", x0, y)
		_w(c, kind, "v", x1, y)
	for corner: Vector2i in [Vector2i(x0, y0), Vector2i(x1, y0), Vector2i(x0, y1), Vector2i(x1, y1)]:
		_w(c, kind, "h", corner.x, corner.y, "e" if corner.x == x0 else "w")
		_w(c, kind, "post", corner.x, corner.y)
		if tower_t >= 0:  # 2x2 footprint centred on the corner tile; sorts after the post
			_put(c, "tower/%d" % tower_t, Vector2i(corner.x * T + T / 2, corner.y * T + T / 2 + T))

# --- Layouts ------------------------------------------------------------------------------------
const ROWS1_PX := 336            # sheet 1 cell content height (10.5 tiles)

## (a) Stone-age camp, tech 0: hall, four huts round a fire, a totem; no wall, no roads.
func _camp() -> Dictionary:
	var c := _cell(7, ROWS1_PX)
	_b(c, "hall", 0, 1, 1)
	_p(c, "totem", 6, 2)
	_b(c, "hut", 0, 0, 5)
	_b(c, "hut", 0, 5, 5)
	_b(c, "hut", 0, 1, 8)
	_b(c, "hut", 0, 4, 8)
	_p(c, "fire", 3, 6)
	_p(c, "hay", 6, 7)
	_man(c, 0, 0, 3 * T - 2, 7 * T - 4)
	_man(c, 1, 1, 4 * T + 6, 7 * T + 2)
	return c

## (b) Iron-age village, tech 2: palisade ring (kind 2), dirt roads, fields + granary outside.
func _village() -> Dictionary:
	var t := 2
	var c := _cell(13, ROWS1_PX)
	_ring(c, 2, 0, 1, 8, 8, 3, -1)
	_g(c, "ground/road", 4, 2, 1, 4)        # main street from the gate north
	_g(c, "ground/road", 1, 5, 7, 1)        # cross street
	_g(c, "ground/road", 3, 6, 2, 5)        # gate approach, through the gate and out
	_g(c, "ground/road", 9, 3, 4, 1)        # track between the fields
	_g(c, "ground/road", 5, 10, 8, 1)       # track to the granary
	_field(c, 9, 0, 1)
	_field(c, 9, 4, 2)
	_b(c, "temple", t, 1, 2)
	_b(c, "house", t, 5, 2)
	_b(c, "hut", t, 1, 6)
	_b(c, "work", t, 5, 6)
	_b(c, "store", t, 10, 8)
	_p(c, "well", 6, 4)
	_p(c, "crates", 7, 4)
	_p(c, "banner", 5, 9)
	_p(c, "hay", 12, 8)
	_p(c, "hay", 9, 8)
	_man(c, 0, 0, 4 * T + 16, 4 * T + 20)
	_man(c, 1, 1, 2 * T + 8, 5 * T + 24)
	_man(c, 2, 0, 6 * T + 4, 5 * T + 26)
	_man(c, 0, 1, 3 * T + 20, 10 * T + 4)
	_man(c, 1, 0, 11 * T, 3 * T + 26)
	return c

## (c) Kingdom town, tech 3: stone wall ring (kind 3) with corner towers, paved streets and a plaza,
## hall, temple, house, workshop inside; fields, granary and a dirt track outside.
func _town() -> Dictionary:
	var t := 3
	var c := _cell(17, ROWS1_PX)
	_ring(c, 3, 5, 2, 15, 9, 9, t)
	_g(c, "ground/road2", 10, 3, 1, 3)      # lane between hall and temple
	_g(c, "ground/road2", 6, 6, 9, 1)       # main street
	_g(c, "ground/road2", 14, 3, 1, 3)      # lane by the east wall
	_g(c, "ground/plaza", 9, 7, 2, 2)       # plaza inside the gate
	_g(c, "ground/road2", 9, 9, 2, 2)       # gate and the road out
	_g(c, "ground/road", 0, 3, 4, 1)        # dirt tracks to the fields
	_g(c, "ground/road", 0, 7, 5, 1)
	_g(c, "ground/road", 4, 3, 1, 4)
	_g(c, "ground/road", 4, 8, 1, 3)
	_g(c, "ground/road", 5, 10, 4, 1)
	_field(c, 0, 0, 3)
	_field(c, 0, 4, 4)
	_b(c, "hall", t, 6, 3)
	_b(c, "temple", t, 11, 3)
	_b(c, "house", t, 6, 7)
	_b(c, "work", t, 11, 7)
	_b(c, "store", t, 1, 8)
	_p(c, "well", 10, 7)
	_p(c, "totem", 14, 4)
	_p(c, "crates", 14, 7)
	_p(c, "banner", 14, 8)
	_p(c, "hay", 3, 9)
	_man(c, 0, 0, 9 * T + 12, 8 * T + 20)
	_man(c, 1, 1, 8 * T, 6 * T + 24)
	_man(c, 2, 0, 12 * T + 10, 6 * T + 22)
	_man(c, 0, 1, 10 * T + 14, 4 * T + 20)
	_man(c, 2, 1, 4 * T + 14, 5 * T + 10)
	_man(c, 1, 0, 2 * T, 7 * T + 22)
	return c

## Sheet 2 cell, one tech tier: hall + hut, temple, and a wall run (4 h tiles, posts at both ends,
## 2 v tiles down from the east end). Wall kind: 1 for tech 0-1, CD.wall_kind(2, t) for 2-3, and the
## great wall (kind 4) at tech 4 so every kind shows somewhere.
func _tier(t: int) -> Dictionary:
	var c := _cell(7, 12 * T + 12, 6, 8)
	_b(c, "hall", t, 0, 1)
	_b(c, "hut", t, 5, 2)
	_b(c, "temple", t, 0, 5)
	var kind := 1 if t <= 1 else (CD.wall_kind(3, t) if t == CD.TECH_MAX else CD.wall_kind(2, t))
	if kind > 0:
		_w(c, kind, "h", 0, 9, "e")
		_w(c, kind, "post", 0, 9)
		for x in range(1, 5):
			_w(c, kind, "h", x, 9)
		_w(c, kind, "h", 5, 9, "w")
		_w(c, kind, "post", 5, 9)
		_w(c, kind, "v", 5, 10)
		_w(c, kind, "v", 5, 11)
	return c

# --- Rendering ----------------------------------------------------------------------------------

func _render(c: Dictionary, label: String) -> Image:
	var w: int = c["w"] * T + 2 * int(c["ox"])
	var h: int = c["hpx"]
	var off := Vector2i(c["ox"], c["oy"])
	var im := (_grass(Vector2i(w, h)).duplicate() as Image)
	var atlas: Image = _style["img"]
	var sp: Dictionary = _style["sprites"]
	for g: Array in c["ground"]:
		var n: String = g[0]
		if not _has(n): continue
		var gsrc: Image = sp[n].get("img", atlas)   # derelict sprites carry their own atlas
		im.blend_rect(gsrc, sp[n]["rect"], off + Vector2i(g[1] * T, g[2] * T) - (sp[n]["origin"] as Vector2i))
	var items: Array = c["draw"].duplicate()
	items.sort_custom(func(a, b): return a["at"].y < b["at"].y or (a["at"].y == b["at"].y and a["seq"] < b["seq"]))
	for it: Dictionary in items:
		var n: String = it["name"]
		if not _has(n): continue
		var src: Image = sp[n].get("img", atlas)
		var r: Rect2i = sp[n]["rect"]
		var o: Vector2i = sp[n]["origin"]
		var dst: Vector2i = off + (it["at"] as Vector2i) - o
		if it["half"] != "":  # h tile halves by tile column: W = 0-15, E = 16-31
			var col0 := T / 2 - o.x  # tile-local x of the sprite's column 0
			var a := 0 if it["half"] == "w" else T / 2
			var lo := clampi(a - col0, 0, r.size.x)
			var hi := clampi(a + T / 2 - col0, 0, r.size.x)
			r = Rect2i(r.position + Vector2i(lo, 0), Vector2i(hi - lo, r.size.y))
			dst.x += lo
		if r.size.x <= 0: continue
		var over := maxi(maxi(-dst.x, -dst.y), maxi(dst.x + r.size.x - w, dst.y + r.size.y - h))
		if over > 2 and not n.begins_with("tower/") or over > 6:
			print("  CLIP %s: %s at %s cut by %d px (%s)" % [_style["id"], n, it["at"], over, label])
		im.blend_rect(src, r, dst)
	return _labelled(im, label)

func _has(n: String) -> bool:
	if _style["sprites"].has(n): return true
	_missing[n] = true
	return false

## Grass ground: GRASS[2] with a hashed 2x2 speckle of GRASS[1] / GRASS[3] (deterministic).
func _grass(size: Vector2i) -> Image:
	if _grass_cache.has(size): return _grass_cache[size]
	var im := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	im.fill(P.GRASS[2])
	for y in size.y:
		for x in size.x:
			var hv := Px.hash3(x >> 1, y >> 1, 77) % 100
			if hv < 4: im.set_pixel(x, y, P.GRASS[1])
			elif hv < 7: im.set_pixel(x, y, P.GRASS[3])
	_grass_cache[size] = im
	return im

## The cell under a dark strip with `label` in the pixel font.
func _labelled(cell: Image, label: String) -> Image:
	var im := Image.create_empty(cell.get_width(), cell.get_height() + LABEL_H, false, Image.FORMAT_RGBA8)
	im.fill(STRIP)
	im.blit_rect(cell, Rect2i(Vector2i.ZERO, cell.get_size()), Vector2i(0, LABEL_H))
	var x := 3
	for i in label.length():
		var g := PF.glyph(label[i])
		for gy in g.get_height():
			for gx in g.get_width():
				if g.get_pixel(gx, gy).a > 0.5 and x + gx < im.get_width():
					im.set_pixel(x + gx, 1 + gy, TEXT)
		x += g.get_width() + 1
	return im


# --- Ruins sheets (lane civs2; lane ruins: two atlases) ------------------------------------------------

var _dstats: Array = []          # [ms, MB] of every derelict set built (DERELICT SUMMARY)

## One style: the live atlas plus one derelict set per tech (CA.build_derelict), merged into one sprites
## dict for _render (derelict entries carry their own "img"). Rows: (role, tech) cells, wall kinds,
## debris + weeds, ground wear (see the header).
func _ruin_sheet(st: int, out: String, k: int, roles: PackedStringArray, techs: PackedStringArray) -> void:
	_missing.clear()
	var live := _use(st)
	var live_sp: Dictionary = _style["sprites"]
	var id: String = _style["id"]
	var ts: Array = []
	for t in CD.TECH_MAX + 1:
		if techs.is_empty() or techs.has(str(t)):
			ts.append(t)
	var sets := {}               # tech -> live sprites + that tech's derelict sprites (with "img")
	for t: int in ts:
		var d := CA.build_derelict(st, t, live)
		var dsrc: Image = d["image"]
		var mb := dsrc.get_data().size() / 1048576.0
		print("DERELICT %s tech %d: %.1f ms, atlas %dx%d, %.2f MB, %d sprites" % [id, t, d["ms"], dsrc.get_width(), dsrc.get_height(), mb, d["sprites"].size()])
		var area := {}
		var tot := 0
		for sn: String in d["sprites"]:
			var rs: Vector2i = (d["sprites"][sn]["rect"] as Rect2i).size
			var grp := sn.get_slice("/", 0) if sn.get_slice_count("/") < 3 or not CD.ROLE_SIZE.has(sn.get_slice("/", 0)) else sn.get_slice("/", 2).rstrip("0123456789")
			area[grp] = int(area.get(grp, 0)) + (rs.x + 4) * (rs.y + 4)
			tot += (rs.x + 4) * (rs.y + 4)
		print("  AREA %s tech %d: fill %.0f%% %s" % [id, t, 100.0 * tot / (dsrc.get_width() * dsrc.get_height()), str(area)])
		_dstats.append([float(d["ms"]), mb])
		var dimg: Image = dsrc.duplicate()
		dimg.clear_mipmaps()
		if dimg.get_format() != Image.FORMAT_RGBA8:
			dimg.convert(Image.FORMAT_RGBA8)
		var merged: Dictionary = live_sp.duplicate()
		for n: String in d["sprites"]:
			var e: Dictionary = (d["sprites"][n] as Dictionary).duplicate()
			e["img"] = dimg
			merged[n] = e
		sets[t] = merged
	var grid: Array = []
	# (role, tech) rows: intact | a | r0.. | rb0.., one slot (sz.x + 1) tiles wide each, common baseline.
	var shapes: Array = ["", "/a"]
	var rs: PackedStringArray = []
	var rbs: PackedStringArray = []
	for v in CA.RUIN_SHAPES:
		shapes.append("/r%d" % v)
		rs.append("r%d" % v)
	for v in CA.RUIN_BURNT:
		shapes.append("/rb%d" % v)
		rbs.append("rb%d" % v)
	var tail := "intact | a | %s | %s" % [" ".join(rs), " ".join(rbs)]
	for role: String in CD.ROLES:
		if not roles.is_empty() and not roles.has(role):
			continue
		var sz: Vector2i = CD.ROLE_SIZE[role]
		for t: int in ts:
			var sp: Dictionary = sets[t]
			_style["sprites"] = sp
			var top := 0       # px above the footprint's bottom the tallest sprite of the row reaches
			for v: String in shapes:
				var n := "%s/%d%s" % [role, t, v]
				if sp.has(n):
					top = maxi(top, (sp[n]["origin"] as Vector2i).y)
			var c := _cell(shapes.size() * (sz.x + 1), top + 12, 6, 0)
			for i in shapes.size():
				_put(c, "%s/%d%s" % [role, t, shapes[i]], Vector2i(i * (sz.x + 1) * T + sz.x * T / 2, top + 4))
			grid.append([_render(c, "%s %d: %s" % [role, t, tail])])
	if not ts.is_empty():
		_style["sprites"] = sets[ts[0]]   # walls, debris, weeds and ground wear: the first built tech's set
		if roles.is_empty() or roles.has("walls"):
			for kind in range(1, CD.WALL_KINDS + 1):
				var c := _cell(16, 4 * T + 8, 6, 40)
				_w(c, kind, "h", 0, 2)
				_w(c, kind, "h", 1, 2)
				_w(c, kind, "hr", 2, 2)
				_w(c, kind, "hr", 3, 2)
				_w(c, kind, "h", 4, 2)
				_w(c, kind, "rubble", 6, 2)
				_w(c, kind, "v", 8, 1)
				_w(c, kind, "v", 8, 2)
				_w(c, kind, "vr", 10, 1)
				_w(c, kind, "v", 10, 2)
				_w(c, kind, "post", 12, 2)
				_w(c, kind, "postr", 13, 2)
				_p(c, "rubble", 15, 2)
				grid.append([_render(c, "wall %d: h h hr hr h | rubble | v/v vr/v | post postr | prop rubble" % kind)])
			var np: int = CA.DEBRIS_N + CA.WEEDS_N
			var c2 := _cell(2 * np + 1, 3 * T + 4, 6, 0)
			_g(c2, "ground/road", 0, 2, 2 * np + 1, 1)
			for i in np:
				var pn := ("debris/%d" % i) if i < CA.DEBRIS_N else ("weeds/%d" % (i - CA.DEBRIS_N))
				_p(c2, pn, 1 + 2 * i, 2)
			grid.append([_render(c2, "debris 0-%d | weeds 0-%d on road (tech %d set)" % [CA.DEBRIS_N - 1, CA.WEEDS_N - 1, ts[0]])])
		if roles.is_empty() or roles.has("ground"):
			for g: String in ["road", "road2", "plaza"]:
				var names: Array = ["ground/" + g]
				var ws: PackedStringArray = []
				var ovs: PackedStringArray = []
				for v in CA.WEAR_N:
					names.append("ground/%s/w%d" % [g, v])
					ws.append("w%d" % v)
				for v in CA.WEAR_N:
					names.append("ground/%s/o%d" % [g, v])
					ovs.append("o%d" % v)
				var c3 := _cell(4 * names.size() - 1, 3 * T, 6, 0)
				for i in names.size():
					_g(c3, names[i], 4 * i, 0, 3, 3)
				grid.append([_render(c3, "ground %s: live | %s | %s" % [g, " ".join(ws), " ".join(ovs)])])
	_save(_assemble(grid), out.path_join("ruins_%s.png" % id), k)
	if not _missing.is_empty():
		print("missing sprites (skipped): ", ", ".join(PackedStringArray(_missing.keys())))

func _derelict_summary() -> void:
	if _dstats.is_empty():
		print("DERELICT SUMMARY: 0 sets")
		return
	var ms_lo := INF
	var ms_hi := 0.0
	var mb_lo := INF
	var mb_hi := 0.0
	for s: Array in _dstats:
		ms_lo = minf(ms_lo, s[0])
		ms_hi = maxf(ms_hi, s[0])
		mb_lo = minf(mb_lo, s[1])
		mb_hi = maxf(mb_hi, s[1])
	print("DERELICT SUMMARY: %d sets, ms min/max %.1f/%.1f, MB min/max %.2f/%.2f" % [_dstats.size(), ms_lo, ms_hi, mb_lo, mb_hi])
