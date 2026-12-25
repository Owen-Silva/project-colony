extends RefCounted
## Lane small-9: the small faults the play test of v0.3.3 found. One block per fault; the red proofs are in
## tools/qa/small9_red.txt.

const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const HUD = preload("res://tests/test_uifix_hud.gd")
const Panels = preload("res://tests/test_panel1222.gd")
const CH = preload("res://ui/colony_hud.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(844, 390), Vector2i(393, 852), Vector2i(320, 568)]
const REASONS := ["Status:", "No power", "Not connected", "ON FIRE", "No ore or coal", "Needs "]

# --- 1: the line that says why a building stands still ---------------------------------------------------------------

## Every building's card at the five sizes, finished, with nothing it needs: the reason is outside the scrolling details,
## whole, inside the panel and on the screen.
func scene_test_small9_reason_always_shows(t) -> void:
	var keep: int = GameTheme.ui_scale
	var hud = HUD.new()
	for vp: Vector2i in SIZES:
		var m = hud._main_at(t, vp)
		hud._rich(m)
		var c = m.sim.colony
		var hc = m.hud_colony
		var h: Vector2i = m.sim.hero_tile()
		var view := Rect2(Vector2.ZERO, Vector2(vp))
		var seen := {}
		var bad: Array = []
		for kind: String in Panels.new()._kinds():
			var b: Dictionary = c._new_building(kind, posmod(h.x + 20, Defs.WORLD_W), h.y + 40)
			b.done = true
			c._add_building(b)
			c.power.refresh(c)
			m.select_building(int(b.id))
			for i in 2:
				hc.show_building(m.sim, int(b.id))
				hud._settle(m)
			for l: String in hc._info.text.split("\n"):
				if REASONS.any(func(w): return l.begins_with(w)):
					bad.append("%s: '%s' is among the details that scroll" % [kind, l])
			if hc._why.is_visible_in_tree():
				seen[kind] = hc._why.text
				var r: Rect2 = hc._why.get_global_rect()
				if not hc.panel.get_global_rect().grow(1).encloses(r) or not view.grow(1).encloses(r) or r.size.y < hc._why.get_minimum_size().y - 1:
					bad.append("%s: reason %s, panel %s" % [kind, r, hc.panel.get_global_rect()])
				if hc._why.get_global_rect().end.y > hc._mid_box.get_global_rect().position.y + 1:
					bad.append("%s: the reason stands below the details" % kind)
			m.deselect()
			c.buildings.erase(b)
			c._by_id.erase(int(b.id))
		t.check(bad.is_empty(), "%s: %d bad cards: %s" % [vp, bad.size(), bad.slice(0, 6)])
		t.check(String(seen.get("coal_generator", "")).contains("no fuel") or String(seen.get("coal_generator", "")).begins_with("No coal"), "%s: the power station says why: %s" % [vp, seen.get("coal_generator", "")])
		t.check(seen.size() >= 6, "%s: only %d cards gave a reason: %s" % [vp, seen.size(), seen.keys()])
		print("  small9 %s: %d cards with a reason" % [vp, seen.size()])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

func scene_test_small9_reason_colour(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = HUD.new()._main_at(t, SIZES[0])
	var hc = m.hud_colony
	hc._show_why("Status: paused till below 5")
	t.check(hc._why.visible and not hc._why.has_theme_color_override("font_color"), "it rests on purpose: plain ink")
	hc._show_why("Status: no fuel\nNot connected: needs a power pole in reach")
	t.check(hc._why.get_theme_color("font_color") == CH.ALERT_RED, "it stands still: red")
	hc._show_why("")
	t.check(not hc._why.visible, "no reason: no line")
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep
