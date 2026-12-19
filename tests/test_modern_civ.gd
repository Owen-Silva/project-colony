extends RefCounted
## v0.2.3 lane v023-art-civ: the town ages with the colony (game/art/recipes/modern_civ.gd ".m" looks, picked by
## game/colony_view.gd _set_age / _sprite_key) and the modern industry night lights (game/night_overlay.gd LIT).
## Auto-discovered by tests/run_tests.gd. Writes nothing to disk.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Art = preload("res://game/art/art.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const CJ = preload("res://game/art/recipes/civic_jobs.gd")
const MC = preload("res://game/art/recipes/modern_civ.gd")
const HM = preload("res://game/art/recipes/housing_marks.gd")
const IA = preload("res://game/art/recipes/industry.gd")
const Night = preload("res://game/night_overlay.gd")
const ColonyView = preload("res://game/colony_view.gd")
const Tech = preload("res://sim/tech.gd")

const SEED := 20261205   # game/art/art.gd ART_SEED

static var _set = null

## Just enough colony for Tech.era_of (colony.get("tech").era()).
class FakeColony extends RefCounted:
	var tech = Tech.new()

static func _art():
	if _set == null:
		var t0 := Time.get_ticks_msec()
		_set = ArtSet.new()
		B.build(_set, SEED)
		CJ.build(_set, SEED)
		var t1 := Time.get_ticks_msec()
		MC.build(_set, SEED)
		print("    modern civ: base built in %d ms, 6 modern looks in %d ms" % [t1 - t0, Time.get_ticks_msec() - t1])
	return _set

static func _opaque(im: Image) -> int:
	var n := 0
	for y in im.get_height():
		for x in im.get_width():
			if im.get_pixel(x, y).a > 0.5:
				n += 1
	return n

static func _count_in(im: Image, r: Rect2i, ramps: Array) -> int:
	var want := {}
	for ramp: Array in ramps:
		for c: Color in ramp:
			want[c.to_rgba32() | 0xff] = true
	var n := 0
	for y in range(maxi(0, r.position.y), mini(im.get_height(), r.end.y)):
		for x in range(maxi(0, r.position.x), mini(im.get_width(), r.end.x)):
			var c := im.get_pixel(x, y)
			if c.a > 0.5 and want.has(c.to_rgba32() | 0xff):
				n += 1
	return n

func test_modern_civ_looks_match_their_base(t) -> void:
	var s = _art()
	for k: String in MC.KINDS:
		var base := "building/" + k
		var name := base + MC.SUFFIX
		t.check(s.images.has(name), name + " built")
		t.check(s.images.has(name + ".shadow"), name + ".shadow built")
		if not s.images.has(name) or not s.images.has(base):
			continue
		var im: Image = s.images[name]
		var bi: Image = s.images[base]
		t.check(im.get_size() == bi.get_size(), "%s is the size of %s (%s vs %s)" % [name, base, im.get_size(), bi.get_size()])
		t.check(s.origins[name] == s.origins[base], "%s keeps the origin of %s" % [name, base])
		t.check((s.images[name + ".shadow"] as Image).get_size() == (s.images[base + ".shadow"] as Image).get_size(),
			name + ".shadow is the size of the base shadow")
		t.check(_opaque(im) > im.get_width() * im.get_height() / 4, "%s is a solid building (%d opaque px)" % [name, _opaque(im)])
		var foot: Vector2i = s.origins[name]
		var stand := false
		for k2 in range(1, 7):
			stand = stand or im.get_pixel(foot.x, foot.y - k2).a > 0.5
		t.check(stand, name + " stands on its origin (front-centre solid just above the foot)")
		t.check(Px.digest(im) != Px.digest(bi), name + " differs from " + base)
		t.check(s.windows.has(name), name + " registers its night window glass")
		var r: Rect2i = s.windows.get(name, Rect2i())
		t.check(r.size.x > 8 and r.size.y > 4, "%s window band is a real area (%s)" % [name, r])

func test_modern_civ_deterministic(t) -> void:
	var a = ArtSet.new()
	var b = ArtSet.new()
	MC.build(a, SEED)
	MC.build(b, SEED)
	for k: String in MC.KINDS:
		var n := "building/" + k + MC.SUFFIX
		t.check(Px.digest(a.images[n]) == Px.digest(b.images[n]), n + " is the same every build")

func test_modern_civ_registered_and_aged(t) -> void:
	t.check(Art.RECIPES.has("res://game/art/recipes/modern_civ.gd"), "modern_civ.gd is in Art.RECIPES")
	t.check(Art.MODERN_SUFFIX == MC.SUFFIX, "Art.MODERN_SUFFIX == modern_civ.SUFFIX")
	t.check(Art.AGED.size() == MC.KINDS.size(), "Art.AGED lists the %d modern_civ kinds" % MC.KINDS.size())
	for k: String in MC.KINDS:
		t.check(Art.AGED.has(k), "Art.AGED has " + k)

## The flag (own_marks, planted at the pole top) never covers the modern public buildings: the pole top is still at
## civic_jobs.FLAG_POLE (pale steel now) and the flag rect right of it is empty canvas, bar INK outline (the pole's
## part line + sprite outline, and the university's parapet edge on the rect's bottom rows).
func test_modern_civ_flag_pole_and_rect(t) -> void:
	var s = _art()
	var ink: int = P.INK.to_rgba32() | 0xff
	for k: String in ["school", "university", "clinic"]:
		var name := "building/" + k + MC.SUFFIX
		var im: Image = s.images[name]
		var tp: Vector2i = s.origins[name] + CJ.FLAG_POLE[k]
		t.check(im.get_pixel(tp.x, tp.y).a > 0.5 and im.get_pixel(tp.x - 1, tp.y + 4).a > 0.5, "%s pole top (%d,%d) solid" % [k, tp.x, tp.y])
		t.check((im.get_pixel(tp.x, tp.y + 2).to_rgba32() | 0xff) == (P.METAL[2].to_rgba32() | 0xff), "%s pole is pale steel" % k)
		var fr := Rect2i(tp.x + 2, tp.y - CJ.FLAG_HOIST.y, CJ.FLAG_SIZE.x - 2, CJ.FLAG_SIZE.y)
		var used := 0
		for y in range(maxi(0, fr.position.y), mini(im.get_height(), fr.end.y)):
			for x in range(maxi(0, fr.position.x), mini(im.get_width(), fr.end.x)):
				var c := im.get_pixel(x, y)
				if c.a > 0.0 and (c.to_rgba32() | 0xff) != ink:
					used += 1
		t.check(used == 0, "%s flag rect %s is clear bar outline (%d px drawn under it)" % [k, fr, used])

## The door crest (housing_marks.CREST_AT) lands on plain wall, never on glass, a door or the timber bay.
func test_modern_civ_crest_on_plain_wall(t) -> void:
	var s = _art()
	for k: String in HM.CREST_AT:
		var name := "building/" + k + MC.SUFFIX
		var im: Image = s.images[name]
		var top: Vector2i = s.origins[name] + HM.CREST_AT[k] - HM.CREST_ORIGIN
		var r := Rect2i(top, HM.CREST_SIZE)
		var busy := _count_in(im, r, [P.ICE, P.FIRE, P.CLOTH_TEAL, P.WOOD, P.ROOF])
		t.check(busy == 0, "%s crest panel %s is plain wall (%d glass/door/timber/brick px)" % [name, r, busy])

## Modern industry lights reach the night overlay; the light and window caps stay where perf left them.
func test_modern_civ_night_lights(t) -> void:
	for k: String in IA.LIGHTS_MODERN:
		t.check(Night.LIT.has(k), "night_overlay LIT has the modern light of " + k)
	t.check(Night.MAX_LIGHTS == 32, "MAX_LIGHTS stays 32")
	t.check(Night.MAX_WINDOWS == 24, "MAX_WINDOWS stays 24")

## A dense district past MAX_WINDOWS: row neighbours further out join a kept box (their glass still glows), a far
## diagonal one stays dark, and the overlay never sends more than MAX_WINDOWS boxes.
func test_modern_civ_dense_windows_join(t) -> void:
	var found: Array = []
	for r in 6:   # 6 rows x 6 houses, 40 x 30 boxes 96 px apart, 128 px between rows
		for c in 6:
			found.append(Vector4(c * 96, r * 128, c * 96 + 40, r * 128 + 30))
	found.append(Vector4(2000, 2000, 2040, 2030))   # far off on its own
	var keep: Array = Night._join(found)
	t.check(keep.size() == Night.MAX_WINDOWS, "dense: %d boxes sent (cap %d)" % [keep.size(), Night.MAX_WINDOWS])
	var lit := 0
	for w: Vector4 in found:
		for k: Vector4 in keep:
			if w.x >= k.x and w.y >= k.y and w.z <= k.z and w.w <= k.w:
				lit += 1
				break
	t.check(lit == 36, "dense: every house of the 6 x 6 block inside a sent box (%d of 36 + far 1)" % lit)
	var far := false
	for k: Vector4 in keep:
		far = far or (k.z >= 2040.0 and k.w >= 2030.0)
	t.check(not far, "dense: the far house joins nothing (no screen-wide box)")
	var area := 0.0
	for k: Vector4 in keep:
		area += (k.z - k.x) * (k.w - k.y)
	t.check(area < 36 * 40 * 30 * 3.0, "dense: joined boxes stay tight (%.0f px2, houses alone %d)" % [area, 36 * 40 * 30])

## colony_view picks the modern look only for a finished aged kind in a modern colony, from tech alone.
func test_modern_civ_view_picks_by_era(t) -> void:
	var s = _art()
	var cv = ColonyView.new()
	cv.art = s
	var c := FakeColony.new()
	var g0: int = cv._age_gen
	cv._set_age(-1, c)
	t.check(cv._age == 0 and cv._age_gen == g0, "a new colony is not modern (age %d, gen %d -> %d)" % [cv._age, g0, cv._age_gen])
	var house := {"id": 1, "kind": "house", "done": true}
	var site := {"id": 2, "kind": "house", "done": false}
	var farm := {"id": 3, "kind": "farm", "done": true}
	t.check(cv._sprite_key(house) == Art.aged_key(s, cv.building_sprite_name("house", true), "house", 0, 0, 0) and not cv._sprite_key(house).contains(MC.SUFFIX),
		"pre-modern house draws its stage-0 look (%s; look-lk1 variants)" % cv._sprite_key(house))
	c.tech.unlock_all(true)
	cv._set_age(-1, c)
	t.check(cv._age == 2 and cv._age_gen == g0 + 1, "unlocking the modern tree flips the age once (stage %d, gen %d)" % [cv._age, cv._age_gen])
	cv._set_age(-1, c)
	t.check(cv._age_gen == g0 + 1, "no flip while the era holds")
	t.check(cv._sprite_key(house).begins_with("building/house.m"), "modern house draws building/house.m (%s)" % cv._sprite_key(house))
	t.check(cv._sprite_key(site) == cv.building_sprite_name("house", false), "a house site stays a site")
	t.check(cv._sprite_key(farm) == cv.building_sprite_name("farm", true), "an un-aged kind keeps its look")
	for k: String in MC.KINDS:
		var got: String = cv._sprite_key({"id": 9, "kind": k, "done": true})
		t.check(got.begins_with(cv.building_sprite_name(k, true) + MC.SUFFIX) and s.has(got), "%s ages (%s)" % [k, got])
	cv.free()
