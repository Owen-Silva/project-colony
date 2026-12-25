extends RefCounted
## lane cit-ui2: a toast never covers an open full-screen window (it sat on Government's Priorities/Petitions tabs).
## hud._place_toast: with a window open the toast goes into the strip under it (centred between the window and the
## menu bar, else beside the bar). Checked for every menu-bar window at 1280x720 and 1920x1080, citizens on.

const UL = preload("res://tests/test_ui_left.gd")
const EconFake = preload("res://tools/econ_ui_fake.gd")   # a chartered town, so the Economy shows its tabs
const Sim = preload("res://sim/sim.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]
const MSG := "3 buildings finished"

func _main_at(t, vp: Vector2i):
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	Sim.citizens_new_worlds = true
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "toastscr_saves/"
	m.worlds_dir = t.tmp_dir + "toastscr_worlds/"
	sv.add_child(m)
	Sim.citizens_new_worlds = false
	m.quick_path = m.save_dir + "quick.json"
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()
	m.set_hand("")
	m.sim.step()
	m.cit_ui.sync()
	return m

static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

func _settle(m, scr) -> void:
	for i in 4:
		for r in [m.hud_colony.root, m.hud_survival.root, m.hud.root, scr.root]:
			_sort(r)
		if scr == m.trade_screen:
			UL._refit(scr)      # phone-hud: its height is measured from wrapped lines
			_sort(scr.root)
		m.hud._place_toast()

## name -> [screen node, open callable]
func _windows(m) -> Array:
	var s = m.sim
	return [
		["Government", m.cit_ui.gov, func(): m.cit_ui.gov.open()],
		["People", m.cit_ui.people, func(): m.cit_ui.people.open()],
		["Economy", m.econ_screen, func(): m.econ_screen.use_fake(EconFake.make(EconFake.SCENARIOS[0])); m.econ_screen.open(s)],
		["Trade", m.trade_screen, func(): m.trade_screen.open(s)],
		["Tech", m.tech_screen, func(): m.tech_screen.open(s)],
		["Build", m.inventory, func(): m.inventory.open(s)],
		["Overview", m.overview, func(): m.overview.open(s)],
	]

func scene_test_toast_never_covers_an_open_screen(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		t.check(m.cit_ui.is_on(), "%s: citizens world" % vp)
		for w in _windows(m):
			var nm: String = w[0]
			var scr = w[1]
			(w[2] as Callable).call()
			m.hud.toast(MSG)
			_settle(m, scr)
			var panel: Rect2 = scr.panel.get_global_rect()
			var toast: Rect2 = m.hud.toast_box.get_global_rect()
			t.check(scr.is_open() and panel.has_area(), "%s %s: not open" % [vp, nm])
			t.check(m.hud.open_screen_rects().size() >= 1, "%s %s: the HUD does not see the open window" % [vp, nm])
			if nm in ["Government", "People"]:
				# these two leave room beside the menu bar at both sizes: the toast must show, not wait
				t.check(m.hud.toast_box.visible, "%s %s: toast held back though there is room beside the bar" % [vp, nm])
			t.check(m.hud.toast_box.visible, "%s %s: toast hidden while the window is open" % [vp, nm])
			if nm == "Economy":
				# words-1222: in the free gap of its title row, on none of its words and never on the tabs under it
				t.check(scr.tabs.is_visible_in_tree(), "%s %s: a chartered town shows the tabs" % [vp, nm])
				for c: Control in [scr.tabs, scr.title, scr.date_label, scr._hint]:
					t.check(c.get_global_rect().has_area() and not toast.intersects(c.get_global_rect()),
						"%s %s: toast %s covers %s %s" % [vp, nm, toast, c.name, c.get_global_rect()])
				# the window's own message, too long for one line: wraps in the gap, off the tabs from its first frame
				m.hud.toast("")
				scr.show_toast("Ironworks Company went bankrupt: 40 workers out of a job")
				_settle(m, scr)
				var own := Rect2(scr.toast.position, scr.toast.size)
				t.check(scr.toast.visible and own.has_area() and not own.intersects(scr.tabs.get_global_rect()),
					"%s %s: its own message %s covers the tabs %s" % [vp, nm, own, scr.tabs.get_global_rect()])
				scr.toast.visible = false
				t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(toast), "%s %s: toast %s off screen" % [vp, nm, toast])
				scr.close()
				continue
			if m.hud.toast_over and scr.panel.find_child("NewsRoom", true, false) != null:
				# phone-hud: a full page keeps a strip for it (as the Diplomacy desk does): the toast shows at once, inside
				# the page, on none of its words, off its title row and its tabs
				print("toast-screens %s %s: in the page's strip (window %s, toast %s)" % [vp, nm, panel, toast])
				t.check(panel.encloses(toast), "%s %s: toast %s outside the window %s" % [vp, nm, toast, panel])
				for hr: Rect2 in m.hud.open_screen_heads(Vector2(vp)):
					t.check(not toast.intersects(hr), "%s %s: toast %s on the title row %s" % [vp, nm, toast, hr])
				for word: Array in UL._words(scr.panel):
					t.check(not toast.intersects(word[1]), "%s %s: toast %s covers '%s' %s" % [vp, nm, toast, word[0], word[1]])
				t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(toast), "%s %s: toast %s off screen" % [vp, nm, toast])
				scr.close()
				continue
			if m.hud.toast_over:
				# lane v021-govfix G11: no free spot round this window: the toast shows at once on the window's top
				# edge (never waits hidden until it closes: a refused press read as a silent no-op)
				print("toast-screens %s %s: over the window's top (window %s, toast %s)" % [vp, nm, panel, toast])
				# v024-simp (item 14): stacked under the window's title row when it has one (never on the Economy
				# header's date and currency name), else just inside its top edge
				var top_y := panel.position.y + 8.0 * GameTheme.ui_scale
				for hr: Rect2 in m.hud.open_screen_heads(Vector2(vp)):
					t.check(not toast.intersects(hr), "%s %s: toast %s on the title row %s" % [vp, nm, toast, hr])
					top_y = maxf(top_y, hr.end.y + 2.0 * GameTheme.ui_scale + 1.0)
				t.check(toast.position.y >= panel.position.y and toast.position.y <= top_y,
					"%s %s: toast %s not under the window's top edge / title row %s" % [vp, nm, toast, panel])
				t.check(absf(toast.get_center().x - vp.x * 0.5) <= 1.0, "%s %s: toast %s not centred" % [vp, nm, toast])
				t.check(toast.position.x >= 0 and toast.position.y >= 0 and toast.end.x <= vp.x and toast.end.y <= vp.y,
					"%s %s: toast %s off screen" % [vp, nm, toast])
				scr.close()
				continue
			print("toast-screens %s %s: toast %s window %s" % [vp, nm, toast, panel])
			# the title / tab row = the panel's top 70 art px; the toast stays off the whole panel
			var head := Rect2(panel.position, Vector2(panel.size.x, minf(panel.size.y, 70.0 * GameTheme.ui_scale)))
			t.check(not toast.intersects(head), "%s %s: toast %s on the title/tab row %s" % [vp, nm, toast, head])
			t.check(not toast.intersects(panel), "%s %s: toast %s covers the window %s" % [vp, nm, toast, panel])
			t.check(toast.position.x >= 0 and toast.position.y >= 0 and toast.end.x <= vp.x and toast.end.y <= vp.y,
				"%s %s: toast %s off screen" % [vp, nm, toast])
			scr.close()
		# no window open: back under the resource bar, centred (today's place)
		m.hud.toast(MSG)
		_settle(m, m.cit_ui.gov)
		var tr: Rect2 = m.hud.toast_box.get_global_rect()
		t.check(m.hud.open_screen_rects().is_empty(), "%s: windows still seen open" % vp)
		t.check(absf(tr.get_center().x - vp.x * 0.5) <= 1.0 and tr.position.y < vp.y * 0.3, "%s: toast %s not back at the top centre" % [vp, tr])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## The rule itself, no scene: a window leaving a strip above the menu bar gets the toast centred in it; a strip too
## thin sends it beside the bar.
func test_toast_spot_rule(t) -> void:
	const Hud = preload("res://ui/hud.gd")
	var sz := Vector2(200, 26)
	var bar := Rect2(410, 646, 460, 70)
	var win := Rect2(36, 40, 1208, 560)
	var keep: Array = [win.grow(4), bar.grow(4)]
	var p: Vector2 = Hud._toast_spot([Vector2(540, 610), Vector2(410 - 12 - 200, 668)], sz, keep, Vector2(8, 686))
	t.check(p == Vector2(540, 610), "centred in the strip: %s" % p)
	var thin := Rect2(36, 40, 1208, 590)
	p = Hud._toast_spot([Vector2(540, 618), Vector2(410 - 12 - 200, 668)], sz, [thin.grow(4), bar.grow(4)], Vector2(8, 686))
	t.check(p == Vector2(198, 668), "beside the bar when the strip is thin: %s" % p)
