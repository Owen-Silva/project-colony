extends RefCounted
## Army vehicles recipe tests (v0.2.1 art lane L14; auto-discovered by tests/run_tests.gd). Writes nothing to disk.

const V = preload("res://game/art/recipes/army_vehicles.gd")
const AU = preload("res://game/art/recipes/army_units.gd")

const KEY_B := [200, 210, 220, 230]
## Smallest allowed silhouette difference (idle frame 0, alpha > 0.5 masks, XOR pixel count) between any two
## kinds. 120 px is about an 11x11 block: at 1x on a 96x64 frame that is a whole turret, a wheel or a crewman,
## i.e. a shape a player tells apart at a glance; smaller differences (a muzzle brake, a door) are only detail.
const MIN_SILHOUETTE_DIFF := 120

static var _cache := {}

static func _fr(kind: String) -> Dictionary:
	if not _cache.has(kind):
		_cache[kind] = V.frames(kind)
	return _cache[kind]

func test_vehicles_frame_sizes_and_counts(t) -> void:
	t.check(V.KINDS.size() == 10, "10 kinds")
	t.check(V.frames("nope").is_empty(), "unknown kind -> {}")
	var t0 := Time.get_ticks_msec()
	for k: String in V.KINDS:
		var fr := _fr(k)
		for a: String in V.ANIMS:
			t.check(fr.has(a) and fr[a].size() == int(V.COUNTS[a]), "%s %s has %d frames" % [k, a, V.COUNTS[a]])
			for im: Image in fr.get(a, []):
				t.check(im.get_size() == Vector2i(V.W, V.H) and im.get_format() == Image.FORMAT_RGBA8,
					"%s %s frame is %dx%d RGBA8" % [k, a, V.W, V.H])
	print("    army vehicles: %d kinds baked in %d ms" % [V.KINDS.size(), Time.get_ticks_msec() - t0])

func test_vehicles_key_ramp_only_on_team_pixels(t) -> void:
	t.check(V.KEY == AU.KEY, "KEY ramp identical to army_units.KEY")
	for k: String in V.KINDS:
		var keyed := 0
		for a: String in V.ANIMS:
			for im: Image in _fr(k)[a]:
				var d := im.get_data()
				var bad := 0
				var low := 0
				for j in range(0, d.size(), 4):
					if d[j] == 255 and d[j + 1] == 0 and d[j + 3] > 0:
						if d[j + 3] == 255 and d[j + 2] in KEY_B:
							keyed += 1
						else:
							bad += 1
					if j / 4 >= V.FLOOR_Y * V.W and d[j + 3] > 0:
						low += 1
				t.check(bad == 0, "%s %s: %d off-ramp KEY pixels" % [k, a, bad])
				t.check(low == 0, "%s %s: %d pixels below FLOOR_Y" % [k, a, low])
		if k == "arms_cart":
			t.check(keyed == 0, "arms_cart carries no team colour (the pennant does)")
		else:
			t.check(keyed > 0, "%s shows team colour" % k)

func test_vehicles_silhouettes_differ(t) -> void:
	var masks := {}
	for k: String in V.KINDS:
		var d: PackedByteArray = (_fr(k)["idle"][0] as Image).get_data()
		var m := PackedByteArray()
		m.resize(d.size() / 4)
		for q in m.size():
			m[q] = 1 if d[q * 4 + 3] > 127 else 0
		masks[k] = m
	var best := 1 << 30
	var pair := ""
	for i in V.KINDS.size():
		for j in range(i + 1, V.KINDS.size()):
			var a: PackedByteArray = masks[V.KINDS[i]]
			var b: PackedByteArray = masks[V.KINDS[j]]
			var n := 0
			for q in a.size():
				if a[q] != b[q]:
					n += 1
			t.check(n >= MIN_SILHOUETTE_DIFF, "%s vs %s silhouettes differ by %d px (>= %d)" % [V.KINDS[i], V.KINDS[j], n, MIN_SILHOUETTE_DIFF])
			if n < best:
				best = n
				pair = "%s/%s" % [V.KINDS[i], V.KINDS[j]]
	print("    army vehicles: closest silhouettes %s differ by %d px" % [pair, best])

func test_vehicles_pennant_anchor_is_pole_top(t) -> void:
	var a: Vector2i = V.PENNANT_ANCHOR
	for an: String in ["idle", "walk", "attack"]:
		for im: Image in _fr("arms_cart")[an]:
			t.check(im.get_pixel(a.x, a.y).a > 0.5 and im.get_pixel(a.x + 1, a.y).a > 0.5, "pole top at anchor (%s)" % an)
			t.check(im.get_pixel(a.x, a.y + 6).a > 0.5, "pole continues below the anchor (%s)" % an)
