extends RefCounted
## Lane polish: the placement helpers that keep HUD pieces off each other (pure rect maths, no scene):
## the STORAGE FULL banner's free stretch (ui/survival_hud.gd), the area menu's spot clear of the HUD
## (ui/area_menu.gd) and the map's waypoint names (game/map_view.gd).

const SurvivalHud = preload("res://ui/survival_hud.gd")
const AreaMenu = preload("res://ui/area_menu.gd")
const MapView = preload("res://game/map_view.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")

# --- item 9: the banner keeps off the Controls card and the building panel ------------------------------

func test_polish_banner_free_x_dodges_side_rects(t) -> void:
	var view_w := 1280.0
	var sz := Vector2(500, 60)
	var top := 120.0
	# nothing in the way: centred
	var x0: float = SurvivalHud.banner_free_x([], top, sz, view_w, 8.0, 4.0)
	t.check(absf(x0 - (view_w - sz.x) * 0.5) < 1.0, "banner with a free line: centred (x %s)" % x0)
	# the building panel on the right (900..1276) and the Controls card on the left (4..300) on its line
	var offs: Array = [Rect2(900, 100, 376, 400), Rect2(4, 60, 296, 300)]
	var x1: float = SurvivalHud.banner_free_x(offs, top, sz, view_w, 8.0, 4.0)
	t.check(x1 >= 0.0, "banner fits between the card and the panel (x %s)" % x1)
	if x1 >= 0.0:
		var r := Rect2(x1, top, sz.x, sz.y)
		for o: Rect2 in offs:
			t.check(not r.intersects(o), "banner %s clear of %s" % [r, o])
	# a rect below the banner's line does not count
	var x2: float = SurvivalHud.banner_free_x([Rect2(0, 400, 1280, 100)], top, sz, view_w, 8.0, 4.0)
	t.check(absf(x2 - (view_w - sz.x) * 0.5) < 1.0, "a rect off the banner's line is ignored (x %s)" % x2)
	# too narrow a gap: no spot, and the widest span is the gap between the rects
	var tight: Array = [Rect2(0, 100, 600, 200), Rect2(800, 100, 480, 200)]
	var x3: float = SurvivalHud.banner_free_x(tight, top, sz, view_w, 8.0, 4.0)
	t.check(x3 < 0.0, "no 500 px stretch between 600 and 800: none (x %s)" % x3)
	var w: Vector2 = SurvivalHud.banner_widest(tight, top, sz.y, view_w, 8.0, 4.0)
	t.check(w.x >= 600.0 and w.y <= 800.0 and w.y > w.x, "widest span %s lies between the rects" % w)

# --- item 10a: the area menu keeps off the resource bar, the minimap and the building panel -------------

func test_polish_area_menu_clear_spot(t) -> void:
	var view := Vector2(1280, 720)
	var sz := Vector2(200, 150)
	var e := 4.0
	var bar := Rect2(300, 0, 680, 96)           # resource bar, top centre
	var mm := Rect2(1064, 4, 212, 190)          # minimap, top right
	var panel := Rect2(980, 230, 296, 420)      # building panel, right
	var keeps: Array = [bar, mm, panel]
	var p0 := Vector2(500, 300)
	t.check(AreaMenu.clear_spot(p0, sz, keeps, view, e) == p0, "a clear spot stays put")
	t.check(AreaMenu.clear_spot(p0, sz, [], view, e) == p0, "no HUD rects: unchanged")
	for p: Vector2 in [Vector2(500, 20), Vector2(1070, 20), Vector2(1000, 300), Vector2(900, 50)]:
		var q: Vector2 = AreaMenu.clear_spot(p, sz, keeps, view, e)
		var r := Rect2(q, sz)
		t.check(Rect2(Vector2.ZERO, view).encloses(r), "menu at %s -> %s stays on screen" % [p, q])
		for k: Rect2 in keeps:
			t.check(not r.intersects(k), "menu at %s -> %s clear of %s" % [p, r, k])
	var under: Vector2 = AreaMenu.clear_spot(Vector2(500, 20), sz, keeps, view, e)
	t.check(under.x == 500.0 and under.y >= bar.end.y, "under the resource bar, same x: %s" % under)

# --- item 10c: map waypoint names never print on each other ---------------------------------------------

func test_polish_map_waypoint_names_apart(t) -> void:
	var font: Font = PixelFont.get_font_outlined()
	var fs := PixelFont.size_for(2)
	MapView._wp_taken.clear()
	var home := Rect2(400, 300, 18, 22)
	var camp := Rect2(398, 292, 18, 22)         # a tile away: the old labels overprinted
	var a: Vector2 = MapView._wp_label_at(home, "Home", font, fs, 2.0, 2.0)
	var b: Vector2 = MapView._wp_label_at(camp, "QA camp", font, fs, 2.0, 2.0)
	t.check(a == Vector2(home.end.x + 4.0, roundf(home.position.y + 7.0 + 7.0)), "the first name keeps its spot right of the pin: %s" % a)
	t.check(MapView._wp_taken.size() == 2, "both names taken (%d)" % MapView._wp_taken.size())
	if MapView._wp_taken.size() == 2:
		var ra: Rect2 = MapView._wp_taken[0]
		var rb: Rect2 = MapView._wp_taken[1]
		t.check(not ra.intersects(rb), "name boxes apart: %s vs %s (at %s, %s)" % [ra, rb, a, b])
	MapView._wp_taken.clear()
