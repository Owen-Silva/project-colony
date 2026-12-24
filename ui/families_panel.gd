extends PanelContainer
## Lane families: the "Families" card (age bands, births/deaths/migrants, the immigration policy lever,
## the pull score in words). Same look as ui/overview.gd's cards (ResourceBar box, amber head, key/value rows).
## API: setup(sim) once, refresh(sim) as often as you like (labels are rewritten only when their text changes).
## It also refreshes itself 4x a second while visible, from the nearest ancestor with a `sim` (main), so
## adding it to a container is the whole hook (ui/overview.gd: one add_child line).
## Both are safe when sim.get("families") is null: the card shows "No family data".
## The policy buttons only ENQUEUE {"type": "set_immigration_policy"}; the highlight follows
## sim.families.policy on refresh (the command applies on the next sim.step()).
## Test hooks (find_child(name, true, false)): Policy_open / Policy_limited / Policy_closed (Buttons),
## Band_children / Band_adults / Band_elders (value Labels, count only), Pull (Label).

const GameTheme = preload("res://ui/game_theme.gd")
const Families = preload("res://sim/families.gd")
const Contract = preload("res://ui/contract.gd")   # lane mp-ui-s1b: MY colony / trade / hero (player 0 in single player)

const P = preload("res://game/art/palette.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")   # lane v021-J4: the house market line (jobs-on worlds only)
const TITLE := P.BRASS[1]                 # overview's amber head is too faint on the parchment ResourceBar
const COL_GAP := 12                      # art px between the two Counts columns (polish-1210c)
const POLICY_NAMES := {"open": "Open", "limited": "Limited", "closed": "Closed"}

var _sim = null
var _body: VBoxContainer
var _none: Label
var _houses: Label                        # lane v021-J4: "Houses: 2 for sale · 1 for rent" (hidden with jobs off)
var _stores: Label                        # lane v022-storage: "Storage: 1 for rent · 60 units rented · 3 in goods a day"
var _bands := {}                 # "children"/"adults"/"elders" -> value Label
var _births: Label
var _deaths: Label
var _migrants: Label
var _pull: Label
var _stop: Label                          # lane births: "28 couples have no room for a child. Build houses."
var _stop_key := ""                       # what the count was made for (stop_key)
const STOP_SECS := 1.0                    # the open card makes it again after this long
var _stop_age := 0.0                      # seconds since it was made
var stop_counts := 0                      # how often it was made (tests)
var _buttons := {}               # policy -> Button
var _tick := 0.0

func _init() -> void:
	name = "FamiliesPanel"
	theme_type_variation = &"ResourceBar"
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 2)
	add_child(v)
	_label(v, "Families", 20).add_theme_color_override("font_color", TITLE)
	_none = _label(v, "No family data", 17)
	_none.modulate = Color(1, 1, 1, 0.8)
	_body = VBoxContainer.new()
	GameTheme.set_sep(_body, 2)
	v.add_child(_body)
	# polish-1210c: the age bands and the year's births / deaths / migrants sit side by side (two columns of three rows,
	# not six rows), so the card ends with its Immigration buttons above the fold of the overview at 1280x720.
	var cols := HBoxContainer.new()
	cols.name = "Counts"
	GameTheme.set_sep(cols, COL_GAP)
	_body.add_child(cols)
	var bands_col := _col(cols)
	var flows_col := _col(cols)
	for k in ["children", "adults", "elders"]:
		_bands[k] = _kv(bands_col, String(k).capitalize(), "Band_" + k, 0)
	_births = _kv(flows_col, "Births", "Births", 0)
	_deaths = _kv(flows_col, "Deaths", "Deaths", 0)
	_migrants = _kv(flows_col, "Migrants", "Migrants", 0)
	var row := HBoxContainer.new()      # look-fix: the word and its three buttons share a line, so the card's last line fits at 720p
	GameTheme.set_sep(row, 3)
	_body.add_child(row)
	var lever_head := _label(row, "Immigration", 17)
	lever_head.modulate = Color(1, 1, 1, 0.8)
	for p in Families.POLICIES:
		var b := Button.new()
		b.name = "Policy_" + String(p)
		b.text = String(POLICY_NAMES.get(p, String(p).capitalize()))
		b.theme_type_variation = &"GameButton"
		b.toggle_mode = true                   # pressed look = the current policy (sunk + brass text)
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		GameTheme.set_font(b, 1)
		b.pressed.connect(_on_policy.bind(String(p)))
		row.add_child(b)
		_buttons[String(p)] = b
	_pull = _label(_body, "", 17)
	_pull.name = "Pull"
	_stop = _label(_body, "", 17)
	_stop.name = "NoChild"
	_stop.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART      # two short lines, never a wider card
	_stop.visible = false
	_houses = _label(_body, "", 17)
	_houses.name = "Houses"
	_houses.tooltip_text = "Houses families have put on the market: bought outright, or let for a daily rent"
	_houses.mouse_filter = Control.MOUSE_FILTER_PASS
	_houses.visible = false
	_stores = _label(_body, "", 17)
	_stores.name = "StorageRent"
	_stores.tooltip_text = "Storage room for rent: families' spare room and any public store the town rents out. How many stores have room, how many units are rented, and what the renters pay a day, in goods"
	_stores.mouse_filter = Control.MOUSE_FILTER_PASS
	_stores.visible = false
	_body.visible = false

# --- Public API --------------------------------------------------------------------------------

func setup(sim) -> void:
	_sim = sim
	refresh(sim)

func refresh(sim) -> void:
	_sim = sim
	var f = Contract.families(sim) if sim != null and "families" in sim else null   # older sims without families: "No family data"
	var has := f != null
	if _none.visible == has:
		_none.visible = not has
	if _body.visible != has:
		_body.visible = has
	if not has:
		return
	var b: Dictionary = f.bands(Contract.colony(sim))
	for k in _bands:
		_put_text(_bands[k], str(int(b.get(k, 0))))
	_put_text(_births, "%d (last year %d)" % [int(f.births_year), int(f.births_prev)])
	_put_text(_deaths, "%d (last year %d)" % [int(f.deaths_year), int(f.deaths_prev)])
	_put_text(_migrants, str(int(f.migrants_year)))
	_put_text(_pull, "People want to move here: " + Families.pull_words(int(f.pull_score())))
	_sync_policy(String(f.policy))
	var c = Contract.colony(sim)
	var key := stop_key(c)
	if key != _stop_key or _stop_age >= STOP_SECS:
		_stop_key = key
		_stop_age = 0.0
		stop_counts += 1
		_put_text(_stop, stop_words(f.couples_stopped(c)))
		_stop.visible = _stop.text != ""
	var jobs := UiApi.jobs_on(sim)
	if _houses.visible != jobs:
		_houses.visible = jobs
	if _stores.visible != jobs:
		_stores.visible = jobs
	if jobs:
		var hl := UiApi.houses_listed(sim)
		_put_text(_houses, "Houses: %d for sale · %d for rent" % [hl.x, hl.y])
		_put_text(_stores, storage_short(UiApi.storage_line(sim)))

## When the couples (and the overview's beds for newcomers) are counted again: once a day, and when a home is finished,
## grows or goes, so the line is not a day behind the house just built. Never per frame. The open card also counts the
## couples once a second (STOP_SECS): food, hunger, babies and moves change without any of these.
static func stop_key(c) -> String:
	return "%d %d %d" % [c.get_instance_id(), int(c.tick) / Families.Defs.DAY_TICKS, int(c.housing_capacity())]

## What stops most couples from having a child, and what to do about it ("" = nothing stops anybody).
static func stop_words(stops: Dictionary) -> String:
	var why := ""
	for k in Families.STOPS:
		if int(stops.get(k, 0)) > int(stops.get(why, 0)):
			why = k
	var n := int(stops.get(why, 0))
	var one := n == 1
	match why:
		"home":
			return "%d %s no home. Build houses." % [n, "couple has" if one else "couples have"]
		"room":
			return "%d %s no room for a child. Build houses." % [n, "couple has" if one else "couples have"]
		"full":
			return "%d %s in a full home. A bigger home makes room for a child." % [n, "couple lives" if one else "couples live"]
		"food":
			return "%d %s for more food to have a child. Make more food." % [n, "couple waits" if one else "couples wait"]
		"max":
			return "No more children: %d people is the most a town can have." % Families.Defs.POP_MAX
	return ""

## The policy the buttons currently show (for tests / the lead).
func shown_policy() -> String:
	for p in _buttons:
		if (_buttons[p] as Button).button_pressed:
			return p
	return ""

# --- Internals ---------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if not is_visible_in_tree():
		_tick = 0.0                               # nothing is counted while closed; opened again, it counts at once
		_stop_age = STOP_SECS
		return
	_stop_age += delta
	_tick -= delta
	if _tick > 0.0:
		return
	_tick = 0.25
	var s = _find_sim()
	refresh(s if s != null else _sim)

## The game's sim from the nearest ancestor that has one (main owns the overview that holds this card).
func _find_sim():
	var n := get_parent()
	while n != null:
		var s = n.get("sim")
		if s != null and s is Object:
			return s
		n = n.get_parent()
	return null

func _on_policy(p: String) -> void:
	var f = Contract.families(_sim) if _sim != null and "families" in _sim else null
	if f == null:
		return
	# Keep showing the sim's policy until the command applies (no local fake).
	_sync_policy(String(f.policy))
	if String(f.policy) == p:
		return
	_sim.enqueue({"type": "set_immigration_policy", "policy": p, "tick": int(_sim.tick)})

func _sync_policy(current: String) -> void:
	for p in _buttons:
		var btn: Button = _buttons[p]
		var on: bool = p == current
		if btn.button_pressed != on:
			btn.set_pressed_no_signal(on)

func _put_text(l: Label, text: String) -> void:
	if l.text != text:
		l.text = text

## One column of key/value rows inside the Counts row (both columns share the card's width).
func _col(parent: Control) -> VBoxContainer:
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(v)
	return v

func _kv(parent: Control, key: String, value_name: String, key_art_w := 60) -> Label:
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 6)
	parent.add_child(h)
	var k := _label(h, key, 17)
	k.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_min(k, Vector2(key_art_w, 0))
	k.modulate = Color(1, 1, 1, 0.8)
	var v := _label(h, "-", 18)
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	v.name = value_name
	return v

func _label(parent: Control, text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, 1 if size < 22 else 2)
	parent.add_child(l)
	return l

## look-fix: the town's storage line in fewer words, so this card never pushes the Buildings card off a 720p screen.
static func storage_short(line: String) -> String:
	return line.replace(" units rented", " rented").replace(" in goods a day", " goods a day")
