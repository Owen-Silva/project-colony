extends SceneTree
## Lane navy-art (N7a) shots: the three warships (game/art/ship_art.gd, through the game/art/ship_skins.gd shim) at
## all 8 facings, on the water by a dock and a harbour (game/art/recipes/transport.gd ports, laid out by
## game/art/transport_building_art.gd) with the existing barge and cargo ship (game/art/vessel_art.gd) moored for
## scale. Day and night: night is the grade shader's formula (as tools/transport_art_sheet.gd draws it: darker,
## bluer, the lamps' light pools cutting through) with every .glow sprite over it at full strength (midnight).
##   <godot> --headless --path . -s tools/qa/ship_shots.gd -- --out=shots/ship_art
## Files (each _day and _night):
##   harbour_1280x720 / harbour_1920x1080   1x (one art pixel = one screen pixel): the quay (dock + harbour, a barge
##                                          and a cargo ship moored, the three warships moored beside them), then one
##                                          row per warship at the 8 facings E SE S SW W NW N NE, then a row of
##                                          barge / cargo ship facings (each row only when it fits)
##   harbour_2x_1280x720                    the quay at 2x (zoomed in)
##   ships_3x                               every warship at 8 facings in two team colours, plus barge and cargo
##                                          ship rows, at 3x
## Prints "SHIPART bake ...", "SHIPART size ...", "SHIPART shot: name WxH digest" and
## "summary: ship art shots=N errors=E".

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const TR = preload("res://game/art/recipes/transport.gd")
const TBA = preload("res://game/art/transport_building_art.gd")
const VA = preload("res://game/art/vessel_art.gd")
const SA = preload("res://game/art/ship_art.gd")
const SS = preload("res://game/art/ship_skins.gd")
const AA = preload("res://game/art/army_art.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")

const SEED := 20261205   # game/art/art.gd ART_SEED
const TS := 32
const DARK := 0.9        # night darkness (night_overlay at midnight is ~0.9)
const NIGHT_COL := Color(0.29, 0.35, 0.60)
const LIGHT_COL := Color(1.0, 0.71, 0.35)
const LAND := 6          # land rows (water from this row down); the ports' footprints end on it, water side south
const ROW_PIDS := [1, 2, 0]   # team colours of the warship rows (blue, red, gold)

var _out := "shots/ship_art"
var _set
var _shots := 0
var _errors := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(_out)
	# bake report: SS.prebake models + bakes every hull's 8 facings (day, flag, wake, night glow) and uploads them
	var rep: Dictionary = SS.prebake()
	var per: Dictionary = rep.per
	var parts: Array = []
	for k: String in SA.kinds():
		parts.append("%s %.1f (model+bake %.1f, upload %.1f)" % [k, float(per[k]), float(SA.build_ms.get(k, 0.0)), float(SA.tex_ms.get(k, 0.0))])
	print("SHIPART bake ms total=%.1f | %s" % [float(rep.ms), " | ".join(parts)])
	var kb: Array = []
	for k: String in SA.kinds():
		kb.append("%s %.1f KB" % [k, SA.tex_bytes(k) / 1024.0])
	print("SHIPART texture memory %d bytes (%.2f MB, RGBA8 body+flag+glow+wake x 8 facings) | %s" % [int(rep.bytes), int(rep.bytes) / 1048576.0, " | ".join(kb)])
	for k: String in SA.kinds():
		var h0: Rect2 = SA.hit_of(k, 0)
		var h2: Rect2 = SA.hit_of(k, 2)
		var im: Image = SA.look(k, 0).img
		print("SHIPART size %s: hit E %dx%d, S %dx%d, image E %dx%d, lights %d" % [k, h0.size.x, h0.size.y, h2.size.x, h2.size.y, im.get_width(), im.get_height(), SA.lights(k, 0).size()])
	for vk: int in [DT.V_BARGE, DT.V_SHIP]:
		var lk: Dictionary = VA.facings(vk)[0]
		var vh: Rect2 = lk.hit
		print("SHIPART size vessel %d: hit E %dx%d, image E %dx%d" % [vk, vh.size.x, vh.size.y, (lk.img as Image).get_width(), (lk.img as Image).get_height()])
	_set = ArtSet.new()
	TR.build(_set, SEED)
	for k: String in ["dock", "harbour"]:
		var key := TBA.key_for(k, 1)
		for n: String in [key, key + ".shadow", key + ".glow"]:
			if not _set.images.has(n):
				_err(n + " missing")
	if _errors == 0:
		for sz: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
			var sc := _scene(sz.x, sz.y, true)
			_save(sc.day, "harbour_%dx%d_day" % [sz.x, sz.y])
			_save(sc.night, "harbour_%dx%d_night" % [sz.x, sz.y])
		var zoom := _scene(640, 360, false)
		_save(Px.scaled(zoom.day, 2), "harbour_2x_1280x720_day")
		_save(Px.scaled(zoom.night, 2), "harbour_2x_1280x720_night")
		var sheet := _sheet()
		_save(Px.scaled(sheet.day, 3), "ships_3x_day")
		_save(Px.scaled(sheet.night, 3), "ships_3x_night")
	print("summary: ship art shots=%d errors=%d" % [_shots, _errors])
	quit(0 if _errors == 0 else 1)

func _err(msg: String) -> void:
	_errors += 1
	print("SHIPART ERROR: " + msg)

func _save(im: Image, name: String) -> void:
	var p := _out.path_join(name + ".png")
	if im.save_png(p) != OK:
		_err("save failed: " + p)
		return
	_shots += 1
	print("SHIPART shot: %s %dx%d %s" % [name, im.get_width(), im.get_height(), Px.digest(im)])

# --- drawing (the same helpers as tools/transport_art_sheet.gd) ---------------------------------------------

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
	if s.get_format() != dst.get_format() or s.has_mipmaps():
		s = src.duplicate() as Image
		s.clear_mipmaps()
		s.convert(dst.get_format())
	dst.blend_rect(s, Rect2i(Vector2i.ZERO, s.get_size()), at)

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

## An existing vessel (wake, body, team colour) at map px `at`.
func _vessel(dst: Image, kind: int, fi: int, at: Vector2i, pid: int) -> void:
	var lk: Dictionary = VA.facings(kind)[fi]
	_blit(dst, lk.shadow, at - Vector2i(lk.sh_org))
	_blit(dst, lk.img, at - Vector2i(lk.org))
	_blit(dst, _tinted(lk.flag, AA.team_tint(pid)), at - Vector2i(lk.org))

## A warship through the shim, as the game will draw it: wake at pos - sh_org, body at pos - org, the flag layer
## tinted army_art.team_tint(pid), the glow layer on the night overlay, night_lights as light pools.
func _warship(dst: Image, glow: Image, lights: Array, kind: String, fi: int, at: Vector2i, pid: int) -> void:
	var tx: Dictionary = SS.texture_for(kind, fi)
	var lk: Dictionary = SA.look(kind, fi)
	if Vector2i(tx.org) != Vector2i(lk.org) or (tx.body as Texture2D).get_width() != (lk.img as Image).get_width():
		_err("%s %d: texture_for disagrees with the baked look" % [kind, fi])
	_blit(dst, lk.shadow, at - Vector2i(tx.sh_org))
	_blit(dst, lk.img, at - Vector2i(tx.org))
	_blit(dst, _tinted(lk.flag, AA.team_tint(pid)), at - Vector2i(tx.org))
	if glow != null:
		_blit(glow, lk.glow, at - Vector2i(tx.org))
	for l: Array in SS.night_lights(kind, fi):
		lights.append([Vector2(at) + (l[0] as Vector2), float(l[1]) * TS, float(l[2])])

## Pixels above / below the anchor over the given looks (for row heights).
func _extent(looks: Array) -> Vector2i:
	var up := 0
	var dn := 0
	for lk: Dictionary in looks:
		var o := Vector2i(lk.org)
		up = maxi(up, o.y)
		dn = maxi(dn, (lk.img as Image).get_height() - o.y)
		var so := Vector2i(lk.sh_org)
		dn = maxi(dn, (lk.shadow as Image).get_height() - so.y)
	return Vector2i(up, dn)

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

# --- the harbour scene ---------------------------------------------------------------------------------------

## A w x h scene at 1x: land (LAND rows) with a dock and a harbour on the shore, a barge and a cargo ship moored at
## them and the three warships moored beside them; with `rows`, below: one row per warship at the 8 facings and a
## row of barge / cargo ship facings (each only when it fits). {"day", "night"}.
func _scene(w: int, h: int, rows_on: bool) -> Dictionary:
	var cols := ceili(w / float(TS))
	var rows := ceili(h / float(TS))
	var day := _ground(cols, rows, func(_c: int, r: int) -> bool: return r >= LAND)
	var glow := Image.create(day.get_width(), day.get_height(), false, Image.FORMAT_RGBA8)
	var lights: Array = []
	# the ports: dock at column 2, harbour at column 6, footprints ending on the shore row, water south (side 1)
	var ports := [["dock", Vector2i(2, LAND - 3), DT.V_BARGE, 3, 1], ["harbour", Vector2i(6, LAND - 4), DT.V_SHIP, 8, 2]]
	var quay_y := LAND * TS + TS / 2
	for pt: Array in ports:
		var kind: String = pt[0]
		var sz: Vector2i = TBA.SIZE[kind]
		var fpp: Vector2i = pt[1]
		var fp := Rect2i(fpp, sz)
		var key := TBA.key_for(kind, 1)
		var foot := Vector2i(fp.position.x * TS + sz.x * TS / 2, fp.end.y * TS - 1)
		_sprite(day, key + ".shadow", foot)
		_sprite(day, key, foot)
		_blit(day, OwnMarks.family_flag(int(pt[3])).get_image(), foot + TBA.flag_pole(key) - OwnMarks.FLAG_HOIST)
		for l: Array in TBA.lamps(key):
			lights.append([Vector2(foot) + (l[0] as Vector2), float(l[1]) * TS, float(l[2])])
		_sprite(glow, key + ".glow", foot)
		var st := TBA._side_tiles(fp.position.x, fp.position.y, sz, 1)
		var b: Vector2i = st[st.size() / 2]
		_vessel(day, int(pt[2]), 0, b * TS + Vector2i(TS / 2, TS / 2), int(pt[4]))
	# moored along the quay right of the harbour: destroyer, cargo ship, patrol boat, landing craft, barge
	var x := 10 * TS
	var gap := 24 if w >= 1000 else 8   # the 640-wide zoom scene packs them closer so all five fit
	var moor := [["destroyer", 1], [DT.V_SHIP, 2], ["patrol_boat", 2], ["landing_craft", 0], [DT.V_BARGE, 1]]
	var moor_dn := 0
	for mo: Array in moor:
		var lk: Dictionary = SA.look(mo[0], 0) if mo[0] is String else VA.facings(int(mo[0]))[0]
		var hit: Rect2 = lk.hit
		var at := Vector2i(x - int(hit.position.x) + 4, quay_y)
		if at.x + int(hit.end.x) > w - 8:
			break
		if mo[0] is String:
			_warship(day, glow, lights, mo[0], 0, at, int(mo[1]))
		else:
			_vessel(day, int(mo[0]), 0, at, int(mo[1]))
		moor_dn = maxi(moor_dn, _extent([lk]).y)
		x += int(hit.size.x) + gap
	# facing rows
	var y := quay_y + moor_dn + 10
	var cw := (w - 16) / 8
	var rws: Array = []
	for i in SA.kinds().size():
		rws.append([SA.kinds()[i], ROW_PIDS[i]])
	rws.append(["vessels", 1])
	if not rows_on:
		rws.clear()
	for rw: Array in rws:
		var looks: Array = []
		for fi in 8:
			looks.append(_row_look(rw[0], fi))
		var ex := _extent(looks)
		if y + ex.x + ex.y > h:
			print("SHIPART note: %dx%d has no room for the %s row" % [w, h, rw[0]])
			continue
		for fi in 8:
			var at := Vector2i(8 + fi * cw + cw / 2, y + ex.x)
			if rw[0] == "vessels":
				_vessel(day, DT.V_BARGE if fi % 2 == 0 else DT.V_SHIP, fi, at, int(rw[1]) + fi % 2)
			else:
				_warship(day, glow, lights, rw[0], fi, at, int(rw[1]))
		y += ex.x + ex.y + 6
	day = day.get_region(Rect2i(0, 0, w, h))
	glow = glow.get_region(Rect2i(0, 0, w, h))
	return {"day": day, "night": _night(day, lights, glow)}

func _row_look(kind: String, fi: int) -> Dictionary:
	if kind == "vessels":
		return VA.facings(DT.V_BARGE if fi % 2 == 0 else DT.V_SHIP)[fi]
	return SA.look(kind, fi)

# --- the 3x sheet --------------------------------------------------------------------------------------------

## Every warship at 8 facings in two team colours, then a barge row and a cargo ship row, on open water.
func _sheet() -> Dictionary:
	var cw := 0
	for k: String in SA.kinds():
		for lk: Dictionary in SA.facings(k):
			cw = maxi(cw, (lk.img as Image).get_width())
	cw += 14
	var rws: Array = []
	for k: String in SA.kinds():
		rws.append([k, 1])
		rws.append([k, 2])
	rws.append([DT.V_BARGE, 1])
	rws.append([DT.V_SHIP, 2])
	var tops: Array = []
	var hgt := 8
	for rw: Array in rws:
		var looks: Array = SA.facings(rw[0]) if rw[0] is String else VA.facings(int(rw[0]))
		var ex := _extent(looks)
		tops.append(hgt + ex.x)
		hgt += ex.x + ex.y + 8
	var cols := ceili(cw * 8 / float(TS))
	var day := _ground(cols, ceili(hgt / float(TS)), func(_c: int, _r: int) -> bool: return true)
	var glow := Image.create(day.get_width(), day.get_height(), false, Image.FORMAT_RGBA8)
	var lights: Array = []
	for ri in rws.size():
		var rw: Array = rws[ri]
		for fi in 8:
			var at := Vector2i(fi * cw + cw / 2, int(tops[ri]))
			if rw[0] is String:
				_warship(day, glow, lights, rw[0], fi, at, int(rw[1]))
			else:
				_vessel(day, int(rw[0]), fi, at, int(rw[1]))
	return {"day": day, "night": _night(day, lights, glow)}
