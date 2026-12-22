extends RefCounted
## Art system tests (auto-discovered by tests/run_tests.gd: each test_* gets the runner `t`).
## Writes nothing to disk (any future output must go under user://art_*).

const Art = preload("res://game/art/art.gd")
const Defs = preload("res://sim/defs.gd")
const BUDGET_MS := 2000.0
const ROUNDS := 3
const RATIO_BUDGET := 25.0      # build / calibration; measured 13.7-15.8 (best of 3), idle to 4 extra loads with 12-14 Godots up
const CALIB_IDLE_MS := 50.0     # calibration takes ~37 ms on Owen's idle laptop
const THEME_TYPES := ["SlotBar", "Slot", "SlotSelected", "HealthBar", "ResourceBar", "GamePanel",
	"GameButton", "TitleLogo", "WorldListItem", "GameTooltip", "ConsoleBox"]
const ANIMS := ["colonist/idle", "colonist/walk", "colonist/chop", "colonist/carry",
	"hero/idle", "hero/walk", "hero/attack", "sheep/idle", "sheep/graze", "sheep/walk", "fx/flame"]

func test_art_deterministic(t) -> void:
	var a = Art.build(Art.ART_SEED, false)
	var b = Art.build(Art.ART_SEED, false)
	t.check(a.images.size() > 50, "only %d sprites built" % a.images.size())
	t.check(a.digest() == b.digest(), "same seed built different art")
	var names: Array = a.images.keys()
	names.sort()
	var names_b: Array = b.images.keys()
	names_b.sort()
	t.check(names == names_b, "sprite name sets differ between builds")

func test_art_covers_every_terrain_and_building(t) -> void:
	var s = Art.build(Art.ART_SEED, false)
	for id in Defs.TERRAIN_COUNT:
		var n := Art.terrain_sprite(id)
		t.check(s.has(n), "terrain %s has no sprite %s" % [Defs.TERRAIN_NAMES[id], n])
		t.check(s.ground_layer(Art.ground_name(id)) >= 0, "terrain %s has no ground layer" % Defs.TERRAIN_NAMES[id])
	for kind: String in Defs.BUILDINGS:
		var drawn: bool = s.has(Art.building_sprite(kind))
		if Art.PENDING_BUILDINGS.has(kind):
			t.check(not drawn, "building %s is drawn now: remove it from Art.PENDING_BUILDINGS" % kind)
		else:
			t.check(drawn, "building %s has no sprite" % kind)
	for a: String in ANIMS:
		t.check(s.anims.has(a) and s.anims[a]["frames"].size() >= 4, "animation %s missing or < 4 frames" % a)
	for res: String in Defs.RES_NAMES:
		var has_icon: bool = s.has("icon/" + res)
		if Art.PENDING_ICONS.has(res):
			t.check(not has_icon, "resource %s has an icon now: remove it from Art.PENDING_ICONS" % res)
		else:
			t.check(has_icon, "resource %s has no icon" % res)
	for kind: String in Art.PENDING_BUILDINGS:
		t.check(Defs.BUILDINGS.has(kind), "Art.PENDING_BUILDINGS lists unknown kind %s" % kind)
	t.check(s.has("site/2x2"), "no construction site sprite")

## Load-robust budget: wall-clock alone failed whenever other suites ran (2852 ms with ~12 Godot processes
## up). The build is single-threaded GDScript pixel work, so a loaded CPU slows it and a calibration
## workload of the same kind (calibrate(): per-pixel set/get/blend + float maths on an Image) by about
## the same factor. Each round times calibration then a full build back to back and takes their ratio;
## the gate is the best (lowest) ratio of ROUNDS rounds: the ratio cancels sustained load, best-of drops
## rounds where a spike hit only one of the pair. RATIO_BUDGET = ~2x the measured ratio, so a build that
## gets ~2x slower fails in any machine state; BUDGET_MS (absolute) still applies when the machine is
## idle (that round's calibration at or under CALIB_IDLE_MS).
func test_art_atlas_builds_within_budget(t) -> void:
	var ratio := INF
	var build_ms := INF
	var calib_ms := INF
	var s = null
	for i in ROUNDS:
		var c := calibrate()
		var t0 := Time.get_ticks_usec()
		s = Art.build(Art.ART_SEED, true)
		var b := (Time.get_ticks_usec() - t0) / 1000.0
		if b / c < ratio:
			ratio = b / c
			build_ms = b
			calib_ms = c
	print("    art build %.0f ms, calibration %.1f ms, ratio %.2f (budget %.1f, best of %d) %s" % [
		build_ms, calib_ms, ratio, RATIO_BUDGET, ROUNDS, JSON.stringify(s.ms)])
	t.check(ratio < RATIO_BUDGET, "art build is %.2fx the calibration workload (budget %.1fx): %.0f ms vs %.1f ms"
		% [ratio, RATIO_BUDGET, build_ms, calib_ms])
	if calib_ms <= CALIB_IDLE_MS:
		t.check(build_ms < BUDGET_MS, "art build took %.0f ms on an idle machine (budget %.0f)" % [build_ms, BUDGET_MS])
	t.check(s.atlas != null and s.atlas_image.get_width() <= 4096 and s.atlas_image.get_height() <= 4096,
		"atlas missing or larger than 4096 px")
	# every sprite inside the atlas, none overlapping (gutter kept)
	var rs: Array = s.regions.values()
	var bounds := Rect2i(Vector2i.ZERO, s.atlas_image.get_size())
	var ok := true
	for i in rs.size():
		var r: Rect2i = rs[i]
		if not bounds.encloses(r):
			ok = false
		for j in range(i + 1, rs.size()):
			if r.intersects(rs[j]):
				ok = false
	t.check(ok, "atlas regions overlap or fall outside the atlas")
	t.check(s.regions.size() == s.images.size(), "not every sprite was packed")

func test_art_theme_contract(t) -> void:
	if not ResourceLoader.exists("res://ui/theme/game_theme.gd"):
		t.check(false, "ui/theme/game_theme.gd missing")
		return
	var th: Theme = load("res://ui/theme/game_theme.gd").get_theme()
	for n: String in THEME_TYPES:
		t.check(th.get_type_variation_base(n) != &"", "theme lacks type variation %s" % n)

## Fixed CPU workload shaped like the art recipes (per-pixel Image set/get/blend and float maths, single
## thread). Returns its wall time in ms. Deterministic: same work every call.
static func calibrate() -> float:
	var t0 := Time.get_ticks_usec()
	var im := Image.create(128, 128, false, Image.FORMAT_RGBA8)
	var acc := 0.0
	for pass_i in 8:
		for y in 128:
			for x in 128:
				var v := sin(x * 0.37 + pass_i) * cos(y * 0.21) * 0.5 + 0.5
				acc += v
				var c := Color(v, 1.0 - v, fmod(v * 7.0, 1.0), 0.6)
				if (x + y + pass_i) % 3 == 0:
					im.set_pixel(x, y, im.get_pixel(x, y).blend(c))
				else:
					im.set_pixel(x, y, c.lerp(Color.BLACK, 0.25))
	if acc < 0.0:
		print(acc)                  # keeps the loop's result live
	return (Time.get_ticks_usec() - t0) / 1000.0

# ---- v0.2.4 LV-E: lazy level sprites ------------------------------------------------------------------------------

const LEVEL_RATIO_BUDGET := 60.0   # every level sprite drawn once / calibration (the worker's whole job, never a frame)
const LEVEL_SPRITE_BUDGET := 12.0  # the slowest single level sprite / calibration (a worker batch adopts promptly)

## Every level sprite the sim can produce, drawn once (what the lazy worker does over a whole game) within budget.
func test_art_level_ladder_within_budget(t) -> void:
	const LL = preload("res://game/art/levels_ladder.gd")
	var names: Array = preload("res://tests/test_levels_art.gd").level_names().keys()
	names.sort()
	var c := calibrate()
	var worst := 0.0
	var worst_n := ""
	var t0 := Time.get_ticks_usec()
	for n: String in names:
		var t1 := Time.get_ticks_usec()
		LL.image_for(n)
		var one := (Time.get_ticks_usec() - t1) / 1000.0
		if one > worst:
			worst = one
			worst_n = n
	var all_ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("    level ladder: %d sprites %.0f ms (ratio %.2f, budget %.1f), slowest %s %.1f ms (ratio %.2f, budget %.1f), calibration %.1f ms"
		% [names.size(), all_ms, all_ms / c, LEVEL_RATIO_BUDGET, worst_n, worst, worst / c, LEVEL_SPRITE_BUDGET, c])
	t.check(all_ms / c < LEVEL_RATIO_BUDGET, "level ladder %.2fx calibration (budget %.1fx)" % [all_ms / c, LEVEL_RATIO_BUDGET])
	t.check(worst / c < LEVEL_SPRITE_BUDGET, "level sprite %s %.2fx calibration (budget %.1fx)" % [worst_n, worst / c, LEVEL_SPRITE_BUDGET])

## The ArtSet digest covers adopted level sprites; same seed = same digest whatever the adoption order; adopted
## regions sit inside the atlas below the base sprites and overlap nothing.
func test_art_digest_covers_level_sprites(t) -> void:
	const LevelsAtlas = preload("res://game/art/levels_atlas.gd")
	var names := ["lv/homes_5", "lv/works_4:sawmill", "lv/power_7", "lv/mine_3", "lv/storage_6"]
	var a = Art.build(Art.ART_SEED, true)
	var b = Art.build(Art.ART_SEED, true)
	var d0: String = a.digest()
	var base_h: int = a.atlas_image.get_height()
	var base: Array = a.regions.values()
	a.levels = LevelsAtlas.new(a)
	b.levels = LevelsAtlas.new(b)
	for n: String in names:
		a.levels.request(n)
	a.levels.flush()
	for i in range(names.size() - 1, -1, -1):
		b.levels.request(names[i])
		b.levels.flush()
	for n: String in names:
		t.check(a.has(n) and b.has(n), "level sprite %s not adopted" % n)
	t.check(a.digest() != d0, "the digest does not cover adopted level sprites")
	t.check(a.digest() == b.digest(), "same seed, different digest after adopting level sprites in another order")
	t.check(a.atlas_image.get_height() > base_h and a.atlas.get_height() == a.atlas_image.get_height(),
		"the level band did not grow the atlas (or the texture is stale)")
	var bounds := Rect2i(Vector2i.ZERO, a.atlas_image.get_size())
	var ok := true
	for n: String in names:
		var r: Rect2i = a.regions[n]
		if not bounds.encloses(r) or r.position.y < base_h:
			ok = false
		for q: Rect2i in base:
			if r.intersects(q):
				ok = false
		var im: Image = a.images[n]
		for p in [Vector2i(im.get_width() / 2, im.get_height() - 2), Vector2i(im.get_width() / 2, im.get_height() / 2)]:
			if a.atlas_image.get_pixelv(r.position + p) != im.get_pixelv(p):
				ok = false
	t.check(ok, "adopted level regions outside the band, overlapping base sprites, or holding other pixels")
	# strip / restore (ArtSet.set_extras): names out, then back at the same place
	var r0: Rect2i = a.regions["lv/power_7"]
	a.levels.strip()
	t.check(not a.has("lv/power_7") and a.atlas_image.get_height() == base_h, "strip() left level sprites in the set")
	a.levels.restore()
	t.check(a.has("lv/power_7") and a.regions["lv/power_7"] == r0, "restore() lost or moved a level sprite")
