extends RefCounted
## Army art atlas tests (lane army-art; auto-discovered by tests/run_tests.gd). Writes nothing to disk.

const AA = preload("res://game/art/army_art.gd")
const Defs = preload("res://sim/army/army_defs.gd")
const Player = preload("res://sim/player.gd")
const Px = preload("res://game/art/px.gd")
const AV = preload("res://game/art/recipes/army_vehicles.gd")
const AU = preload("res://game/art/recipes/army_units.gd")

## Locked once the sheets were approved (lane army-art2, gate 1). Any change to a recipe changes it: re-look at the
## sheets (tools/cloud_army_art_variants.sh), then update. Empty = not locked yet.
const ATLAS_DIGEST := "ed56422a31c4f5c0696f61c3b87c34c7"   # navy/air N1: 7 placeholder cells appended (rows 38-44)

func test_army_atlas_builds_once(t) -> void:
	var tex := AA.texture()
	t.check(tex != null, "texture built")
	t.check(AA.texture() == tex, "same texture instance on the second call")
	var im := AA.image()
	t.check(im.get_size() == AA.SIZE, "atlas size %s" % [im.get_size()])
	t.check(AA.SIZE.x <= 4096 and AA.SIZE.y <= 4096, "atlas fits a 4096 texture")
	t.check(AA.material() == AA.material() and AA.material().shader != null, "one shared material")
	print("    army atlas %dx%d built in %.0f ms, walls baked: %s" % [AA.SIZE.x, AA.SIZE.y, AA.build_ms, AA.walls_baked()])
	var cold := AA.build_ms
	var d0 := Px.digest(im)
	AA._bake_lock.lock()
	AA._build()                             # warm: the recipes' own caches are filled; same pixels
	AA._bake_lock.unlock()
	print("    army atlas rebuilt (warm) in %.0f ms (cold %.0f ms)" % [AA.build_ms, cold])
	t.check(Px.digest(AA.image()) == d0, "a rebuild bakes the same atlas")

func test_army_atlas_every_unit_resolves(t) -> void:
	t.check(Defs.UNITS.size() == AA.SPRITES, "SPRITES %d == UNITS %d" % [AA.SPRITES, Defs.UNITS.size()])
	t.check(AA.sprite_count() == AA.SPRITES + AA.EXTRA.size(), "sprite_count %d" % AA.sprite_count())
	var im := AA.image()
	var bounds := Rect2(0, 0, AA.HW, AA.SIZE.y)
	for s in AA.sprite_count():
		var id: String = Defs.UNITS[s].id if s < AA.SPRITES else AA.EXTRA[s - AA.SPRITES]
		var k := AA.sprite_index(id)
		t.check(k == s, "%s -> sprite %d" % [id, k])
		t.check(AA.baked_from(k) != "", "%s baked (%s)" % [id, AA.baked_from(k)])
		var veh := AA.is_vehicle(k)
		var cell := Vector2(AA.VEH_SIZE) if veh else Vector2(AA.CELL, AA.CELL)
		t.check(AA.dest_rect(k).size == cell and AA.dest_rect(k).position == -AA.sprite_origin(k), "%s dest rect" % id)
		for a in AA.ANIM_NAMES.size():
			for i in AA.frame_count(a):
				for facing: int in [1, -1]:
					var r := AA.frame_rect(k, a, i, facing)
					t.check(bounds.encloses(r), "%s %s %d %d in bounds" % [id, AA.ANIM_NAMES[a], i, facing])
					t.check(r.size == cell, "%s %s %d cell size %s" % [id, AA.ANIM_NAMES[a], i, r.size])
					t.check(r.end.y <= AA.UNITS_H, "%s %s %d above the walls" % [id, AA.ANIM_NAMES[a], i])
					var ri := Rect2i(r)
					var used := im.get_region(ri).get_used_rect().size
					var fill := im.get_region(Rect2i(ri.position + Vector2i(AA.HW, 0), ri.size)).get_used_rect().size
					t.check(used != Vector2i.ZERO or fill != Vector2i.ZERO, "%s %s %d not empty" % [id, AA.ANIM_NAMES[a], i])
	t.check(AA.frame_rect(0, AA.Anim.WALK, 5, 1) == AA.frame_rect(0, AA.Anim.WALK, 1, 1), "frame index wraps")
	t.check(AA.frame_rect(-1, 0, 0, 1) == AA.frame_rect(0, 0, 0, 1) and AA.frame_rect(999, 0, 0, 1) == AA.frame_rect(0, 0, 0, 1),
		"out-of-range sprite -> sprite 0")

## Sprite blocks never overlap each other or the wall rows.
func test_army_atlas_blocks_disjoint(t) -> void:
	var blocks: Array[Rect2] = []
	for s in AA.sprite_count():
		var b := AA.frame_rect(s, 0, 0, 1)
		for a in AA.ANIM_NAMES.size():
			for i in AA.frame_count(a):
				b = b.merge(AA.frame_rect(s, a, i, 1)).merge(AA.frame_rect(s, a, i, -1))
		blocks.append(b)
	var hit := 0
	for i in blocks.size():
		for j in range(i + 1, blocks.size()):
			if blocks[i].intersects(blocks[j]):
				hit += 1
				t.check(false, "sprite %d block %s overlaps sprite %d %s" % [i, blocks[i], j, blocks[j]])
	t.check(hit == 0, "%d overlapping sprite blocks" % hit)
	var nu := 0
	var nv := 0
	for s in AA.SPRITES:
		if AA.is_vehicle(s):
			nv += 1
		else:
			nu += 1
	t.check(nu == AA.UNIT_SLOTS, "UNIT_SLOTS %d == non-vehicle rows %d" % [AA.UNIT_SLOTS, nu])
	t.check(AA.VEH_SLOTS == AV.KINDS.size() and nv + AA.EXTRA.size() == AV.KINDS.size(),
		"VEH_SLOTS %d == vehicle kinds %d (rows %d + extra %d)" % [AA.VEH_SLOTS, AV.KINDS.size(), nv, AA.EXTRA.size()])

## Every vehicle recipe kind bakes from army_vehicles.gd into a VEH_SIZE block; the atlas matches the recipe's size,
## ground point and pennant anchor; the left-facing row is the right one mirrored.
func test_army_atlas_vehicles(t) -> void:
	t.check(AA.VEH_SIZE == Vector2i(AV.W, AV.H), "VEH_SIZE == recipe %dx%d" % [AV.W, AV.H])
	t.check(AA.VEH_ORIGIN == Vector2(AV.ORIGIN), "VEH_ORIGIN == recipe ORIGIN")
	t.check(AA.PENNANT_ANCHOR == AV.PENNANT_ANCHOR, "PENNANT_ANCHOR reachable")
	t.check(AA.pennant_offset(1) == Vector2(AV.PENNANT_ANCHOR) - Vector2(AV.ORIGIN), "pennant offset, facing right")
	t.check(AA.pennant_offset(-1).y == AA.pennant_offset(1).y and AA.pennant_offset(-1).x == -AA.pennant_offset(1).x - 2.0 + float(AV.W - 2 * AV.ORIGIN.x),
		"pennant offset mirrors")
	for kind: String in AV.KINDS:
		var k := AA.sprite_index(kind)
		t.check(k > 0 or kind == String(Defs.UNITS[0].id), "%s has a sprite" % kind)
		t.check(AA.is_vehicle(k), "%s is a vehicle sprite" % kind)
		t.check(AA.baked_from(k) == "vehicles:" + kind, "%s baked from %s" % [kind, AA.baked_from(k)])
	for s in AA.SPRITES:
		var u: Dictionary = Defs.UNITS[s]
		# navy/air N1 rows (38..44) are F_VEHICLE with placeholder cells until N4 draws them
		if int(u.get("flags", 0)) & Defs.F_VEHICLE and s < Defs.KIND_COUNT_V021:
			t.check(AA.is_vehicle(s), "F_VEHICLE row %s draws as a vehicle" % u.id)
		if AA.is_vehicle(s):
			t.check(AV.KINDS.has(u.id), "vehicle sprite %s has a recipe" % u.id)
	var im := AA.image()
	var tank := AA.sprite_index("light_tank")
	var r := Rect2i(AA.frame_rect(tank, AA.Anim.IDLE, 0, 1))
	var l := Rect2i(AA.frame_rect(tank, AA.Anim.IDLE, 0, -1))
	var right := im.get_region(r)
	right.flip_x()
	t.check(Px.digest(right) == Px.digest(im.get_region(l)), "left row = right row mirrored (detail)")
	var rf := im.get_region(Rect2i(r.position + Vector2i(AA.HW, 0), r.size))
	rf.flip_x()
	t.check(rf.get_used_rect().size != Vector2i.ZERO, "light tank carries team fill")
	t.check(Px.digest(rf) == Px.digest(im.get_region(Rect2i(l.position + Vector2i(AA.HW, 0), l.size))), "fill mirrored too")
	# the composite at the frame equals the recipe frame where it is not team-coloured (no KEY pixel there)
	var src: Image = AV.frames("light_tank")["idle"][0]
	var comp := AA.composite_rect(Rect2(r), Color(1, 1, 1))
	t.check(comp.get_size() == src.get_size(), "composite size")
	t.check(comp.get_used_rect() == src.get_used_rect(), "composite covers the recipe frame %s vs %s" % [comp.get_used_rect(), src.get_used_rect()])

## Ids with no recipe yet bake a per-class placeholder that a recipe really draws (dropped when the soldier art lands).
func test_army_atlas_placeholders(t) -> void:
	var beasts: Variant = load(AA.BEASTS_PATH) if ResourceLoader.exists(AA.BEASTS_PATH) else null
	var n := 0
	for s in AA.SPRITES:
		var src := AA.baked_from(s)
		if not src.begins_with("fallback:"):
			continue
		n += 1
		var kind := src.get_slice(":", 1)
		var ok: bool = AU.KINDS.has(kind) or (beasts != null and beasts.KINDS.has(kind))
		t.check(ok, "%s placeholder %s is drawn by a recipe" % [Defs.UNITS[s].id, kind])
		t.check(not AA.is_vehicle(s), "%s placeholder is a 48 px cell" % Defs.UNITS[s].id)
	print("    army atlas: %d placeholder sprites" % n)
	for c in AA.BAKE_FALLBACK.size():
		var fb: String = AA.BAKE_FALLBACK[c]
		t.check(AU.KINDS.has(fb) or (beasts != null and beasts.KINDS.has(fb)), "class %d fallback %s is drawn" % [c, fb])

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
	var ns := AA.sprite_count()
	for n in 20000:
		var r := AA.frame_rect(n % ns, n & 3, n, 1 - (n & 2))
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
