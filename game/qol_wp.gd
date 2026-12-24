extends RefCounted
## lane qol-wp (DESIGN "Owen's requests, 2026-12-06 evening": Waypoints, Coordinates). Two per-frame chores for
## main.gd, both allocation-free when nothing changed (main: `qol_wp.update(self)` once a frame):
##  - Death waypoint toggle: Options "Last knocked out" (ui/settings.gd `death_waypoint`, default on; read
##    defensively, a missing field = on) -> the sim's flag (explore.ko_auto) through the waypoint command
##    op "ko_auto". Sent once per difference (a new / loaded sim resets it), never every frame.
##  - Coordinates (Surveying researched): the hero's tile and the cursor's tile (world, or the map view's
##    cursor while the map is open) on the HUD's clock card. The text is rebuilt only when a tile changes.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Explore = preload("res://sim/explore.gd")
const MeView = preload("res://game/me_view.gd")

const DEATH_KEY := &"death_waypoint"
const SURVEY := Explore.SURVEY_TECH

var _sid := 0                 # instance id of the sim the state below belongs to
var _ko_sent := -1            # last ko_auto value sent to that sim (-1 none)
var _want_seen := -1          # MP: the Options value last acted on (-1 = not since attach)
var _on := false              # coordinates line shown
var _hero := Vector2i(-1, -1)
var _cur := Vector2i(-1, -1)
var _map := false
var _shown := false           # lane v021-topbar: the line is up (the M map, or the mouse over the clock card)
var text := ""                # the line as last set (tests)

func update(m) -> void:
	var s = m.sim
	if s == null:
		return
	var sid: int = s.get_instance_id()
	if sid != _sid:
		_sid = sid
		_ko_sent = -1
		_want_seen = -1
		_on = false
		_hero = Vector2i(-1, -1)
		text = ""
		m.hud_survival.set_coords("")
	_sync_death(m, s)
	_coords(m, s)

## The Options toggle -> the sim (one command per change; the flag is saved and hashed in the sim).
func _sync_death(m, s) -> void:
	var v = m.settings.get(DEATH_KEY) if m.settings != null else null
	var want := true if v == null else bool(v)
	if MeView.is_mp(s):
		_sync_death_mp(s, want, MeView.explore(s, my_pid(m)).ko_auto)
		return
	var have: bool = s.explore.ko_auto
	if want == have:
		_ko_sent = -1
		return
	var wi := 1 if want else 0
	if wi == _ko_sent:
		return                # already queued: applies at the next tick (also while paused it waits there)
	_ko_sent = wi
	s.enqueue(Commands.waypoint_ko_auto(s.tick, want))

## MP-VIEW (research/multiplayer-stage2.md section 5): in a shared world the flag is MY Explore's (PLAYER scope) and is
## sent ONCE on attach (if it differs) and once per Options change, never by a per-frame compare: a compare against a
## flag in flight (or another player's) is the ping-pong bug class. Single player keeps the path above.
func _sync_death_mp(s, want: bool, have: bool) -> void:
	var wi := 1 if want else 0
	if wi == _want_seen:
		return
	_want_seen = wi
	if want != have:
		_ko_sent = wi
		s.enqueue(Commands.waypoint_ko_auto(s.tick, want))

## MY pid: the owning main's `me` (lane M pushes it; absent = 0).
static func my_pid(m) -> int:
	var v = m.get("me")
	return int(v) if v != null else 0

func _coords(m, s) -> void:
	var mp: bool = MeView.is_mp(s)
	var me := my_pid(m) if mp else 0
	var mc = MeView.colony(s, me) if mp else s.colony
	var on: bool = mc != null and mc.tech.unlocked(SURVEY)
	if not on:
		if _on:
			_on = false
			text = ""
			m.hud_survival.set_coords("")
			_relayout(m)
		return
	var h: Vector2i = MeView.hero_tile(s, me) if mp else s.hero_tile()
	if MeView.eye.x >= 0:
		h = MeView.eye   # SPACE: my hero is on another planet: from where I look
	h.x = posmod(h.x, Defs.WORLD_W)
	var sp: Vector2 = m._mouse_pos()
	var in_map: bool = m.map_view.visible
	var c: Vector2i
	if in_map:
		var mv = m.map_view
		var ppt: float = mv.ppt
		c = Vector2i(posmod(floori(float(mv.mcx) + (sp.x - mv.size.x * 0.5) / ppt), Defs.WORLD_W),
			floori(float(mv.mcy) + (sp.y - mv.size.y * 0.5) / ppt))
	else:
		var half: Vector2 = m.get_viewport().get_visible_rect().size * 0.5
		var z := float(m.zoom)
		var wx: float = m.camera.position.x + (sp.x - half.x) / z + float(m.chunks.origin_x)
		var wy: float = m.camera.position.y + (sp.y - half.y) / z + float(m.chunks.origin_y)
		c = Vector2i(posmod(floori(wx / Defs.TILE_PX), Defs.WORLD_W), floori(wy / Defs.TILE_PX))
	c.y = clampi(c.y, 0, Defs.WORLD_H - 1)
	# lane v021-topbar (Owen: the top was cluttered): the two lines show on the M map (where you plan trips and
	# read waypoints) or while the mouse is over the clock card; the town view keeps the card at name + clock.
	var hs = m.hud_survival
	var shown: bool = in_map or (hs.has_method("card_rect") and hs.card_rect().has_point(sp))
	if shown != _shown:
		_shown = shown
		if hs.has_method("show_coords"):
			hs.show_coords(shown)
		_relayout(m)
	if _on and h == _hero and c == _cur and in_map == _map:
		return
	var was_on := _on
	_on = true
	_hero = h
	_cur = c
	_map = in_map
	text = line(h, c)
	m.hud_survival.set_coords(text)
	if not was_on:
		_relayout(m)

## Lane qol: the clock card changed height (coordinates line on / off): command mode's bar may need to move under it.
static func _relayout(m) -> void:
	var cm = m.get("command")
	if cm != null and cm.is_active():
		cm.call_deferred("_layout")

## "You 1234, 567" over "Cursor 1240, 560" (same numbers the console's /tp takes). Two lines (v0.1.5): on one
## line (~181 art px) the clock card ran into the resource bar once every good shows (3 chip rows, ~316 art px).
static func line(hero: Vector2i, cursor: Vector2i) -> String:
	return "You %d, %d\nCursor %d, %d" % [hero.x, hero.y, cursor.x, cursor.y]
