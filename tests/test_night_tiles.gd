extends RefCounted
## draw-night: the night tiles (game/night_overlay.gd tile_spans / tile_masks, read by game/art/grade.gdshader) never miss a
## light or a window box that reaches a pixel, and do skip the far ones (auto-discovered by tests/run_tests.gd).

const NightOverlay = preload("res://game/night_overlay.gd")
const TX := NightOverlay.TILES_X
const TY := NightOverlay.TILES_Y

## The tile a pixel is in, as the shader works it out.
static func tile_of(p: Vector2, vs: Vector2) -> int:
	return clampi(int(p.y / vs.y * TY), 0, TY - 1) * TX + clampi(int(p.x / vs.x * TX), 0, TX - 1)

static func bit(masks: PackedInt32Array, tile: int, k: int, i: int) -> bool:
	return masks[tile * 2 + k] & (1 << i) != 0

func test_night_tiles_shader_has_the_same_grid(t) -> void:
	var src := FileAccess.get_file_as_string("res://game/art/grade.gdshader")
	t.check(src.contains("const int TILES_X = %d;" % TX) and src.contains("const int TILES_Y = %d;" % TY), "the shader's tile grid is not %d x %d" % [TX, TY])
	t.check(src.contains("uniform ivec2 tile_mask[%d];" % (TX * TY)), "the shader's tile_mask does not hold %d tiles" % (TX * TY))
	t.check(src.contains("uniform vec4 lights[%d];" % NightOverlay.MAX_LIGHTS) and NightOverlay.MAX_LIGHTS <= 32, "more lights than bits")
	t.check(src.contains("uniform vec4 windows[%d];" % NightOverlay.MAX_WINDOWS) and NightOverlay.MAX_WINDOWS <= 32, "more boxes than bits")

func test_night_tiles_never_miss(t) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1222
	var sizes := [Vector2(1280, 720), Vector2(1920, 1080), Vector2(1366, 768), Vector2(2560, 1080)]
	var missed := 0
	var reached := 0
	var set_bits := 0
	var all := 0
	for v in 120:
		var vs: Vector2 = sizes[v % 4]
		var reach := 4.0 * float([0.25, 0.5, 1.0, 2.0][rng.randi() % 4])
		var lights := []
		var wins := []
		for i in [0, 1, 32][v % 3]:
			var r: float = [rng.randf_range(1.0, 4.0), rng.randf_range(10.0, 200.0), vs.x * 1.5][0 if i % 9 == 0 else (2 if i % 31 == 5 else 1)]
			lights.append(Vector4(rng.randf_range(-0.2, 1.2) * vs.x, rng.randf_range(-0.2, 1.2) * vs.y, r, 1.0))
		for i in [24, 0, 1, 24][v / 3 % 4]:
			var p := Vector2(rng.randf_range(-0.1, 1.05) * vs.x, rng.randf_range(-0.1, 1.05) * vs.y)
			wins.append(Vector4(p.x, p.y, p.x + rng.randf_range(1.0, 150.0), p.y + rng.randf_range(1.0, 90.0)))
		var m := NightOverlay.tile_masks(NightOverlay.tile_spans(lights, wins, reach, vs))
		t.check(m.size() == TX * TY * 2, "%d ints for %d tiles" % [m.size(), TX * TY])
		var px: Array[Vector2] = []
		for i in 40:
			px.append(Vector2(rng.randi_range(0, int(vs.x) - 1), rng.randi_range(0, int(vs.y) - 1)) + Vector2(0.5, 0.5))
		for i in 40:                       # both sides of a tile corner, and right on it
			var c := (Vector2(rng.randi_range(0, TX), rng.randi_range(0, TY)) * vs / Vector2(TX, TY))
			for d: Vector2 in [Vector2.ZERO, Vector2(-0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.01, 0.01)]:
				px.append((c + d).clamp(Vector2.ZERO, vs))
		for w: Vector4 in wins:            # the last pixels a box or its glow holds
			px.append(Vector2(w.x - reach, w.y - reach).clamp(Vector2.ZERO, vs))
			px.append(Vector2(w.z + reach - 0.01, w.w + reach - 0.01).clamp(Vector2.ZERO, vs))
		for p in px:
			var tile := tile_of(p, vs)
			for i in lights.size():
				var l: Vector4 = lights[i]
				if p.distance_to(Vector2(l.x, l.y)) < l.z:
					reached += 1
					missed += 0 if bit(m, tile, 0, i) else 1
			for i in wins.size():
				var w: Vector4 = wins[i]
				if p.x >= w.x - reach and p.y >= w.y - reach and p.x < w.z + reach and p.y < w.w + reach:
					reached += 1
					missed += 0 if bit(m, tile, 1, i) else 1
		for i in wins.size():
			for tile in TX * TY:
				set_bits += 1 if bit(m, tile, 1, i) else 0
			all += TX * TY
	print("NIGHTTILES %d reaches checked, %d missed; a box is in %.1f%% of the tiles" % [reached, missed, 100.0 * set_bits / maxi(all, 1)])
	t.check(reached > 10000, "only %d reaches checked" % reached)
	t.check(missed == 0, "%d of %d lights or boxes are missing from a tile they reach" % [missed, reached])
	t.check(set_bits * 10 < all, "the tiles skip too little: a box is in %d of %d" % [set_bits, all])

func test_night_tiles_far_light_and_last_bit(t) -> void:
	var vs := Vector2(1280, 720)
	var lights := []
	for i in 31:
		lights.append(Vector4(-9000.0, -9000.0, 50.0, 1.0))     # off screen: in no tile
	lights.append(Vector4(40.0, 40.0, 30.0, 1.0))               # light 31, the top bit
	var m := NightOverlay.tile_masks(NightOverlay.tile_spans(lights, [], 2.0, vs))
	t.check(m[0] == -2147483648, "light 31 alone gives %d in the first tile" % m[0])
	for tile in range(1, TX * TY):
		t.check(m[tile * 2] == 0 and m[tile * 2 + 1] == 0, "a light 30 px wide reaches tile %d" % tile)

func test_night_tiles_sent_only_on_change(t) -> void:
	var n := NightOverlay.new()
	n.mat = ShaderMaterial.new()
	n.mat.shader = load("res://game/art/grade.gdshader")
	var vs := Vector2(1280, 720)
	var lamp := Vector4(120, 120, 50, 1)
	var box := Vector4(500, 300, 520, 310)
	n._send_tiles([lamp], [], 2.0, vs)
	t.check(n.tile_sends == 0 and n.mat.get_shader_parameter("tiles_on") == 0, "one lamp by day turned the tiles on")
	n._send_tiles([lamp], [box], 2.0, vs)
	t.check(n.tile_sends == 1 and n.mat.get_shader_parameter("tiles_on") == 1, "a lit window did not turn the tiles on")
	n._send_tiles([Vector4(120, 120, 51, 0.9)], [box], 2.0, vs)     # a flicker
	t.check(n.tile_sends == 1, "a flicker sent the tiles again (%d)" % n.tile_sends)
	n._send_tiles([Vector4(420, 120, 50, 1)], [box], 2.0, vs)
	t.check(n.tile_sends == 2, "a light moved and the tiles stayed")
	n._send_tiles([lamp], [], 2.0, vs)
	t.check(n.mat.get_shader_parameter("tiles_on") == 0, "the last window went dark and the tiles stayed on")
	var many := []
	many.resize(NightOverlay.PLAIN_LIGHTS + 1)
	many.fill(lamp)
	n._send_tiles(many, [], 2.0, vs)
	t.check(n.tile_sends == 3 and n.mat.get_shader_parameter("tiles_on") == 1, "%d lamps did not turn the tiles on" % many.size())
	many[8] = Vector4(120, 120, 47, 1)          # as wide as the box below with its reach
	n._send_tiles(many, [], 2.0, vs)
	var k: int = n.tile_sends
	many.remove_at(8)
	n._send_tiles(many, [Vector4(75, 75, 165, 165)], 2.0, vs)      # the same tiles, but a box now
	t.check(n.tile_sends == k + 1, "a box in a light's place kept the light's bit")
	n.free()
