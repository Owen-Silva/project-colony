extends Node
## Citizens UI glue (lane cit-ui, plan phase 2 CIT-UI): owns the Government screen (ui/gov_screen.gd) and the People
## screen (ui/people_screen.gd) and swaps them onto the menu bar ONLY in a world with citizens on:
##   slot 6 "Economy" -> "Government" (G too). Its Economy tab opens the unchanged Economy window after the charter.
##   v021-simp-names: the Economy window keeps a one-press way in there: the Y key (ECON_KEY, free in the world and
##   on the map) and the Government title row's "Economy (Y)" button. Survival worlds: Y does nothing (slot 6 / G
##   already open the Economy window).
##   slot 4 "People"  -> the families list (its "Colony overview" button opens the old overview).
## Citizens off: the two slots get back the exact entries main registered (captured at attach), so the bar, the keys
## and every screen are today's. Wiring (game/main.gd, 4 lines): `cit_ui = CitUi.attach(self)` after _setup_menus,
## `cit_ui.sync()` at the end of _attach, `elif cit_ui != null and cit_ui.escape(): pass` in escape().
## Cost: both screens are hidden CanvasLayers with processing off while closed; a 0.5 s timer here compares two
## references and a bool (the world changed? citizens on?) and touches nothing else.
## Also the family crest look shared by both screens: numbered crest colours, no names (Owen 12-05).

const GovScreen = preload("res://ui/gov_screen.gd")
const PeopleScreen = preload("res://ui/people_screen.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const MenuRegistry = preload("res://ui/menu_registry.gd")
const P = preload("res://game/art/palette.gd")

## THE crest list (lane cit-view2: the one source; game/art/citizens_art.gd builds its tunic ramps from it, no copy).
## Crest n (1-based, cycles) = [palette ramp, index of its mid tone]: the crest colour is ramp[index] (UI chips, tag
## swatches, the tunic's mid tone); the ramp's neighbours give the tunic its shading. No colour near the colonists'
## default teal (P.CLOTH_TEAL: a family must never look like it has none), and no blue (the next hue over). Ordered
## so every neighbour (and 8 -> 1 on the wrap) is far apart: red, gold, pink, green, brown, orange, purple, cream.
const CRESTS := [[P.CLOTH_RED, 2], [P.WHEAT, 2], [P.BERRY, 3], [P.GRASS, 2], [P.LEATHER, 1], [P.FIRE, 2],
	[P.STALKER, 3], [P.CLOTH_CREAM, 2]]
const CREST_W := 9
const CREST_H := 10
static var _crest_tex := {}

var main
var gov
var people
var _orig := {}            # slot id -> the entry main registered (restored when citizens are off)
var _sim = null
var _on := false
var _synced := false

## v021-simp-names: opens the Economy window directly in a citizens world (no other screen or map key uses Y).
const ECON_KEY := KEY_Y

## Builds both screens under `m` (game/main.gd) and syncs the bar to its world. Returns the glue node.
static func attach(m) -> Node:
	var g = load("res://ui/cit_ui.gd").new()
	g.name = "CitUi"
	g.main = m
	m.add_child(g)
	g._setup()
	return g

func _setup() -> void:
	gov = GovScreen.new()
	gov.sim_getter = func(): return main.sim
	gov.chartered = main.econ_chartered    # the Economy tab's lock (was never set: the tab always said "No economy yet")
	main.add_child(gov)
	gov.command.connect(main._enqueue_ui_command)
	gov.open_econ.connect(_open_econ)
	gov.go_to.connect(_go_to)
	people = PeopleScreen.new()
	people.sim_getter = func(): return main.sim
	main.add_child(people)
	people.open_overview.connect(_open_overview)
	for scr in [gov, people]:
		GameMenuBar.fit_above(scr.root)
		var r: Control = scr.root
		r.visibility_changed.connect(func(): main.hud.status_off("screen%d" % r.get_instance_id(), r.visible))
	for id in ["economy", "people"]:
		_orig[id] = main.menus.entry(main.menus.slot_of(id)).duplicate()
	if main.hud_colony != null:          # lane bldg-crew: the building panel's crew rows
		main.hud_colony.crew_move.connect(_move_from_panel)
		main.hud_colony.crew_toast.connect(func(t: String): main.hud.toast(t))
	var t := Timer.new()
	t.wait_time = 0.5
	t.autostart = true
	t.timeout.connect(sync)
	add_child(t)
	sync()

## World or citizens state changed: close our screens and swap the two slots' entries. Cheap when nothing changed.
func sync() -> void:
	var s = main.sim
	var on := UiApi.on(s) and bool(main.playing)
	if _synced and on == _on and is_same(s, _sim):
		return
	if not is_same(s, _sim) or not on:
		gov.close()
		gov.close_picker()               # lane bldg-crew: opened alone from the building panel
		people.close()
	_sim = s
	var flip := not _synced or on != _on
	_synced = true
	_on = on
	if not flip:
		return
	if main.hud_survival != null:
		main.hud_survival.set_citizens(on)   # v021-simp-names: the controls card names slot 6 / G for this world
	if on:
		main.menus.register("economy", {"name": MenuRegistry.NAME_ECONOMY_CIT, "icon": "government", "open": _open_gov,
			"close": _close_gov, "is_open": func(): return gov.is_open() or main.econ_screen.is_open()})
		main.menus.register("people", {"name": "People", "icon": "people", "open": func(): people.open(),
			"close": _close_people, "is_open": func(): return people.is_open() or main.overview.is_open()})
	else:
		main.menus.register("economy", _orig["economy"])
		main.menus.register("people", _orig["people"])

func is_on() -> bool:
	return _on

## Esc: close our top screen. True if one was open (main's escape() then stops).
func escape() -> bool:
	if gov.picker_open():
		gov.close_picker()
		return true
	if gov.is_open():
		gov.close()
		return true
	if people.is_open():
		people.close()
		return true
	return false

func _open_gov() -> void:
	main._release_hands()
	gov.open()

func _close_gov() -> void:
	gov.close()
	main.econ_screen.close()

func _close_people() -> void:
	people.close()
	main.overview.close()

## The Government screen's Economy tab / "Economy (Y)" button, or Y: the Economy window takes over slot 6. Before
## the charter (and outside the sandbox) it stays shut: the Government screen shows its Economy tab's lock note, or,
## with the screen closed, a toast says what unlocks it.
func _open_econ() -> void:
	if not econ_unlocked():
		if gov.is_open():
			gov.show_tab("economy")
		else:
			main.hud.toast("Economy: " + MenuRegistry.HINT_ECONOMY)
		main.ui_sound("ui_deny")
		return
	main._release_hands()
	if main.hud_survival != null:
		main.hud_survival.close_help()
	main.menus.close_all()
	gov.close()
	main.open_econ()
	main.menu_bar.sync_open()

## The Economy window's lock in a citizens world: the same rule as survival's slot 6 (chartered, or a sandbox world).
func econ_unlocked() -> bool:
	return bool(main.econ_chartered()) or bool(main.menus.sandbox_on())

## Y (citizens worlds only): opens the Economy window, or closes it when it is up. Free in the world and on the map;
## ignored on the title, in the pause menu, the console and any other screen that takes the keyboard.
func _unhandled_input(e: InputEvent) -> void:
	if not _on or not (e is InputEventKey) or not e.pressed or e.echo or e.physical_keycode != ECON_KEY:
		return
	if not bool(main.playing) or (main.title != null and main.title.visible):
		return
	if main.econ_screen.is_open():
		main.econ_screen.close()
		main.menu_bar.sync_open()
	elif main._modal():
		return
	else:
		_open_econ()
	get_viewport().set_input_as_handled()

## The Government roster's Go (lane crew-work): close the screen, centre Command mode on the crew member's
## workplace (or on them) and select them, so their orders are one click away.
func _go_to(aid: int, px: Vector2) -> void:
	gov.close()
	main.menu_bar.sync_open()
	main.open_command()
	if main.command != null:
		main.command.centre_on(px)
	if main.selection != null:
		main.selection.clear()
		if main.selection.selectable(aid):
			main.selection.selected[aid] = true

## Lane bldg-crew: a building panel crew row's Move opens the Government roster's own picker (ui/gov_screen.gd),
## over the game with the screen closed. A pick goes out through gov's command signal, as from the roster.
func _move_from_panel(aid: int) -> void:
	if _on:
		gov.open_picker(aid)

func _open_overview() -> void:
	people.close()
	main.overview.open(main.sim)
	main.menu_bar.sync_open()

# --- Crests ------------------------------------------------------------------------------------------------

static func crest_color(n: int) -> Color:
	var e: Array = CRESTS[posmod(n - 1, CRESTS.size())]
	return e[0][e[1]]

## A 9x10 code-drawn shield in the crest's colour (ink outline, light top-left, dark bottom), cached per colour.
static func crest_texture(n: int) -> Texture2D:
	var i := posmod(n - 1, CRESTS.size())
	if _crest_tex.has(i):
		return _crest_tex[i]
	var c := crest_color(i + 1)
	var im := Image.create(CREST_W, CREST_H, false, Image.FORMAT_RGBA8)
	var ink: Color = P.UI_WOOD[0]
	for y in CREST_H:
		# shield outline: straight sides to row 5, then tapering to a point at the bottom
		var half := 4 if y < 6 else 4 - (y - 5)
		for x in range(4 - half, 5 + half):
			var edge: bool = y == 0 or y == CREST_H - 1 or x == 4 - half or x == 4 + half
			var col := ink if edge else c
			if not edge and (y == 1 or x == 5 - half):
				col = c.lightened(0.3)
			elif not edge and y >= 6:
				col = c.darkened(0.25)
			im.set_pixel(x, y, col)
	var t := ImageTexture.create_from_image(im)
	_crest_tex[i] = t
	return t

## A crest icon sized in art px (nearest filter, rescales with the HUD).
static func crest_rect(parent: Control, n: int) -> TextureRect:
	var r := TextureRect.new()
	r.texture = crest_texture(n)
	r.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preload("res://ui/game_theme.gd").set_min(r, Vector2(CREST_W, CREST_H))
	if parent != null:
		parent.add_child(r)
	return r
