extends SceneTree
## v0.2.3 transport art contact sheets (lane v023-art-tr): the ports (game/art/recipes/transport.gd, laid out by
## game/art/transport_building_art.gd) on a tile ground with their water side, a family flag on each pole and a
## vessel at each berth, and every vessel (game/art/vessel_art.gd) at all 8 facings. Day and night: night is the
## grade shader's formula (game/art/grade.gdshader: darker, bluer, the port lamps' light pools cutting through) with
## the .glow sprites over it at full strength, as game/night_overlay.gd draws them at midnight.
##   <godot> --headless --path . -s tools/transport_art_sheet.gd -- --out=shots/transport_art
## Files (each _day and _night):
##   ports_1x            docks N S W E (top row), harbours N S W E (bottom row), the airport with its runway (right)
##   dock_3x, harbour_3x the four water sides of each, 2 x 2, at 3x
##   airport_3x          the airport, its runway, a parked cargo plane and a passenger plane rolling out
##   vessels_1x / _3x    rows: barge, ship, cargo plane, passenger plane, each in two family colours; columns: the
##                       8 facings E SE S SW W NW N NE
## Two families everywhere: port flags crest 3 / 8 (OwnMarks.family_flag), vessels player colours 1 / 2.
## Prints "TRANSPORT ART shot: name WxH digest", "TRANSPORT ART bake ms: ...", "TRANSPORT ART atlas WxH" (the
## whole game art set, every recipe) and "summary: transport art shots=N errors=E".

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const Art = preload("res://game/art/art.gd")
const TR = preload("res://game/art/recipes/transport.gd")
const TBA = preload("res://game/art/transport_building_art.gd")
const VA = preload("res://game/art/vessel_art.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Player = preload("res://sim/player.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")

const SEED := 20261205   # game/art/art.gd ART_SEED
const TS := 32
const MX := 2            # cell margin (tiles) left / right of a footprint
const MT := 3            # above
const MB := 2            # below
const DARK := 0.9        # night darkness (night_overlay at midnight is ~0.9)
const NIGHT_COL := Color(0.29, 0.35, 0.60)
const LIGHT_COL := Color(1.0, 0.71, 0.35)
const FAMS := [3, 8]
const PIDS := [1, 2]

var _out := "shots/transport_art"
var _set
var _shots := 0
var _errors := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(_out)
	var t0 := Time.get_ticks_usec()
	_set = ArtSet.new()
	TR.build(_set, SEED)
	var t1 := Time.get_ticks_usec()
	for k: int in VA.kinds():
		VA.facings(k)
	var t2 := Time.get_ticks_usec()
	print("TRANSPORT ART bake ms: ports %.1f (%d images), vessels %.1f" % [(t1 - t0) / 1000.0, _set.images.size(), (t2 - t1) / 1000.0])
	for k: String in TBA.keys():
		for n: String in [k, k + ".shadow", k + ".glow"]:
			if not _set.images.has(n):
				_err(n + " missing")
	if _errors == 0:
		_ports()
		_vessels()
	var art = Art.get_set()
	if art != null and art.atlas_image != null:
		print("TRANSPORT ART atlas %dx%d (%d sprites)" % [art.atlas_image.get_width(), art.atlas_image.get_height(), art.images.size()])
	else:
		_err("no game atlas")
	print("summary: transport art shots=%d errors=%d" % [_shots, _errors])
	quit(0 if _errors == 0 else 1)

func _err(msg: String) -> void:
	_errors += 1
	print("TRANSPORT ART ERROR: " + msg)

func _save(im: Image, name: String) -> void:
	var p := _out.path_join(name + ".png")
	if im.save_png(p) != OK:
		_err("save failed: " + p)
		return
	_shots += 1
	print("TRANSPORT ART shot: %s %dx%d %s" % [name, im.get_width(), im.get_height(), Px.digest(im)])

# --- ground ----------------------------------------------------------------------------------------------

## A cols x rows tile ground: water where wet(c, r), grass elsewhere, sand on land tiles touching water.
func _ground(cols: int, rows: int, wet: Callable) -> Image:
	var im := Image.create(cols * TS, rows * TS, false, Image.FORMAT_RGBA8)
	for r in rows:
		for c in cols:
			var w: bool = wet.call(c, r)
			var shore := false
			if not w:
				for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var q := Vector2i(c, r) + d
					if q.x >= 0 and q.y >= 0 and q.x < cols and q.y < rows and wet.call(q.x, q.y):
						shore = true
			var ramp: Array = P.WATER if w else (P.SAND if shore else P.GRASS)
			var base: Color = ramp[2]
			im.fill_rect(Rect2i(c * TS, r * TS, TS, TS), base)
			for i in 14:
				var h := Px.hash3(c * 31 + i, r * 17 + i * 3, 77)
				var x := c * TS + h % TS
				var y := r * TS + (h / TS) % TS
				var col: Color = ramp[3] if i % 2 == 0 else ramp[1]
				if w:
					im.fill_rect(Rect2i(x, y, 3, 1), (ramp[3] as Color).lerp(base, 0.3))
				else:
					im.set_pixel(x, y, col)
	return im

func _blit(dst: Image, src: Image, at: Vector2i) -> void:
	var s := src
	if s.get_format() != dst.get_format() or s.has_mipmaps():   # blend_rect needs one format (a texture's image may differ)
		s = src.duplicate() as Image
		s.clear_mipmaps()
		s.convert(dst.get_format())
	dst.blend_rect(s, Rect2i(Vector2i.ZERO, s.get_size()), at)

## The ArtSet sprite `name` with its origin at `at` (no-op when missing).
func _sprite(dst: Image, name: String, at: Vector2i) -> void:
	if not _set.images.has(name):
		_err(name + " missing")
		return
	_blit(dst, _set.images[name], at - _set.origins[name])

func _tinted(im: Image, t: Color) -> Image:
	var o: Image = im.duplicate()
	for y in o.get_height():
		for x in o.get_width():
			var c := o.get_pixel(x, y)
			if c.a > 0.0:
				o.set_pixel(x, y, Color(c.r * t.r, c.g * t.g, c.b * t.b, c.a))
	return o

## A vessel (shadow, body, family colour) at map px `at`, facing fi, in player pid's colour.
func _vessel(dst: Image, kind: int, fi: int, at: Vector2i, pid: int) -> void:
	var lk: Dictionary = VA.facings(kind)[fi]
	_blit(dst, lk.shadow, at - Vector2i(lk.sh_org))
	_blit(dst, lk.img, at - Vector2i(lk.org))
	_blit(dst, _tinted(lk.flag, Player.COLORS[pid]), at - Vector2i(lk.org))

# --- night -----------------------------------------------------------------------------------------------

## The grade shader's night (darkness DARK) over `day`, lights [[Vector2 px, radius px, strength]], then `glow`.
func _night(day: Image, lights: Array, glow: Image) -> Image:
	var w := day.get_width()
	var h := day.get_height()
	var lit := PackedFloat32Array()
	lit.resize(w * h)
	for l: Array in lights:
		var p: Vector2 = l[0]
		var rad: float = l[1]
		for y in range(maxi(0, int(p.y - rad)), mini(h, int(p.y + rad) + 1)):
			for x in range(maxi(0, int(p.x - rad)), mini(w, int(p.x + rad) + 1)):
				var a := clampf(1.0 - Vector2(x, y).distance_to(p) / rad, 0.0, 1.0)
				lit[y * w + x] += a * a * float(l[2])
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var c := day.get_pixel(x, y)
			var li := minf(lit[y * w + x], 1.0)
			var gl := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
			var nc := Color(gl, gl, gl).lerp(c, 0.5) * NIGHT_COL * 1.25
			var g := c.lerp(nc, DARK * (1.0 - 0.92 * li))
			g += LIGHT_COL * (li * li * (0.06 + 0.42 * DARK))
			out.set_pixel(x, y, Color(minf(g.r, 1.0), minf(g.g, 1.0), minf(g.b, 1.0), 1.0))
	if glow != null:
		_blit(out, glow, Vector2i.ZERO)
	return out

# --- ports -----------------------------------------------------------------------------------------------

## One port in its cell: {"day", "night"}. Family n flies on the pole; vessels of player pid at the berth.
func _port_cell(kind: String, sd: int, fam: int, pid: int) -> Dictionary:
	var sz: Vector2i = TBA.SIZE[kind]
	var cols := sz.x + 2 * MX
	var rows := sz.y + MT + MB
	var fp := Rect2i(MX, MT, sz.x, sz.y)
	var wet := func(c: int, r: int) -> bool:
		if kind == "airport":
			return false
		match sd:
			0: return r < fp.position.y
			1: return r >= fp.end.y
			2: return c < fp.position.x
		return c >= fp.end.x
	var day := _ground(cols, rows, wet)
	var glow := Image.create(day.get_width(), day.get_height(), false, Image.FORMAT_RGBA8)
	var key := TBA.key_for(kind, sd)
	var foot := Vector2i(fp.position.x * TS + sz.x * TS / 2, fp.end.y * TS - 1)
	var lights: Array = []
	# ground: the port's shadow image (its ground), the runway pieces
	_sprite(day, key + ".shadow", foot)
	if kind == "airport":
		for rp: Array in TBA.runway_parts():
			var at := foot + Vector2i(TBA.runway_pos(int(rp[1])))
			_sprite(day, rp[0], at)
			_sprite(glow, rp[0] + ".glow", at)
	# vessels at the berth (behind the port when the water is north of it)
	var ves: Array = []
	if kind == "airport":
		ves.append([DT.V_CARGO_PLANE, 6, foot + Vector2i(0, -TS / 2)])
		ves.append([DT.V_PASSENGER_PLANE, 2, foot + Vector2i(0, -6 * TS)])
	else:
		var st := TBA._side_tiles(fp.position.x, fp.position.y, sz, sd)
		var b: Vector2i = st[st.size() / 2]
		var fi := (0 if fam == FAMS[0] else 4) if sd < 2 else (2 if fam == FAMS[0] else 6)
		ves.append([DT.V_BARGE if kind == "dock" else DT.V_SHIP, fi, b * TS + Vector2i(TS / 2, TS / 2)])
	for v: Array in ves:
		if (v[2] as Vector2i).y < foot.y - sz.y * TS:
			_vessel(day, v[0], v[1], v[2], pid)
	_sprite(day, key, foot)
	for v: Array in ves:
		if (v[2] as Vector2i).y >= foot.y - sz.y * TS:
			_vessel(day, v[0], v[1], v[2], pid)
	# the family flag on the art's own pole (image top-left = pole top - FLAG_HOIST)
	var flag: Image = OwnMarks.family_flag(fam).get_image()
	_blit(day, flag, foot + TBA.flag_pole(key) - OwnMarks.FLAG_HOIST)
	# night: lamp pools, the port's glow, the tower beacon (on)
	for l: Array in TBA.lamps(key):
		lights.append([Vector2(foot) + (l[0] as Vector2), float(l[1]) * TS, float(l[2])])
	_sprite(glow, key + ".glow", foot)
	if _set.images.has(key + ".beacon"):
		_sprite(glow, key + ".beacon", foot)
	return {"day": day, "night": _night(day, lights, glow)}

func _sheet(cells: Array, cols: int, cw: int, ch: int, mode: String) -> Image:
	var rows := ceili(cells.size() / float(cols))
	var im := Image.create(cols * cw, rows * ch, false, Image.FORMAT_RGBA8)
	im.fill(P.INK)
	for i in cells.size():
		_blit(im, cells[i][mode], Vector2i((i % cols) * cw, (i / cols) * ch))
	return im

func _ports() -> void:
	var dock: Array = []
	var harb: Array = []
	for sd in 4:
		var f: int = FAMS[sd % 2]
		dock.append(_port_cell("dock", sd, f, PIDS[sd % 2]))
		harb.append(_port_cell("harbour", sd, FAMS[(sd + 1) % 2], PIDS[(sd + 1) % 2]))
	var air := _port_cell("airport", 1, FAMS[0], PIDS[0])
	# grass for the slot right of the docks (dock cells are narrower than harbour cells), so the sheet has no hole
	var d0: Image = dock[0]["day"]
	var h0: Image = harb[0]["day"]
	var gap_day := _ground(4 * (h0.get_width() - d0.get_width()) / TS, d0.get_height() / TS, func(_c: int, _r: int) -> bool: return false)
	var gap := {"day": gap_day, "night": _night(gap_day, [], Image.create(gap_day.get_width(), gap_day.get_height(), false, Image.FORMAT_RGBA8))}
	for mode: String in ["day", "night"]:
		var dw: int = (dock[0][mode] as Image).get_width()
		var hw: int = (harb[0][mode] as Image).get_width()
		var dh: int = (dock[0][mode] as Image).get_height()
		var hh: int = (harb[0][mode] as Image).get_height()
		var aim: Image = air[mode]
		var ov := Image.create(4 * hw + aim.get_width(), maxi(dh + hh, aim.get_height()), false, Image.FORMAT_RGBA8)
		ov.fill(P.INK)
		for i in 4:
			_blit(ov, dock[i][mode], Vector2i(i * dw, 0))
			_blit(ov, harb[i][mode], Vector2i(i * hw, dh))
		_blit(ov, gap[mode], Vector2i(4 * dw, 0))
		_blit(ov, aim, Vector2i(4 * hw, 0))
		_save(ov, "ports_1x_" + mode)
		_save(Px.scaled(_sheet(dock, 2, dw, dh, mode), 3), "dock_3x_" + mode)
		_save(Px.scaled(_sheet(harb, 2, hw, hh, mode), 3), "harbour_3x_" + mode)
		_save(Px.scaled(aim, 3), "airport_3x_" + mode)

# --- vessels ---------------------------------------------------------------------------------------------

func _vessels() -> void:
	var cw := 0
	var ch := 0
	for k: int in VA.kinds():
		for lk: Dictionary in VA.facings(k):
			cw = maxi(cw, (lk.img as Image).get_width())
			ch = maxi(ch, (lk.img as Image).get_height())
	cw += 16
	ch += 14
	var rows: Array = []
	for k: int in VA.kinds():
		for pid: int in PIDS:
			rows.append([k, pid])
	var cols := ceili(cw * 8 / float(TS))
	var rws := ceili(ch * rows.size() / float(TS))
	# boats on water (top half), planes on grass
	var boat_rows := 4
	var wet := func(_c: int, r: int) -> bool: return r * TS < boat_rows * ch
	var day := _ground(cols, rws, wet)
	for ri in rows.size():
		var k: int = rows[ri][0]
		for fi in 8:
			var at := Vector2i(fi * cw + cw / 2, ri * ch + ch - 10)
			_vessel(day, k, fi, at, rows[ri][1])
	var night := _night(day, [], null)
	_save(day, "vessels_1x_day")
	_save(Px.scaled(day, 3), "vessels_3x_day")
	_save(night, "vessels_1x_night")
	_save(Px.scaled(night, 3), "vessels_3x_night")
