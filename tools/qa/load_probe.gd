extends SceneTree
## Lane v022-storage diagnostic: loads the UI script chain one by one (deepest first) and prints which one fails, so a
## silent "Could not preload" names its real cause. Run: godot --headless --path . -s tools/qa/load_probe.gd

const PATHS := ["res://sim/citizens/storage.gd", "res://sim/citizens/households.gd", "res://sim/citizens/ui_api.gd",
	"res://sim/citizens/view_api.gd", "res://game/art/recipes/housing_marks.gd", "res://ui/cit_why.gd",
	"res://ui/families_panel.gd", "res://ui/colony_hud.gd", "res://game/me_view.gd", "res://ui/survival_hud.gd",
	"res://sim/charter.gd", "res://sim/letters.gd", "res://ui/helper/world_snapshot.gd", "res://game/alerts.gd",
	"res://ui/helper/helper_panel.gd", "res://game/citizen_view.gd", "res://game/main.gd"]

func _initialize() -> void:
	for p in PATHS:
		print("PROBE begin ", p)
		var s = load(p)
		print("PROBE ", "ok " if s != null else "NULL ", p)
	quit()
