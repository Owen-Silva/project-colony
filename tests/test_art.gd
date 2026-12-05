extends RefCounted
## Art system tests (auto-discovered by tests/run_tests.gd: each test_* gets the runner `t`).
## Writes nothing to disk (any future output must go under user://art_*).

const Art = preload("res://game/art/art.gd")
const Defs = preload("res://sim/defs.gd")
const BUDGET_MS := 2000.0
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

func test_art_atlas_builds_within_budget(t) -> void:
	var t0 := Time.get_ticks_usec()
	var s = Art.build(Art.ART_SEED, true)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("    art build %.0f ms %s" % [ms, JSON.stringify(s.ms)])
	t.check(ms < BUDGET_MS, "art build took %.0f ms (budget %.0f)" % [ms, BUDGET_MS])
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
