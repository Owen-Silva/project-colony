extends PanelContainer
## The alarm card for a civilization's army at my colony: "Kaekhe's army has landed 217 tiles away: 14 soldiers", then
## "Kaekhe's army is here: 14 soldiers" once it is at my town (TOWN_TILES from Home), and a Show button that moves the
## camera to it. One row per army, up while it is there (CivWar.St.HERE), gone when it leaves.
## SPACE: it looks at my towns on every planet that is awake. An army on one I am not looking at names the planet, and
## Show turns my screen to that planet first (`turn_fn`).
## Read only: the head count is the Raids tab's (CivHosts). Bandits never get a row here. main.gd makes it, inside the
## HUD, and answers `show_army`; ui/hud.gd places it (place_banner) and hides it under full screens.

signal show_army(tx: int, ty: int)

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Landing = preload("res://sim/civs/civ_landing.gd")
const CivHosts = preload("res://game/civ_hosts.gd")
const Contract = preload("res://ui/contract.gd")
const MeView = preload("res://game/me_view.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EconUi = preload("res://ui/econ/econ_ui.gd")

const MAX_ROWS := 3
const CHECK_S := 0.25
const EDGE_ART := 4                  # kept free on both sides of the window
const TOWN_TILES := Defs.SAFE_RADIUS + 8     # this near Home is "here" (the town as game/waypoint_markers.gd draws it)

var sim_fn: Callable                 # () -> the sim, or null
var me_fn: Callable                  # () -> my player id
var uni_fn: Callable                 # SPACE: () -> the Universe; not set = only the planet on screen
var turn_fn: Callable                # SPACE: (planet id) -> true when that planet is on screen now
var hud = null
var col: VBoxContainer
var _t := 0.0
var _said: Array = []                # [[planet, civ, text]] as drawn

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
	return "%s's army %s: %d soldier%s" % [Contract.civ_title(sim, int(info.civ), MeView.trade(sim, me)), where(sim, me, info), n, "" if n == 1 else "s"]

## "is here" only at the town (qa-1223 row 25: it was said on the beach, 217 tiles from Home), else how far off it is.
static func where(sim, me: int, info: Dictionary) -> String:
	var col = sim.players[me].colony if me >= 0 and me < sim.players.size() else null
	if col == null:
		return "is here"
	var far := Defs.tile_dist(spot(sim, info), col.home)
	if far <= TOWN_TILES:
		return "is here"
	match int(info.sea.phase) if info.has("sea") else -1:
		Landing.Ph.ASHORE:
			return "has landed %d tiles away" % far
		Landing.Ph.IN, Landing.Ph.OUT:
			return "is at sea, %d tiles away" % far
	return "is %d tiles away" % far

## The same army while I look at another planet: near my town there, or how far from it.
static func words_far(sim, me: int, info: Dictionary, planet: String) -> String:
	var n := int(info.soldiers)
	var at := where(sim, me, info)
	return "%s's army %s on %s: %d soldier%s" % [Contract.civ_title(sim, int(info.civ), MeView.trade(sim, me)),
		"is near your town" if at == "is here" else at, planet, n, "" if n == 1 else "s"]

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
	if not same and not now.is_empty() and EconUi.held(col):
		return                               # a held Show would be freed: drawn at the next look
	_said = now
	if now.is_empty():
		visible = false
		if hud != null:
			hud.stand_card(self, null, 0.0)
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

## A narrow window: words too long for one line beside the button go on as many as they need, inside `w` px. Every frame
## (hud.place_banner), so it writes only what changes.
func fit(w: float) -> void:
	var room := w - 2.0 * GameTheme.px(EDGE_ART) - get_theme_stylebox(&"panel").get_minimum_size().x
	for row in col.get_children():
		var l: Label = row.get_node("Words")
		var mine := floorf(room - (row.get_combined_minimum_size().x - l.get_combined_minimum_size().x))
		var line := l.get_theme_font(&"font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
		var wrap := mine > 0.0 and ceilf(line) > mine
		var mode: TextServer.AutowrapMode = TextServer.AUTOWRAP_WORD_SMART if wrap else TextServer.AUTOWRAP_OFF
		if l.autowrap_mode != mode:
			l.autowrap_mode = mode
		var least := mine if wrap else 0.0
		if l.custom_minimum_size.x != least:
			l.custom_minimum_size.x = least
			if wrap:
				l.size.x = least                 # its height is counted at the width it has now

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
