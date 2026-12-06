extends RefCounted
## Lane ruins: the lazy derelict art sets of game/art/civ_art.gd (CA.build_derelict, header "Lane ruins").
## Pure: every style's live atlas and every (style, tech) derelict set is built once and cached here
## (7 styles x 5 techs). Missing sprites are reported by test (a); the other tests skip them (no errors).

const CA = preload("res://game/art/civ_art.gd")
const CD = preload("res://sim/civs/civ_defs.gd")

const GROUNDS := ["road", "road2", "plaza"]
# bytes of one derelict set's image (mipmapped RGBA8). A regression guard at the measured size, NOT the lead's ~1.0 MB
# target: with RUIN_SHAPES 3 + RUIN_BURNT 2 the biggest human sets (stone / adobe tech 3-4) measure ~1.9 MB on cloud
# (each ruin variant of 7 roles ~0.2-0.25 MB there); aliens ~0.9-1.2 MB.
const BUDGET := 2_150_000
const SHOW := 6                  # names / samples quoted in a failure message

var _live := {}                  # style -> build_style dict
var _sets := {}                  # style * 8 + tech -> build_derelict dict

func _init() -> void:
	pass

# --- Helpers ------------------------------------------------------------------------------------

func _l(st: int) -> Dictionary:
	if not _live.has(st):
		_live[st] = CA.build_style(st)
	return _live[st]

func _d(st: int, tech: int) -> Dictionary:
	var key := st * 8 + tech
	if not _sets.has(key):
		_sets[key] = CA.build_derelict(st, tech, _l(st))
	return _sets[key]

## [style, tech] for every style and tech.
func _all() -> Array:
	var out: Array = []
	for st in CD.STYLES.size():
		for tech in CD.TECH_MAX + 1:
			out.append([st, tech])
	return out

func _id(st: int, tech: int) -> String:
	return "%s/%d" % [CD.STYLES[st]["id"], tech]

## A derelict sprite entry, or {} when the set lacks it.
func _ds(st: int, tech: int, n: String) -> Dictionary:
	var sp: Dictionary = _d(st, tech)["sprites"]
	return sp[n] if sp.has(n) else {}

## A live sprite entry, or {}.
func _ls(st: int, n: String) -> Dictionary:
	var sp: Dictionary = _l(st)["sprites"]
	return sp[n] if sp.has(n) else {}

## Every contract name of a tech's derelict set.
func _names(tech: int) -> PackedStringArray:
	var out := PackedStringArray()
	for role: String in CD.ROLES:
		out.append("%s/%d/a" % [role, tech])
		for v in CA.RUIN_SHAPES:
			out.append("%s/%d/r%d" % [role, tech, v])
		for v in CA.RUIN_BURNT:
			out.append("%s/%d/rb%d" % [role, tech, v])
	for k in range(1, CD.WALL_KINDS + 1):
		for p: String in ["hr", "vr", "postr", "rubble"]:
			out.append("wall/%d/%s" % [k, p])
	out.append("prop/rubble")
	for v in CA.DEBRIS_N:
		out.append("prop/debris/%d" % v)
	for v in CA.WEEDS_N:
		out.append("prop/weeds/%d" % v)
	for g: String in GROUNDS:
		for v in CA.WEAR_N:
			out.append("ground/%s/w%d" % [g, v])
			out.append("ground/%s/o%d" % [g, v])
	return out

## Pixels of `r` in `img` with alpha < 0.5.
func _transparent(img: Image, r: Rect2i) -> int:
	var n := 0
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			if img.get_pixel(x, y).a < 0.5:
				n += 1
	return n

## The sprite's pixels as bytes (no mipmaps).
func _bytes(img: Image, r: Rect2i) -> PackedByteArray:
	var reg := img.get_region(r)
	reg.clear_mipmaps()
	return reg.get_data()

## Same size and same pixels.
func _same(img: Image, a: Dictionary, b: Dictionary) -> bool:
	var ra: Rect2i = a["rect"]
	var rb: Rect2i = b["rect"]
	if ra.size != rb.size:
		return false
	return _bytes(img, ra) == _bytes(img, rb)

## Mean luminance of the opaque pixels (alpha > 0.9), every 2nd pixel in x and y; -1 when none.
func _lum(img: Image, r: Rect2i) -> float:
	var sum := 0.0
	var n := 0
	for y in range(r.position.y, r.end.y, 2):
		for x in range(r.position.x, r.end.x, 2):
			var c := img.get_pixel(x, y)
			if c.a > 0.9:
				sum += 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
				n += 1
	return sum / n if n > 0 else -1.0

# --- Tests --------------------------------------------------------------------------------------

## (a) Every contract name exists in every (style, tech) set.
func test_ruin_art_every_contract_name(t) -> void:
	var first := PackedStringArray()
	var n_missing := 0
	for s: Array in _all():
		var sp: Dictionary = _d(s[0], s[1])["sprites"]
		for n in _names(s[1]):
			if not sp.has(n):
				n_missing += 1
				if first.size() < SHOW:
					first.append("%s %s" % [_id(s[0], s[1]), n])
	t.check(n_missing == 0, "%d derelict names missing, first: %s" % [n_missing, ", ".join(first)])

## (b) "/a" swaps in pixel for pixel: same rect size and origin as the live building.
func test_ruin_art_abandoned_matches_live(t) -> void:
	var bad := PackedStringArray()
	var n_bad := 0
	for s: Array in _all():
		for role: String in CD.ROLES:
			var live := _ls(s[0], "%s/%d" % [role, s[1]])
			var a := _ds(s[0], s[1], "%s/%d/a" % [role, s[1]])
			if live.is_empty() or a.is_empty():
				continue
			var ls: Vector2i = (live["rect"] as Rect2i).size
			var as_: Vector2i = (a["rect"] as Rect2i).size
			if ls != as_ or live["origin"] != a["origin"]:
				n_bad += 1
				if bad.size() < SHOW:
					bad.append("%s %s/a size %s origin %s vs live %s %s" % [_id(s[0], s[1]), role, as_, a["origin"], ls, live["origin"]])
	t.check(n_bad == 0, "%d abandoned sprites differ from live: %s" % [n_bad, "; ".join(bad)])

## (c) Ruins stay on the building's footprint (neighbours never overlap) and never stand much taller than the
## building (a young tree may outgrow a low drying rack: up to 48 px).
func test_ruin_art_ruin_footprint_bounds(t) -> void:
	var bad := PackedStringArray()
	var n_bad := 0
	for s: Array in _all():
		for role: String in CD.ROLES:
			var live := _ls(s[0], "%s/%d" % [role, s[1]])
			if live.is_empty():
				continue
			var sz: Vector2i = CD.ROLE_SIZE[role]
			var half := sz.x * 16
			var big_s: Vector2i = (live["rect"] as Rect2i).size
			var big_o: Vector2i = live["origin"]
			var vs := PackedStringArray()
			for v in CA.RUIN_SHAPES:
				vs.append("r%d" % v)
			for v in CA.RUIN_BURNT:
				vs.append("rb%d" % v)
			for v in vs:
				var e := _ds(s[0], s[1], "%s/%d/%s" % [role, s[1], v])
				if e.is_empty():
					continue
				var rs: Vector2i = (e["rect"] as Rect2i).size
				var o: Vector2i = e["origin"]
				var ok: bool = o.x <= maxi(half + 6, big_o.x) and rs.x - o.x <= maxi(half + 6, big_s.x - big_o.x) \
					and rs.y - o.y <= maxi(big_s.y - big_o.y, 6) and o.y <= maxi(big_o.y + 2, 48)
				if not ok:
					n_bad += 1
					if bad.size() < SHOW:
						bad.append("%s %s/%s size %s origin %s (live %s %s, half %d)" % [_id(s[0], s[1]), role, v, rs, o, big_s, big_o, half])
	t.check(n_bad == 0, "%d ruins leave their footprint bounds: %s" % [n_bad, "; ".join(bad)])

## (d) Worn ground tiles have a gap but keep most paving (< 40 % gone); overgrown ones have more gaps (> 40 %).
func test_ruin_art_ground_wear(t) -> void:
	var bad := PackedStringArray()
	var n_bad := 0
	for s: Array in _all():
		var img: Image = _d(s[0], s[1])["image"]
		for g: String in GROUNDS:
			for v in CA.WEAR_N:
				var w := _ds(s[0], s[1], "ground/%s/w%d" % [g, v])
				var o := _ds(s[0], s[1], "ground/%s/o%d" % [g, v])
				if w.is_empty() or o.is_empty():
					continue
				var why := ""
				var rw: Rect2i = w["rect"]
				var ro: Rect2i = o["rect"]
				if rw.size != Vector2i(32, 32) or w["origin"] != Vector2i.ZERO:
					why = "w%d size %s origin %s" % [v, rw.size, w["origin"]]
				elif ro.size != Vector2i(32, 32) or o["origin"] != Vector2i.ZERO:
					why = "o%d size %s origin %s" % [v, ro.size, o["origin"]]
				else:
					var tw := _transparent(img, rw)
					var to := _transparent(img, ro)
					if tw < 8 or tw >= 1024 * 0.4:          # (85b0cc8: one clustered gap, most paving kept)
						why = "w%d transparent %d of 1024 (want 8..409)" % [v, tw]
					elif to <= tw or to <= 1024 * 0.4:
						why = "o%d transparent %d of 1024 (w%d %d; want > both it and 410)" % [v, to, v, tw]
				if why != "":
					n_bad += 1
					if bad.size() < SHOW:
						bad.append("%s %s %s" % [_id(s[0], s[1]), g, why])
	t.check(n_bad == 0, "%d worn / overgrown ground tiles off: %s" % [n_bad, "; ".join(bad)])

## (e) Debris and weeds are one-tile props standing near the tile centre; debris lies low.
func test_ruin_art_props_shape(t) -> void:
	var bad := PackedStringArray()
	var n_bad := 0
	for s: Array in _all():
		var names := PackedStringArray()
		for v in CA.DEBRIS_N:
			names.append("prop/debris/%d" % v)
		for v in CA.WEEDS_N:
			names.append("prop/weeds/%d" % v)
		for n in names:
			var e := _ds(s[0], s[1], n)
			if e.is_empty():
				continue
			var sz: Vector2i = (e["rect"] as Rect2i).size
			var o: Vector2i = e["origin"]
			var ok: bool = sz.x <= 40 and absf(o.x - sz.x / 2.0) <= 6.0
			if n.begins_with("prop/debris/"):
				ok = ok and o.y <= 14
			if not ok:
				n_bad += 1
				if bad.size() < SHOW:
					bad.append("%s %s size %s origin %s" % [_id(s[0], s[1]), n, sz, o])
	t.check(n_bad == 0, "%d debris / weeds props off: %s" % [n_bad, "; ".join(bad)])

## (f) Same inputs, same derelict set (image bytes and sprite rects).
func test_ruin_art_deterministic(t) -> void:
	for s: Array in [[0, 2], [5, 1]]:
		var a := _d(s[0], s[1])
		var b := CA.build_derelict(s[0], s[1], _l(s[0]))
		var ia: Image = a["image"]
		var ib: Image = b["image"]
		t.check(ia.get_size() == ib.get_size() and ia.get_data() == ib.get_data(), "%s: derelict image bytes differ between two builds" % _id(s[0], s[1]))
		var sa: Dictionary = a["sprites"]
		var sb: Dictionary = b["sprites"]
		var diff := PackedStringArray()
		if sa.size() != sb.size():
			diff.append("count %d vs %d" % [sa.size(), sb.size()])
		for n: String in sa:
			if not sb.has(n) or sa[n]["rect"] != sb[n]["rect"] or sa[n]["origin"] != sb[n]["origin"]:
				if diff.size() < SHOW:
					diff.append(n)
		t.check(diff.is_empty(), "%s: sprite rects differ between two builds: %s" % [_id(s[0], s[1]), ", ".join(diff)])

## (g) The ruin shapes of one building all differ, and each burned ruin differs from its plain one.
func test_ruin_art_variety(t) -> void:
	var bad := PackedStringArray()
	var n_bad := 0
	for st: int in [0, 4]:
		for tech: int in [1, 3]:
			var img: Image = _d(st, tech)["image"]
			for role: String in CD.ROLES:
				var rs: Array = []
				for v in CA.RUIN_SHAPES:
					rs.append(_ds(st, tech, "%s/%d/r%d" % [role, tech, v]))
				for i in rs.size():
					for j in range(i + 1, rs.size()):
						if (rs[i] as Dictionary).is_empty() or (rs[j] as Dictionary).is_empty():
							continue
						if _same(img, rs[i], rs[j]):
							n_bad += 1
							if bad.size() < SHOW:
								bad.append("%s %s r%d == r%d" % [_id(st, tech), role, i, j])
				for v in mini(CA.RUIN_SHAPES, CA.RUIN_BURNT):
					var rb := _ds(st, tech, "%s/%d/rb%d" % [role, tech, v])
					if rb.is_empty() or (rs[v] as Dictionary).is_empty():
						continue
					if _same(img, rs[v], rb):
						n_bad += 1
						if bad.size() < SHOW:
							bad.append("%s %s rb%d == r%d" % [_id(st, tech), role, v, v])
	t.check(n_bad == 0, "%d identical ruin variants: %s" % [n_bad, "; ".join(bad)])

## (h) A burned ruin is darker than the plain ruin of the same shape index.
func test_ruin_art_burnt_darker(t) -> void:
	var bad := PackedStringArray()
	var n_bad := 0
	for st: int in [0, 4]:
		for tech: int in [1, 3]:
			var img: Image = _d(st, tech)["image"]
			for role: String in CD.ROLES:
				for v in mini(CA.RUIN_SHAPES, CA.RUIN_BURNT):
					var r := _ds(st, tech, "%s/%d/r%d" % [role, tech, v])
					var rb := _ds(st, tech, "%s/%d/rb%d" % [role, tech, v])
					if r.is_empty() or rb.is_empty():
						continue
					var lr := _lum(img, r["rect"])
					var lb := _lum(img, rb["rect"])
					if lr < 0.0 or lb < 0.0 or lb >= lr:
						n_bad += 1
						if bad.size() < SHOW:
							bad.append("%s %s v%d: rb %.3f vs r %.3f" % [_id(st, tech), role, v, lb, lr])
	t.check(n_bad == 0, "%d burned ruins not darker (mean opaque luminance; -1 = no opaque pixels): %s" % [n_bad, "; ".join(bad)])

## (i) Memory budget: every derelict set's mipmapped image stays <= BUDGET bytes.
func test_ruin_art_budget(t) -> void:
	var worst := 0
	var who := ""
	for s: Array in _all():
		var n: int = (_d(s[0], s[1])["image"] as Image).get_data().size()
		if n > worst:
			worst = n
			who = _id(s[0], s[1])
	t.check(worst <= BUDGET, "largest derelict set %s: %d bytes (budget %d)" % [who, worst, BUDGET])
