extends CanvasLayer
## Home screen flow. The chosen home design (ui/home/designs/<id>/design.tscn; a hidden basic one only if that fails)
## fills the screen; its Singleplayer / Options / Quit open the world list, the Options panel, or quit.
## Sub-pages sit on a dim overlay above the design: worlds (list + Play / Create New World / Rename /
## Delete / Back), create, rename, delete (confirm), options. Esc = back() (sub-page -> parent page).
## main.gd sets store / settings / prefs / seed_hint / version_text before add_child, then listens to
## play_world(id) (an existing world) and new_world(id) (just created: meta saved, no sim save yet).

signal play_world(id: String)
signal new_world(id: String)
signal quit_pressed
signal host_world(id: String)                  # lane lockstep: multiplayer
signal server_world(id: String)                # lane server-mode: Run as server (main starts the server and joins it)
signal stop_server(id: String)          # v021-mp-menu: Stop server on a world running as a server (main saves + stops it)
signal join_world(code: String, name: String)

const GameVersion = preload("res://ui/home/game_version.gd")   # the shown version line: "v" + application/config/version
const Defs = preload("res://sim/defs.gd")
const Names = preload("res://sim/names.gd")
const Session = preload("res://net/session.gd")   # lane lockstep: the --mp gate + the saved player name
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const HomeLoader = preload("res://ui/home/home_loader.gd")
const OptionsPanel = preload("res://ui/options_panel.gd")
const WorldStore = preload("res://game/world_store.gd")
const Contract = preload("res://ui/contract.gd")     # MP-UI: the mp gate (mp_on) and MY pid (bind_net)
const MpRecent = preload("res://ui/mp_recent.gd")    # MP-UI: recent worlds for the Rejoin buttons
const WorldLock = preload("res://game/world_lock.gd")   # PvP: Run as server never rewrites a held world's mp.json
const WholeRows = preload("res://ui/whole_rows.gd")   # lane first-hour: More options never starts with half a row
const WorldMp = preload("res://net/world_mp.gd")     # MP-UI: a world hosted before has user://worlds/<id>/mp.json

const SEP := "  |  "   # planet | difficulty; ASCII so the pixel font has it (a middle dot drew as tofu)

const DIFF_TEXT := [
	"No night creatures. Cold nights and storms only slow people down.",
	"Night creatures and the cold can knock colonists down, but they always recover. You can't lose.",
	"The cold, storms and night creatures kill. Lose every colonist and the colony is lost.",
]
const DEFAULT_PLANET := "Veyra"
# v021-simp-title: the More options sentences (one plain sentence a row).
const NOTE_CITIZENS := "Families live, work and trade by themselves. Off: the older colony where you direct everyone."
const NOTE_JOBS := "Adults take paid jobs at buildings that hire, learn skills and go to school. Needs self-running citizens."
const NOTE_SEED := "The same seed always makes the same land. Leave it empty for a random one."
const NOTE_INSTANT := "Buildings finish the moment you place them."
const NOTE_PLANET := "Your planet's name, shown on the title screen. Reroll picks another."
const AGE_NOTE := "Not meant for children under 13."   # v0.2.1: the home page's quiet footer line (exact text)
const LIST_H := 330.0        # Select World's list, and while the "running as a server" line shows under it
const LIST_H_BUSY := 230.0
const PARENT := {"worlds": "home", "options": "home", "create": "worlds", "rename": "worlds", "delete": "worlds",
	"multiplayer": "home", "names": "multiplayer"}

var store                        # game/world_store.gd
var settings                     # ui/settings.gd
var prefs                        # ui/ui_prefs.gd (main calls load_cfg)
var seed_hint := ""              # --seed pre-fills the Create New World seed box
var version_text := GameVersion.text()
var design: Node                 # the current design root

var _design_id := ""
var _page := "home"
var _overlay: Control
var _pages := {}
var _options: Control
var _continue_btn_home: Button   # ui-follow: one-click Continue on the home page (the last-played world)
var _age_note: Label             # v0.2.1: "Not meant for children under 13." (home page footer line)
# World list
var _list: VBoxContainer
var _empty_label: Label
var _rows := {}                  # id -> row Button
var _selected := ""
var _play_btn: Button
var _rename_btn: Button
var _delete_btn: Button
var _create_btn: Button
var _busy_label: Label           # lane sm2-lock: the picked world runs in another process (world_busy)
var _list_scroll: ScrollContainer
# Lane small-10: every page stands in one list, so a window too short for it scrolls it (_center, _fit_pages)
var _page_scroll: ScrollContainer
var _page_stack: MarginContainer
var _fit_asked := false
var _busy_btn: Button            # ... "Join the Server" when it runs as a server
var _busy_id := ""
# Create New World
var _name_edit: LineEdit
var _seed_edit: LineEdit
var _seed_note: Label            # the "Couldn't create" line (hidden otherwise; it no longer echoes the seed)
var _summary_label: Label        # v021-simp-title: "Survival, Chill" under the name
var _more_btn: Button            # "More options" (toggle; folded on open)
var _more_scroll: ScrollContainer
const MORE_PAD := 16.0                 # v024-simp (item 15): px kept clear under the More options list's last row
var _more_list: VBoxContainer
var _planet_edit: LineEdit
var _diff_buttons: Array = []
var _diff_label: Label
var _difficulty := Defs.Difficulty.CHILL
var _random_seed_pick := 0
var _variant := 0
var _planet_custom := false
# Lane sandbox: World type (Survival / Sandbox); sandbox start (Empty land / Developed town) + Instant build.
# Saved in meta.json as optional keys: world_type "sandbox", sandbox_start "empty"|"town", instant_build.
var world_type := "survival"
var sandbox_start := "town"
var instant_build := true
var _type_buttons: Array = []
var _start_buttons: Array = []
var _sandbox_box: VBoxContainer
var _instant_btn: Button
var _citizens_box: BoxContainer   # lane cit-bal: the citizens toggle (survival worlds; bound to prefs.citizens)
var _citizens_btn: Button
var _jobs_box: BoxContainer       # lane v021-J4: the wage jobs toggle (survival worlds; bound to prefs.jobs, /jobs on|off)
var _jobs_btn: Button
var _type_label: Label
# Lane exchange-start: dev builds only (game/dev_build.gd dev_starts()): a survival world may start as the Developed
# city (sim/dev_city.gd). Saved in meta.json as the optional key dev_start "city".
var survival_start := "fresh"
var _sv_start_box: BoxContainer
var _sv_start_buttons: Array = []
const DevBuild = preload("res://game/dev_build.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const SURVIVAL_STARTS := ["fresh", "city"]
const SURVIVAL_START_NAMES := ["New landing", "Developed city (everything built)"]
const CITY_TEXT := "Dev: a citizens city with every tech you can research, a launch pad, every early building, ~420 colonists (2,100 citizens) and the stock exchange open after its econ years. Stocks are finite (two weeks). Takes a few seconds to build."
const WORLD_TYPES := ["survival", "sandbox"]
const WORLD_TYPE_NAMES := ["Survival", "Sandbox"]
const SANDBOX_STARTS := ["empty", "town"]
const SANDBOX_START_NAMES := ["Empty land", "Developed town"]
const TYPE_TEXT := {
	"survival": "The real game: gather, build and research your way up.",
	"sandbox": "Test world: unlimited resources, every tech researched, every menu open. People still live as usual.",
}
# Rename / delete
var _rename_edit: LineEdit
var _delete_label: Label
var _rename_note: Label          # lane small-7: why Save / Delete did nothing (hidden while there is nothing to say)
var _delete_note: Label
# Lane small-7: the wait for another program at the world's guard (_when_free)
const LockWait = preload("res://game/lock_wait.gd")
var _lock_wait: RefCounted
var _lock_then: Callable
var _hosts_ask: RefCounted      # small-9: whose the worlds of the Host list are, asked in a thread
var _hosts_held := {}           # ... and its answer, for the next refresh of the list
var _lock_card: CanvasLayer

func _ready() -> void:
	layer = 20
	_overlay = Control.new()
	_overlay.name = "Overlay"
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	GameTheme.apply(_overlay)
	add_child(_overlay)
	var dim := ColorRect.new()
	dim.color = Color(0.04, 0.03, 0.06, 0.74)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.add_child(dim)
	_page_scroll = ScrollContainer.new()
	_page_scroll.name = "PageScroll"
	_page_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	_page_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_page_scroll.follow_focus = true
	_overlay.add_child(_page_scroll)
	_page_stack = MarginContainer.new()
	_page_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_page_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_page_scroll.add_child(_page_stack)
	_pages["worlds"] = _page_worlds()
	_pages["create"] = _page_create()
	_pages["rename"] = _page_rename()
	_pages["delete"] = _page_delete()
	if Contract.mp_on():                  # MP-UI: Home > Multiplayer (Join, Rejoin, Host) and the names page
		_pages["multiplayer"] = _page_multiplayer()
		_pages["join"] = _pages["multiplayer"]   # the old Join page's name (main's _net_ended) opens the same page
		_pages["names"] = _page_names()
		get_viewport().size_changed.connect(func(): _fit_multiplayer.call_deferred())
	get_viewport().size_changed.connect(func(): _fit_ask.call_deferred())
	get_viewport().size_changed.connect(_ask_fit)
	for k in FIT_PAGES:
		if _pages.has(k):                    # (a line that comes up or changes makes the page wider or taller)
			(_pages[k].get_child(0) as Control).minimum_size_changed.connect(_ask_fit)
	_options = OptionsPanel.new()
	_options.name = "Options"
	_options.settings = settings
	_options.prefs = prefs
	_options.closed.connect(func(): show_page("home"))
	_options.design_changed.connect(set_design)
	_pages["options"] = _center(_options)
	var first := ""
	if prefs != null:
		first = String(prefs.home_design)
	var resolved := HomeLoader.resolve(first)    # "basic", a missing design or "" -> the default design
	if prefs != null and resolved != first:
		prefs.home_design = resolved
		prefs.save_cfg()
	_apply_design(resolved)
	_build_continue()
	_build_age_note()
	show_page("home")

# --- Design -----------------------------------------------------------------------

func design_id() -> String:
	return _design_id

## Swap the home design live (Options' picker) and remember it.
func set_design(id: String) -> void:
	_apply_design(id)
	if prefs != null:
		prefs.home_design = HomeLoader.resolve(id) if _design_id == HomeLoader.FALLBACK_ID else _design_id
		prefs.save_cfg()

func _apply_design(id: String) -> void:
	if design != null:
		remove_child(design)
		design.queue_free()
	design = HomeLoader.load_design(id)
	_design_id = String(design.get_meta("design_id", HomeLoader.FALLBACK_ID))
	_set_if_has(design, "planet_name", _home_planet())
	_set_if_has(design, "version_text", version_text)
	_set_if_has(design, "show_multiplayer", Contract.mp_on())   # MP-UI: read once when the design builds its buttons
	design.connect("singleplayer_pressed", func(): show_page("worlds"))
	if design.has_signal("multiplayer_pressed"):
		design.connect("multiplayer_pressed", func(): show_page("multiplayer"))
	design.connect("options_pressed", func(): show_page("options"))
	design.connect("quit_pressed", func(): quit_pressed.emit())
	if design is Control:
		GameTheme.apply(design)
	add_child(design)
	move_child(design, 0)
	if design is Control:
		(design as Control).set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		(design as Control).resized.connect(func(): _dodge_continue.call_deferred())
		(design as Control).resized.connect(func(): _place_age_note.call_deferred())
	_dodge_continue.call_deferred()
	_place_age_note.call_deferred()
	_lock_design(_page != "home")
	if _page == "home" and visible:
		_focus_design()

static func _set_if_has(n: Object, prop: String, value) -> void:
	for p in n.get_property_list():
		if p.name == prop:
			n.set(prop, value)
			return

func _home_planet() -> String:
	if store != null:
		var w: Array = store.list_worlds()
		if not w.is_empty():
			var p := WorldStore.clean_text(String(w[0].get("planet_name", "")))
			return p if p != "" else DEFAULT_PLANET
	return DEFAULT_PLANET

## While a sub-page is open the design keeps animating but can't take keyboard focus.
func _lock_design(locked: bool) -> void:
	if design is Control:
		(design as Control).focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if locked else Control.FOCUS_BEHAVIOR_INHERITED

func _focus_design() -> void:
	if design == null or not design.is_inside_tree():
		return
	if design.has_method("focus_first"):
		design.call("focus_first")
		return
	var b := _first_button(design)
	if b:
		b.grab_focus()

static func _first_button(n: Node) -> Button:
	for c in n.get_children():
		if c is Button and (c as Button).is_visible_in_tree() and (c as Button).focus_mode != Control.FOCUS_NONE:
			return c
		var r := _first_button(c)
		if r:
			return r
	return null

# --- Pages --------------------------------------------------------------------------

func open() -> void:
	visible = true
	_selected = ""                 # the list starts on the most recently played world
	Contract.unbind_net()          # MP-UI: back on the title = no session; MY pid is 0 again
	_set_if_has(design, "planet_name", _home_planet())
	show_page("home")

func current_page() -> String:
	return _page

## Esc: a sub-page goes to its parent page; home does nothing. Options' own Sound page goes back to Options first
## (ui-follow: Esc on Title > Options > Sound went straight home).
func back() -> void:
	if _page == "home" or _lock_wait != null:
		return
	if _page == "options" and _options != null and _options.has_method("back") and _options.back():
		return
	if _page == "create" and _host_new:      # MP-UI: Create opened from "New World to Host"
		_host_new = false
		show_page("multiplayer")
	elif _page == "names":
		names_back()
	else:
		show_page(PARENT.get(_page, "home"))

## ui-follow: a focused text box (Create New World's name / seed / planet, Multiplayer's code and names, Rename)
## takes Esc for itself, so Esc did nothing on those pages. Esc there now goes back one page like everywhere else.
func _input(ev: InputEvent) -> void:
	if not visible or _page == "home" or not (ev is InputEventKey) or not ev.pressed or ev.echo:
		return
	if (ev as InputEventKey).physical_keycode != KEY_ESCAPE:
		return
	var f := get_viewport().gui_get_focus_owner()
	if f is LineEdit and _overlay.is_ancestor_of(f):
		back()
		get_viewport().set_input_as_handled()

# --- Continue (ui-follow) ------------------------------------------------------------------

## The last-played world (store order: last_played, newest first), or {} when there is none.
func last_world() -> Dictionary:
	if store == null:
		return {}
	var w: Array = store.list_worlds()
	return w[0] if not w.is_empty() else {}

static func continue_text(m: Dictionary) -> String:
	var n := row_name(m)
	if n.length() > 24:
		n = n.left(23) + "..."
	return "Continue: " + n

## One click from home back into the last-played world. Goes through the world list's own Play, so a world another
## process holds shows its busy line (and Join the Server) there instead of failing silently on the home page.
func continue_last() -> bool:
	var m := last_world()
	if m.is_empty():
		return false
	show_page("worlds")
	select_world(String(m.id))
	play_selected()
	return true

## A title-owned button in the home page's bottom-right corner (every design keeps its own buttons; the corner is
## clear of each design's logo, buttons and version line). Hidden when there is no world yet.
func _build_continue() -> void:
	_continue_btn_home = Button.new()
	_continue_btn_home.name = "ContinueLast"
	_continue_btn_home.theme_type_variation = &"GameButton"
	_continue_btn_home.custom_minimum_size = Vector2(240, 44)
	_continue_btn_home.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 24)
	_continue_btn_home.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_continue_btn_home.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_continue_btn_home.pressed.connect(func(): continue_last())
	GameTheme.apply(_continue_btn_home)
	add_child(_continue_btn_home)
	_continue_btn_home.visible = false
	get_viewport().size_changed.connect(func(): _dodge_continue.call_deferred())

func _refresh_continue() -> void:
	if _continue_btn_home == null:
		return
	var m := last_world()
	_continue_btn_home.visible = _page == "home" and not m.is_empty()
	if not m.is_empty():
		_continue_btn_home.text = continue_text(m)
		_continue_btn_home.tooltip_text = "Play %s again, right where you left it." % row_name(m)
	_dodge_continue.call_deferred()

## Some designs run their button bar to the bottom-right corner (valley_dawn's Quit sat under Continue at 1280x720).
## Start in the corner, then step up above any design button the Continue button would cover.
func _dodge_continue() -> void:
	var b := _continue_btn_home
	if b == null or not is_instance_valid(b) or not b.visible:
		return
	b.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 24)
	if design == null or not (design is Control):
		return
	var others: Array = _continue_obstacles()
	var last: Control = null
	for _pass in others.size():
		var r := Rect2(b.global_position, b.size)
		var hit := false
		for o in others:
			var c := o as Control
			if c == null or not c.is_visible_in_tree():
				continue
			var cr := c.get_global_rect()
			if r.grow(4).intersects(cr):
				var dy := r.end.y - cr.position.y + 12.0
				b.offset_top -= dy
				b.offset_bottom -= dy
				hit = true
				last = c
				break
		if not hit:
			break
	_align_continue(b, last)

## Lane v021-ownerflags (G7 follow-up): stepped up above a design's button panel, Continue lines its right edge up with
## that panel's (landing_day's sat a few px past it at 1280x720). Only a panel near the corner; never off screen.
func _align_continue(b: Button, under: Control) -> void:
	if under == null:
		return
	var p := _panel_below(b.get_global_rect())
	if p == null:
		return
	var right: float = p.get_global_rect().end.x
	var dx: float = b.get_global_rect().end.x - right
	if dx != 0.0 and absf(dx) <= 64.0 and right - b.size.x >= 0.0:
		b.offset_left -= dx
		b.offset_right -= dx

## The widest visible design panel (PanelContainer) under the rect, overlapping it across; null = none.
func _panel_below(br: Rect2) -> Control:
	if design == null:
		return null
	var best: Control = null
	for o in design.find_children("*", "PanelContainer", true, false):
		var c := o as Control
		if c != null and c.is_visible_in_tree():
			var cr := c.get_global_rect()
			if cr.position.y >= br.end.y - 1.0 and cr.position.x < br.end.x and cr.end.x > br.position.x:
				if best == null or cr.size.x > best.size.x:
					best = c
	return best

## Continue's right edge vs the design panel it sits above (0 = lined up; tests + the shot tool). INF = not above one.
func continue_panel_gap() -> float:
	var b := _continue_btn_home
	if b == null or not b.visible:
		return INF
	var p := _panel_below(b.get_global_rect())
	return INF if p == null else b.get_global_rect().end.x - p.get_global_rect().end.x
	var br := b.get_global_rect()
	for o in design.find_children("*", "PanelContainer", true, false):
		var c := o as Control
		if c != null and c.is_visible_in_tree():
			var cr := c.get_global_rect()
			if cr.position.y >= br.end.y and cr.position.x < br.end.x and cr.end.x > br.position.x:
				return br.end.x - cr.end.x
	return INF

## v0.2.1: "Not meant for children under 13." A small, quiet footer line owned by the menu (like Continue, so every
## design shows it): the designs' own version-line style (HudLabel, the pixel font at the design scale, dimmed),
## bottom-centre, home page only. It steps up above any design button or bar strip it would cover.
func _build_age_note() -> void:
	_age_note = Label.new()
	_age_note.name = "AgeNote"
	_age_note.text = AGE_NOTE
	_age_note.theme_type_variation = &"HudLabel"
	_age_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_age_note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_age_note.modulate = Color(1, 1, 1, 0.6)
	GameTheme.apply(_age_note)
	add_child(_age_note)
	get_viewport().size_changed.connect(func(): _place_age_note.call_deferred())
	_place_age_note()

func _place_age_note() -> void:
	var l := _age_note
	if l == null or not is_instance_valid(l):
		return
	var s := get_viewport().get_visible_rect().size
	var k := GameTheme.scale_for(s)
	l.add_theme_font_size_override(&"font_size", PixelFont.size_for(k, 1))
	l.size = l.get_combined_minimum_size()
	l.position = Vector2(round((s.x - l.size.x) * 0.5), s.y - l.size.y - 5 * k)
	if design == null or not (design is Control):
		return
	var others: Array = _continue_obstacles()
	if _continue_btn_home != null and _continue_btn_home.visible:
		others.append(_continue_btn_home)
	for _pass in others.size():
		var r := Rect2(l.position, l.size)
		var hit := false
		for o in others:
			var c := o as Control
			if c == null or not c.is_visible_in_tree():
				continue
			var cr := c.get_global_rect()
			if r.grow(2 * k).intersects(cr):
				l.position.y = cr.position.y - l.size.y - 3 * k
				hit = true
				break
		if not hit:
			return

## The age line is shown on the home page and covers no design button, bar strip or Continue (tests + the shot tool).
func age_note_clear() -> bool:
	var l := _age_note
	if l == null or not l.visible or l.text != AGE_NOTE:
		return false
	var r := Rect2(l.position, l.size)
	var vr := get_viewport().get_visible_rect()
	if not vr.encloses(r):
		return false
	var others: Array = _continue_obstacles()
	if _continue_btn_home != null:
		others.append(_continue_btn_home)
	for o in others:
		var c := o as Control
		if c != null and c.is_visible_in_tree() and r.intersects(c.get_global_rect()):
			return false
	return true

## What Continue must not cover: every design button, plus a design's bottom bar strip (from_orbit draws its
## button bar on a Control named "Bar"; a short strip, never a full-screen layer).
func _continue_obstacles() -> Array:
	var out: Array = design.find_children("*", "Button", true, false)
	var dh := (design as Control).size.y
	for o in design.find_children("*Bar*", "Control", true, false):
		var c := o as Control
		if c != null and c.size.y > 0.0 and c.size.y < dh * 0.4:
			out.append(c)
	return out

## The Continue button's rect does not overlap any visible design button or bar strip (tests + QA read this).
func continue_clear_of_design() -> bool:
	var b := _continue_btn_home
	if b == null or not b.visible or design == null or not (design is Control):
		return true
	var r := Rect2(b.global_position, b.size)
	for o in _continue_obstacles():
		var c := o as Control
		if c != null and c.is_visible_in_tree() and r.intersects(c.get_global_rect()):
			return false
	return true

func show_page(name: String) -> void:
	if name == "join":
		name = "multiplayer"
	if name != "home" and not _pages.has(name):
		return
	var fresh := name != _page
	_page = name
	_overlay.visible = name != "home"
	var cur: Control = _pages.get(name)
	_fit_ask()                                   # (before it is shown: it then comes up at its width, in the middle)
	_fit_pages()
	if fresh:
		_page_scroll.scroll_vertical = 0
	for k in _pages:
		_pages[k].visible = _pages[k] == cur     # (two names may share a page: "join" = "multiplayer")
	_lock_design(name != "home")
	_refresh_continue()
	if _age_note != null:
		_age_note.visible = name == "home"
		_place_age_note.call_deferred()
	match name:
		"home":
			_host_new = false
			_set_if_has(design, "planet_name", _home_planet())
			_focus_design()
		"worlds":
			_host_new = false
			_refresh_worlds()
		"create":
			_open_create()
		"rename":
			var m := _sel_meta()
			_rename_edit.text = row_name(m)
			_say_refused(_rename_note, true, "")
			_rename_edit.grab_focus()
			_rename_edit.select_all()
		"delete":
			var m2 := _sel_meta()
			_delete_label.text = "Delete \"%s\"?\nThe world and its saves are gone for good." % row_name(m2)
			_say_refused(_delete_note, true, "")
			_pages["delete"].find_child("ConfirmDelete", true, false).grab_focus()
		"options":
			_options.open()
		"multiplayer":
			_open_multiplayer(fresh)
		"names":
			_open_names(fresh)

func _center(content: Control) -> Control:
	var c := CenterContainer.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.add_child(content)
	_page_stack.add_child(c)
	return c

## A GamePanel page: returns the inner VBox (the page root is its CenterContainer).
func _panel(title: String, width: float) -> VBoxContainer:
	var p := PanelContainer.new()
	p.theme_type_variation = &"GamePanel"
	p.custom_minimum_size = Vector2(width, 0)
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 18)
	p.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	m.add_child(v)
	_label(v, title, 30).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_center(p)
	return v

static func _page_root(v: Control) -> Control:
	return v.get_parent().get_parent().get_parent()

func _label(parent: Node, text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	parent.add_child(l)
	return l

func _button(parent: Node, text: String, cb: Callable, min_w := 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.name = text.replace(" ", "")
	b.theme_type_variation = &"GameButton"
	b.custom_minimum_size = Vector2(min_w, 44)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

## Parts side by side. A plain BoxContainer: where the window is too narrow for them they stand under each other (_fit_pages).
func _hrow(parent: Node, sep := 10) -> BoxContainer:
	var h := BoxContainer.new()
	h.set_meta(&"fit_row", true)
	h.add_theme_constant_override("separation", sep)
	parent.add_child(h)
	return h

# --- World list -----------------------------------------------------------------------

func _page_worlds() -> Control:
	var v := _panel("Select World", 760)
	var sc := ScrollContainer.new()
	sc.custom_minimum_size = Vector2(0, LIST_H)
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(sc)
	_list_scroll = sc
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 8)
	sc.add_child(_list)
	_list.sort_children.connect(_show_selected_row)
	_empty_label = _label(v, "No worlds yet. Create one and land on your first planet.", 17)
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_busy_label = _label(v, "", 16)
	_busy_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_busy_label.visible = false
	_busy_btn = _button(v, "Join the Server", join_busy)
	_busy_btn.visible = false
	var r1 := _hrow(v)
	_play_btn = _button(r1, "Play Selected World", play_selected)
	_create_btn = _button(r1, "Create New World", func():
		_host_new = false
		show_page("create"))
	var r2 := _hrow(v)
	_rename_btn = _button(r2, "Rename", func(): show_page("rename"))
	_delete_btn = _button(r2, "Delete", func(): show_page("delete"))
	_button(r2, "Back", back)
	return _page_root(v)                         # (Host / Join moved to Home > Multiplayer, MP-UI)

func _refresh_worlds() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	_rows.clear()
	var worlds: Array = store.list_worlds() if store != null else []
	_empty_label.visible = worlds.is_empty()
	var group := ButtonGroup.new()
	for m in worlds:
		var row := _world_row(m, group)
		_list.add_child(row)
		_rows[String(m.id)] = row
	if not _rows.has(_selected):
		_selected = String(worlds[0].id) if not worlds.is_empty() else ""
	select_world(_selected)
	_fit_pages()
	if _selected != "":
		_rows[_selected].grab_focus()
	else:
		_create_btn.grab_focus()

func _world_row(m: Dictionary, group: ButtonGroup) -> Button:
	var id := String(m.id)
	var b := Button.new()
	b.name = "World_" + id
	b.theme_type_variation = &"WorldListItem"
	b.toggle_mode = true
	b.button_group = group
	b.custom_minimum_size = Vector2(0, 70)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var mc := MarginContainer.new()
	mc.set_anchors_preset(Control.PRESET_FULL_RECT)
	mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row_pad(b, mc, 16)
	b.add_child(mc)
	var h := BoxContainer.new()
	h.name = "Body"
	h.alignment = BoxContainer.ALIGNMENT_CENTER   # (where the dates stand under the name: equal room over and under)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mc.add_child(h)
	var gap := func(): h.add_theme_constant_override("separation", 2 * GameTheme.ui_scale)   # (as the theme's HBoxContainer)
	gap.call()
	b.theme_changed.connect(gap)
	var left := VBoxContainer.new()
	left.alignment = BoxContainer.ALIGNMENT_CENTER
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(left)
	var right := VBoxContainer.new()
	right.alignment = BoxContainer.ALIGNMENT_CENTER
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(right)
	var nrow := BoxContainer.new()
	nrow.name = "NameRow"
	nrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	nrow.add_theme_constant_override("separation", 10)
	left.add_child(nrow)
	var nl := _row_label(nrow, row_name(m), 20, HORIZONTAL_ALIGNMENT_LEFT)
	nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if is_sandbox(m):                            # lane sandbox: a small tag at the row's end (the name keeps
		var tag := _sandbox_tag(nrow)            # EXPAND_FILL: a clipping label's minimum width is 0, so FILL hid it)
		tag.name = "SandboxTag"
	_row_label(left, row_detail(m), 15, HORIZONTAL_ALIGNMENT_LEFT).modulate = Color(1, 0.88, 0.7)
	_row_label(right, "Last played " + fmt_date(int(m.get("last_played", 0))), 14, HORIZONTAL_ALIGNMENT_RIGHT)
	_row_label(right, "Played " + fmt_duration(int(m.get("play_time", 0))), 14, HORIZONTAL_ALIGNMENT_RIGHT).modulate = Color(1, 1, 1, 0.75)
	mc.minimum_size_changed.connect(_ask_fit)    # (a wrapped line learns its height from its width)
	b.resized.connect(_ask_fit)
	b.pressed.connect(func(): select_world(id))
	b.focus_entered.connect(func(): select_world(id))
	b.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.double_click and e.button_index == MOUSE_BUTTON_LEFT:
			select_world(id)
			play_selected())
	return b

## World-list row text, only glyphs the pixel font has (old saves may hold any Unicode).
static func row_name(m: Dictionary) -> String:
	var n := WorldStore.clean_text(String(m.get("name", "")))
	return n if n != "" else String(m.get("id", "World"))

static func is_sandbox(m: Dictionary) -> bool:
	return String(m.get("world_type", "")) == "sandbox"

## The "Sandbox" tag on a world-list row: a small amber chip. Lane v021-names: its text is the pixel font's 2x step
## (PixelFont.size_for(1, 2) = 18), as the row's own text draws: the old 13 rounded down to the 1x step (INTEGER_ONLY
## scaling), so the tag (and the Running tag built from it) read as tiny caps at every window size.
const TAG_FONT := 18
func _sandbox_tag(parent: Node) -> PanelContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN   # (its own width also where the row stands: _fit_row_words)
	var sb := StyleBoxFlat.new()
	sb.bg_color = GameTheme.AMBER
	sb.border_color = GameTheme.PAPER
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 6
	sb.content_margin_right = 6
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	sb.anti_aliasing = false
	p.add_theme_stylebox_override("panel", sb)
	parent.add_child(p)
	var l := _label(p, "Sandbox", TAG_FONT)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p

static func row_detail(m: Dictionary) -> String:
	var diff := int(m.get("difficulty", 1))
	var dname: String = Defs.DIFFICULTY_NAMES[clampi(diff, 0, Defs.DIFFICULTY_NAMES.size() - 1)]
	return "Planet %s%s%s" % [WorldStore.clean_text(String(m.get("planet_name", ""))), SEP, dname]

func _row_label(parent: Node, text: String, size: int, align: HorizontalAlignment) -> Label:
	var l := _label(parent, text, size)
	l.horizontal_alignment = align
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if align == HORIZONTAL_ALIGNMENT_LEFT:      # long names trim; the right column keeps its width
		l.clip_text = true
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.ellipsis_char = "."      # the default U+2026 is not in the pixel font
	return l

static func fmt_date(unix: int) -> String:
	if unix <= 0:
		return "never"
	var d := Time.get_datetime_dict_from_unix_time(unix + _tz_offset())
	const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	return "%s %d, %02d:%02d" % [MONTHS[int(d.month) - 1], int(d.day), int(d.hour), int(d.minute)]

static func _tz_offset() -> int:
	return int(Time.get_time_zone_from_system().get("bias", 0)) * 60

static func fmt_duration(sec: int) -> String:
	if sec < 60:
		return "<1m"
	var h := floori(sec / 3600.0)
	var mins := floori((sec % 3600) / 60.0)
	return "%dh %dm" % [h, mins] if h > 0 else "%dm" % mins

## Test hook + row click: select a world in the list (no-op for unknown ids).
func select_world(id: String) -> void:
	world_busy("", "", 0)
	_selected = id if _rows.has(id) else ""
	for k in _rows:
		_rows[k].set_pressed_no_signal(k == _selected)
	var none := _selected == ""
	_play_btn.disabled = none
	_rename_btn.disabled = none
	_delete_btn.disabled = none

func selected_world() -> String:
	return _selected

func _sel_meta() -> Dictionary:
	return store.world_meta(_selected) if store != null and _selected != "" else {}

func play_selected() -> void:
	if _selected != "" and store != null and not store.world_meta(_selected).is_empty():
		_when_free(_selected, play_world.emit.bind(_selected))

## Lane small-7: `then` runs at once (its answer is ours) unless another program stands at world id's guard: then after the
## wait for it, with a card up and the window drawing (false). One at a time, and no page changes meanwhile.
func _when_free(id: String, then: Callable) -> bool:
	if _lock_wait != null:
		return false
	if store == null or id == "" or not is_inside_tree() or not LockWait.needed(store.world_dir(id)):
		return then.call() == true
	_lock_then = then
	_lock_card = LockWait.card(self, "Opening the world...")
	get_viewport().gui_disable_input = true
	_lock_wait = LockWait.new(store.world_dir(id))
	set_process(true)
	return false

func _process(_delta: float) -> void:
	if _hosts_ask != null and _hosts_ask.done():
		_hosts_ask.finish()
		_hosts_held = _hosts_ask.held
		_hosts_ask = null
		refresh_hosts()
	if _lock_wait == null:
		if _hosts_ask == null:
			set_process(false)
	elif _lock_wait.done():
		var then := _lock_then
		_lock_wait_over()
		then.call()

func _lock_wait_over(quit: bool = false) -> void:
	if _lock_wait == null:
		return
	_lock_wait.finish(quit)
	_lock_wait = null
	_lock_then = Callable()
	_lock_card.queue_free()
	_lock_card = null
	get_viewport().gui_disable_input = false

func _exit_tree() -> void:
	_lock_wait_over(true)
	if _hosts_ask != null:
		_hosts_ask.finish(true)
		_hosts_ask = null

## Lane sm2-lock: main would not open world <id>: another process has it (line says which). A world running as a
## server (port > 0) offers Join the Server instead, the way Run as server joins it.
func world_busy(id: String, line: String, port: int) -> void:
	_busy_id = id if port > 0 and _pages.has("multiplayer") else ""
	if _busy_label != null:
		_busy_label.text = line
		_busy_label.visible = line != ""
	if _busy_btn != null:
		_busy_btn.visible = _busy_id != ""
	if _list_scroll != null:   # (the line + the button need the room: at 1024x600 the bottom row ran off the screen)
		_list_scroll.custom_minimum_size.y = LIST_H if line == "" else LIST_H_BUSY

func join_busy() -> void:
	var id := _busy_id
	world_busy("", "", 0)
	if id == "" or store == null or store.world_meta(id).is_empty():
		return
	show_page("multiplayer")   # (main's join watch runs while the title is on Multiplayer)
	select_host(id)
	server_world.emit(id)

# --- Create New World -------------------------------------------------------------

## v021-simp-title: a one-button start. Up front: World name, a one-line summary ("Survival, Chill") and Create.
## "More options" (collapsed on every open) folds World type, Difficulty, Start, sandbox options, Citizens, Jobs,
## Seed and Planet name, each with one plain sentence. The defaults are the same world the old form made.
func _page_create() -> Control:
	var v := _panel("Create New World", 620)
	_name_edit = _field(v, "World name", "New World")
	_name_edit.name = "WorldName"
	_summary_label = _label(v, "", 17)
	_summary_label.name = "CreateSummary"
	_summary_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_more_btn = Button.new()
	_more_btn.name = "MoreOptions"
	_more_btn.theme_type_variation = &"GameButton"
	_more_btn.toggle_mode = true
	_more_btn.custom_minimum_size = Vector2(0, 40)
	_more_btn.toggled.connect(func(on: bool): set_more_options(on))
	v.add_child(_more_btn)
	_more_scroll = ScrollContainer.new()
	_more_scroll.name = "MoreOptionsBox"
	_more_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(_more_scroll)
	var mo := VBoxContainer.new()
	mo.name = "MoreOptionsList"
	mo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mo.add_theme_constant_override("separation", 6)
	_more_scroll.add_child(mo)
	WholeRows.watch(mo)
	_more_list = mo
	var trow := _field_row(mo, "World type")          # lane sandbox
	_type_buttons = _choice_buttons(trow, "Type_", WORLD_TYPE_NAMES, func(i: int): set_world_type(WORLD_TYPES[i]))
	_type_label = _note(mo, "", null)
	# lane fs-fix-ui (item 8): Difficulty right under World type: at 1280x720 the list scrolls and its buttons
	# were cut by the Create / Cancel row near the bottom.
	var drow := _field_row(mo, "Difficulty")
	var group := ButtonGroup.new()
	for i in Defs.DIFFICULTY_NAMES.size():
		var b := Button.new()
		b.text = Defs.DIFFICULTY_NAMES[i]
		b.name = "Diff_" + Defs.DIFFICULTY_NAMES[i]
		b.theme_type_variation = &"GameButton"
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(0, 40)
		_mark_selected_style(b)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var idx := i
		b.pressed.connect(func(): set_difficulty(idx))
		drow.add_child(b)
		_diff_buttons.append(b)
	_diff_label = _note(mo, "", null)
	_diff_label.custom_minimum_size = Vector2(0, 40)
	_sv_start_box = _field_row(mo, "Start")          # lane exchange-start (dev builds only)
	_sv_start_box.name = "SurvivalStartRow"
	_sv_start_buttons = _choice_buttons(_sv_start_box, "SvStart_", SURVIVAL_START_NAMES,
		func(i: int): set_survival_start(SURVIVAL_STARTS[i]))
	_sandbox_box = VBoxContainer.new()
	_sandbox_box.name = "SandboxOptions"
	_sandbox_box.add_theme_constant_override("separation", 6)
	mo.add_child(_sandbox_box)
	var strow := _field_row(_sandbox_box, "Start")
	_start_buttons = _choice_buttons(strow, "Start_", SANDBOX_START_NAMES, func(i: int): set_sandbox_start(SANDBOX_STARTS[i]))
	_instant_btn = _switch(_field_row(_sandbox_box, "Instant build"), "InstantBuild")
	_instant_btn.toggled.connect(func(on: bool): set_instant_build(on))
	_note(_sandbox_box, NOTE_INSTANT, null)
	_citizens_box = _field_row(mo, "Self-running citizens")      # lane cit-bal: the saved setting /citizens on|off also sets
	_citizens_box.name = "CitizensRow"
	_citizens_btn = _switch(_citizens_box, "Citizens")
	_citizens_btn.toggled.connect(func(on: bool): set_citizens(on))
	_note(mo, NOTE_CITIZENS, _citizens_box).name = "CitizensNote"
	_jobs_box = _field_row(mo, "Wage jobs")             # lane v021-J4: the saved setting /jobs on|off also sets
	_jobs_box.name = "JobsRow"
	_jobs_btn = _switch(_jobs_box, "Jobs")
	_jobs_btn.tooltip_text = "Adults take paid jobs at the buildings that hire them, learn skills and go to school.\nNeeds self-running citizens. Applies to new worlds and loads."
	_jobs_btn.toggled.connect(func(on: bool): set_jobs(on))
	_note(mo, NOTE_JOBS, _jobs_box).name = "JobsNote"
	var srow := _field_row(mo, "Seed")
	_seed_edit = LineEdit.new()
	_seed_edit.name = "Seed"
	_seed_edit.placeholder_text = "random"
	_seed_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_edit.text_changed.connect(func(_t: String): _seed_changed())
	srow.add_child(_seed_edit)
	_note(mo, NOTE_SEED, null)
	var prow := _field_row(mo, "Planet name")
	_planet_edit = LineEdit.new()
	_planet_edit.name = "PlanetName"
	_planet_edit.max_length = 24
	_planet_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_planet_edit.text_changed.connect(func(_t: String): _planet_custom = true)
	prow.add_child(_planet_edit)
	var rr := Button.new()
	rr.name = "Reroll"
	rr.text = "Reroll"
	rr.theme_type_variation = &"GameButton"
	rr.custom_minimum_size = Vector2(110, 40)
	rr.pressed.connect(reroll_planet)
	prow.add_child(rr)
	_note(mo, NOTE_PLANET, null)
	var pad := Control.new()                     # v024-simp (item 15): room under the last row (Difficulty was cut)
	pad.name = "BottomPad"
	pad.custom_minimum_size = Vector2(0, MORE_PAD)
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mo.add_child(pad)
	mo.minimum_size_changed.connect(_fit_more_options)   # wrapped notes grow after the first layout
	_seed_note = _label(v, "", 14)              # only for "Couldn't create the world folder." (no seed echo)
	_seed_note.name = "CreateNote"
	_seed_note.modulate = Color(1, 0.85, 0.7, 1)
	_seed_note.visible = false
	set_world_type("survival")
	set_difficulty(Defs.Difficulty.CHILL)
	var brow := _hrow(v)
	_button(brow, "Create New World", create_from_page).name = "Create"
	_button(brow, "Cancel", back)
	set_more_options(false)
	get_viewport().size_changed.connect(func(): _fit_more_options.call_deferred())
	return _page_root(v)

## One plain sentence under a create-form row (dim, wrapping). With a row, it shows and hides with that row.
func _note(parent: Node, text: String, row: Control) -> Label:
	var l := _label(parent, text, 14)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.modulate = Color(1, 1, 1, 0.78)
	if row != null:
		l.visible = row.visible
		row.visibility_changed.connect(func(): l.visible = row.visible)
	return l

## Show or fold the "More options" section (folded every time the page opens).
func set_more_options(on: bool) -> void:
	_more_btn.set_pressed_no_signal(on)
	_more_btn.text = "Hide options" if on else "More options"
	_more_scroll.visible = on
	if on:
		_fit_more_options()

func more_options_shown() -> bool:
	return _more_scroll != null and _more_scroll.visible

## The More options list scrolls inside the panel when the window is too short for all of it.
func _fit_more_options() -> void:
	if _more_scroll == null or _more_list == null:
		return
	var room := get_viewport().get_visible_rect().size.y - 340.0
	var want := _more_list.get_combined_minimum_size().y + MORE_PAD
	var cap := maxf(160.0, room)
	var h := minf(want, cap)
	if want > cap:
		# v024-simp (item 15): too tall: stop the box at the end of the last whole row, so no row (Difficulty at
		# 1280x720) shows half cut; the rest scrolls into view.
		var sep := float(_more_list.get_theme_constant(&"separation"))
		var y := 0.0
		var fit := 0.0
		for ch in _more_list.get_children():
			var cc := ch as Control
			if cc == null or not cc.visible:
				continue
			var e := y + cc.get_combined_minimum_size().y
			if e > cap:
				break
			fit = e
			y = e + sep
		if fit > 0.0:
			h = fit
	if _more_scroll.custom_minimum_size.y != h:
		_more_scroll.custom_minimum_size = Vector2(0, h)

## The one-line summary of what Create makes now ("Survival, Chill"), plus anything turned off.
func create_summary() -> String:
	var t: String = WORLD_TYPE_NAMES[WORLD_TYPES.find(world_type)]
	if world_type == "survival" and survival_start == "city":
		t += " (Developed city)"
	elif world_type == "sandbox":
		t += " (%s)" % SANDBOX_START_NAMES[SANDBOX_STARTS.find(sandbox_start)]
	var out := "%s, %s" % [t, Defs.DIFFICULTY_NAMES[_difficulty]]
	if world_type == "survival" and survival_start != "city" and not citizens_on():
		out += ", no self-running citizens"
	return out

func _update_summary() -> void:
	if _summary_label != null:
		_summary_label.text = create_summary()

## Lane sandbox: a row of toggle buttons in one group (the difficulty buttons' look); cb(index) on press.
func _choice_buttons(row: BoxContainer, prefix: String, names: Array, cb: Callable) -> Array:
	var group := ButtonGroup.new()
	var out: Array = []
	for i in names.size():
		var b := Button.new()
		b.text = names[i]
		b.name = prefix + String(names[i]).replace(" ", "")
		b.theme_type_variation = &"GameButton"
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(0, 40)
		_mark_selected_style(b)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var idx := i
		b.pressed.connect(func(): cb.call(idx))
		row.add_child(b)
		out.append(b)
	return out

func set_world_type(t: String) -> void:
	world_type = t if WORLD_TYPES.has(t) else "survival"
	for j in _type_buttons.size():
		_type_buttons[j].set_pressed_no_signal(WORLD_TYPES[j] == world_type)
	_type_label.text = TYPE_TEXT[world_type]
	_sandbox_box.visible = world_type == "sandbox"
	_citizens_box.visible = world_type != "sandbox"   # a sandbox world keeps the old colony
	_jobs_box.visible = _citizens_box.visible
	set_survival_start(survival_start)
	set_sandbox_start(sandbox_start)
	set_instant_build(instant_build)
	_show_citizens()
	_update_summary()

## Lane exchange-start: the survival Start row (dev builds only; hidden, and "fresh", otherwise). The Developed city is
## always a citizens world, so the Citizens toggle hides while it is picked.
func set_survival_start(st: String) -> void:
	var shown := DevBuild.dev_starts()
	survival_start = st if shown and SURVIVAL_STARTS.has(st) else "fresh"
	for j in _sv_start_buttons.size():
		_sv_start_buttons[j].set_pressed_no_signal(SURVIVAL_STARTS[j] == survival_start)
	_sv_start_box.visible = shown and world_type == "survival"
	var city := world_type == "survival" and survival_start == "city"
	_type_label.text = CITY_TEXT if city else TYPE_TEXT[world_type]
	_citizens_box.visible = world_type != "sandbox" and not city
	_jobs_box.visible = world_type != "sandbox"   # lane v021-J4: the Developed city is a citizens world, jobs still apply
	_update_summary()

func set_sandbox_start(st: String) -> void:
	sandbox_start = st if SANDBOX_STARTS.has(st) else "town"
	for j in _start_buttons.size():
		_start_buttons[j].set_pressed_no_signal(SANDBOX_STARTS[j] == sandbox_start)
	_update_summary()

## Lane cit-bal: new survival worlds land with self-running citizens (on) or the old colony (off). Saved at once in
## the ui prefs (game/citizens_new_worlds, default on), the same setting /citizens on|off writes.
func set_citizens(on: bool) -> void:
	if prefs != null:
		prefs.citizens = on
		prefs.save_cfg()
	_show_citizens()

## Lane v021-J4: wage jobs for new worlds and disk loads (prefs.jobs, ui prefs game/jobs_new_worlds, default off),
## the same setting /jobs on|off writes. Jobs need self-running citizens, so the button greys while citizens are off.
func set_jobs(on: bool) -> void:
	if prefs != null:
		prefs.jobs = on
		prefs.save_cfg()
	_show_jobs()

func jobs_on() -> bool:
	return prefs != null and bool(prefs.jobs)

func _show_jobs() -> void:
	if _jobs_btn == null:
		return
	var on := jobs_on()
	_jobs_btn.set_pressed_no_signal(on)
	_jobs_btn.text = switch_text(on)
	_jobs_btn.disabled = not citizens_on()

func citizens_on() -> bool:
	return prefs == null or bool(prefs.citizens)

func _show_citizens() -> void:
	if _citizens_btn == null:
		return
	var on := citizens_on()
	_citizens_btn.set_pressed_no_signal(on)
	_citizens_btn.text = switch_text(on)
	_show_jobs()
	_update_summary()

func set_instant_build(on: bool) -> void:
	instant_build = on
	_instant_btn.set_pressed_no_signal(on)
	_instant_btn.text = switch_text(on)

## Toggle buttons: the chosen one gets a light fill and a thick paper border (the theme's pressed amber is too subtle).
static func _mark_selected_style(b: Button) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = GameTheme.AMBER.lightened(0.3)
	sb.border_color = GameTheme.PAPER
	sb.set_border_width_all(4)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.anti_aliasing = false
	b.add_theme_stylebox_override("pressed", sb)
	b.add_theme_stylebox_override("hover_pressed", sb)

func _field_row(parent: Node, label: String) -> BoxContainer:
	var h := _hrow(parent, 12)
	var l := _label(h, label, 17)
	l.custom_minimum_size = Vector2(130, 0)
	return h

## v024-simp (item 15): an On/Off switch at the end of a field row (the row's label names the setting; the switch shows
## only its state): a toggle button, pressed = On, a fixed width so every switch lines up at the right.
func _switch(row: BoxContainer, node_name: String) -> Button:
	var l := row.get_child(0) as Control
	if l != null:
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var b := Button.new()
	b.name = node_name
	b.theme_type_variation = &"GameButton"
	b.toggle_mode = true
	b.custom_minimum_size = Vector2(110, 40)
	_mark_selected_style(b)
	row.add_child(b)
	return b

static func switch_text(on: bool) -> String:
	return "On" if on else "Off"

func _field(parent: Node, label: String, value: String) -> LineEdit:
	var h := _field_row(parent, label)
	var e := LineEdit.new()
	e.text = value
	e.max_length = 40
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(e)
	return e

func _open_create() -> void:
	_name_edit.text = "New World"
	_seed_edit.text = seed_hint
	_random_seed_pick = _random_seed()
	_variant = 0
	_planet_custom = false
	set_difficulty(Defs.Difficulty.CHILL)
	sandbox_start = "town"
	instant_build = true
	survival_start = "fresh"
	set_world_type("survival")
	_seed_note.visible = false
	set_more_options(false)
	_update_preview()
	_name_edit.grab_focus()
	_name_edit.select_all()

## The seed Create will use: the box (digits / text hash) or the random pick made when the page opened.
func form_seed() -> int:
	var t := _seed_edit.text.strip_edges()
	return _random_seed_pick if t == "" else seed_from_text(t)

func _seed_changed() -> void:
	_variant = 0
	_update_preview()

func _update_preview() -> void:
	var s := form_seed()
	if not _planet_custom:
		_planet_edit.text = Names.planet_name(s, _variant)

func reroll_planet() -> void:
	_variant += 1
	_planet_custom = false
	_update_preview()

func set_difficulty(i: int) -> void:
	_difficulty = i
	for j in _diff_buttons.size():
		_diff_buttons[j].set_pressed_no_signal(j == i)
	_diff_label.text = DIFF_TEXT[i]
	_update_summary()

func create_from_page() -> String:
	if store == null:
		return ""
	var s := form_seed()
	var planet := _planet_edit.text.strip_edges()
	if planet == "":
		planet = Names.planet_name(s, _variant)
	var meta: Dictionary = store.create_world(_name_edit.text, s, _difficulty, planet)
	if meta.is_empty():
		_seed_note.text = "Couldn't create the world folder."
		_seed_note.visible = true
		return ""
	if world_type == "sandbox":                  # lane sandbox: optional meta keys
		meta["world_type"] = "sandbox"
		meta["sandbox_start"] = sandbox_start
		meta["instant_build"] = instant_build
		store.save_meta(meta)
	elif survival_start == "city" and DevBuild.dev_starts():   # lane exchange-start (dev builds only)
		meta["dev_start"] = "city"
		store.save_meta(meta)
	if _host_new:                                # MP-UI: "New World to Host": names (first time), then host it
		_host_new = false
		begin_host(String(meta.id))
		return String(meta.id)
	new_world.emit(String(meta.id))
	return String(meta.id)

## Test hook: fill the Create New World form and press Create. planet "" = keep the generated one.
func create_from_form(name: String, seed_text: String, difficulty: int, planet: String = "", type: String = "survival",
		start: String = "town", instant: bool = true, sv_start: String = "fresh") -> String:
	show_page("create")
	_name_edit.text = name
	_seed_edit.text = seed_text
	_seed_changed()
	set_difficulty(difficulty)
	set_world_type(type)
	set_survival_start(sv_start)
	set_sandbox_start(start)
	set_instant_build(instant)
	if planet != "":
		_planet_edit.text = planet
		_planet_custom = true
	return create_from_page()

func planet_preview() -> String:
	return _planet_edit.text

# --- Rename / delete ---------------------------------------------------------------

func _page_rename() -> Control:
	var v := _panel("Rename World", 520)
	_rename_edit = LineEdit.new()
	_rename_edit.name = "RenameEdit"
	_rename_edit.max_length = 40
	_rename_edit.text_submitted.connect(func(t: String): rename_selected(t))
	v.add_child(_rename_edit)
	_rename_note = _why_label(v, "RenameNote")
	var r := _hrow(v)
	_button(r, "Save", func(): rename_selected(_rename_edit.text))
	_button(r, "Cancel", back)
	return _page_root(v)

## Test hook + Save: rename the selected world (display name only), back to the list.
func rename_selected(name: String) -> bool:
	return _when_free(_selected, _rename_now.bind(name))

func _rename_now(name: String) -> bool:
	var ok: bool = store != null and _selected != "" and store.rename_world(_selected, name)
	_say_refused(_rename_note, ok, "The new name could not be saved. Try again in a moment.")
	if ok and _page == "rename":
		show_page("worlds")
	return ok

## Lane small-7: why Save or Delete did nothing, on the page itself (hidden when it worked and when the page opens).
const HELD_LINE := "This world is open somewhere else. Close it there first."
func _why_label(parent: Node, n: String) -> Label:
	var l := _label(parent, "", 16)
	l.name = n
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", ERR_INK)
	l.visible = false
	return l

func _say_refused(note: Label, ok: bool, files_line: String) -> void:
	if note == null:
		return
	var why: String = store.refused if store != null else ""
	note.text = "" if ok else HELD_LINE if why == "held" else "Type a name first." if why == "name" else files_line
	note.visible = note.text != ""

## Lane small-7: the two small pages were 520 px in every window, so a phone held upright cut them off on the right, the
## line above with them. Narrower than that they take the window less 8 px each side, as the names page does.
func _fit_ask() -> void:
	for k in ["rename", "delete"]:
		var page: Control = _pages.get(k)
		if page != null and is_instance_valid(page) and page.is_inside_tree():
			(page.get_child(0) as Control).custom_minimum_size.x = clampf(page.get_viewport_rect().size.x - 16.0, 0.0, 520.0)

## Lane small-10: the three wide pages kept their desktop width in every window, so a phone held upright cut their
## headings and put Create, Cancel and Rejoin outside it. Narrower than its full width a page takes the window less 8 art
## px each side (room for the scroll bar), with smaller margins and heading; a row too wide for that stands under each
## other, a line too long wraps, and Select World's list gives up height before the page itself has to scroll. With room
## for the full width everything is exactly as built.
const FIT_PAGES := {"worlds": 760.0, "create": 620.0, "multiplayer": 0.0}   # (multiplayer: _fit_multiplayer sets it)
const WORLD_ROW_H := 70.0
const HOST_ROW_H := 58.0
const LIST_H_MIN := 148.0          # two world rows as built
var _list_tall := false            # Select World's rows stand (name over dates) in this window

func _ask_fit() -> void:
	if not _fit_asked:
		_fit_asked = true
		_fit_pages.call_deferred()

func _fit_pages() -> void:
	_fit_asked = false
	if _overlay == null or not _overlay.is_inside_tree():
		return
	var vp := _overlay.get_viewport_rect().size
	if vp.x < 320.0:                   # (no real window: the game's smallest is wider)
		return
	var k := GameTheme.scale_for(vp)
	var avail := vp.x - 16.0 * k
	for key: String in FIT_PAGES:
		var page: Control = _pages.get(key)
		if page == null or not is_instance_valid(page):
			continue
		var panel := page.get_child(0) as PanelContainer
		var full: float = FIT_PAGES[key] if FIT_PAGES[key] > 0.0 else MP_W_PER_SCALE * k
		var narrow := full > avail
		if FIT_PAGES[key] > 0.0:
			panel.custom_minimum_size.x = minf(full, avail)
		var pad := 10 if narrow else 18
		var margin := panel.get_child(0) as MarginContainer
		for side in ["left", "right", "top", "bottom"]:
			if margin.get_theme_constant("margin_" + side) != pad:
				margin.add_theme_constant_override("margin_" + side, pad)
		var title := margin.get_child(0).get_child(0) as Label
		var fs := 22 if narrow else 30
		if title.get_theme_font_size("font_size") != fs:
			title.add_theme_font_size_override("font_size", fs)
		_fit_parts(panel, narrow, avail - 2.0 * pad - panel.get_theme_stylebox(&"panel").get_minimum_size().x)
		if key == "worlds":
			_list_tall = narrow
			_fit_world_list(panel, narrow or k == 1, narrow, vp.y - 8.0 * k)
		elif key == "multiplayer":
			var row_h := HOST_ROW_H              # (all as tall as the tallest: the list scrolls by whole rows)
			for b: Button in _host_rows.values():
				row_h = maxf(row_h, _fit_row_words(b, HOST_ROW_H, narrow or k == 1))
			for b: Button in _host_rows.values():
				b.custom_minimum_size.y = row_h
			_fit_multiplayer()

## The words and rows of one page in `room` px (narrow), or as built.
func _fit_parts(panel: Control, narrow: bool, room: float) -> void:
	var bar := _more_scroll.get_v_scroll_bar().get_combined_minimum_size().x + _more_scroll.get_theme_constant("scrollbar_h_separation")
	for c: Control in panel.find_children("*", "Label", true, false) + panel.find_children("*", "Button", true, false):
		if c.has_meta(&"fit_wrap"):
			if not narrow:
				c.autowrap_mode = TextServer.AUTOWRAP_OFF
				c.remove_meta(&"fit_wrap")
		elif narrow and c.text != "" and c.autowrap_mode == TextServer.AUTOWRAP_OFF \
				and c.get_combined_minimum_size().x > room - (bar if _more_scroll.is_ancestor_of(c) else 0.0):
			c.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			c.set_meta(&"fit_wrap", true)
	var rows := panel.find_children("*", "BoxContainer", true, false)
	rows.reverse()                     # inner rows first: they decide how wide the outer ones are
	for r: BoxContainer in rows:
		if not r.has_meta(&"fit_row"):
			continue
		var w := -float(r.get_theme_constant("separation"))
		for ch in r.get_children():
			if ch is Control and ch.visible:
				w += ch.get_combined_minimum_size().x + r.get_theme_constant("separation")
		r.vertical = narrow and w > room - (bar if _more_scroll.is_ancestor_of(r) else 0.0)

## Select World's rows (narrow: the dates under the name) and the height of their list in a window `tall` px high.
func _fit_world_list(panel: Control, small: bool, narrow: bool, tall: float) -> void:
	for b: Button in _rows.values():
		var body := b.find_child("Body", true, false) as BoxContainer
		if body.vertical != narrow:
			body.vertical = narrow
			for l in body.get_child(1).get_children():
				l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if narrow else HORIZONTAL_ALIGNMENT_RIGHT
		b.custom_minimum_size.y = _fit_row_words(b, WORLD_ROW_H, small)
	var base := LIST_H_BUSY if _busy_label.visible else LIST_H
	var rest := panel.get_combined_minimum_size().y - _list_scroll.get_combined_minimum_size().y
	_list_scroll.custom_minimum_size.y = clampf(tall - rest, LIST_H_MIN, base)

## A world's row in a small window: its lines wrap instead of ending in dots, its tags stand under a name they leave too
## little room. Returns the height the row needs (`base`: as built, also where everything has room).
func _fit_row_words(b: Button, base: float, small: bool) -> float:
	var mc := b.get_child(0) as MarginContainer
	for l: Label in mc.find_children("*", "Label", true, false):
		if l.get_parent() is PanelContainer:     # a tag's word
			continue
		if not l.has_meta(&"trim"):
			l.set_meta(&"trim", l.clip_text)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if small and (l.get_meta(&"trim") or _list_tall) else TextServer.AUTOWRAP_OFF
		l.clip_text = l.get_meta(&"trim") and not small
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS if l.clip_text else TextServer.OVERRUN_NO_TRIMMING
	var nrow := mc.find_child("NameRow", true, false) as BoxContainer
	var name_l := nrow.get_child(0) as Label
	var room := b.size.x - mc.get_theme_constant("margin_left") - mc.get_theme_constant("margin_right")
	var need := name_l.get_theme_font("font").get_string_size(name_l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, name_l.get_theme_font_size("font_size")).x
	for i in range(1, nrow.get_child_count()):
		need += (nrow.get_child(i) as Control).get_combined_minimum_size().x + nrow.get_theme_constant("separation")
	nrow.vertical = small and nrow.get_child_count() > 1 and need > room
	if not small:
		return base
	return maxf(base, mc.get_combined_minimum_size().y + (12.0 if _list_tall else 8.0))

## The picked world's row stays in view when the rows of a narrow window have found their heights.
func _show_selected_row() -> void:
	var r: Button = _rows.get(_selected)
	if not _list_tall or r == null or not is_instance_valid(r):
		return
	var top := r.position.y
	var view := _list_scroll.size.y
	if top < _list_scroll.scroll_vertical or r.size.y >= view:
		_list_scroll.scroll_vertical = int(top)
	elif top + r.size.y > _list_scroll.scroll_vertical + view:
		_list_scroll.scroll_vertical = ceili(top + r.size.y - view)

func _page_delete() -> Control:
	var v := _panel("Delete World", 520)
	_delete_label = _label(v, "", 18)
	_delete_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_delete_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_delete_note = _why_label(v, "DeleteNote")
	var r := _hrow(v)
	_button(r, "Delete", func(): delete_selected()).name = "ConfirmDelete"
	_button(r, "Cancel", back)
	return _page_root(v)

## Test hook + the confirm page's Delete: delete the selected world, back to the list.
func delete_selected() -> bool:
	return _when_free(_selected, _delete_now)

func _delete_now() -> bool:
	var ok: bool = store != null and _selected != "" and store.delete_world(_selected)
	_say_refused(_delete_note, ok, "Not every file could be deleted. Try again in a moment.")
	if ok:
		_selected = ""
		if _page == "delete":
			show_page("worlds")
	return ok

# --- Seeds ------------------------------------------------------------------------

static func _random_seed() -> int:
	var r := RandomNumberGenerator.new()
	r.randomize()
	return r.randi() & 0x7fffffff

## Digits = that seed; any other text = FNV-1a of it (stable across engine versions); empty = random.
static func seed_from_text(t: String) -> int:
	t = t.strip_edges()
	if t == "":
		return _random_seed()
	if t.is_valid_int():
		return t.to_int() & 0x7fffffff
	var h := 2166136261
	for b in t.to_utf8_buffer():
		h = ((h ^ b) * 16777619) & 0xffffffff
	return h & 0x7fffffff

# --- Multiplayer (MP-UI) -----------------------------------------------------------------
# Home > Multiplayer: join a friend with the invite code, Rejoin a recent world, Host one of my worlds (or a new one),
# PvP on/off (the selected world's saved setting; saved with it when hosted). Home > Multiplayer > names: the username + civilization a new colony gets (a joiner after need_names;
# the host the first time a world is hosted). main creates the session inside join_world / host_world; right after
# the emit the title binds it (bind_net) for need_names / names_refused / attached / ended. Built once; refreshed
# only when a page opens (no per-frame work).

const JOIN_HINT := "Ask the host for the invite code on their screen."
# The host's refusal lines (net/session.gd kick() / ban(); the host sends them, the tests and QA pin them there), said
# plainly on the join line. A ban also drops that world from the Rejoin list (it would only be refused again).
const HOST_KICKED := "Removed by the host"
const HOST_BANNED := "You can't join this world"
const KICKED_LINE := "You were kicked."
const BANNED_LINE := "You were banned from this world."
const ERR_INK := Color("#a8282f")      # the panels' error ink on cream (= ui/econ/econ_ui.gd BAD, the Players panel's "Banned")
# The PvP row + note on the Host column (v0.2.0: the army update backs them with the world's "pvp" lobby setting,
# net/session.gd pvp() / set_pvp(), and the sim's 2-day new-colony protection). v0.1.10 hid them (false).
const SHOW_PVP := true
const PVP_NOTE := "New colonies are protected for their first 2 days."
const SERVER_TIP := "Runs in the background so friends can keep playing after you leave"
const RUNNING_TAG := "Running"         # v021-mp-menu: a Host-list world a live server process holds (WorldLock "server")
const LOCK_NOTE := "These can't be changed in this world."
const JOIN_NAMES_NOTE := "Your friend's world needs a name for you and your colony."
const HOST_NAMES_NOTE := "Pick your names before you host this world."
const PLACEHOLDER_NAME := "Player"     # main's join fallback name; never prefilled as a real one
const MP_ROWS := 3                     # the Rejoin and Host lists are this many WHOLE rows tall (more rows scroll)
const MP_W_PER_SCALE := 470.0          # Multiplayer panel width per ui scale step: 940 at 720p, 1410 at 1080p, 1880 at 1440p

var host_pvp := true                   # the PvP toggle: the selected world's saved setting (never hosted = ON); main
                                       # reads it when it hosts and saves it with the world (Session.set_pvp)
var _pvp_touched := false              # the player picked On/Off since the row was last seeded from a world
var host_civ := ""                     # the host's civilization from the names page ("" = Session.default_civ)
var recent_path := ""                  # ui/mp_recent.gd file ("" = user://mp/recent.json; tests use a temp path)
var remember_name := true              # Continue saves the username (Session.save_name); tests turn it off
var _host_new := false                 # Create was opened from "New World to Host"
var _host_id := ""                     # the world being hosted (names page in host mode)
var _host_sel := ""                    # the world picked in the Host list
var _host_rows := {}                   # id -> Host-list row Button
var _host_list: VBoxContainer
var _host_empty: Label
var _host_btn: Button
var _server_btn: Button                # lane server-mode: Run as server (enabled with Host Selected World)
var _as_server := false                # lane server-mode: the host flow in progress is Run as server
var _host_label: Label                 # lane server-mode: why hosting failed (hidden while empty: no layout change)
var _pvp_toggle: Button                # v021-mp-menu: ONE PvP toggle ("PvP: On" / "PvP: Off"; pressed = On)
var _stop_btn: Button                  # v021-mp-menu: Stop server (shown when the selected world runs as a server)
var _running := {}                     # v021-mp-menu: id -> its live server lock ({pid, port, kind, ...})
var _banner: Label                     # v021-mp-menu: the reason banner at the top of the page ("" = hidden)
var _claim_toggle: Button              # v021-mp-menu: "Moving to a new PC, or adding one?" shows / hides the claim code
var _claim_box: VBoxContainer
var _join_code: LineEdit               # the invite code box (tests drive _join_code / _join_label / _join_pressed)
var _join_label: Label                 # the hint line: the hint or Connecting... (why it failed: _banner)
var _join_claim: LineEdit              # optional claim code (the host's "Move to new PC"): main.join_world reads claim_text()
var _recent_box: VBoxContainer
var _recent_empty: Label
var _hosts_wait := false               # refresh_hosts() waits for a held button
var _recent_preview = null             # preview_recent(list): shown instead of the file (shot tools)
var _mp_panel: Control                 # the Multiplayer GamePanel (its width follows the ui scale: _fit_multiplayer)
var _mp_lists: Array = []              # the page's ScrollContainers (Rejoin, Host): whole rows, bar beside the rows
var _names_mode := ""                  # "join" (need_names) / "host" (first time hosting); "" = join
var _join_name: LineEdit               # names page: Username
var _civ_edit: LineEdit                # names page: Civilization
var _name_err: Label
var _civ_err: Label
var _names_note: Label
var _names_panel: PanelContainer       # smallfix: the names page's GamePanel (narrow windows: _fit_names)
var _names_fit: Array = []             # smallfix: [field label, field label, error pad, error pad] (130 px when wide)
var _continue_btn: Button
var _refused := {}                     # field -> the host's last refusal, shown until that field is edited
var _names_wait := false               # Continue sent the names; waiting for attached / names_refused / ended
var _net_wr: WeakRef = null            # the session bound with bind_net
var _join_try := ""                    # the invite code of the last Join a Friend / Rejoin (normalized), for a ban's Rejoin cleanup
var _joined := {}                      # {code, world, host} of the world this join attached to ({} until attached)

func _page_multiplayer() -> Control:
	var v := _panel("Multiplayer", 940)
	_mp_panel = v.get_parent().get_parent() as Control
	# v021-mp-menu: the reason banner: why a join failed or a session ended, until the next action on the page. Named
	# JoinStatus: the name tools look up for "why the join line says no" (the hint line below the code is JoinHint).
	_banner = _label(v, "", 19)
	_banner.name = "JoinStatus"
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_banner.add_theme_color_override("font_color", ERR_INK)
	_banner.visible = false
	var cols := _hrow(v, 24)
	# Join (left): the code and ONE Join button, one hint line, the claim code tucked away, then Rejoin rows.
	var jl := _column(cols)
	_label(jl, "Join a friend", 21)
	var jr := _hrow(jl, 10)
	_join_code = LineEdit.new()
	_join_code.name = "InviteCode"
	_join_code.placeholder_text = "Invite code"
	_join_code.max_length = 12
	_join_code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_join_code.text_submitted.connect(func(_t: String): _join_pressed())
	jr.add_child(_join_code)
	var jb := _button(jr, "Join", _join_pressed, 110)
	jb.name = "JoinaFriend"                    # the old "Join a Friend" button's name
	jb.size_flags_horizontal = Control.SIZE_FILL
	_join_label = _label(jl, JOIN_HINT, 16)
	_join_label.name = "JoinHint"
	_join_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_join_label.modulate = Color(1, 0.88, 0.7)
	_claim_toggle = _button(jl, "Moving to a new PC, or adding one?", toggle_claim)
	_claim_toggle.name = "ClaimToggle"
	_claim_toggle.custom_minimum_size = Vector2(0, 32)
	_claim_toggle.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_claim_box = VBoxContainer.new()
	_claim_box.name = "ClaimBox"
	_claim_box.add_theme_constant_override("separation", 6)
	_claim_box.visible = false
	jl.add_child(_claim_box)
	var mv := _label(_claim_box, "Add the claim code the host gave you.", 15)
	mv.name = "ClaimHint"
	mv.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	mv.modulate = Color(1, 1, 1, 0.75)
	_join_claim = LineEdit.new()
	_join_claim.name = "ClaimCode"
	_join_claim.placeholder_text = "Claim code"
	_join_claim.max_length = 12
	_join_claim.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_join_claim.text_submitted.connect(func(_t: String): _join_pressed())
	_claim_box.add_child(_join_claim)
	_label(jl, "Recent worlds", 18)
	_recent_box = _scroll_list(jl, 40, "Recent")
	_recent_empty = _label(_recent_box, "No recent worlds yet.", 15)
	_recent_empty.modulate = Color(1, 1, 1, 0.75)
	# Host (right): the world list, ONE primary button (Host, or Join + Stop server for a world running as a server),
	# Host as a server + New world, and one PvP toggle.
	var hr := _column(cols)
	_label(hr, "Host a world", 21)
	_host_list = _scroll_list(hr, 58, "HostList")
	_host_empty = _label(_host_list, "No worlds yet. Make a new one to host.", 15)
	_host_empty.modulate = Color(1, 1, 1, 0.75)
	var hb := _hrow(hr, 10)
	_host_btn = _button(hb, "Host", host_selected)
	_host_btn.name = "HostSelectedWorld"       # the old "Host Selected World" button's name
	_stop_btn = _button(hb, "Stop server", stop_selected)
	_stop_btn.name = "StopServer"
	_stop_btn.visible = false
	var sb := _hrow(hr, 10)
	_server_btn = _button(sb, "Host as a server", server_selected)
	_server_btn.name = "RunAsServer"
	_server_btn.tooltip_text = SERVER_TIP
	_button(sb, "+ New world", new_world_to_host).name = "NewWorldtoHost"   # the old "New World to Host" name
	_host_label = _label(hr, "", 16)
	_host_label.name = "HostStatus"
	_host_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_host_label.add_theme_color_override("font_color", ERR_INK)
	_host_label.visible = false
	var pvp_row := _hrow(hr, 10)
	pvp_row.name = "PvpRow"
	pvp_row.visible = SHOW_PVP             # hidden rows take no space or separation in the column (no gap)
	_pvp_toggle = _button(pvp_row, "PvP: On", func(): pick_host_pvp(_pvp_toggle.button_pressed))
	_pvp_toggle.name = "PvpToggle"
	_pvp_toggle.toggle_mode = true
	_pvp_toggle.tooltip_text = PVP_NOTE
	set_host_pvp(host_pvp)
	_button(v, "Back", back)
	return _page_root(v)

func _column(parent: Node) -> VBoxContainer:
	var c := VBoxContainer.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.add_theme_constant_override("separation", 10)
	parent.add_child(c)
	return c

## A list of rows (min height `row_h` each) that shows MP_ROWS whole rows and scrolls a row at a time (_fit_list).
func _scroll_list(parent: Node, row_h: float, list_name: String) -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.name = list_name + "Scroll"
	sc.set_meta(&"row_h", row_h)
	sc.custom_minimum_size = Vector2(0, MP_ROWS * row_h + (MP_ROWS - 1) * 6)
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(sc)
	var l := VBoxContainer.new()
	l.name = list_name
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_constant_override("separation", 6)
	sc.add_child(l)
	sc.gui_input.connect(func(e: InputEvent): _list_wheel(sc, e))
	var bar := sc.get_v_scroll_bar()
	bar.value_changed.connect(func(_v: float):
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):   # a grabber drag snaps when it lets go
			_snap_list(sc))
	bar.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and not e.pressed:
			_snap_list.call_deferred(sc))
	_mp_lists.append(sc)
	return l

## Multiplayer page sizes for this window (built, opened, lists refreshed, window resized): the panel widens with the
## ui scale (the buttons' text grows with it), each list is exactly MP_ROWS whole rows tall, the scroll bar beside them.
func _fit_multiplayer() -> void:
	if _mp_panel == null or not is_instance_valid(_mp_panel) or not _mp_panel.is_inside_tree():
		return
	var vp := _mp_panel.get_viewport_rect().size
	var k := GameTheme.scale_for(vp)
	_mp_panel.custom_minimum_size.x = maxf(minf(MP_W_PER_SCALE * k, vp.x - 16.0 * k), 0.0)
	for sc: ScrollContainer in _mp_lists:
		_fit_list(sc, k)

## One list: height = MP_ROWS rows + the gaps between them (a row = its tallest row's minimum height, so a row never
## shows in half), the scroll bar its art's full width (8 art px) with a 3 art px gap before the rows.
func _fit_list(sc: ScrollContainer, k: int) -> void:
	var box := sc.get_child(0) as VBoxContainer
	var row_h := float(sc.get_meta(&"row_h", 40.0))
	for c in box.get_children():
		if c is Button:
			row_h = maxf(row_h, c.get_combined_minimum_size().y)
			if c.has_meta(&"rejoin"):
				_fit_rejoin(c)
	var sep := box.get_theme_constant("separation")
	sc.set_meta(&"pitch", row_h + sep)
	sc.custom_minimum_size.y = MP_ROWS * row_h + (MP_ROWS - 1) * sep
	sc.get_v_scroll_bar().custom_minimum_size.x = 8 * k
	sc.add_theme_constant_override("scrollbar_h_separation", 3 * k)   # the gap between the rows and the bar
	sc.add_theme_constant_override("scrollbar_v_separation", 3 * k)
	_snap_list(sc)

## Mouse wheel over a list: one whole row per notch (the default step would stop between rows).
func _list_wheel(sc: ScrollContainer, e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb == null or not mb.pressed or not (mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]):
		return
	var pitch := float(sc.get_meta(&"pitch", 0.0))
	var bar := sc.get_v_scroll_bar()
	if pitch <= 0.0 or not bar.visible:
		return
	var step := pitch if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN else -pitch
	bar.value = clampf(snappedf(bar.value, pitch) + step, 0.0, maxf(bar.max_value - bar.page, 0.0))
	sc.accept_event()

## Scroll to the nearest whole row (keyboard focus already lands on whole rows: the list is MP_ROWS rows tall).
func _snap_list(sc: ScrollContainer) -> void:
	var pitch := float(sc.get_meta(&"pitch", 0.0))
	var bar := sc.get_v_scroll_bar()
	if pitch <= 0.0:
		return
	var v := snappedf(bar.value, pitch)
	if absf(v - bar.value) > 0.5:
		bar.value = v

func _open_multiplayer(fresh: bool) -> void:
	if fresh:
		_join_label.text = JOIN_HINT
		_ink_join(JOIN_HINT)
		host_status("")
		mp_banner("")                        # leaving the page and coming back clears the last reason
		if _claim_box != null and _join_claim.text.strip_edges() == "":
			_claim_box.visible = false
	_refresh_host_list()
	_refresh_recent(_recent_preview if _recent_preview != null else MpRecent.load_list(recent_path))
	_fit_multiplayer.call_deferred()
	if _join_code.is_inside_tree():
		_join_code.grab_focus()

## Shot tools / tests: show these Rejoin entries ([{code, world, host, url, t}]) instead of recent.json.
func preview_recent(list: Array) -> void:
	_recent_preview = list.duplicate(true)
	if _recent_box != null:
		_refresh_recent(_recent_preview)

func _refresh_recent(list: Array) -> void:
	for c in _recent_box.get_children():
		if c != _recent_empty:
			_recent_box.remove_child(c)
			c.queue_free()
	var entries := MpRecent.clean(list)
	_recent_empty.visible = entries.is_empty()
	for e in entries:
		var b := Button.new()
		b.text = rejoin_text(e)
		b.name = "Rejoin_" + Session.normalize_code(String(e.code))
		b.theme_type_variation = &"GameButton"
		b.custom_minimum_size = Vector2(0, 40)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_text = true
		b.set_meta(&"rejoin", e)
		b.resized.connect(func(): _fit_rejoin(b))
		var code := String(e.code)
		b.pressed.connect(func(): rejoin(code))
		_recent_box.add_child(b)
	_fit_multiplayer.call_deferred()

## "Rejoin <world>  |  <host>" (only glyphs the pixel font has; the code when the world has no name).
static func rejoin_text(e: Dictionary, max_w: float = -1.0, font: Font = null, fs: int = 16) -> String:
	var w := WorldStore.clean_text(String(e.get("world", "")))
	var h := WorldStore.clean_text(String(e.get("host", "")))
	var head := w if w != "" else MpRecent.display_code(String(e.get("code", "")))
	var tail := SEP + h if h != "" else ""
	var s := "Rejoin " + head + tail
	if font == null or max_w <= 0.0 or _text_w(font, s, fs) <= max_w:
		return s
	while head.length() > 1:             # too wide: cut the world name short; the host's name always shows whole
		head = head.substr(0, head.length() - 1).strip_edges()
		s = "Rejoin " + head + "..." + tail
		if _text_w(font, s, fs) <= max_w:
			break
	return s

static func _text_w(font: Font, s: String, fs: int) -> float:
	return font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x

## A Rejoin button's text for its width (rejoin_text cut to fit; the tooltip keeps the whole line when it is cut).
func _fit_rejoin(b: Button) -> void:
	var e: Dictionary = b.get_meta(&"rejoin", {})
	var sb := b.get_theme_stylebox("normal")
	var room := b.size.x - (sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT) if sb != null else 0.0) - 2.0
	b.text = rejoin_text(e, room, b.get_theme_font("font"), b.get_theme_font_size("font_size"))
	var full := rejoin_text(e)
	b.tooltip_text = full if b.text != full else ""

## "Moving to a new PC, or adding one?": show / hide the claim code box (a code typed in it stays until it is used).
func toggle_claim() -> void:
	_claim_box.visible = not _claim_box.visible
	if _claim_box.visible:
		_join_claim.grab_focus()

func rejoin(code: String) -> void:
	_join_code.text = MpRecent.display_code(code)
	if _join_claim != null:
		_join_claim.text = ""                    # a Rejoin is my own colony already: no claim
	_join_pressed()

## The Join page's claim code box (moving my colony to this PC), "" when empty or no page.
func claim_text() -> String:
	return _join_claim.text.strip_edges() if _join_claim != null else ""

## Join a Friend: main.join_world makes the session; a new colony's names come from the names page (need_names).
func _join_pressed() -> void:
	var n = _live_net()
	if n != null and String(n.get("role")) == "client":   # already joining: the line shows how it goes
		return
	mp_banner("")
	_names_mode = "join"
	_names_wait = false
	_join_try = Session.normalize_code(_join_code.text)
	_joined = {}
	var saved := Session.saved_name("")
	join_world.emit(_join_code.text, saved if saved != "" else PLACEHOLDER_NAME)
	_bind_after_emit()

## Main's session lines (status and refusals) on the Multiplayer page; also the names page's note. Progress
## ("Connecting...", "Joining...", "Pick your names") goes on the hint line under the code; anything else is why a
## join failed or a session ended (wrong code, kicked, banned, lost the host): the reason banner at the top.
func join_status(text: String) -> void:
	if text == "" or _join_label == null:
		return
	text = plain_why(text)
	if is_progress(text):
		_join_label.text = text
	else:
		_join_label.text = JOIN_HINT
		mp_banner(text)
	_ink_join(_join_label.text)
	if _page == "names" and _names_mode != "host" and _names_note != null:
		_names_note.text = text

## A line that says how a join or host is going (not why it stopped).
static func is_progress(text: String) -> bool:
	return text.ends_with("...") or text == "Pick your names" or text == JOIN_HINT

## v021-mp-menu: the reason banner at the top of the Multiplayer page, in ERR_INK ("" hides it). It stays until the
## next action on the page (Join, Rejoin, Host, Host as a server, New world, Stop server) or the page is left. A
## ban also drops that world from the Rejoin list. Leaving on purpose never calls this.
func mp_banner(text: String) -> void:
	if _banner == null:
		return
	text = plain_why(text)
	if text == BANNED_LINE:
		_forget_banned()
	_banner.text = text
	_banner.visible = text != ""

func banner_text() -> String:
	return _banner.text if _banner != null and _banner.visible else ""

## The hint line's ink: always the page's own (failures go to the banner, in ERR_INK).
func _ink_join(_text: String) -> void:
	_join_label.remove_theme_color_override("font_color")

## The host's kick / ban refusal said plainly; any other line as it came.
static func plain_why(why: String) -> String:
	match why.strip_edges():
		HOST_KICKED:
			return KICKED_LINE
		HOST_BANNED:
			return BANNED_LINE
	return why

## Banned: no Rejoin button for that world any more (the world this join attached to, and the code it tried).
func _forget_banned() -> void:
	MpRecent.forget(_join_try, String(_joined.get("world", "")), String(_joined.get("host", "")), recent_path)
	if _recent_preview == null and _recent_box != null:
		_refresh_recent(MpRecent.load_list(recent_path))

func _refresh_host_list() -> void:
	for c in _host_list.get_children():
		if c != _host_empty:
			_host_list.remove_child(c)
			c.queue_free()
	_host_rows.clear()
	_running.clear()
	var worlds: Array = store.list_worlds() if store != null else []
	var ask: Array = []
	for m in worlds:   # a world a live server holds (ours or another process's): Running, offered as Join
		var dir: String = store.world_dir(String(m.id))
		var l := {}
		if _hosts_held.has(dir):
			l = _hosts_held[dir]
		elif is_inside_tree() and WorldLock.asks(dir):
			ask.append(dir)        # (Windows takes its time: the list stands meanwhile, and is made again with the answer)
		else:
			l = WorldLock.holder(dir)
		if String(l.get("kind", "")) == "server":
			_running[String(m.id)] = l
	_hosts_held = {}
	if not ask.is_empty() and _hosts_ask == null:
		_hosts_ask = LockWait.asking(ask)
		set_process(true)
	_host_empty.visible = worlds.is_empty()
	var group := ButtonGroup.new()
	for m in worlds:
		var b := _host_row(m, group)
		_host_list.add_child(b)
		_host_rows[String(m.id)] = b
	_fit_multiplayer.call_deferred()
	if not _host_rows.has(_host_sel):
		_host_sel = String(worlds[0].id) if not worlds.is_empty() else ""
	select_host(_host_sel)

## A Host-list row: the world list's look (name, Sandbox tag, planet | difficulty), shorter.
func _host_row(m: Dictionary, group: ButtonGroup) -> Button:
	var id := String(m.id)
	var b := Button.new()
	b.name = "Host_" + id
	b.theme_type_variation = &"WorldListItem"
	b.toggle_mode = true
	b.button_group = group
	b.custom_minimum_size = Vector2(0, 58)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var mc := MarginContainer.new()
	mc.set_anchors_preset(Control.PRESET_FULL_RECT)
	mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row_pad(b, mc, 14)
	b.add_child(mc)
	var left := VBoxContainer.new()
	left.alignment = BoxContainer.ALIGNMENT_CENTER
	left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mc.add_child(left)
	var nrow := BoxContainer.new()
	nrow.name = "NameRow"
	nrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	nrow.add_theme_constant_override("separation", 10)
	left.add_child(nrow)
	var nl := _row_label(nrow, row_name(m), 18, HORIZONTAL_ALIGNMENT_LEFT)
	nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if is_sandbox(m):                  # tags at the row's end; the name keeps EXPAND_FILL (a clipping label's
		_sandbox_tag(nrow).name = "SandboxTag"   # minimum width is 0, so FILL squeezed the name away)
	if _running.has(id):
		_running_tag(nrow).name = "RunningTag"
	_row_label(left, row_detail(m), 14, HORIZONTAL_ALIGNMENT_LEFT).modulate = Color(1, 0.88, 0.7)
	mc.minimum_size_changed.connect(_ask_fit)
	b.resized.connect(_ask_fit)
	b.pressed.connect(func(): select_host(id))
	b.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.double_click and e.button_index == MOUSE_BUTTON_LEFT:
			select_host(id)
			host_selected())
	return b

## A list row's side padding: `base` px, growing with the UI scale (7 px per step) so the row's
## scaled left edge bar never runs into the name at 1080p and up. Re-applied when the theme rescales.
static func _row_pad(b: Button, mc: MarginContainer, base: int) -> void:
	var pad := func():
		for side in ["left", "right"]:
			mc.add_theme_constant_override("margin_" + side, maxi(base, 7 * GameTheme.ui_scale))
	pad.call()
	b.theme_changed.connect(pad)

## "Running": a small tag on a Host-list row whose world a live server holds (the Sandbox tag's look, plum).
func _running_tag(parent: Node) -> PanelContainer:
	var p := _sandbox_tag(parent)
	var sb := (p.get_theme_stylebox("panel") as StyleBoxFlat).duplicate() as StyleBoxFlat
	sb.bg_color = GameTheme.PLUM
	p.add_theme_stylebox_override("panel", sb)
	(p.get_child(0) as Label).text = RUNNING_TAG
	(p.get_child(0) as Label).add_theme_color_override("font_color", GameTheme.PAPER)   # light on the plum
	return p

func select_host(id: String) -> void:
	var prev := _host_sel
	_host_sel = id if _host_rows.has(id) else ""
	if _host_sel != prev or not _pvp_touched:   # the row shows this world's saved PvP (a pick on it survives a refresh)
		seed_host_pvp(_host_sel)
	for k in _host_rows:
		_host_rows[k].set_pressed_no_signal(k == _host_sel)
	var run := is_running(_host_sel)
	_host_btn.disabled = _host_sel == ""
	_host_btn.text = "Join" if run else "Host"   # never Host on a world a server holds
	if _stop_btn != null:
		_stop_btn.visible = run
	if _server_btn != null:
		_server_btn.disabled = _host_btn.disabled or run
	if _pvp_toggle != null:
		_pvp_toggle.disabled = run               # a running server keeps its own setting

## World id runs as a server right now (marked when the list was last refreshed: the page opening, Stop server).
func is_running(id: String) -> bool:
	return id != "" and _running.has(id)

## The Host list again (main: after Stop server finished, or a server started / stopped while the page is open).
## Never under a held button: new rows would take its click. Then it is done as soon as the button is let go.
func refresh_hosts() -> void:
	if _host_list == null:
		return
	if is_inside_tree() and EUI.held(_host_list):
		if not _hosts_wait:
			_hosts_wait = true
			get_tree().process_frame.connect(_hosts_again, CONNECT_ONE_SHOT)
		return
	_refresh_host_list()

func _hosts_again() -> void:
	_hosts_wait = false
	refresh_hosts()

## The primary button: Host the selected world, or Join it when it runs as a server.
func host_selected() -> bool:
	mp_banner("")
	if is_running(_host_sel):
		return join_running(_host_sel)
	_as_server = false
	return begin_host(_host_sel)

## Lane server-mode: Host as a server: the same names-first flow as Host, then server_world.
func server_selected() -> bool:
	mp_banner("")
	if is_running(_host_sel):
		return join_running(_host_sel)
	_as_server = true
	return begin_host(_host_sel)

## v021-mp-menu: Join a world running as a server: main's run_server finds its lock and joins it (as Join the Server).
func join_running(id: String) -> bool:
	if id == "" or store == null or store.world_meta(id).is_empty():
		return false
	_as_server = true
	_host_id = id
	host_status("")
	server_world.emit(id)
	return true

## v021-mp-menu: Stop server: main saves and stops the server holding the selected world, then refresh_hosts().
func stop_selected() -> bool:
	mp_banner("")
	if not is_running(_host_sel):
		return false
	_when_free(_host_sel, stop_server.emit.bind(_host_sel))
	return true

func new_world_to_host() -> void:
	mp_banner("")
	_as_server = false
	if not _pvp_touched:   # a new world starts with PvP on unless the player picked Off on the row
		set_host_pvp(true)
	show_page("create")
	_host_new = true                         # Create's Create / Cancel come back here (create_from_page, back)

## The player's On/Off pick on the Host column's PvP row.
func pick_host_pvp(on: bool) -> void:
	_pvp_touched = true
	set_host_pvp(on)

## The row starts at world id's saved PvP setting ("" or a world never hosted = the default, On).
func seed_host_pvp(id: String) -> void:
	_pvp_touched = false
	set_host_pvp(saved_pvp(id))

## World id's saved PvP lobby setting (its mp.json "settings.pvp"; no mp.json or no setting = On).
func saved_pvp(id: String) -> bool:
	if id == "" or not hosted_before(id):
		return bool(WorldMp.SETTINGS_DEFAULT.pvp)
	var wm = WorldMp.new()
	wm.open(_mp_path(id))
	return bool(wm.setting("pvp"))

## Run as server: the server process opens the world's mp.json itself (net/session.gd start_host grants PvP off once
## when it is saved off), so the row's choice is written there before main starts it. Hosting in this game saves it
## in main (net.set_pvp after start_host). A world another process holds is left alone (a running server is joined
## as it is: its own setting stands; any other holder makes main refuse).
func save_pvp_for_server(id: String) -> void:
	if store == null or id == "":
		return
	store.write_into(id, func() -> bool:   # lane bid-order: a cut-off restore is undone before mp.json is read and written
		if host_pvp == saved_pvp(id):
			return true
		var wm = WorldMp.new()
		wm.open(_mp_path(id))
		return wm.set_setting("pvp", host_pvp))

func set_host_pvp(on: bool) -> void:
	host_pvp = on
	if _pvp_toggle != null:
		_pvp_toggle.set_pressed_no_signal(on)
		_pvp_toggle.text = "PvP: On" if on else "PvP: Off"

## Host world id: the names page first if it was never hosted (its host colony has no names yet), else host now.
func begin_host(id: String) -> bool:
	if id == "" or store == null:
		return false
	var meta: Dictionary = store.world_meta(id)
	if meta.is_empty():
		return false
	_host_id = id
	if hosted_before(id):
		_emit_host(id)
	else:
		_names_mode = "host"
		show_page("names")
	return true

## A world hosted before has its mp.json (net/world_mp.gd) next to its meta.
func hosted_before(id: String) -> bool:
	return store != null and FileAccess.file_exists(_mp_path(id))

func _mp_path(id: String) -> String:
	return store.world_dir(id) + WorldMp.path_for(id).get_file()

func _emit_host(id: String) -> void:
	_names_mode = ""
	_names_wait = false
	_when_free(id, _host_now.bind(id))

func _host_now(id: String) -> void:
	if _as_server:   # main runs the server and joins it (its join session is not bound here: its retries end often)
		save_pvp_for_server(id)
		server_world.emit(id)
		return
	host_world.emit(id)
	_bind_after_emit()

## Lane server-mode step 0: main could not host (port busy, the world would not open or save). Said on the page the
## player is on: the names page (its Continue tries again) and the Multiplayer page's Host column. A progress line
## ("Starting the server...") keeps the page's own ink; anything else is a failure, in ERR_INK.
func host_status(text: String) -> void:
	if _host_label != null:
		_host_label.text = text
		_host_label.visible = text != ""
		if text.ends_with("..."):
			_host_label.remove_theme_color_override("font_color")
		else:
			_host_label.add_theme_color_override("font_color", ERR_INK)
	if _page == "names" and _names_note != null and text != "":
		_names_mode = "host"
		_names_wait = false
		_continue_btn.disabled = false
		_names_note.text = text

func _page_names() -> Control:
	var v := _panel("Choose Your Names", 640)
	_names_note = _label(v, JOIN_NAMES_NOTE, 17)
	_names_note.name = "NamesNote"
	_names_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_names_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_join_name = _field(v, "Username", "")
	_join_name.name = "Username"
	_join_name.max_length = 16
	_join_name.text_changed.connect(_name_changed)
	_join_name.text_submitted.connect(func(_t: String): names_continue())
	_name_err = _err_label(v, "NameError")
	_civ_edit = _field(v, "Civilization", "")
	_civ_edit.name = "Civilization"
	_civ_edit.max_length = 16
	_civ_edit.text_changed.connect(_civ_changed)
	_civ_edit.text_submitted.connect(func(_t: String): names_continue())
	_civ_err = _err_label(v, "CivError")
	var lock := _label(v, LOCK_NOTE, 16)
	lock.name = "LockNote"
	lock.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lock.modulate = Color(1, 0.88, 0.7)
	lock.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART   # (one line on a wide window; wraps on a phone)
	var row := _hrow(v)
	_continue_btn = _button(row, "Continue", names_continue)
	_button(row, "Back", names_back)
	_names_panel = v.get_parent().get_parent() as PanelContainer
	_names_fit = [_join_name.get_parent().get_child(0), _civ_edit.get_parent().get_child(0),
		_name_err.get_parent().get_child(0), _civ_err.get_parent().get_child(0)]
	get_viewport().size_changed.connect(func(): _fit_names.call_deferred())
	return _page_root(v)

## smallfix: the names page on a window narrower than its 640 px panel (a phone: 393 or 320 wide) shrinks to the
## window (8 px each side), with a smaller title, 10 px margins and the field labels at their own width, so nothing
## clips on the right. A window 656 px or wider keeps the 640 px layout exactly.
func _fit_names() -> void:
	if _names_panel == null or not is_instance_valid(_names_panel) or not _names_panel.is_inside_tree():
		return
	var vw := _names_panel.get_viewport_rect().size.x
	var narrow := vw < 656.0
	_names_panel.custom_minimum_size.x = maxf(vw - 16.0, 0.0) if narrow else 640.0
	var m := _names_panel.get_child(0) as MarginContainer
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 10 if narrow else 18)
	var t := m.get_child(0).get_child(0) as Label
	t.add_theme_font_size_override("font_size", 22 if narrow else 30)
	var lw := 130.0
	if narrow:
		lw = 0.0
		for i in 2:
			var l := _names_fit[i] as Label
			lw = maxf(lw, l.get_theme_font("font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1,
				l.get_theme_font_size("font_size")).x)
		lw = ceilf(minf(lw, 130.0))
	for c: Control in _names_fit:
		c.custom_minimum_size.x = lw

## An error line (ERR_INK) under a names field (one line kept even when empty, so the page doesn't jump).
func _err_label(parent: Node, n: String) -> Label:
	var h := _hrow(parent, 12)
	var pad := Control.new()
	pad.custom_minimum_size = Vector2(130, 0)
	h.add_child(pad)
	var l := _label(h, "", 15)
	l.name = n
	l.add_theme_color_override("font_color", ERR_INK)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size = Vector2(0, 20)
	return l

func _open_names(fresh: bool) -> void:
	if fresh:
		var saved := Session.saved_name("")
		_join_name.text = saved if saved != PLACEHOLDER_NAME else ""
		_civ_edit.text = ""
		_refused = {}
		_names_wait = false
	_names_note.text = HOST_NAMES_NOTE if _names_mode == "host" else JOIN_NAMES_NOTE
	_fit_names()
	names_check()
	if _join_name.is_inside_tree():
		_join_name.grab_focus()
		_join_name.caret_column = _join_name.text.length()

func _name_changed(_t: String) -> void:
	_refused.erase("name")
	names_check()

func _civ_changed(_t: String) -> void:
	_refused.erase("civ")
	names_check()

## Live check: each field's error (Session.name_error, or the host's refusal); Continue only with a good username.
func names_check() -> bool:
	var n := _join_name.text.strip_edges()
	var c := _civ_edit.text.strip_edges()
	var ne := Session.name_error(n) if n != "" else ""
	var ce := Session.name_error(c) if c != "" else ""
	if ne == "":
		ne = String(_refused.get("name", ""))
	if ce == "":
		ce = String(_refused.get("civ", ""))
	_name_err.text = ne
	_civ_err.text = ce
	_civ_edit.placeholder_text = Session.default_civ(n) if n != "" and Session.name_error(n) == "" else ""
	var ok := n != "" and ne == "" and ce == ""
	_continue_btn.disabled = not ok or _names_wait
	return ok

## Continue: a joiner sends the names to the host (it may refuse one: names_refused); the host hosts the world.
func names_continue() -> bool:
	if _names_wait or not names_check():
		return false
	var n := _join_name.text.strip_edges()
	var c := _civ_edit.text.strip_edges()
	if remember_name:
		Session.save_name(n)
	if _names_mode == "host":
		host_civ = c if c != "" else Session.default_civ(n)
		_emit_host(_host_id)
		return true
	var net = _live_net()
	if net == null or not net.has_method("send_names"):
		_names_note.text = "Not connected any more. Go back and join again."
		return false
	_names_wait = true
	_continue_btn.disabled = true
	_names_note.text = "Joining..."
	net.send_names(n, c)
	return true

## Names page Back: a joiner gives up this join (the session closes); the host just goes back.
func names_back() -> void:
	if _names_mode != "host":
		var n = _live_net()
		if n != null and String(n.get("role")) == "client" and n.has_method("close"):
			n.close()
		_net_wr = null
		Contract.unbind_net()
	_names_mode = ""
	_names_wait = false
	show_page("multiplayer")

# --- Session binding --------------------------------------------------------------------

func _bind_after_emit() -> void:
	var p := get_parent()
	if p == null:
		return
	var n = p.get("net")
	if n != null and is_instance_valid(n):
		bind_net(n)

## Listen to the session main just made (idempotent: a second bind adds nothing). The host's is MY session at once.
func bind_net(net) -> void:
	if net == null or not is_instance_valid(net):
		return
	_net_wr = weakref(net)
	for pair in [["need_names", _on_need_names], ["names_refused", _on_names_refused],
			["attached", _on_attached], ["ended", _on_ended]]:
		var sig: String = pair[0]
		var cb: Callable = pair[1]
		if net.has_signal(sig) and not net.is_connected(sig, cb):
			net.connect(sig, cb)
	if String(net.get("role")) == "host":
		Contract.bind_net(net)

func _live_net():
	if _net_wr == null:
		return null
	var n = _net_wr.get_ref()
	if n == null or not is_instance_valid(n):
		_net_wr = null
		return null
	return n

func _on_need_names() -> void:
	_names_mode = "join"
	_names_wait = false
	show_page("names")

func _on_names_refused(field: String, why: String) -> void:
	_names_wait = false
	if _names_mode == "host":
		_names_mode = "join"
	show_page("names")
	_refused[field if field == "civ" else "name"] = why
	names_check()
	_names_note.text = JOIN_NAMES_NOTE

func _on_attached(sim, first: bool) -> void:
	var n = _live_net()
	if n == null:
		return
	Contract.bind_net(n)
	_names_wait = false
	_names_mode = ""
	if first and String(n.get("role")) == "client" and _join_claim != null:
		_join_claim.text = ""                    # a claim code works once: never send it again
	if first and String(n.get("role")) == "client":
		var wname := _net_world(n, sim)   # lane v021-names: the host's world name from the welcome, not the seed's
		_joined = {"code": String(n.get("code")), "world": wname, "host": _sim_host(sim)}
		MpRecent.add(String(n.get("code")), wname, _sim_host(sim), Session.url_from_args(), -1, recent_path)

func _on_ended(why: String) -> void:
	_net_wr = null
	Contract.unbind_net()                      # MY pid is 0 again
	_names_wait = false
	_names_mode = ""
	if _page == "names":
		show_page("multiplayer")
	join_status(why)

static func _sim_world(sim) -> String:
	if sim == null or sim.get("seed") == null:
		return ""
	return Names.planet_name(int(sim.seed))

## Lane v021-names: a joined world's name for Recent: the session's world_title() (the host's meta name from the
## welcome; the seed's name only when the host sent none), else the seed's name (a session double without it).
static func _net_world(n, sim) -> String:
	if n != null and n.has_method("world_title"):
		var w := String(n.world_title())
		if w != "":
			return w
	return _sim_world(sim)

static func _sim_host(sim) -> String:
	if sim == null or not (sim.get("players") is Array) or (sim.players as Array).is_empty():
		return ""
	var p0 = sim.players[0]
	return String(p0.get("name")) if p0 is Object and p0.get("name") != null else ""

