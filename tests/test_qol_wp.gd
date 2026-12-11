extends RefCounted
## Lane qol-wp: deletable waypoints (KO one included), the death-waypoint toggle (sim flag + main's Options
## sync), the built-in Home / Capital marker, the Surveying tech and the coordinates UI (HUD line, dialog X / Y).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Explore = preload("res://sim/explore.gd")
const Tech = preload("res://sim/tech.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const WaypointDialog = preload("res://ui/waypoint_dialog.gd")
const QolWp = preload("res://game/qol_wp.gd")
const TechScreen = preload("res://ui/tech_screen.gd")

class FakeSettings extends RefCounted:
	var death_waypoint := false

func _sim():
	var s = Sim.new()
	s.new_game(515151)
	return s

static func _ko(s) -> Dictionary:
	for w in s.explore.waypoints:
		if w.auto == "ko":
			return w
	return {}

static func _knock(s) -> void:
	s.hero_down = 0
	s.hero_guard = 0
	s.hero_hp = Defs.HERO_HP
	s.hurt_hero(100000, "a test")

static func _wp_cmds(s, op: String) -> Array:
	var out: Array = []
	for c in s._queue:
		if c.get("type") == "waypoint" and c.get("op") == op:
			out.append(c)
	return out

static func _reload(s):
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	var b = Sim.new()
	b.from_dict(d)
	return b

static func _survey(s) -> void:
	s.colony.tech.unlock("surveying")

# --- Delete + death toggle (sim) -------------------------------------------------------------

func test_qolwp_delete_normal_and_ko(t) -> void:
	var s = _sim()
	s.enqueue(Commands.waypoint_add(s.tick, 100, 200, "Lake", 3))
	s.step()
	_knock(s)
	var ko := _ko(s)
	var lake: Dictionary = s.explore.waypoints[-1] if s.explore.waypoints[-1].auto == "" else s.explore.waypoints[-2]
	t.check(not ko.is_empty() and lake.name == "Lake", "setup: ko %s lake %s" % [ko, lake])
	s.enqueue(Commands.waypoint_delete(s.tick, int(lake.id)))
	s.enqueue(Commands.waypoint_delete(s.tick, int(ko.id)))
	s.step()
	t.check(s.explore.waypoint(int(lake.id)).is_empty(), "normal waypoint not deleted")
	t.check(_ko(s).is_empty(), "KO waypoint not deleted")
	t.check(not s.explore.home_wp().is_empty(), "Home went with them")
	# The dialog offers Delete for the KO one (and not for Home).
	_knock(s)
	var d = WaypointDialog.new()
	d.open_edit(s, int(_ko(s).id))
	t.check(d.delete_btn.visible, "dialog hides Delete for the KO waypoint")
	d.press_delete()
	d.press_delete()
	t.check(_wp_cmds(s, "delete").size() == 1, "dialog Delete (twice) did not send a delete")
	s.step()
	t.check(_ko(s).is_empty(), "dialog delete did not remove the KO waypoint")
	d.free()

func test_qolwp_death_toggle_off_and_on(t) -> void:
	var s = _sim()
	_knock(s)
	t.check(not _ko(s).is_empty() and s.explore.ko_auto, "default: a KO makes the waypoint")
	s.enqueue(Commands.waypoint_ko_auto(s.tick, false))
	s.step()
	t.check(not s.explore.ko_auto, "flag not switched off")
	t.check(_ko(s).is_empty(), "switching off did not remove the old KO waypoint")
	_knock(s)
	t.check(s.hero_down > 0 and _ko(s).is_empty(), "off: a knock-out still made a waypoint")
	s.enqueue(Commands.waypoint_ko_auto(s.tick, true))
	s.step()
	_knock(s)
	t.check(s.explore.ko_auto and not _ko(s).is_empty(), "on again: no KO waypoint")

func test_qolwp_death_flag_save_load_hash(t) -> void:
	var s = _sim()
	var h_on: Array = s.explore.canonical()
	s.enqueue(Commands.waypoint_ko_auto(s.tick, false))
	s.step()
	t.check(JSON.stringify(s.explore.canonical()) != JSON.stringify(h_on), "the flag is not in canonical()")
	var b = _reload(s)
	t.check(not b.explore.ko_auto, "flag lost on load")
	t.check(b.state_hash() == s.state_hash(), "hash differs after load: %d vs %d" % [b.state_hash(), s.state_hash()])
	for i in 40:
		s.step()
		b.step()
	t.check(b.state_hash() == s.state_hash(), "hash drifts 40 ticks after load")
	# Older save (no ko_auto key): on.
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	d.explore.erase("ko_auto")
	var c = Sim.new()
	c.from_dict(d)
	t.check(c.explore.ko_auto, "old save without the key did not default on")

func test_qolwp_main_sync_sends_once(t) -> void:
	# game/qol_wp.gd's toggle half against a stand-in main (no tree).
	var s = _sim()
	var m := {"sim": s, "settings": FakeSettings.new()}
	var q = QolWp.new()
	q._sync_death(m, s)
	q._sync_death(m, s)
	t.check(_wp_cmds(s, "ko_auto").size() == 1, "sent %d ko_auto commands for one change" % _wp_cmds(s, "ko_auto").size())
	s.step()
	t.check(not s.explore.ko_auto, "the command did not reach the sim")
	q._sync_death(m, s)
	t.check(_wp_cmds(s, "ko_auto").size() == 0, "sent again once in step")
	m.settings = null            # field missing (sibling branch not merged) = on
	q._sync_death(m, s)
	var c := _wp_cmds(s, "ko_auto")
	t.check(c.size() == 1 and bool(c[0].on), "missing setting did not mean on: %s" % [c])

# --- Home marker ---------------------------------------------------------------------------

func test_qolwp_home_new_game(t) -> void:
	var s = _sim()
	var h: Dictionary = s.explore.home_wp()
	t.check(not h.is_empty(), "no Home waypoint on a new game")
	var home: Vector2i = s.colony.home
	t.check(int(h.x) == home.x and int(h.y) == home.y and h.name == "Home" and not h.hidden, "Home: %s at crate %s" % [h, home])
	var id := int(h.id)
	s.enqueue(Commands.waypoint_delete(s.tick, id))
	s.step()
	t.check(not s.explore.waypoint(id).is_empty(), "Home was deleted")
	s.enqueue(Commands.waypoint_hide(s.tick, id, true))
	s.enqueue(Commands.waypoint_edit(s.tick, id, "Base", 6, Vector2i(5, 5)))
	s.step()
	var w: Dictionary = s.explore.waypoint(id)
	t.check(w.hidden and int(w.color) == 6 and w.name == "Base", "hide / recolour / rename: %s" % [w])
	t.check(int(w.x) == home.x and int(w.y) == home.y, "an edit moved Home: %s" % [w])
	var d = WaypointDialog.new()
	d.open_edit(s, id)
	t.check(d.hide_btn.visible and not d.delete_btn.visible, "dialog: Home shows Delete")
	d.free()
	for i in 35:
		s.step()
	t.check(s.explore.waypoint(id).name == "Base", "sync renamed a player-named Home")

func test_qolwp_home_old_save(t) -> void:
	var s = _sim()
	for i in 5:
		s.step()
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	var keep: Array = []
	for w in d.explore.waypoints:
		if w.auto != "home":
			keep.append(w)
	d.explore.waypoints = keep
	var b = Sim.new()
	b.from_dict(d)
	var h: Dictionary = b.explore.home_wp()
	t.check(not h.is_empty() and int(h.x) == b.colony.home.x and int(h.y) == b.colony.home.y, "old save: Home %s" % [h])
	d.erase("explore")             # an even older save (no exploration data at all)
	var c = Sim.new()
	c.from_dict(d)
	t.check(not c.explore.home_wp().is_empty(), "pre-mapfog save: no Home")
	var r = _reload(s)             # a save that has it: unchanged, same hash
	t.check(r.state_hash() == s.state_hash(), "round trip with Home changed the hash")

func test_qolwp_home_follows_hall_and_charter(t) -> void:
	var s = _sim()
	var e = s.explore
	var home: Vector2i = s.colony.home
	var hall := {"id": 99999, "kind": "town_hall", "x": home.x + 20, "y": home.y + 4, "w": 4, "h": 3, "done": false}
	s.colony.buildings.append(hall)
	e.sync_home(s)
	t.check(int(e.home_wp().x) == home.x, "moved to an unfinished hall")
	hall.done = true
	var v: int = e.version
	e.sync_home(s)
	var h: Dictionary = e.home_wp()
	t.check(int(h.x) == posmod(home.x + 22, Defs.WORLD_W) and int(h.y) == home.y + 5 and e.version > v, "not at the hall centre: %s" % [h])
	v = e.version
	e.sync_home(s)
	t.check(e.version == v, "a no-change sync bumped the version")
	s.colony.buildings.erase(hall)
	e.sync_home(s)
	t.check(int(e.home_wp().x) == home.x and int(e.home_wp().y) == home.y, "hall gone: not back at the crate")
	# Charter: renamed Capital by the sim's own periodic check.
	var why: String = Sandbox.charter(s)
	t.check(why == "", "charter refused: %s" % why)
	for i in Explore.HOME_SYNC_TICKS + 1:
		s.step()
	t.check(e.home_wp().name == "Capital", "not renamed after the charter: %s" % e.home_wp().name)

# --- Surveying + coordinates -------------------------------------------------------------------

func test_qolwp_surveying_tech(t) -> void:
	var tech = Tech.new()
	var n: Dictionary = tech.node("surveying")
	t.check(not n.is_empty(), "no surveying node")
	if n.is_empty():
		return
	t.check(int(n.cost) <= 20 and n.req.is_empty() and int(n.col) == 0, "not cheap / early: %s" % [n])
	t.check(tech.available("surveying"), "not researchable at the start")
	t.check(tech.set_current("surveying") == "", "can't start it")
	tech.add_points(int(n.cost))
	t.check(tech.unlocked("surveying"), "not done after its cost in points")
	t.check(TechScreen.node_tex("surveying") != null, "no tech-screen icon")
	var s = _sim()
	t.check(not Explore.coords_on(s), "coordinates on before Surveying")
	_survey(s)
	t.check(Explore.coords_on(s), "coordinates off after Surveying")

func test_qolwp_dialog_xy_add_and_move(t) -> void:
	var s = _sim()
	var d = WaypointDialog.new()
	d.open_new(s, 50, 60)
	t.check(not d.xy_row.visible, "X / Y row shown before Surveying")
	d.close()
	_survey(s)
	d.open_new(s, 50, 60)
	t.check(d.xy_row.visible and d.x_edit.text == "50" and d.y_edit.text == "60", "X / Y row: %s %s" % [d.x_edit.text, d.y_edit.text])
	d.x_edit.text = "-5"
	d.y_edit.text = "999999"
	d.edit.text = "Far"
	d.save()
	var add := _wp_cmds(s, "add")
	t.check(add.size() == 1, "save sent %d adds" % add.size())
	s.step()
	var w: Dictionary = s.explore.waypoints[-1]
	t.check(w.name == "Far" and int(w.x) == Defs.WORLD_W - 5 and int(w.y) == Defs.WORLD_H - 1, "typed coords (wrap + clamp): %s" % [w])
	d.open_edit(s, int(w.id))
	d.x_edit.text = str(Defs.WORLD_W + 7)
	d.y_edit.text = "-3"
	d.save()
	s.step()
	w = s.explore.waypoint(int(w.id))
	t.check(int(w.x) == 7 and int(w.y) == 0 and w.name == "Far", "edit did not move it: %s" % [w])
	d.open_edit(s, int(s.explore.home_wp().id))
	t.check(not d.x_edit.editable and not d.y_edit.editable and not d.delete_btn.visible, "Home's X / Y editable or Delete shown")
	d.free()

func scene_test_qolwp_hud_coords_line(t) -> void:
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "qolwp_saves/"
	m.worlds_dir = t.tmp_dir + "qolwp_worlds/"
	t.root.add_child(m)
	var s = m.sim
	m._process(0.016)
	var lab = m.hud_survival.coords_label
	t.check(not lab.visible, "coordinates line shown before Surveying")
	_survey(s)
	m._process(0.016)
	var h: Vector2i = s.hero_tile()
	var q: String = m.qol_wp.text
	t.check(q.begins_with("You %d, %d" % [posmod(h.x, Defs.WORLD_W), h.y]) and q.contains("Cursor"), "line: '%s' hero %s" % [q, h])
	m.mouse_override = m.get_viewport().get_visible_rect().size * 0.5     # the cursor on the hero
	m._process(0.016)
	t.check(m.qol_wp.text.ends_with("Cursor %d, %d" % [posmod(h.x, Defs.WORLD_W), h.y]), "cursor on the hero: '%s'" % m.qol_wp.text)
	# lane v021-topbar: the town view keeps the card at name + clock; the line shows with the mouse over the card
	var card: Rect2 = m.hud_survival.card_rect()
	var vp: Vector2 = m.get_viewport().get_visible_rect().size
	t.check(card.size.x > 0 and card.size.x < vp.x * 0.4 and card.size.y < vp.y * 0.4, "clock card %s on a %s screen" % [card, vp])
	var off: Vector2 = card.end + Vector2(40, 40)          # just past the card's corner (the screen centre is the hero)
	m.mouse_override = off
	m._process(0.016)
	t.check(not lab.visible, "coordinates up in the town view with the mouse off the card (%s, card %s)" % [off, card])
	m.mouse_override = m.hud_survival.card_rect().get_center()
	m._process(0.016)
	t.check(lab.visible and lab.text.begins_with("You "), "mouse on the card: no coordinates ('%s')" % lab.text)
	m.mouse_override = m.hud_survival.card_rect().end + Vector2(40, 40)
	m._process(0.016)
	t.check(not lab.visible, "coordinates stayed up after the mouse left the card (card %s)" % m.hud_survival.card_rect())
	var before: String = m.qol_wp.text
	m._process(0.016)
	t.check(m.qol_wp.text == before, "text changed with nothing moving")
	m.hud_hidden = true
	m._process(0.016)
	t.check(not m.hud_survival.visible, "F1 left the coordinates up")
	m.hud_hidden = false
	m.open_map()
	m._process(0.016)
	t.check(m.hud_survival.visible and lab.visible, "coordinates hidden on the map")
	m.queue_free()
