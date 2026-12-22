extends RefCounted
## Lane look-lk5 (whole-game look pass, the UI clean-up). "Clean and bright": readable text, clear contrast, nothing
## cut off, nothing covering something else; every label matches the sim.
##  6. The economy Overview's GDP chart never shows a number the "GDP a year" tile calls "Not yet".
## 12. The Army screen: bigger class icons, real gaps between buttons and rows (flows honour GameTheme.set_sep).
##  9. The night "Sleep (Z)" card never sits on a full screen's panel (game/sleep.gd screen_up).
## 12b. The Army screen's Recruit tab fits without a scroll bar at 1280x720, 1366x768, 1920x1080 and 2560x1440.
##  8. The Build dock's cards stand clear of the list's scroll bar and every card's text fits inside its frame.
## 10. The HUD's red "Sheltered ..." line is at most two lines; the full text is its tooltip.

const DE = preload("res://sim/econ/defs_econ.gd")
const Ov = preload("res://ui/econ/page_overview.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const SleepNode = preload("res://game/sleep.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const ArmyT = preload("res://tests/test_army_screen.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const BuildDock = preload("res://ui/build_dock.gd")
const Sim = preload("res://sim/sim.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Commands = preload("res://sim/commands.gd")

# --- 6. GDP tile vs chart --------------------------------------------------------------------------------------

## The chart keeps only the closes from the first full year on; its newest point is the tile's number.
func test_lk5_gdp_chart_series_waits_for_the_tile(t) -> void:
	for days in [0, 1, 5, DE.YEAR_DAYS - 1, DE.YEAR_DAYS, DE.YEAR_DAYS + 1, 3 * DE.YEAR_DAYS]:
		var hist: Array = []
		for i in mini(days, 2 * DE.YEAR_DAYS):     # a ring shorter than the days on purpose (day_n < dn)
			hist.append(1000 + 37 * i)
		var s := {"ind": {"gdp_y": hist[-1] if not hist.is_empty() else 0}, "stats": {"days": days}}
		var pts: Array = Ov.gdp_chart_series(s, hist)
		var ready := Ov.gdp_ready(s)
		t.check(pts.is_empty() == (not ready), "day %d: chart empty exactly while the tile says Not yet (%d pts, ready %s)" % [days, pts.size(), ready])
		if ready:
			t.check(pts.size() == mini(hist.size(), days - DE.YEAR_DAYS + 1), "day %d: only the full-year closes (%d)" % [days, pts.size()])
			t.check(int(pts[-1]) == int(s.ind.gdp_y), "day %d: the chart's newest point is the tile's gdp_y" % days)
			t.check(String(Ov.gdp_card(s)[0]) == EUI.money_short(s, int(pts[-1])), "day %d: tile value = chart's newest point" % days)

## On the real citizens town: day by day through the first economy year, the Overview page's own chart node and
## tile agree with the sim (stats.days, the daily gdp_y history, the live gdp_y indicator).
func scene_test_lk5_gdp_chart_and_tile_match_the_sim(t) -> void:
	var s = PayT._town_signed()
	var e = s.colony.econ
	t.check(e != null and e.chartered(), "the citizens town signs its charter")
	if e == null or not e.chartered():
		return
	var page = Ov.new()
	t.root.add_child(page)
	if page.charts.is_empty():
		page.build()
	var seen_wait := false
	var seen_ready := false
	for d in DE.YEAR_DAYS + 2:
		for _h in DE.HOURS_PER_DAY:
			e.hour(s)
		var snap: Dictionary = e.snapshot()
		page.snap = snap
		page.update(snap)
		var st: Dictionary = snap.get("stats", {})
		var closed := int(st.get("days", 0))
		var hist_g: Array = (st.get("hist", {}) as Dictionary).get("gdp_y", [])
		var ready: bool = closed >= DE.YEAR_DAYS
		var drawn: Array = page.charts.gdp.series[0] if not page.charts.gdp.series.is_empty() else []
		t.check(Ov.gdp_ready(snap) == ready, "day %d: the tile's readiness = the sim's closed days (%d)" % [d, closed])
		t.check(drawn.is_empty() == (not ready), "day %d: the chart draws a line only once the tile is ready (%d pts, %d closed)" % [d, drawn.size(), closed])
		var tile := String(page.chart_vals.gdp.text)
		if ready:
			seen_ready = true
			var g := int((snap.get("ind", {}) as Dictionary).get("gdp_y", 0))
			t.check(int(drawn[-1]) == g and int(hist_g[-1]) == g, "day %d: chart's newest point = sim gdp_y %d (%s)" % [d, g, drawn[-1]])
			t.check(tile == page.money_short(g), "day %d: chart head shows the sim gdp_y (%s)" % [d, tile])
		else:
			seen_wait = true
			t.check(tile == Ov.GDP_WAIT_SHORT, "day %d: chart head says '%s' like the tile (%s)" % [d, Ov.GDP_WAIT_SHORT, tile])
			t.check(String(page.charts.gdp.tooltip_text).begins_with(Ov.GDP_WAIT), "day %d: the empty chart's hover says why" % d)
	t.check(seen_wait and seen_ready, "the run covers both the waiting days and the first full year")
	page.queue_free()

# --- 9. nothing covering: the night sleep card ----------------------------------------------------------------

class FakeMenus extends RefCounted:
	var slot := -1
	func open_slot() -> int:
		return slot

class FakeOverview extends RefCounted:
	var up := false
	func is_open() -> bool:
		return up

class FakeMain extends RefCounted:
	var modal := false
	var menus = FakeMenus.new()
	var overview = FakeOverview.new()
	func _modal() -> bool:
		return modal

## Army / Economy / Storage (main._modal), a menu-bar screen or the overview open: the card stays off their panel.
func test_lk5_sleep_card_waits_while_a_full_screen_is_up(t) -> void:
	var sl = SleepNode.new()
	t.check(not sl.screen_up(), "no main: nothing is up")
	var m := FakeMain.new()
	sl.main = m
	t.check(not sl.screen_up(), "the bare world: the card may show")
	m.modal = true
	t.check(sl.screen_up(), "a full screen (the Army panel) is up: the card must wait")
	m.modal = false
	m.menus.slot = 3
	t.check(sl.screen_up(), "a menu-bar screen is open: the card must wait")
	m.menus.slot = -1
	m.overview.up = true
	t.check(sl.screen_up(), "the overview is open: the card must wait")
	m.overview.up = false
	t.check(not sl.screen_up(), "every screen closed: the card comes back")
	sl.free()

# --- 12. the Army screen: icons and room ------------------------------------------------------------------------

## set_sep on a flow set "separation", which flows don't have: the Army screen's button rows got Godot's 4 raw px.
func scene_test_lk5_set_sep_spaces_flows(t) -> void:
	for c in [HFlowContainer.new(), VFlowContainer.new(), GridContainer.new()]:
		t.root.add_child(c)
		GameTheme.set_sep(c, 3)
		var want: int = 3 * GameTheme.ui_scale
		t.check(c.get_theme_constant(&"h_separation") == want and c.get_theme_constant(&"v_separation") == want,
			"%s: set_sep(3) gives %d / %d, want %d" % [c.get_class(), c.get_theme_constant(&"h_separation"),
			c.get_theme_constant(&"v_separation"), want])
		c.queue_free()
	var b := VBoxContainer.new()
	t.root.add_child(b)
	GameTheme.set_sep(b, 3)
	t.check(b.get_theme_constant(&"separation") == 3 * GameTheme.ui_scale, "boxes keep their separation")
	b.queue_free()

## Recruit tab: the class icons are drawn near ICON_ART art px (was 14), the rows and buttons have real gaps.
func scene_test_lk5_army_icons_and_gaps(t) -> void:
	t.check(ArmyScreen.ICON_ART >= 18 and ArmyScreen.ROW_GAP >= 4 and ArmyScreen.BTN_GAP >= 3, "the sizes went back down")
	var r: Array = ArmyT._with_barracks(ArmyT.SEED)
	var s = r[0]
	var scr = ArmyScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	var k: int = GameTheme.ui_scale
	var mil = scr.root.find_child("Cls_militia", true, false)
	t.check(mil != null and mil.icon != null, "militia has its class icon")
	if mil != null and mil.icon != null:
		var h: int = mil.icon.get_height()
		var old: Texture2D = ArmyScreen.unit_icon("militia", scr.me, 14 * k)
		t.check(h >= old.get_height(), "the icon did not shrink: %d < %d" % [h, old.get_height()])
		# whole-pixel steps of the cropped sprite (never blurred): the nearest multiple to ICON_ART * k, at least 1x
		# (ui-left 17: the picture is the box every soldier shares, so its drawn part is what is measured)
		var u: int = ArmyScreen.unit_icon("militia", scr.me, 0).get_height()
		var want: int = u * maxi(1, roundi(float(ArmyScreen.ICON_ART * k) / float(u)))
		var drawn: int = mil.icon.get_image().get_used_rect().size.y
		t.check(drawn == want, "icon %d px tall, want %d (sprite %d, ICON_ART %d, scale %d)" % [drawn, want, u, ArmyScreen.ICON_ART, k])
	t.check(scr.body.get_theme_constant(&"separation") == ArmyScreen.ROW_GAP * k, "rows: %d" % scr.body.get_theme_constant(&"separation"))
	var era = scr.root.find_child("Era_0", true, false)
	t.check(era != null and era.get_theme_constant(&"h_separation") == ArmyScreen.BTN_GAP * k
		and era.get_theme_constant(&"v_separation") == ArmyScreen.BTN_GAP * k, "the class buttons have a real gap")
	scr.queue_free()

## ui-left 17: at both screen sizes every soldier's icon is the same box, drawn at the same whole-number scale and
## standing on the bottom of it; the vehicles likewise.
func scene_test_lk5_army_icons_one_size(t) -> void:
	var B = load("res://sim/army/barracks.gd")
	for k in [2, 3]:
		var h_px: int = ArmyScreen.ICON_ART * k
		var boxes := {}
		var steps := {}
		for row: Dictionary in B.CLASSES:
			var id := String(row.unit)
			var own: Texture2D = ArmyScreen.unit_icon(id, 0, 0)
			var tex: Texture2D = ArmyScreen.unit_icon(id, 0, h_px)
			t.check(own != null and tex != null, "%dx %s: no icon" % [k, id])
			if own == null or tex == null:
				continue
			var i: int = ArmyScreen.ART.sprite_index(id)
			var grp: Vector2 = ArmyScreen.ART.frame_rect(i, ArmyScreen.ART.Anim.IDLE, 0, 1).size
			var used := tex.get_image().get_used_rect()
			var f := float(used.size.y) / float(own.get_height())
			print("lk5 icon %dx %s: sprite %s, icon %s, drawn %s, step %.2f" % [k, id, own.get_size(), tex.get_size(), used, f])
			t.check(is_equal_approx(f, roundf(f)) and f >= 1.0 and is_equal_approx(float(used.size.x) / own.get_width(), f),
				"%dx %s: not a whole-number scale (%.2f)" % [k, id, f])
			t.check(used.end.y == tex.get_height(), "%dx %s: feet not on the bottom of the box" % [k, id])
			t.check(boxes.get(grp, tex.get_size()) == tex.get_size(), "%dx %s: box %s, others %s" % [k, id, tex.get_size(), boxes.get(grp)])
			t.check(is_equal_approx(steps.get(grp, f), f), "%dx %s: scale %.2f, others %s" % [k, id, f, steps.get(grp)])
			boxes[grp] = tex.get_size()
			steps[grp] = f
		t.check(boxes.size() >= 1, "%dx: icons were measured" % k)

## look-lk5 army: with a finished Barracks and every class row (Hand-made, Gunpowder, Modern, Vehicles), the Recruit
## tab fits its scroll with no bar at the four target sizes, also with a kit class picked (its kit line shown); the
## panel fits above the menu bar, and no text or button runs past its own box or the body's right edge.
func scene_test_lk5_army_recruit_fits_without_scroll(t) -> void:
	var keep := GameTheme.ui_scale
	var r: Array = ArmyT._with_barracks(ArmyT.SEED)
	var s = r[0]
	if s.colony.tech != null:
		s.colony.tech.unlock_all(true)
	for vp: Vector2 in [Vector2(1280, 720), Vector2(1366, 768), Vector2(1920, 1080), Vector2(2560, 1440)]:
		var k: int = GameTheme.scale_for(vp)
		GameTheme.ui_scale = k
		var scr = ArmyScreen.new()        # its GameTheme.apply guesses the scale from the test window: set k after
		t.root.add_child(scr)
		GameTheme.ui_scale = k
		scr.root.theme = GameTheme.get_theme(k)
		GameTheme.rescale_tree(scr.root)
		scr._restyle(k)
		scr.open(s)
		var picks: Array = ["militia", "rifleman"]
		if vp == Vector2(1280, 720):                  # the tightest size: every open class, so each kit line is checked
			for b in scr.root.find_children("Cls_*", "Button", true, false):
				var id := String(b.name).substr(4)
				if not (b as Button).disabled and not picks.has(id):
					picks.append(id)
		for pick in picks:
			var cb = scr.root.find_child("Cls_" + pick, true, false)
			t.check(cb != null and not cb.disabled, "%s: %s listed and open" % [vp, pick])
			if cb != null:
				cb.pressed.emit()
			for nm in ["Era_0", "Era_1", "Era_2", "Vehicles"]:
				t.check(scr.root.find_child(nm, true, false) != null, "%s: the %s row is shown" % [vp, nm])
			if pick == "rifleman":
				var kl = scr.root.find_child("KitText", true, false)
				t.check(kl != null, "%s: rifleman shows its kit line" % vp)
				t.check(kl != null and kl.get_parent().name == "Head", "%s: the kit sits on its row's heading line" % vp)
			_army_fits(t, scr, vp, pick)
		scr.free()
	GameTheme.ui_scale = keep

## The Army Recruit tab laid out at window size vp: its content fits the scroll (no bar), the panel fits above the
## menu bar, nothing runs past the body or its own box, and the takes line sits right of Recruit.
func _army_fits(t, scr, vp: Vector2, tag: String) -> void:
	var k: int = GameTheme.scale_for(vp)
	var cnt = scr.root.find_child("Count", true, false)
	t.check(cnt != null and cnt.get_theme_font_size(&"font_size") == 9 * k, "%s %s: laid out at scale %d (font %s)" % [
		vp, tag, k, str(cnt.get_theme_font_size(&"font_size")) if cnt != null else "-"])
	scr.fit_to(vp)
	_sort_tree(scr.root)
	_sort_tree(scr.root)
	var body_h: float = scr.body.get_combined_minimum_size().y
	var bar: ScrollBar = scr.scroll.get_v_scroll_bar()
	t.check(body_h <= scr.scroll.size.y + 0.5 and not bar.visible,
		"%s %s: content %.0f px in a %.0f px scroll (min %.0f), bar %s" % [vp, tag, body_h, scr.scroll.size.y,
		scr.scroll.custom_minimum_size.y, "shown" if bar.visible else "hidden"])
	var ph: float = scr.panel.get_combined_minimum_size().y
	t.check(ph <= vp.y - GameMenuBar.reserve_px(vp), "%s %s: panel %.0f px tall fits above the bar" % [vp, tag, ph])
	var right: float = scr.body.get_global_rect().end.x
	var bad := 0
	for n in scr.body.find_children("*", "Control", true, false):
		var cn := n as Control
		if not cn.is_visible_in_tree():
			continue
		var rr := cn.get_global_rect()
		var why := ""
		if rr.end.x > right + 0.5:
			why = "ends at %.0f past the body's %.0f" % [rr.end.x, right]
		elif cn is Button and cn.get_combined_minimum_size().x > rr.size.x + 0.5:
			why = "needs %.0f px, has %.0f" % [cn.get_combined_minimum_size().x, rr.size.x]
		elif cn is Label and (cn as Label).autowrap_mode == TextServer.AUTOWRAP_OFF:
			var lab := cn as Label
			var w: float = lab.get_theme_font(&"font").get_string_size(lab.text, HORIZONTAL_ALIGNMENT_LEFT, -1,
				lab.get_theme_font_size(&"font_size")).x
			if w > rr.size.x + 0.5:
				why = "text %.0f px in a %.0f px label" % [w, rr.size.x]
		if why != "":
			bad += 1
			if bad <= 3:
				t.check(false, "%s %s: %s '%s' %s" % [vp, tag, cn.name, cn.get("text") if "text" in cn else "", why])
	var tk = scr.root.find_child("TakesText", true, false)
	var go = scr.root.find_child("Recruit", true, false)
	if tk != null and go != null:
		t.check(tk.get_global_rect().position.x >= go.get_global_rect().end.x, "%s %s: the takes line starts right of Recruit" % [vp, tag])
	t.check(bad == 0, "%s %s: %d boxes run past their space" % [vp, tag, bad])

## look-lk5 army: a colony with 12 recruits still training (the list keeps to 2 rows) fits without a bar at all 4 sizes.
func scene_test_lk5_army_recruit_fits_with_trainees(t) -> void:
	var keep := GameTheme.ui_scale
	var r: Array = ArmyT._with_barracks(ArmyT.SEED)
	var s = r[0]
	t.check(int(r[1]) > 0, "a finished barracks")
	if int(r[1]) <= 0:
		return
	s.colony.add_colonists(30)
	ArmyT._apply_now(s, [Commands.recruit(0, int(r[1]), "militia", 12)])
	for i in 5:
		s.step()
	for vp: Vector2 in [Vector2(1280, 720), Vector2(1366, 768), Vector2(1920, 1080), Vector2(2560, 1440)]:
		var k: int = GameTheme.scale_for(vp)
		GameTheme.ui_scale = k
		var scr = ArmyScreen.new()        # its GameTheme.apply guesses the scale from the test window: set k after
		t.root.add_child(scr)
		GameTheme.ui_scale = k
		scr.root.theme = GameTheme.get_theme(k)
		GameTheme.rescale_tree(scr.root)
		scr._restyle(k)
		scr.open(s)
		var tf = scr.root.find_child("Trainees", true, false)
		t.check(tf != null and tf.get_child_count() == 10, "%s: 9 trainees + '+3 more' listed (%s)" % [vp,
			str(tf.get_child_count()) if tf != null else "no list"])
		t.check(scr.root.find_child("TrainTakes", true, false) != null, "%s: training time on the Training line" % vp)
		_army_fits(t, scr, vp, "12 training")
		var rows := {}
		if tf != null:
			for ch in tf.get_children():
				rows[int((ch as Control).position.y)] = true
		var xs := PackedStringArray()
		if tf != null:
			for ch in tf.get_children():
				xs.append("%d,%d/%d" % [(ch as Control).position.x, (ch as Control).position.y, (ch as Control).size.x])
		t.check(rows.size() == 2, "%s: the trainee list keeps to 2 rows (%d; flow %.0f wide: %s)" % [vp, rows.size(),
			tf.size.x if tf != null else 0.0, " ".join(xs)])
		scr.free()
	GameTheme.ui_scale = keep

# --- 13. Contrast ----------------------------------------------------------------------------------------------

## Secondary text is one named theme colour (palette ramp, add-only) and reads clearly on every parchment shade a
## panel uses; the Army screen's DIM lines use it.
func test_lk5_muted_text_contrast(t) -> void:
	t.check(GameTheme.TEXT_MUTED == P.UI_TEXT_MUTED, "theme and palette agree on the muted text colour")
	t.check(ArmyScreen.DIM == GameTheme.TEXT_MUTED, "the Army screen's secondary text is the theme's muted colour")
	for i in [2, 3]:
		var c: float = GameTheme.contrast(GameTheme.TEXT_MUTED, P.PARCHMENT[i])
		t.check(c >= 6.0, "muted text %.2f:1 on PARCHMENT[%d] (want >= 6)" % [c, i])
	t.check(GameTheme.contrast(Color("#7d5c47"), P.PARCHMENT[2]) < 4.5, "sanity: the old DIM was under 4.5:1")
	t.check(GameTheme.contrast(P.UI_TEXT, P.PARCHMENT[2]) > GameTheme.contrast(GameTheme.TEXT_MUTED, P.PARCHMENT[2]),
		"muted text stays lighter than the main text")

# --- 10. HUD shelter line --------------------------------------------------------------------------------------

## A long shelter reason wraps to many lines at the card's width; the HUD keeps two (the count first, "..." on the
## cut line, every kept line inside the width). A short one stays untouched.
func scene_test_lk5_shelter_line_two_lines(t) -> void:
	var l := Label.new()
	t.root.add_child(l)
	var raw := "Sheltered 3/12 (shelter places 8): 2 can't reach a bed, 1 at a fire with no bed, 3 walking in, 3 out at work. Build shelters or a campfire near the houses."
	var w := 160.0
	var wrapped: String = SurvivalHud._wrap(l, raw, w)
	t.check(wrapped.split("\n").size() > SurvivalHud.SHELTER_LINES, "the sample wraps past two lines at %d px" % int(w))
	var out: String = SurvivalHud.clip_lines(l, wrapped, SurvivalHud.SHELTER_LINES, w)
	var lines := out.split("\n")
	t.check(lines.size() == SurvivalHud.SHELTER_LINES, "clipped to %d lines (got %d)" % [SurvivalHud.SHELTER_LINES, lines.size()])
	t.check(lines[0].begins_with("Sheltered 3/12"), "the count leads the first line: '%s'" % lines[0])
	t.check(out.ends_with("..."), "the cut line ends with ...: '%s'" % lines[lines.size() - 1])
	var f := l.get_theme_font(&"font")
	var fs := l.get_theme_font_size(&"font_size")
	for ln in lines:
		t.check(f.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= w + 0.5, "line fits the card: '%s'" % ln)
	var short := "Sheltered 12/12"
	t.check(SurvivalHud.clip_lines(l, SurvivalHud._wrap(l, short, w), 2, w) == short, "a short line is left alone")
	l.queue_free()

# --- 8. Build dock cards ---------------------------------------------------------------------------------------

static func _sort_tree(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort_tree(c)

## At each target size's ui scale the dock is laid out for real (container sorts): the scroll bar shows, every shown
## card ends SCROLL_GAP art px left of it, and every name / cost line is no wider than its label and its label sits
## inside the card's content box.
func scene_test_lk5_dock_cards_fit_and_clear_the_bar(t) -> void:
	var keep := GameTheme.ui_scale
	var s = Sim.new()
	s.new_game(4242)
	for vp: Vector2 in [Vector2(1280, 720), Vector2(1366, 768), Vector2(1920, 1080), Vector2(2560, 1440)]:
		var k: int = GameTheme.scale_for(vp)
		GameTheme.ui_scale = k
		var dock = BuildDock.new()
		dock.theme = GameTheme.get_theme(k)
		t.root.add_child(dock)
		dock.refresh(s)
		dock.size = Vector2(dock.get_combined_minimum_size().x, vp.y * 0.6)
		_sort_tree(dock)
		_sort_tree(dock)
		var bar: ScrollBar = dock.scroll.get_v_scroll_bar()
		t.check(bar.visible, "%s: the list scrolls (bar shown)" % vp)
		# The bar is placed by a deferred call (no frame runs here): its left edge is the scroll's right edge less the
		# scroll's panel margin (none) less the bar. The live bar's own rect is checked in tools/qa/levelsqa.gd.
		var sr: Rect2 = dock.scroll.get_global_rect()
		var bar_l: float = sr.end.x - dock.scroll.get_theme_stylebox(&"panel").get_margin(SIDE_RIGHT) - bar.get_combined_minimum_size().x
		t.check(bar.get_combined_minimum_size().x >= 8 * k, "%s: scroll bar %.0f px wide, its art needs %d" % [vp, bar.get_combined_minimum_size().x, 8 * k])
		var bad := 0
		for id in dock.rows:
			var r: Control = dock.rows[id]
			if not r.visible:
				continue
			var rr := r.get_global_rect()
			if rr.end.x + GameTheme.px(BuildDock.SCROLL_GAP) > bar_l + 0.5:
				bad += 1
				if bad <= 3:
					t.check(false, "%s: card %s ends at %.0f, bar starts at %.0f (want a %d px gap; scroll %.0f..%.0f, bar w %.0f, list w %.0f min %.0f)" % [vp, id, rr.end.x, bar_l, int(GameTheme.px(BuildDock.SCROLL_GAP)), sr.position.x, sr.end.x, bar.get_combined_minimum_size().x, dock.list.size.x, dock.list.get_combined_minimum_size().x])
			bad += _card_text(t, r, str(vp), id)
		t.check(bad == 0, "%s: %d card overflows" % [vp, bad])
		_level_costs_fit(t, dock, str(vp))
		dock.free()
	GameTheme.ui_scale = keep

## Names / costs of one laid-out card that are wider than their label or end past the card's content box.
func _card_text(t, r: Control, tag: String, id: String) -> int:
	var bad := 0
	var sb: StyleBox = r.get_theme_stylebox(&"panel")
	var inner_r: float = r.get_global_rect().end.x - sb.get_margin(SIDE_RIGHT)
	for l in r.find_children("*", "Label", true, false):
		var lab := l as Label
		if not lab.is_visible_in_tree() or lab.text == "":
			continue
		var f := lab.get_theme_font(&"font")
		var fs := lab.get_theme_font_size(&"font_size")
		var lr := lab.get_global_rect()
		for ln in lab.text.split("\n"):
			var w: float = f.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			if w > lr.size.x + 0.5 or lr.position.x + w > inner_r + 0.5:
				bad += 1
				if bad <= 3:
					t.check(false, "%s: %s '%s' %.0f px wide in a %.0f px label (card inner right %.0f, label x %.0f)" % [tag, id, ln, w, lr.size.x, inner_r, lr.position.x])
	return bad

## lv-port-2: the cost of EVERY level of every levelled kind (bricks, concrete, glass, electronics, space alloy...) on
## its card, locks lifted so the cost shows: whole text there, every line inside the card.
func _level_costs_fit(t, dock, tag: String) -> void:
	var bad := 0
	var n := 0
	var words := {}
	for fam in dock._fam_kinds:
		for pr in dock._fam_kinds[fam]:
			var id := String(pr[0])
			dock.choose_level(String(fam), id, int(pr[1]))
			for d in [dock._locked, dock._lvlock, dock._short]:
				d.erase(id)
			dock._restate(id)
			(dock.rows[id] as Control).visible = true
			_sort_tree(dock)
			n += 1
			var want := String(dock._cost_text[id])
			var got := String(dock._costs[id].text).replace("\n", " ")
			t.check(got == want, "%s: %s L%d shows '%s', costs '%s'" % [tag, id, int(pr[1]), got, want])
			for w in want.split(", "):
				words[w.substr(w.find(" ") + 1)] = true
			bad += _card_text(t, dock.rows[id], tag, "%s L%d" % [id, int(pr[1])])
	print("  lk5 dock %s: %d level costs, goods %s" % [tag, n, ", ".join(words.keys())])
	t.check(n > 20 and bad == 0, "%s: %d of %d level costs don't fit their card" % [tag, bad, n])
