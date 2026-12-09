extends RefCounted
## Lane charter2 (2026-12-08): the charter follow-ups on top of lanes charter + qol-wp.
## - The built-in Home waypoint through the real game path (place command, construction site, finished hall, signed
##   charter): stays at the crate while the hall is a site, moves to the finished hall, renamed Capital with the
##   charter, can be hidden but not deleted, back at the crate if the hall is ever gone (fire / collapse).
## - The Town Hall can be removed before the charter and not after (the sim refuses the command, the panel says why).
## - The event toast keeps off the open building panel (and the clock card) at 1280x720 and 1920x1080.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const Commands = preload("res://sim/commands.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Explore = preload("res://sim/explore.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const SEED := 4242
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]

static func _sim():
	var s = Sim.new()
	s.new_game(SEED)
	return s

static func _send(s, cmd: Dictionary) -> void:
	cmd["tick"] = s.tick
	s.enqueue(cmd)
	s.step()

## Steps past the sim's own Home sync (Explore.HOME_SYNC_TICKS).
static func _sync(s) -> void:
	for i in Explore.HOME_SYNC_TICKS + 1:
		s.step()

static func _last_event(s) -> String:
	return String(s.events[s.events.size() - 1]) if not s.events.is_empty() else ""

## A Town Hall placed through the place command (a construction site). Returns its id (0 = no spot).
static func _place_hall(s) -> int:
	var c = s.colony
	c.tech.unlock("civics")
	var p: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
	if p.x < 0:
		return 0
	var n0: int = c.buildings.size()
	_send(s, Commands.place(s.tick, Charter.KIND, p.x, p.y))
	return int(c.buildings[n0].id) if c.buildings.size() == n0 + 1 else 0

static func _centre(b) -> Vector2i:
	return Vector2i(posmod(int(b.x) + int(b.w) / 2, Defs.WORLD_W), int(b.y) + int(b.h) / 2)

func test_charter2_home_becomes_capital(t) -> void:
	var s = _sim()
	var c = s.colony
	var e = s.explore
	var crate := Vector2i(posmod(c.home.x, Defs.WORLD_W), c.home.y)
	var h: Dictionary = e.home_wp()
	t.check(not h.is_empty() and h.name == "Home" and Vector2i(int(h.x), int(h.y)) == crate, "new game: Home at the crate %s: %s" % [crate, h])
	var id := _place_hall(s)
	t.check(id != 0, "test setup: no spot for the hall")
	if id == 0:
		return
	var hall = c.building(id)
	_sync(s)
	h = e.home_wp()
	t.check(not hall.done and Vector2i(int(h.x), int(h.y)) == crate, "construction site: Home stays at the crate: %s" % [h])
	c.debug_complete(id)
	_sync(s)
	h = e.home_wp()
	t.check(hall.done and Vector2i(int(h.x), int(h.y)) == _centre(hall) and h.name == "Home", "finished hall: Home at its centre %s: %s" % [_centre(hall), h])
	_send(s, CE.charter(s.tick))
	t.check(Charter.chartered(c), "charter refused: '%s'" % _last_event(s))
	_sync(s)
	h = e.home_wp()
	t.check(h.name == "Capital" and Vector2i(int(h.x), int(h.y)) == _centre(hall), "signed: Capital at the hall: %s" % [h])
	# Hidden, never deleted (through the sim's commands).
	var wid := int(h.id)
	_send(s, Commands.waypoint_hide(s.tick, wid, true))
	_sync(s)
	t.check(bool(e.home_wp().hidden) and int(e.home_wp().id) == wid, "hide: %s" % [e.home_wp()])
	_send(s, Commands.waypoint_delete(s.tick, wid))
	_sync(s)
	t.check(not e.home_wp().is_empty() and int(e.home_wp().id) == wid and e.home_wp().name == "Capital", "delete removed the Capital marker")
	_send(s, Commands.waypoint_hide(s.tick, wid, false))
	t.check(not bool(e.home_wp().hidden), "shown again")
	# The hall gone (the fire / collapse path, sim/hazards.gd): back at the crate, still the Capital (still chartered).
	c._remove_building(hall)
	_sync(s)
	h = e.home_wp()
	t.check(Vector2i(int(h.x), int(h.y)) == crate and h.name == "Capital" and int(h.id) == wid, "hall gone: Capital back at the crate: %s" % [h])
	# A player's own name for it survives the charter swap.
	_send(s, Commands.waypoint_edit(s.tick, wid, "Old Town", int(h.color)))
	_sync(s)
	t.check(e.home_wp().name == "Old Town", "renamed marker kept its name: %s" % e.home_wp().name)

func test_charter2_hall_removal_rule(t) -> void:
	# Before the charter: an ordinary building (refund).
	var s = _sim()
	var c = s.colony
	var id := _place_hall(s)
	t.check(id != 0, "test setup: no spot for the hall")
	if id == 0:
		return
	c.debug_complete(id)
	t.check(not Charter.locked_in(c, c.building(id)), "unsigned hall locked")
	_send(s, Commands.deconstruct(s.tick, id))
	t.check(c.building(id) == null, "unsigned hall not removed: '%s'" % _last_event(s))
	# After the charter: the sim refuses the command (not only the UI).
	var s2 = _sim()
	var c2 = s2.colony
	var id2 := _place_hall(s2)
	c2.debug_complete(id2)
	_send(s2, CE.charter(s2.tick))
	t.check(Charter.chartered(c2) and Charter.locked_in(c2, c2.building(id2)), "signed hall not locked")
	t.check(c2.deconstruct(id2) == Charter.LOCKED_REASON, "colony.deconstruct allowed it")
	_send(s2, Commands.deconstruct(s2.tick, id2))
	t.check(c2.building(id2) != null and Charter.hall_done(c2), "signed hall removed")
	t.check(_last_event(s2) == "Can't remove that: the town charter was signed here.", "event: '%s'" % _last_event(s2))
	# Other buildings still come down after the charter.
	var p: Vector2i = Sandbox._spot(s2, "shelter", c2.home)
	var sid: int = c2.place_checked("shelter", p.x, p.y) if p.x >= 0 else 0
	if sid != 0:
		c2.debug_complete(sid)
		_send(s2, Commands.deconstruct(s2.tick, sid))
		t.check(c2.building(sid) == null, "a shelter can't be removed after the charter: '%s'" % _last_event(s2))

# --- the panel hint and the toast at 1280x720 and 1920x1080 ----------------------------------------------------------

func _main_at(t, vp: Vector2i):
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "charter2_saves/"
	m.worlds_dir = t.tmp_dir + "charter2_worlds/"
	sv.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()
	m.set_hand("")
	return m

static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

func _settle(m) -> void:
	for i in 4:
		for r in [m.hud_colony.root, m.hud_survival.root, m.hud.root]:
			_sort(r)
		var card: Control = m.hud_survival._card
		card.size = card.size.max(card.get_combined_minimum_size())
		m.hud_colony._place_panel()
		m.hud._place_toast()

func scene_test_charter2_toast_clear_of_panel(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		var s = m.sim
		var c = s.colony
		c.tech.unlock("civics")
		var p: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var id: int = c.place_checked(Charter.KIND, p.x, p.y) if p.x >= 0 else 0
		t.check(id != 0, "%s: test setup: no hall" % vp)
		if id == 0:
			m.queue_free()
			continue
		c.debug_complete(id)
		m.hud_colony.show_building(s, id)
		t.check(m.hud_colony._hint.text.begins_with("Hold left click to remove"), "%s: unsigned hint '%s'" % [vp, m.hud_colony._hint.text])
		_send(s, CE.charter(s.tick))
		m.hud_colony.show_building(s, id)
		t.check(m.hud_colony._hint.visible and m.hud_colony._hint.text.contains("The town charter was signed here"), "%s: signed hint '%s'" % [vp, m.hud_colony._hint.text])
		for i in 3:
			m._process(0.3)
		m.hud_colony.show_building(s, id)
		m.hud.toast("The town charter is signed. The town's money is the %s (%s)." % [Charter.currency_name(c), Charter.currency_symbol(c)])
		_settle(m)
		var panel: Rect2 = m.hud_colony.panel.get_global_rect()
		var toast: Rect2 = m.hud.toast_box.get_global_rect()
		var card: Rect2 = m.hud_survival.card_rect()
		t.check(m.hud_colony.panel.visible and m.hud.toast_box.visible and panel.has_area(), "%s: no panel / toast" % vp)
		t.check(not toast.intersects(panel), "%s: toast %s covers the building panel %s" % [vp, toast, panel])
		t.check(not card.has_area() or not toast.intersects(card), "%s: toast %s covers the clock card %s" % [vp, toast, card])
		t.check(toast.position.x >= 0 and toast.end.x <= vp.x and toast.end.y <= vp.y, "%s: toast %s off screen" % [vp, toast])
		# Panel closed: the toast goes back to the top centre.
		m.hud_colony.panel.visible = false
		_settle(m)
		toast = m.hud.toast_box.get_global_rect()
		t.check(absf(toast.get_center().x - vp.x * 0.5) <= 1.0 and not toast.intersects(card), "%s: toast %s not back at the centre" % [vp, toast])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep
