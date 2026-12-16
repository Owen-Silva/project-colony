extends RefCounted
## Lane fs-fix-ui (play-1216b round 2): HUD / panel clarity fixes, the pure parts.

const Defs = preload("res://sim/defs.gd")
const WaypointMarkers = preload("res://game/waypoint_markers.gd")

## "Last knocked out / N t": tiles spelled out; the world pin lasts one game day and never shows inside the town.
func test_ko_marker_rules(t) -> void:
	t.check(WaypointMarkers.dist_text(1) == "1 tile" and WaypointMarkers.dist_text(19) == "19 tiles",
		"distance text %s / %s" % [WaypointMarkers.dist_text(1), WaypointMarkers.dist_text(19)])
	var home := Vector2i(1000, 500)
	var far := Vector2i(1060, 500)
	t.check(WaypointMarkers.ko_shows(far, home, 100, 100), "a fresh knock-out out of town does not show")
	t.check(WaypointMarkers.ko_shows(far, home, 100, 100 + Defs.DAY_TICKS - 1), "gone before a game day")
	t.check(not WaypointMarkers.ko_shows(far, home, 100, 100 + Defs.DAY_TICKS), "still up after a game day")
	t.check(not WaypointMarkers.ko_shows(Vector2i(1010, 505), home, 100, 100), "shows inside the town")
