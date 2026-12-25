extends SceneTree
## Loads every script of the space screens, so one run names all that don't parse ("PARSE BAD <file>", closing "PARSE GATE OK|BAD").
## With "-- --all" it loads every script of the tree instead: a test file that does not load is found here, not in the import.

const FILES := ["ui/pad_panel.gd", "ui/load_screen.gd", "ui/route_screen.gd", "ui/space_map.gd", "ui/space_map_art.gd", "ui/landing_picker.gd", "ui/flight_screen.gd",
	"ui/ship_card.gd", "ui/away_card.gd", "ui/nap_card.gd", "ui/army_banner.gd", "ui/hud.gd", "ui/players_panel.gd", "ui/tech_screen.gd", "ui/colony_hud.gd", "ui/contract.gd", "ui/waypoint_dialog.gd",
	"game/space_ui.gd", "game/landing_search.gd", "game/drop_search.gd", "game/waypoint_markers.gd", "ui/survival_hud.gd", "game/planet_view.gd", "game/ship_view.gd", "game/space_view.gd", "game/tall_fade.gd", "game/minimap.gd", "game/map_view.gd",
	"game/colony_view.gd", "game/hero_predict.gd", "game/me_view.gd", "game/sleep.gd", "game/qol_wp.gd", "game/audio/sfx_events.gd", "game/main.gd",
	"tools/qa/space_rig.gd", "tools/qa/space_flight_qa.gd", "tools/qa/space_routes_qa.gd", "tools/qa/space_repairs_qa.gd", "tools/qa/mp_space.gd", "tools/qa/frame_rec.gd", "tools/qa/draw_probe.gd", "tools/qa/space_left_qa.gd", "tools/qa/land_probe.gd", "tools/qa/land_probe_qa.gd", "tools/qa/space_map_qa.gd", "tools/helper_guide_text.gd", "tests/test_space_banner.gd", "tests/test_space_orders_ui.gd",
	"tools/qa/space_chain.gd", "tools/qa/landing_open_probe.gd", "tools/qa/first_rocket_qa.gd", "game/dev_build.gd", "ui/dev_badge.gd", "ui/home/game_version.gd", "game/updater.gd", "ui/title_menu.gd", "tests/test_dev_build.gd"]

func _init() -> void:
	var bad := 0
	var files: Array = _under("res://") if OS.get_cmdline_user_args().has("--all") else FILES
	for f: String in files:
		var s = load("res://" + f)
		if s == null or not s.can_instantiate():
			bad += 1
			print("PARSE BAD ", f)
	print("PARSE %d scripts" % files.size())
	print("PARSE GATE ", "OK" if bad == 0 else "BAD %d" % bad)
	quit(1 if bad > 0 else 0)

static func _under(dir: String) -> Array:
	var out := []
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd") and dir + f != "res://tools/qa/t730/probe.gd":   # loads only in the tree tools/qa/cloud_tick730.sh makes
			out.append((dir + f).trim_prefix("res://"))
	for d in DirAccess.get_directories_at(dir):
		if not d.begins_with("."):
			out.append_array(_under(dir + d + "/"))
	return out
