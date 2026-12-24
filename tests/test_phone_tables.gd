extends RefCounted
## Lane phone-tables: windows with tables in too little room, measured on the real built screens and pressed with real
## clicks. First the host's Players panel: many players, linked PCs and codes in a window lower than the list.

const GameTheme = preload("res://ui/game_theme.gd")
const WholeRows = preload("res://ui/whole_rows.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const PE = preload("res://tests/test_polish_1210e.gd")
const SP = preload("res://tests/test_server_panel.gd")
const Look = preload("res://tests/phone_look.gd")
const WINDOWS := [Vector2i(1024, 768), Vector2i(1280, 720), Vector2i(640, 360), Vector2i(393, 852), Vector2i(360, 740)]

func _none(t, bad: Array, what: String) -> void:
	t.check(bad.is_empty(), "%s: %s" % [what, bad.slice(0, 5)])

# --- The host's Players panel -------------------------------------------------------------------------------------

## A server's host with `n` players, all online. Every second one has two linked PCs, and one waits for a third.
static func hosts(n: int):
	var f = SP.AdminSession.new()
	f.role = "host"
	f.my_pid = 0
	f.list = []
	for i in n:
		f.list.append(PE._p(i, ["Maximiliana Oak", "Bartholomew Finch", "Wilhelmina Stone", "Al"][i % 4], 0 if i == 0 else 40 + i, i == 0, i == 0))
		if i % 2 == 0:
			f.pcs[i] = [{"id": "1a2b3c%02d" % i, "added": 0, "linked": 1765000000, "online": true}, {"id": "5e6f7a%02d" % i, "added": 0, "linked": 1765000000, "online": false}]
	f.links[0] = {"code": "LINK-0002", "expires": int(Time.get_unix_time_from_system()) + 80000}
	return f

static func _lay(p) -> void:
	for i in 3:
		PE._scale(p)
		PE._layout(p.root)
		if p.has_method("_fit_tall"):      # deferred in the game: a headless test has no frames
			p._fit_tall()
	PE._layout(p.root)
	WholeRows.flush()

func scene_test_pt_players_panel_stays_on_the_screen(t) -> void:
	var was := GameTheme.ui_scale
	for vp: Vector2i in WINDOWS:
		for n: int in [1, 6, 12]:
			var sv: SubViewport = PE._viewport(t, vp)
			var p = PlayersPanel.new()
			sv.add_child(p)
			PE._scale(p)
			var f = hosts(n)
			p.open(f)
			_lay(p)
			var what := "%s, %d players" % [vp, n]
			var screen := Rect2(Vector2.ZERO, Vector2(vp))
			t.check(p.rows.size() == n, "%s: a row each (%d)" % [what, p.rows.size()])
			t.check(screen.grow(0.5).encloses(p.panel.get_global_rect()), "%s: the panel is inside the window: %s" % [what, p.panel.get_global_rect()])
			var x := p.root.find_child("Close", true, false) as Button
			for c: Control in x.get_parent().get_children():
				if c is Label or c is Button:
					t.check(screen.encloses(c.get_global_rect()), "%s: '%s' of the title row is on the screen: %s" % [what, c.get("text"), c.get_global_rect()])
			_none(t, Look.past(p.root, vp.x), what + ": nothing past the sides")
			_none(t, Look.over(p.panel), what + ": nothing over anything else")
			var lost: Array = []
			for key in p.buttons:
				var b: Button = p.buttons[key]
				if not b.is_visible_in_tree():
					continue
				_show(p, b)
				if not _seen(p, b, screen):
					lost.append("%s %s" % [key, b.get_global_rect()])
			_none(t, lost, what + ": every button can be brought on the screen")
			if n > 1:
				_press(t, sv, p, "kick_%d" % (n - 1), what)
				t.check(f.calls == [["kick", n - 1]], "%s: Kick on the last row: %s" % [what, f.calls])
			_press(t, sv, p, "stop", what)
			t.check((p.buttons["stop"] as Button).text == "Stop for everyone?", what + ": Stop server asks first")
			t.check(screen.grow(0.5).encloses(p.panel.get_global_rect()) and screen.encloses(x.get_global_rect()), "%s: asked, still inside: %s" % [what, p.panel.get_global_rect()])
			Rig.click_at(sv, x.get_global_rect().get_center())
			t.check(not p.is_open(), what + ": a click on Close closes it")
			PE._done(sv, was)

## The same window made lower, then high again: the scroll comes and goes, and the panel is what a fresh one is.
func scene_test_pt_players_panel_scrolls_only_when_too_tall(t) -> void:
	var was := GameTheme.ui_scale
	var got: Array = []
	for first: Vector2i in [Vector2i(1920, 1080), Vector2i(1024, 768)]:
		var sv: SubViewport = PE._viewport(t, first)
		var p = PlayersPanel.new()
		sv.add_child(p)
		PE._scale(p)
		p.open(hosts(12))
		_lay(p)
		t.check(p.page_scroll != null and not p.phone, "%s: 12 players scroll" % first)
		p.session.list = p.session.list.slice(0, 2)
		p.session.roster_changed.emit()
		sv.size = Vector2i(1920, 1080)
		_lay(p)
		t.check(p.page_scroll == null and p.list_box.get_parent() == p.panel.get_child(0), "%s then two players in a big window: no scroll left" % first)
		got.append(Look.leaves(p.panel).map(func(c): return [String(c.get("text")), c.get_global_rect()]))
		PE._done(sv, was)
	t.check(got[0] == got[1], "every word and button at the same place (%d and %d)" % [got[0].size(), got[1].size()])

static func _show(p, b: Control) -> void:
	if p.page_scroll != null and p.page_scroll.is_ancestor_of(b):
		p.page_scroll.ensure_control_visible(b)
		_lay(p)

static func _seen(p, b: Control, screen: Rect2) -> bool:
	var r := b.get_global_rect()
	return screen.encloses(r) and (p.page_scroll == null or not p.page_scroll.is_ancestor_of(b) or p.page_scroll.get_global_rect().grow(0.5).encloses(r))

func _press(t, sv: SubViewport, p, key: String, what: String) -> void:
	var b: Button = p.buttons[key]
	_show(p, b)
	t.check(_seen(p, b, Rect2(Vector2.ZERO, Vector2(sv.size))), "%s: %s is whole on the screen: %s" % [what, key, b.get_global_rect()])
	Rig.click_at(sv, b.get_global_rect().get_center())
	_lay(p)
