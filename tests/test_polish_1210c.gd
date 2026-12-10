extends RefCounted
## Lane polish-1210c (QA 12-10 layout leftovers): the Colony overview's Families card shows its whole Immigration
## row (and the pull line under it) without scrolling at 1280x720, 1366x768 and 2560x1440 with citizens on and every
## good in stock; the People screen's "Plan" heading sits on the first line of its 2-line row; the Players panel keeps
## a row's ping + Online in line with the other rows while it asks "Ban for good?" (house name still readable).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Overview = preload("res://ui/overview.gd")
const PeopleScreen = preload("res://ui/people_screen.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Contract = preload("res://ui/contract.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(2560, 1440)]

## A host session with Kick / Move to new PC / Link another PC / Ban on every guest row (as the MP shots).
class FakeHost extends RefCounted:
	signal roster_changed
	signal pings_changed
	var role := "host"
	var code := "CZMY-ADFV"
	var my_pid := 0
	var list: Array = []
	var calls: Array = []
	func players_info() -> Array:
		return list.duplicate(true)
	func kick(pid: int) -> String:
		calls.append(["kick", pid])
		return ""
	func ban(pid: int) -> String:
		calls.append(["ban", pid])
		return ""
	func rotate_code() -> String:
		return code
	func new_claim(pid: int) -> String:
		calls.append(["claim", pid])
		return ""
	func claim_info(_pid: int) -> Dictionary:
		return {}
	func cancel_claim(_pid: int) -> String:
		return ""
	func new_link(pid: int) -> String:
		calls.append(["link", pid])
		return ""
	func link_info(_pid: int) -> Dictionary:
		return {}
	func cancel_link(_pid: int) -> String:
		return ""

# --- helpers (as tests/test_uifix_screens.gd) ------------------------------------------------------------------

static func _sort(n: Node) -> void:
	if n is Container and (n as Control).is_visible_in_tree():
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

static func _layout(n: Node) -> void:
	for i in 3:
		_sort(n)
		for l: Label in n.find_children("*", "Label", true, false):
			l.get_minimum_size()
			l.update_minimum_size()
		_resize(n)
	_sort(n)

static func _resize(n: Node) -> void:
	if n is Control and not (n.get_parent() is Container):
		var c := n as Control
		var b := c.offset_bottom
		c.offset_bottom = b + 1.0
		c.offset_bottom = b
	for ch in n.get_children():
		_resize(ch)

static func _viewport(t, vp: Vector2i) -> SubViewport:
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	return sv

static func _scale(n: Node) -> void:
	for sc in n.find_children("ThemeScaler", "", true, false):
		sc._check()

static func _done(sv: SubViewport, keep: int) -> void:
	sv.get_parent().remove_child(sv)
	sv.free()
	GameTheme.ui_scale = keep

# --- 1: Overview Families card: the Immigration row is on screen -------------------------------------------------

## Citizens on (the Stock key row + family flags, the Resting row) and every good in stock: the tallest middle column.
static func _s3_like_sim():
	var keep: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(4242)
	Sim.citizens_new_worlds = keep
	for r in Defs.RES_COUNT:
		s.colony.stock[r] = 300 + r * 7
	return s

func scene_test_polish_1210c_overview_immigration_row_visible(t) -> void:
	var keep: int = GameTheme.ui_scale
	var s = _s3_like_sim()
	t.check(s.colony.cit != null, "the test world has citizens on")
	for vp: Vector2i in SIZES:
		var sv := _viewport(t, vp)
		var ov = Overview.new()
		sv.add_child(ov)
		_scale(ov)
		ov.open(s)
		var fam: Control = ov.panel.find_child("FamiliesPanel", true, false)
		t.check(fam != null, "%s: the Families card is in the overview" % vp)
		if fam == null:
			_done(sv, keep)
			continue
		fam.refresh(s)
		_layout(ov.root)
		ov._fit()
		_layout(ov.root)
		var body: ScrollContainer = ov.body
		var want: float = ov._cards.get_combined_minimum_size().y
		t.check(want <= body.size.y + 0.5, "%s: the cards need %.0f px, the body shows %.0f (it scrolls)" % [vp, want, body.size.y])
		var bottom := body.get_global_rect().end.y
		for nm in ["Policy_open", "Policy_limited", "Policy_closed", "Pull"]:
			var c: Control = fam.find_child(nm, true, false)
			t.check(c != null and c.is_visible_in_tree(), "%s: %s shown" % [vp, nm])
			if c != null:
				var r := c.get_global_rect()
				t.check(r.end.y <= bottom + 0.5, "%s: %s ends at %.0f, the body is cut at %.0f" % [vp, nm, r.end.y, bottom])
				t.check(r.end.x <= vp.x and r.position.x >= 0.0, "%s: %s %s off screen" % [vp, nm, r])
		var pr: Rect2 = ov.panel.get_global_rect()
		var bar_top: float = vp.y - GameMenuBar.reserve_px(Vector2(vp))
		t.check(pr.position.x >= -0.5 and pr.end.x <= vp.x + 0.5 and pr.end.y <= bar_top + 0.5,
			"%s: overview panel %s on screen above the bar (%.0f)" % [vp, pr, bar_top])
		# the counts keep their font: every Families label is at least the card's smallest (the 17 size class)
		var min_fs := 1 << 30
		for l: Label in fam.find_children("*", "Label", true, false):
			min_fs = mini(min_fs, l.get_theme_font_size(&"font_size"))
		var key_fs: int = (fam.find_child("Births", true, false) as Label).get_theme_font_size(&"font_size")
		t.check(min_fs >= key_fs, "%s: no Families label smaller than before (%d < %d)" % [vp, min_fs, key_fs])
		ov.close()
		_done(sv, keep)

# --- 2: People: "Plan" on the first line --------------------------------------------------------------------------

func scene_test_polish_1210c_people_plan_heading_on_first_line(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var sv := _viewport(t, vp)
		var ps = PeopleScreen.new()
		sv.add_child(ps)
		_scale(ps)
		ps.root.visible = true
		var v: Label = ps.d["plan"]
		PeopleScreen._put(v, "Supplying house: not enough beds (4 for 4 people); in the ring round the landing crate, 7 tiles out")
		_layout(ps.root)
		var head: Label = v.get_parent().find_child("H_plan", false, false)
		t.check(head != null, "%s: the Plan heading is named" % vp)
		if head != null:
			var hr := head.get_global_rect()
			var vr := v.get_global_rect()
			t.check(v.get_line_count() >= 2, "%s: the test plan wraps (%d lines)" % [vp, v.get_line_count()])
			t.check(absf(hr.position.y - vr.position.y) <= 1.0, "%s: Plan heading top %.0f vs its first line %.0f" % [vp, hr.position.y, vr.position.y])
			t.check(hr.size.y < vr.size.y * 0.75, "%s: the heading is one line tall (%.0f of the row's %.0f)" % [vp, hr.size.y, vr.size.y])
			t.check(head.vertical_alignment == VERTICAL_ALIGNMENT_TOP, "%s: heading text at its top" % vp)
		_done(sv, keep)

# --- 3: Players panel: ping / Online column holds during a ban ask ---------------------------------------------

static func _p(pid: int, name: String, ping: int, host := false, me := false) -> Dictionary:
	return {"pid": pid, "name": name, "civ": "House " + name, "color": pid, "online": true, "host": host, "me": me,
		"ping": ping, "banned": false}

static func _x_end(p, pid: int, path: String) -> float:
	return ((p.rows[pid] as Node).get_node(path) as Control).get_global_rect().end.x

func scene_test_polish_1210c_players_ban_ask_keeps_columns(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(2560, 1440)]:
		var sv := _viewport(t, vp)
		var s := FakeHost.new()
		s.list = [_p(0, "Hosty", -1, true, true), _p(1, "Alice", 523), _p(2, "Bob", 521), _p(3, "Cara", 563)]
		var p = PlayersPanel.new()
		sv.add_child(p)
		_scale(p)
		p.open(s)
		_layout(p.root)
		var k := float(GameTheme.ui_scale)
		var st0: Array = []
		var ms0: Array = []
		for pid in [1, 2, 3]:
			st0.append(_x_end(p, pid, "Status"))
			ms0.append(_x_end(p, pid, "Ping/Ms"))
		t.check(absf(st0[0] - st0[1]) <= 1.0 and absf(st0[1] - st0[2]) <= 1.0, "%s: Online lined up before the ask: %s" % [vp, st0])
		p.buttons["ban_2"].pressed.emit()
		_layout(p.root)
		t.check(p.buttons["ban_2"].text == "Ban for good?" and not p.buttons["move_2"].visible and not p.buttons["link_2"].visible,
			"%s: Bob's row asks, Move / Link step aside" % vp)
		for i in 3:
			var pid: int = [1, 2, 3][i]
			t.check(absf(_x_end(p, pid, "Status") - st0[i]) <= 1.0, "%s: row %d Online moved %.0f -> %.0f during the ask" % [vp, pid, st0[i], _x_end(p, pid, "Status")])
			t.check(absf(_x_end(p, pid, "Ping/Ms") - ms0[i]) <= 1.0, "%s: row %d ping moved during the ask" % [vp, pid])
		var civ: Control = (p.rows[2] as Node).get_node("Civ")
		t.check(civ.size.x >= PlayersPanel.ROW_CIV_ART * k - 0.5, "%s: Bob's house name keeps %.0f px (min %.0f)" % [vp, civ.size.x, PlayersPanel.ROW_CIV_ART * k])
		var ban_r: Rect2 = (p.buttons["ban_2"] as Control).get_global_rect()
		t.check(ban_r.end.x <= p.panel.get_global_rect().end.x + 0.5, "%s: Ban for good? inside the panel" % vp)
		# a rebuild mid-ask (pings / roster) keeps the ask and the columns
		s.roster_changed.emit()
		_layout(p.root)
		t.check(p.buttons["ban_2"].text == "Ban for good?" and absf(_x_end(p, 2, "Status") - st0[1]) <= 1.0,
			"%s: after a rebuild Bob still asks, Online at %.0f (was %.0f)" % [vp, _x_end(p, 2, "Status"), st0[1]])
		# asking on another row puts Bob's row back exactly
		p.buttons["ban_3"].pressed.emit()
		_layout(p.root)
		t.check(p.buttons["ban_2"].text == "Ban" and p.buttons["move_2"].visible and p.buttons["link_2"].visible,
			"%s: Bob's row back to plain Ban" % vp)
		for i in 3:
			var pid: int = [1, 2, 3][i]
			t.check(absf(_x_end(p, pid, "Status") - st0[i]) <= 1.0, "%s: row %d Online after the ask moved" % [vp, pid])
		t.check(s.calls.is_empty(), "%s: asking never bans: %s" % [vp, s.calls])
		p.close()
		Contract.unbind_net()
		Contract.me_override = -1
		PlayersPanel.removed_pids.clear()
		_done(sv, keep)
