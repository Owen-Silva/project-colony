extends PanelContainer
## The alarm card for a civilization's army standing at my town: "Kaekhe's army is here: 14 soldiers" and a Show
## button that moves the camera to it. One row per army, up while it is there (CivWar.St.HERE), gone when it leaves.
## SPACE: it looks at my towns on every planet that is awake. An army on one I am not looking at names the planet, and
## Show turns my screen to that planet first (`turn_fn`).
## Read only: the head count is the Raids tab's (CivHosts). Bandits never get a row here. main.gd makes it, inside the
## HUD, and answers `show_army`; ui/hud.gd places it (place_banner) and hides it under full screens.

signal show_army(tx: int, ty: int)

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const CivHosts = preload("res://game/civ_hosts.gd")
const Contract = preload("res://ui/contract.gd")
const MeView = preload("res://game/me_view.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const MAX_ROWS := 3
const CHECK_S := 0.25

var sim_fn: Callable                 # () -> the sim, or null
var me_fn: Callable                  # () -> my player id
var uni_fn: Callable                 # SPACE: () -> the Universe; not set = only the planet on screen
var turn_fn: Callable                # SPACE: (planet id) -> true when that planet is on screen now
var hud = null
var col: VBoxContainer
var _t := 0.0
var _said: Array = []                # [[planet, civ, text]] as drawn
var _two := 0.0                      # how wide the words are when a long line is broken in two
var _sizes: Array = []
var _sizes_of: Array = []            # what _sizes was measured for

func _init() -> void:
	name = "ArmyBanner"
	theme_type_variation = &"GameTooltip"
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	col = VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(col)

## host_info of the armies standing at player `me`'s town now.
static func here(sim, me: int) -> Array:
	if sim == null or not CivHosts.any(sim):
		return []
	return CivHosts.trips(sim, me).filter(func(h): return int(h.state) == CivWar.St.HERE and int(h.soldiers) > 0)

static func words(sim, me: int, info: Dictionary) -> String:
	var n := int(info.soldiers)
	return "%s's army is here: %d soldier%s" % [Contract.civ_title(sim, int(info.civ), MeView.trade(sim, me)), n, "" if n == 1 else "s"]

## The same army while I look at another planet.
static func words_far(sim, me: int, info: Dictionary, planet: String) -> String:
	var n := int(info.soldiers)
	return "%s's army is near your town on %s: %d soldier%s" % [Contract.civ_title(sim, int(info.civ), MeView.trade(sim, me)), planet, n, "" if n == 1 else "s"]

## [[planet id, its sim]]: the one on screen first, then the others that are awake.
func _worlds() -> Array:
	var s = sim_fn.call() if sim_fn.is_valid() else null
	if s == null:
		return []
	var u = uni_fn.call() if uni_fn.is_valid() else null
	if u == null or not u.has_away():
		return [[0, s]]
	var out: Array = [[u.id_of(s), s]]
	for id: int in u.ids:
		if u.bodies[id] != s:
			out.append([id, u.bodies[id]])
	return out

## The tile its first living squad leader stands on; where they come in when none is on the map.
static func spot(sim, info: Dictionary) -> Vector2i:
	var a = sim.army
	if a != null:
		for sq in info.squads:
			if not a.squads.is_live(int(sq)):
				continue
			var u := int(a.squads.leader[int(sq)])
			if u >= 0 and int(a.state[u]) != AD.St.FREE:
				return Vector2i(posmod(int(a.x[u]) / AD.SUB, Defs.WORLD_W), int(a.y[u]) / AD.SUB)
	return Vector2i(int(info.edge[0]), int(info.edge[1]))

## The card's size [every line in one piece, long lines broken in two]. Measured when the words or the text size change.
func sizes() -> Array:
	if col.get_child_count() == 0:
		return [Vector2.ZERO, Vector2.ZERO]
	var first: Label = col.get_child(0).get_node("Words")
	var now := [_said, GameTheme.ui_scale, first.get_theme_font_size(&"font_size")]
	if now == _sizes_of:
		return _sizes
	_sizes_of = now
	var widest := 0.0
	for r in col.get_children():
		var l: Label = r.get_node("Words")
		widest = maxf(widest, l.get_theme_font(&"font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x)
	_two = ceilf(widest * 0.6)
	break_lines(false)
	_sizes = [get_combined_minimum_size()]
	break_lines(true)
	_sizes.append(get_combined_minimum_size())
	return _sizes

func break_lines(on: bool) -> void:
	var w := _two if on else 0.0
	for r in col.get_children():
		var l: Label = r.get_node("Words")
		if l.custom_minimum_size.x == w:
			continue
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if on else TextServer.AUTOWRAP_OFF
		l.custom_minimum_size.x = w
		if on:                               # as the toast: a Label breaks its lines at the width it has now
			l.size = Vector2(w, l.size.y)
		l.update_minimum_size()

func _process(delta: float) -> void:
	_t -= delta
	if _t <= 0.0:
		_t = CHECK_S
		refresh()
	if not _said.is_empty() and hud != null:
		hud.place_banner(self)

func refresh() -> void:
	var me := int(me_fn.call()) if me_fn.is_valid() else 0
	var now: Array = []
	var sims := {}
	var all := _worlds()
	for w in all:
		for h in here(w[1], me):
			if now.size() < MAX_ROWS:
				now.append([int(w[0]), int(h.civ), words(w[1], me, h) if w[1] == all[0][1] else words_far(w[1], me, h, uni_fn.call().body_name(w[0]))])
				sims[w[0]] = w[1]
	if now == _said:
		return
	var same := now.size() == _said.size()
	for i in now.size():
		same = same and int(now[i][0]) == int(_said[i][0]) and int(now[i][1]) == int(_said[i][1])
	_said = now
	if now.is_empty():
		visible = false
	if same:                                 # only the head count moved: the buttons stay (one may be held down)
		for i in now.size():
			(col.get_child(i).get_node("Words") as Label).text = String(now[i][2])
		return
	for c in col.get_children():
		col.remove_child(c)
		c.queue_free()
	for r in now:
		_row(sims[r[0]], int(r[0]), int(r[1]), String(r[2]))

func _row(s, planet: int, cid: int, text: String) -> void:
	var row := HBoxContainer.new()
	row.name = "Army_%d" % cid if planet == 0 else "Army_%d_%d" % [planet, cid]
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_sep(row, 5)
	col.add_child(row)
	var bar := ColorRect.new()                # the civilization's own colour, as on its flag and in the Raids tab
	bar.color = CivHosts.color(s, cid)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(bar, Vector2(3, 0))
	row.add_child(bar)
	var l := Label.new()
	l.name = "Words"
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GameTheme.set_font(l, 1)
	row.add_child(l)
	var b := Button.new()
	b.name = "Show"
	b.text = "Show"
	b.theme_type_variation = &"GameButton"
	b.focus_mode = Control.FOCUS_NONE
	GameTheme.set_font(b, 1)
	GameTheme.set_min(b, Vector2(36, 16))
	b.pressed.connect(_show.bind(planet, cid))
	row.add_child(b)

func _show(planet: int, cid: int) -> void:
	var me := int(me_fn.call())
	for w in _worlds():
		if int(w[0]) != planet:
			continue
		for h in here(w[1], me):
			if int(h.civ) == cid:
				if w[1] != sim_fn.call() and not (turn_fn.is_valid() and turn_fn.call(planet)):
					return
				var at := spot(w[1], h)
				show_army.emit(at.x, at.y)
				return
