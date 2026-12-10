extends RefCounted
## Army art atlas tests (lane army-art; auto-discovered by tests/run_tests.gd). Writes nothing to disk.

const AA = preload("res://game/art/army_art.gd")
const Defs = preload("res://sim/army/army_defs.gd")
const Player = preload("res://sim/player.gd")
const Px = preload("res://game/art/px.gd")

## Locked once the sheets were approved (lane army-art2, gate 1). Any change to a recipe changes it: re-look at the
## sheets (tools/cloud_army_art_variants.sh), then update. Empty = not locked yet.
const ATLAS_DIGEST := "8b5c95ccd5f0c304828c67bea37e21ed"

func test_army_atlas_builds_once(t) -> void:
	var tex := AA.texture()
	t.check(tex != null, "texture built")
	t.check(AA.texture() == tex, "same texture instance on the second call")
	var im := AA.image()
	t.check(im.get_size() == AA.SIZE, "atlas size %s" % [im.get_size()])
	t.check(AA.SIZE.x <= 4096 and AA.SIZE.y <= 4096, "atlas fits a 4096 texture")
	t.check(AA.material() == AA.material() and AA.material().shader != null, "one shared material")
	print("    army atlas %dx%d built in %.0f ms, walls baked: %s" % [AA.SIZE.x, AA.SIZE.y, AA.build_ms, AA.walls_baked()])

func test_army_atlas_every_unit_resolves(t) -> void:
	t.check(Defs.UNITS.size() == AA.SPRITES, "SPRITES %d == UNITS %d" % [AA.SPRITES, Defs.UNITS.size()])
	var im := AA.image()
	var bounds := Rect2(0, 0, AA.HW, AA.SIZE.y)
	for s in Defs.UNITS.size():
		var id: String = Defs.UNITS[s].id
		var k := AA.sprite_index(id)
		t.check(k == s, "%s -> sprite %d" % [id, k])
		t.check(AA.baked_from(k) != "", "%s baked (%s)" % [id, AA.baked_from(k)])
		for a in AA.ANIM_NAMES.size():
			for i in AA.frame_count(a):
				for facing: int in [1, -1]:
					var r := AA.frame_rect(k, a, i, facing)
					t.check(bounds.encloses(r), "%s %s %d %d in bounds" % [id, AA.ANIM_NAMES[a], i, facing])
					var ri := Rect2i(r)
					var used := im.get_region(ri).get_used_rect().size
					var fill := im.get_region(Rect2i(ri.position + Vector2i(AA.HW, 0), ri.size)).get_used_rect().size
					t.check(used != Vector2i.ZERO or fill != Vector2i.ZERO, "%s %s %d not empty" % [id, AA.ANIM_NAMES[a], i])
	t.check(AA.frame_rect(0, AA.Anim.WALK, 5, 1) == AA.frame_rect(0, AA.Anim.WALK, 1, 1), "frame index wraps")

func test_army_atlas_fallback_by_class(t) -> void:
	for c in AA.CLASS_REP.size():
		var k := AA.sprite_index("no_such_unit", c)
		t.check(k == AA.sprite_index(AA.CLASS_REP[c]), "class %d -> %s" % [c, AA.CLASS_REP[c]])
		t.check(int(Defs.UNITS[k].cls) == c, "class %d representative has that class" % c)
	t.check(AA.sprite_index("no_such_unit") == 0, "unknown id, no class -> sprite 0")
	t.check(AA.sprite_index("no_such_unit", 99) == 0, "unknown class -> sprite 0")
	t.check(AA.CLASS_REP.size() == Defs.Cls.size() and AA.BAKE_FALLBACK.size() == Defs.Cls.size(), "class tables cover Cls")

func test_army_atlas_walls(t) -> void:
	t.check(AA.walls_baked(), "army_walls.gd baked into the atlas")
	var im := AA.image()
	var bounds := Rect2(0, 0, AA.HW, AA.SIZE.y)
	var rects: Array[Rect2] = []
	for kind in AA.WALL_KINDS.size():
		for st in 2:
			for mask in 16:
				rects.append(AA.wall_rect(kind, mask, st))
	for g in 8:
		rects.append(AA.gate_rect((g >> 1) & 1, (g & 1) == 1, g >> 2))
	for st in 2:
		for mask in 16:
			rects.append(AA.tower_rect(mask, st))
	var empty := 0
	for r in rects:
		t.check(bounds.encloses(r), "piece %s in bounds" % [r])
		t.check(r.position.y >= AA.UNITS_H, "piece %s below the units" % [r])
		if im.get_region(Rect2i(r)).get_used_rect().size == Vector2i.ZERO:
			empty += 1
	t.check(empty == 0, "%d empty wall pieces" % empty)
	t.check(AA.wall_kind("palisade") == AA.Wall.PALISADE and AA.wall_kind("stone_wall") == AA.Wall.STONE, "wall kinds")

func test_army_atlas_key_split(t) -> void:
	var d := AA.image().get_data()
	var stride := AA.SIZE.x * 4
	var half := AA.HW * 4
	var stray := 0
	var fill_bad := 0
	var fill_px := 0
	for y in AA.SIZE.y:
		var row := y * stride
		var k := row
		while k < row + half:
			if d[k + 3] > 0 and d[k] == 255 and d[k + 1] == 0 and d[k + 2] >= 195 and d[k + 2] <= 235:
				stray += 1
			var j := k + half
			if d[j + 3] > 0:
				fill_px += 1
				if d[j] != 255 or d[j + 1] != 255 or d[j + 2] != 255:
					fill_bad += 1
			k += 4
	t.check(stray == 0, "%d KEY pixels left in the detail half" % stray)
	t.check(fill_bad == 0, "%d non-white fill pixels" % fill_bad)
	t.check(fill_px > 1000, "team fill present (%d px)" % fill_px)

func test_army_team_tints(t) -> void:
	t.check(AA.TEAM_COLORS == Player.COLORS, "TEAM_COLORS == Player.COLORS")
	var seen := {}
	for pid in 6:
		seen[AA.team_tint(pid)] = true
	t.check(seen.size() == 6, "6 distinct team tints")
	t.check(AA.team_tint(6) == AA.team_tint(0), "pid wraps")
	t.check(AA.team_tint(-1) == AA.NEUTRAL_TINT and not seen.has(AA.NEUTRAL_TINT), "neutral tint for pid < 0")
	var red := AA.composite_rect(AA.frame_rect(AA.sprite_index("swordsman"), AA.Anim.IDLE, 0, 1), AA.team_tint(2))
	var blue := AA.composite_rect(AA.frame_rect(AA.sprite_index("swordsman"), AA.Anim.IDLE, 0, 1), AA.team_tint(1))
	t.check(Px.digest(red) != Px.digest(blue), "tint changes the composite")

func test_army_frame_rect_no_alloc(t) -> void:
	AA.image()
	var acc := 0.0
	acc += AA.frame_rect(1, AA.Anim.WALK, 1, -1).position.x       # warm
	var mem0 := OS.get_static_memory_usage()
	for n in 20000:
		var r := AA.frame_rect(n & 15, n & 3, n, 1 - (n & 2))
		acc += r.position.x + r.position.y
		acc += AA.wall_rect(n & 1, n & 15, n & 1).position.y + AA.team_tint(n % 7 - 1).r
	var grew := OS.get_static_memory_usage() - mem0
	t.check(grew <= 0, "frame_rect / wall_rect / team_tint retained %d bytes over 20k calls" % grew)
	t.check(acc > 0.0, "loop result live")

func test_army_atlas_digest(t) -> void:
	var d := Px.digest(AA.image())
	print("    army atlas digest %s" % d)
	if ATLAS_DIGEST != "":
		t.check(d == ATLAS_DIGEST, "atlas digest %s (locked %s): recipes changed; re-look at the sheets" % [d, ATLAS_DIGEST])
	else:
		t.check(d.length() == 32, "digest computed")

## Silhouettes (lane v021-art L13): the idle frame 0 alpha masks (a > 0.5) of every pair of kinds (army_units.gd and
## army_beasts.gd) must differ in at least SIL_MIN pixels, so no two kinds read as the same shape at 1x. SIL_MIN = 40:
## about the area of a short weapon plus its outline, or a hat, at 1x (a 48x48 cell, a body is ~350 px); one-pixel pose
## nudges and recolours stay well under it, a real distinguishing item (weapon, headgear, pack) clears it. The closest
## pair when this was set (run 1 of lane L13) was trooper / rocket_soldier at 50 px; every old pair is above 80.
const SIL_MIN := 40
const AU = preload("res://game/art/recipes/army_units.gd")
const AB = preload("res://game/art/recipes/army_beasts.gd")

func _sil_mask(im: Image) -> PackedByteArray:
	var m := PackedByteArray()
	m.resize(48 * 48)
	for y in 48:
		for x in 48:
			m[y * 48 + x] = 1 if im.get_pixel(x, y).a > 0.5 else 0
	return m

func test_army_silhouettes_differ(t) -> void:
	var names: Array[String] = []
	var masks: Array[PackedByteArray] = []
	for k: String in AU.KINDS:
		names.append(k)
		masks.append(_sil_mask(AU.frames(k)["idle"][0]))
	for k: String in AB.KINDS:
		names.append("beast:" + k)
		masks.append(_sil_mask(AB.frames(k)["idle"][0]))
	var worst := 1 << 30
	var worst_pair := ""
	var bad := 0
	for i in names.size():
		for j in range(i + 1, names.size()):
			var d := 0
			for p in masks[i].size():
				if masks[i][p] != masks[j][p]:
					d += 1
			if d < worst:
				worst = d
				worst_pair = "%s/%s" % [names[i], names[j]]
			if d < SIL_MIN:
				bad += 1
				t.check(false, "silhouettes %s / %s differ by %d px (< %d)" % [names[i], names[j], d, SIL_MIN])
	print("    army silhouettes: %d kinds, min diff %d px (%s), floor %d" % [names.size(), worst, worst_pair, SIL_MIN])
	t.check(bad == 0, "every pair of silhouettes differs by >= %d px" % SIL_MIN)
