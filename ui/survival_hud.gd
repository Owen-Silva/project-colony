extends CanvasLayer
## Stage 1B HUD: day clock (sun/moon bar), weather warning, shelter status, hero health,
## the storage-full banner, a controls help box (F1) and the Hard-mode game-over panel.
## Reads the sim to display; buttons emit signals that main.gd turns into actions.

signal load_last_pressed
signal title_pressed
signal place_storage_pressed      # the STORAGE FULL banner's button (storage in hand; see _on_place_storage)

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")   # clock_text: one day/night clock for the HUD and the town log
const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")   # look-fix 4: the top bar's short numbers ("215k")
const BoardPanel = preload("res://ui/transport/board_panel.gd")   # v0.2.3 j1: "Waiting at dock" / "Aboard <vessel>"
const AwayCard = preload("res://ui/away_card.gd")
const Contract = preload("res://ui/contract.gd")   # MP-UI: MY colony and hero (pid 0 in single player)
const TLines = preload("res://sim/transport/lines.gd")   # v0.2.3 polish: the board refusal text a boarding makes stale
const Sun = preload("res://sim/sun.gd")   # lane sun-l6: the local clock while the real sun is on
const WeatherChip = preload("res://ui/weather_chip.gd")   # lane sun-l6
const UiArt = preload("res://ui/theme/ui_art.gd")   # swim lane: the Breath bar's own bubble medallion + blue fill
const ShutIn = preload("res://sim/shut_in.gd")   # lane closed-off: is there a way in

var clock_bar: Control
var clock_label: Label
var weather_label: Label
var weather_chip: WeatherChip     # lane sun-l6: the regional weather where my hero stands (weather_on worlds only)
var _top: VBoxContainer          # the clock card's rows
var _chip_w := 0.0               # width kept for the chip while the weather is on (_fit_card)
var _wx := false                 # the weather was on at the last refresh
var shelter_label: Label   # simp-a 13: "Sheltered n/m" on its own line: red only when below need
var hp_bar: Control
var breath_bar: ProgressBar        # swim lane: shown beside the Health bar only while the hero swims or gets its breath back
var breath_label: Label
var _ride_was := ""                 # v0.2.3 polish: last hero_status (boarding = "" -> a status)
var _breath_fill: StyleBox = null
var _breath_red: StyleBox = null
var _breath_dim: StyleBox = null
var _breath_k := 0                 # the ui_scale the breath boxes were built at (rebuilt when it changes)
var hp_label: Label
const HEART_ART := 19              # the heart at the left end of the health bar (art px)
var ko_label: Label        # lane fs-fix-ui: the one knock-out countdown, centred just above the Health + Pack bars
var hp_hidden := false               # Build mode's "not as the person" (game/build_mode.gd sync_hero_bars)
var _bcol: BoxContainer              # the banner's text + button column (a row in the map's strip)
var _map: CanvasItem                 # main's map view (lane polish): the Health bar hides while the map is up
var banner: PanelContainer
var banner_label: Label
var box_waits := false           # game/space_ui.gd: a ship is landing, or a full new town was told in its own words
var help: PanelContainer         # controls card (GamePanel), left side, shown for HELP_SECONDS
var game_over_panel: PanelContainer
var away_card: PanelContainer     # "While you were away" (ui/away_card.gd)
var game_over_load: Button        # "Load last save" (not for a guest)
var game_over_title: Button       # "Back to title"
var game_over_text: Label         # why, and in a shared world when his people land again
var game_over_guest: Label        # a guest's line instead of the load button
var planet_label: Label
var _coords_text := ""            # lane v021-topbar: the last line set, shown only while coords_shown
var coords_shown := false
var coords_label: Label           # lane qol-wp: "You 1234, 567" / "Cursor 1240, 560" (Surveying; game/qol_wp.gd fills it)
var root: Control
var _card: PanelContainer
var _help_t := 0.0
var help_close: Button            # the card's x (tooltip "Close (Esc)")
var help_more: Button             # qa-1210: "More keys" / "Fewer keys" (starter card <-> the full list)
var help_label: Label
var help_full := false            # the card shows help_text(citizens) (true) or STARTER_TEXT
var citizens := false             # v021-simp-names: a citizens world (ui/cit_ui.gd sets it): slot 6 / G = Government
var banner_button: Button         # qa-1210: the STORAGE FULL banner's one-click "Place storage"
var _help_bar := Rect2()          # polish-1210: the resource bar rect the Controls card was last placed against
var _banner_dodge: Array = []     # what the banner was last placed clear of (_banner_inputs: card, right column, bar)
const BANNER_MIN_W := 150         # art px: the narrowest the banner text wraps to before it gives up and centres
const BANNER_NARROW_W := 70       # art px: the same with a panel open beside it (polish3: never centred over the panel)

var _sim
var _weather_raw := ""           # the warning text before _fit_card() wraps it
var _shelter_forms := PackedStringArray()   # look-fix: the same line in fewer and fewer words (shelter_forms)
var _shelter_raw := ""           # the Sheltered line before _fit_card() wraps it
var _shelter_red := true
var _dial_t := 0                 # lane sun-l6: the time of day and night the dial draws (refresh; local while the sun is on)
var _dial_night := false

## The full controls list (More > Controls, the card's "More keys", the pause menu, the helper's guide). One control
## group a line, at most ~33 characters (the card stays narrower than the gap left of the health bar at 640 art px),
## and the screens named as the menu bar names them (ui/menu_registry.gd NAMES). qa-1210: V, G, N, the arrows,
## Ctrl+wheel, Del and the map's C / H were missing. v021-simp-names (simplicity review fix 9): shorter, grouped under
## Move / Build / Menus / Map, and slot 6 / G named for both world types (with citizens on they open Government and
## Y opens the Economy window). This neutral text is the guide's; the card and the pause menu show
## help_text(citizens), which names slot 6 for the world you are in.
const HELP_HEADS := ["MOVE", "BUILD", "MENUS", "MAP"]
const _HELP_TOP := "MOVE\n" \
	+ "WASD/arrows walk  Shift sneak\n" \
	+ "Ctrl / double-tap W sprint\n" \
	+ "Left click (hold): gather, attack\n" \
	+ "Z sleep  P pause  - / = speed\n" \
	+ "BUILD\n" \
	+ "E pick a building  Q empty hand\n" \
	+ "Left: place  Right: drop / open\n" \
	+ "F / wheel: off-hand\n" \
	+ "Del in Build mode: cancel a site\n" \
	+ "MENUS\n" \
	+ "1 Build  2 Command mode (V)\n" \
	+ "U cut-away (Command mode)\n" \
	+ "3 Map (M)  4 People  L Diplomacy\n" \
	+ "Tab People, MP: hold = list\n"
const _HELP_BOTTOM := "7 Trade  8 Army  9 More\n" \
	+ "T or / console  Esc menu\n" \
	+ "F4 ask the helper  F1 hide HUD\n" \
	+ "MAP\n" \
	+ "N minimap  B waypoint  O owners\n" \
	+ "C home  H you\n" \
	+ "P on the map: power view\n" \
	+ "1-9 squads, right click orders\n" \
	+ "Ctrl+wheel or F5 zoom  F2 photo"
## Slot 6 per world type: survival (citizens off) = the Economy window; citizens on = Government, Y = Economy window.
const HELP_SLOT6 := "5 Tech (R)  6 Economy (G)\n"
const HELP_SLOT6_CIT := "5 Tech (R)  6 Government (G)\nY the Economy window\n"
const HELP_SLOT6_ANY := "5 Tech (R)  6 Economy (G)\n(citizens: 6 / G Government,\nY the Economy window)\n"
const HELP_L_ANY := "(multiplayer: L Letters)\n"
const HELP_TEXT := _HELP_TOP + HELP_L_ANY + HELP_SLOT6_ANY + _HELP_BOTTOM

## The full list for one world type (the card's text): slot 6 named as the bar names it there. `multi`: a shared world,
## where L opens the letters (game/main.gd KEY_L).
static func help_text(citizens: bool, multi := false) -> String:
	return _key_l(_HELP_TOP + (HELP_SLOT6_CIT if citizens else HELP_SLOT6) + _HELP_BOTTOM, multi)

static func _key_l(txt: String, multi: bool) -> String:
	return txt.replace("L Diplomacy", "L Letters") if multi else txt

## Is this a shared world? (a live session: read when a card opens, never per frame)
static func in_multi() -> bool:
	return Contract.session() != null

func _card_text() -> String:
	return help_text(citizens, in_multi()) if help_full else _key_l(STARTER_TEXT, in_multi())

## qa-1210: a new world's card is a short starter (the 26-line list was a wall on the first screen); its "More keys"
## button opens the full HELP_TEXT in place.
const STARTER_TEXT := "WASD move  Ctrl sprint
" 	+ "Left click (hold): gather, attack
" 	+ "E Build, left click to place
" 	+ "1-9 open the menus on the bar
" 	+ "L Diplomacy
" 	+ "F4 ask the helper"
const HELP_SECONDS := 45.0
const HP_LEFT := 131                   # art px: the health bar's left end is this far left of the screen's middle
const HP_TOP := 4 + 24 + 10 + 20 + 18  # art px: its top edge above the screen's bottom
## v0.1.5: the clock card's text column is at most this wide (art px) or its widest fixed line (clock, planet,
## coordinates), whichever is wider; longer warning lines wrap. The night line "Sheltered 3/5 (shelter places 4): build shelters or a campfire"
## stretched the card to ~320 art px, over the left half of the resource bar (which starts ~200 art px in).
const CARD_TEXT_W := 150.0

func _ready() -> void:
	layer = 6
	process_mode = Node.PROCESS_MODE_ALWAYS   # helpfix: the controls card's timer also runs while paused
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var scaler := GameTheme.apply(root)
	scaler.rescaled.connect(func(_s): _layout())
	add_child(root)
	var card := PanelContainer.new()
	card.theme_type_variation = &"ResourceBar"
	_card = card
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(card)
	var top := VBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# v0.1.5: no gap between lines (the font has its own leading): the two coordinates lines would otherwise push
	# the Controls card, which hangs under this card, off a 1280x720 / 1920x1080 screen.
	GameTheme.set_sep(top, 0)
	card.add_child(top)
	planet_label = _label(top, 13)
	clock_bar = Control.new()
	GameTheme.set_min(clock_bar, (Vector2(170, 14)) / 2.0)
	clock_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN   # not stretched to the label width
	clock_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	clock_bar.draw.connect(_draw_clock)
	top.add_child(clock_bar)
	clock_label = _label(top, 14)
	clock_label.tooltip_text = DAY_TIP      # lane first-hour: the day number goes up at dawn, not at midnight
	clock_label.mouse_filter = Control.MOUSE_FILTER_PASS
	_top = top
	weather_chip = WeatherChip.new()
	GameTheme.set_font(weather_chip.label)
	top.add_child(weather_chip)
	weather_label = _label(top, 14)
	weather_label.add_theme_color_override("font_color", WEATHER_RED)   # dark red on the light chip
	weather_label.visible = false     # an empty line that shows at the start keeps its room on the card until the first warning
	shelter_label = _label(top, 14)
	shelter_label.name = "Sheltered"
	shelter_label.add_theme_color_override("font_color", WEATHER_RED)
	shelter_label.visible = false
	coords_label = _label(top, 14)    # lane qol-wp: hidden until Surveying
	coords_label.name = "Coords"
	coords_label.modulate = Color(1, 1, 1, 0.8)
	coords_label.visible = false

	# Controls card: a parchment panel on the left edge, one control per line, so it never covers the
	# hero at the screen centre (QA-2: the bare 4-line label crossed the middle at 1080p).
	help = PanelContainer.new()
	help.theme_type_variation = &"GamePanel"
	help.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(help)
	# helpfix: a small close button in its top-right corner. uifix-hud: the button shares the "Controls" title
	# row instead of a column of its own beside the whole list, so the card is narrow enough to clear the health
	# bar while it hangs from the clock card down (QA run 1 V-8: it overlapped the clock card at 1280x720).
	var hcol := VBoxContainer.new()
	hcol.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_sep(hcol, 0)
	help.add_child(hcol)
	var hrow := HBoxContainer.new()
	hrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hcol.add_child(hrow)
	var ht := _label(hrow, 13)
	ht.text = "Controls"
	ht.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ht.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	help_label = _label(hcol, 13)
	help_label.text = STARTER_TEXT
	help_close = Button.new()
	help_close.text = "x"
	help_close.tooltip_text = "Close (Esc)"
	help_close.focus_mode = Control.FOCUS_NONE
	help_close.theme_type_variation = &"GameButton"
	GameTheme.set_font(help_close, 1)
	help_close.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	help_close.pressed.connect(close_help)
	hrow.add_child(help_close)
	help_more = Button.new()
	help_more.text = "More keys"
	help_more.tooltip_text = "Show every control"
	help_more.focus_mode = Control.FOCUS_NONE
	help_more.theme_type_variation = &"GameButton"
	GameTheme.set_font(help_more, 1)
	help_more.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	help_more.pressed.connect(func(): set_help_full(not help_full))
	hcol.add_child(help_more)
	help.visible = false
	card.resized.connect(func(): if help.visible: _place_help())

	# Health: a themed bar just left of the hotbar's top edge (the hotbar is ~520 px wide, centred).
	var hp := ProgressBar.new()
	hp.theme_type_variation = &"HealthBar"
	hp.show_percentage = false
	hp.max_value = Defs.HERO_HP
	hp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(hp)
	hp_bar = hp
	hp_label = _label(hp, 13)
	hp_label.theme_type_variation = &"HudLabel"
	hp_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hp_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	# Lane fs-fix-ui (play-1216b ko_2.png: the long "Knocked out: back at base in 2 s" ran over the Pack bar and a second
	# countdown sat in the news toast): the countdown lives here, above both bars; the Health bar just says it.
	ko_label = _label(root, 13)
	ko_label.theme_type_variation = &"HudLabel"
	ko_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ko_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	ko_label.visible = false

	# Breath (swim lane): the Health bar's style in water blue, left of it; flashes red when empty (drowning).
	breath_bar = ProgressBar.new()
	breath_bar.theme_type_variation = &"HealthBar"
	breath_bar.show_percentage = false
	breath_bar.max_value = 100
	breath_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	breath_bar.visible = false
	root.add_child(breath_bar)
	breath_label = _label(breath_bar, 13)
	breath_label.theme_type_variation = &"HudLabel"
	breath_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	breath_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	breath_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	banner = PanelContainer.new()
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bcol := BoxContainer.new()      # vertical; a one-line strip (vertical off) while the map is up (_banner_mode)
	bcol.vertical = true
	bcol.alignment = BoxContainer.ALIGNMENT_CENTER
	bcol.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_sep(bcol, 1)
	banner.add_child(bcol)
	_bcol = bcol
	banner_label = _label(bcol, 15)
	banner_label.theme_type_variation = &"HudLabel"
	banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	# qa-1210: one click puts storage in hand (then left-click to place it), instead of only naming the keys.
	banner_button = Button.new()
	banner_button.text = "Place storage"
	banner_button.tooltip_text = "Put a storage building in your hand, then click to place it"
	banner_button.focus_mode = Control.FOCUS_NONE
	banner_button.theme_type_variation = &"GameButton"
	GameTheme.set_font(banner_button, 1)
	banner_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	banner_button.pressed.connect(_on_place_storage)
	bcol.add_child(banner_button)
	banner.visible = false
	root.add_child(banner)
	banner.grow_horizontal = Control.GROW_DIRECTION_BOTH

	_build_game_over()
	away_card = AwayCard.new()
	root.add_child(away_card)
	_layout()
	var mv = get_parent().get("map_view") if get_parent() != null else null
	if mv is CanvasItem:
		_map = mv
		mv.visibility_changed.connect(_sync_hp)

## The Health bar shows unless Build mode or the map is up (it drew over the map; lane polish). On change only.
func set_hp_hidden(v: bool) -> void:
	hp_hidden = v
	_sync_hp()

## An open building card lies over the hero's Health and breath bars, as it does over the Pack bar: they are drawn in the
## card's own HUD, just under it (this HUD is a layer higher, so they stood on the card's lines in a small window).
func bars_under(card: Control) -> void:
	for b: Control in [hp_bar, breath_bar]:
		root.remove_child(b)
		card.get_parent().add_child(b)
		card.get_parent().move_child(b, card.get_index())

func _sync_hp() -> void:
	hp_bar.visible = not hp_hidden and not (_map != null and _map.visible)

## MY hero's breath, 0..100 (100 = full), or -1 when the bar hides (on land with full breath, or knocked out).
static func breath_pct(sim) -> int:
	if Contract.hero_down(sim) > 0:
		return -1
	var air := int(Contract.hero_val(sim, "hero_air", "air"))
	var hx := int(Contract.hero_val(sim, "hero_x", "x"))
	var hy := int(Contract.hero_val(sim, "hero_y", "y"))
	if air == 0 and sim.world.tile(hx >> 8, hy >> 8) != Defs.Terrain.WATER:
		return -1
	var full := Defs.HERO_BREATH_TICKS * Defs.BREATH_REFILL_TICKS
	return maxi(0, (full - mini(air, full)) * 100 / full)

## Out of breath on dry land: the toxic air of another planet (lane planet-rules), not the water.
static func _on_land(sim) -> bool:
	return sim.world.tile(int(Contract.hero_val(sim, "hero_x", "x")) >> 8, int(Contract.hero_val(sim, "hero_y", "y")) >> 8) != Defs.Terrain.WATER

func _update_breath(sim) -> void:
	var pct := breath_pct(sim)
	breath_bar.visible = pct >= 0 and hp_bar.visible
	if not breath_bar.visible:
		return
	_place_breath()                    # the goal cards open and close
	if _breath_k != GameTheme.ui_scale:
		# the Health capsule's art with a water-blue bubble medallion (not the red gem) and a water-blue fill;
		# empty: the fill flashes health red / dark red
		_breath_k = GameTheme.ui_scale
		breath_bar.add_theme_stylebox_override("background", UiArt.box(UiArt.breath_bg(), _breath_k))
		_breath_fill = UiArt.box(UiArt.health_fill(UiArt.BREATH), _breath_k)
		_breath_red = UiArt.box(UiArt.health_fill(), _breath_k)
		_breath_dim = UiArt.box(UiArt.health_fill(UiArt.BREATH_DIM), _breath_k)
	var empty := pct <= 0
	breath_bar.value = 100 if empty else pct      # empty: the whole bar flashes red (bright / dark, 0.5 s each)
	breath_bar.add_theme_stylebox_override("fill", _breath_fill if not empty \
		else (_breath_red if (Time.get_ticks_msec() / 500) % 2 == 0 else _breath_dim))
	breath_label.text = "Breath" if not empty else ("No air!" if _on_land(sim) else "Drowning!")

## Breath sits left of Health. Just above Health's right end instead when that spot is taken: a narrow window (320 art
## px) has no room there (222 art px from the centre), and an open goal column ("Choose a goal") may stand on it.
func _place_breath() -> void:
	var k := float(GameTheme.ui_scale)
	var view := root.size
	if (view.x <= 0.0 or view.y <= 0.0) and is_inside_tree():
		view = get_viewport().get_visible_rect().size
	var spot := Rect2(-222 * k, hp_bar.offset_top, 85 * k, 18 * k)      # from the bottom centre of the window
	var above := Rect2(hp_bar.offset_right - 85 * k, hp_bar.offset_top - 20 * k, 85 * k, 18 * k)
	if view.x >= 320.0:                # (smaller: no size yet, or a test window: beside Health)
		var from := Vector2(view.x * 0.5, view.y)
		var goals := _goal_rect()
		if view.x * 0.5 < (222 + 2) * k or (goals.intersects(Rect2(spot.position + from, spot.size))
				and not goals.intersects(Rect2(above.position + from, above.size))):
			spot = above
	breath_bar.offset_left = spot.position.x
	breath_bar.offset_right = spot.end.x
	breath_bar.offset_top = spot.position.y
	breath_bar.offset_bottom = spot.end.y

## The goal column on screen (ui/goal_cards.gd), empty while it is hidden.
func _goal_rect() -> Rect2:
	var goals = get_parent().get_node_or_null(^"GoalCards") if get_parent() != null else null
	return goals.placed if goals != null else Rect2()

## The Controls card hangs under the clock card at the left edge (it was centred on the left edge, so its ~280
## art px reached up over the clock card at 360 art px tall). Re-placed when it shows and when the clock card
## changes height (the weather line comes and goes).
func _place_help() -> void:
	var k := GameTheme.ui_scale
	help.reset_size()
	help.set_anchors_preset(Control.PRESET_TOP_LEFT)
	var y := _card.position.y + maxf(_card.size.y, _card.get_combined_minimum_size().y) + 3 * k
	var view_h := root.size.y if root.size.y > 0.0 else float(get_viewport().get_visible_rect().size.y)
	var sz := help.get_combined_minimum_size()
	# polish-1210 (1366x768 shot 12): the card reached over the left end of the centred resource bar and hid the
	# family count. When the two would overlap and the card still fits below the bar, it hangs under the bar instead.
	var bar := _bar_rect()
	_help_bar = bar
	if bar.has_area() and 6 * k + sz.x > bar.position.x and y < bar.end.y and y + sz.y > bar.position.y \
			and bar.end.y + 3 * k + sz.y <= view_h - 3 * k:
		y = bar.end.y + 3 * k
	y = maxf(minf(y, view_h - 3 * k - sz.y), 0.0)
	# v034-join: the full list reaches down past the health bar, and its right edge lay 3 art px over the bar's left end at
	# 1280x720 and 1920x1080: it moves left just enough. On a phone it can't clear the bar and stays where it was.
	var x := 6.0 * k
	var clear := floorf(root.size.x * 0.5) - (HP_LEFT + 1) * k - sz.x
	if clear >= 0.0 and y + sz.y > view_h - HP_TOP * k:
		x = minf(x, clear)
	help.position = Vector2(x, y)
	help.size = sz

## The colony HUD's resource bar (empty: no colony HUD, or the bar is hidden). One rect read.
func _bar_rect() -> Rect2:
	var hc = get_parent().get("hud_colony") if get_parent() != null else null
	if hc != null and is_instance_valid(hc) and hc.has_method("top_rect"):
		return hc.top_rect()
	return Rect2()

## The words on the health bar. Cold: "Cold! 100/100" read as how cold it is, so the number keeps its name and the
## "/100" goes instead (all of it together ran over the heart).
static func health_text(hp: int, cold: bool) -> String:
	return "Cold! Health %d" % hp if cold else "Health %d/%d" % [hp, Defs.HERO_HP]

## Colonists who are down, in words.
static func hurt_text(n: int) -> String:
	return "1 colonist is hurt" if n == 1 else "%d colonists are hurt" % n

## Code-placed pieces, in art px (re-run when the window's ui scale changes).
func _layout() -> void:
	var k := GameTheme.ui_scale
	_card.position = Vector2(4, 3) * k
	_fit_card()
	_place_help()
	# Health: just left of the hotbar's top edge (the hotbar is ~234 art px wide, centred).
	hp_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	hp_bar.offset_left = -HP_LEFT * k
	hp_bar.offset_right = -6 * k
	hp_bar.offset_bottom = -(HP_TOP - 18) * k
	hp_bar.offset_top = -HP_TOP * k
	hp_label.offset_left = HEART_ART * k        # the words start right of the heart on the bar
	hp_label.offset_right = -4 * k
	ko_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	ko_label.offset_left = -160 * k
	ko_label.offset_right = 160 * k
	ko_label.offset_bottom = hp_bar.offset_top - 3 * k
	ko_label.offset_top = ko_label.offset_bottom - 18 * k
	breath_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_place_breath()
	var sb := GameTheme._box(Color(0.6, 0.12, 0.08, 0.94), GameTheme.INK, k, 2 * k, 5.0 * k)
	banner.add_theme_stylebox_override("panel", sb)
	_place_banner(true)

const WEATHER_RED := Color(0.66, 0.12, 0.08)

## qa-1223 row 19: who needs a bed at night: the colonists, as the Sleep card counts them (game/sleep.gd). Soldiers stand
## at their posts and couriers are on the road: no shelter is ever given to them, so they were missing for ever.
static func night_people(c) -> int:
	return c.agents.size()

## simp-a 13: the Sheltered line is red only when fewer are sheltered than need it (the colonists); at full
## ("Sheltered 20/20") it takes the clock line's ink. Storm and downed lines stay red.
static func shelter_short(sheltered: int, pop: int) -> bool:
	return sheltered < pop

## Lane fs-fix-ui (play-1216b, "Sheltered 22/26 (shelter places 64)" in red with free places): who is out at the
## shelter call, by why. walk: on the way in; late: kept working by a lit fire (citizens' fires law); fire: sitting it
## out at a campfire or storage (no free bed they may use); stuck: no place to go or no way there; boat: crossing;
## down: downed (its own line). One pass over the colonists, only while someone is out.
static func shelter_out(agents: Array, c) -> Dictionary:
	var n := {"walk": 0, "late": 0, "fire": 0, "stuck": 0, "boat": 0, "down": 0}
	for a in agents:
		if a.inside:
			continue
		var t: Dictionary = a.task
		if a.down:
			n.down += 1
		elif a.has("sv"):
			n.boat += 1
		elif String(t.get("k", "")) != "shelter":
			n.late += 1
		elif not a.path.is_empty():
			n.walk += 1
		elif int(t.get("dest", 0)) == 0:
			n.stuck += 1
		elif not t.get("w", false):
			n.walk += 1
		else:
			var b = c.building(int(t.get("dest", 0))) if c != null else null
			if b != null and not c.is_housing_kind(b.kind):
				n.fire += 1
			else:
				n.stuck += 1
	return n

## "3 walking in, 1 working late by a fire": the reasons in shelter_out, biggest worry first ("" when nobody is out).
static func shelter_why(n: Dictionary) -> String:
	var parts := PackedStringArray()
	for e in [["stuck", "can't reach a bed"], ["fire", "at a fire with no bed"], ["walk", "walking in"],
			["late", "working late by a fire"], ["boat", "on a boat"], ["down", "downed"]]:
		if int(n.get(e[0], 0)) > 0:
			parts.append("%d %s" % [int(n[e[0]]), e[1]])
	return ", ".join(parts)

## The Sheltered line, longest wording first: the count, the places, why people are out and what to build. Shorter ones
## drop the smaller worries, then the places; what to build stays to the end.
static func shelter_forms(inside: int, pop: int, cap: int, why: String) -> PackedStringArray:
	var head := "Sheltered %d/%d" % [inside, pop]
	var build := "build shelters or a campfire" if cap < pop else ""
	var out := PackedStringArray()
	for h in [head + " (shelter places %d)" % cap, head]:
		var parts := why.split(", ", false)
		while true:
			var said := ", ".join(parts)
			var tail := said + (". " if said != "" and build != "" else "") + build
			out.append(h + (": " + tail if tail != "" else ""))
			if parts.is_empty():
				break
			parts.resize(parts.size() - 1)
	return out

## Red only for a real shortage: fewer places than people, or someone with nowhere to go. Walking in, working
## late by a lit fire and crossing on a boat are not a shortage (22/26 with 64 places at dusk is people on the way).
static func shelter_bad(n: Dictionary, cap: int, pop: int) -> bool:
	return cap < pop or int(n.get("stuck", 0)) > 0 or int(n.get("fire", 0)) > 0 or int(n.get("down", 0)) > 0

func _label(parent: Node, size: int) -> Label:
	var l := Label.new()
	GameTheme.set_font(l, 1 if size < 22 else 2)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _build_game_over() -> void:
	game_over_panel = PanelContainer.new()
	game_over_panel.theme_type_variation = &"GamePanel"
	game_over_panel.visible = false
	root.add_child(game_over_panel)
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 24)
	game_over_panel.add_child(m)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 6)
	m.add_child(v)
	var t := _label(v, 26)
	t.text = "The colony is lost"
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var s := _label(v, 14)
	s.text = LOST_TEXT
	game_over_text = s
	var b1 := Button.new()
	b1.text = "Load last save"
	b1.focus_mode = Control.FOCUS_NONE
	b1.theme_type_variation = &"GameButton"
	b1.pressed.connect(func(): load_last_pressed.emit())
	v.add_child(b1)
	game_over_load = b1
	game_over_guest = _label(v, 14)
	game_over_guest.text = "This world lives with its host."
	game_over_guest.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	game_over_guest.visible = false
	var b2 := Button.new()
	b2.text = "Back to title"
	b2.focus_mode = Control.FOCUS_NONE
	b2.theme_type_variation = &"GameButton"
	b2.pressed.connect(func(): title_pressed.emit())
	v.add_child(b2)
	game_over_title = b2
	game_over_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	game_over_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	game_over_panel.grow_vertical = Control.GROW_DIRECTION_BOTH

const LOST_TEXT := "Every colonist died and you are down (Hard)."

## Alone he loads a save. In a shared world his people land again by themselves (sim._lost_pass): the card says when.
static func _lost_text(sim) -> String:
	if not sim.mp_world():
		return LOST_TEXT
	var at: int = sim.players[Contract.me(sim)].lost_at
	var left: int = Defs.DAY_TICKS - (sim.tick - at if at > 0 else 0)
	var mins := maxi(1, ceili(left / float(60 * Defs.TICK_RATE)))
	return "Every colonist died. Your people land again in about %d %s.\nStay in the world." % [mins, "minute" if mins == 1 else "minutes"]

## The card as it opens. A guest has no save of this world (the host owns it), so "Load last save" would open some
## other world of his own: he gets the line about the host instead.
func _open_game_over(sim) -> void:
	var guest: bool = not Contract.is_host()
	var alone: bool = not sim.mp_world()
	var text := _lost_text(sim)
	if game_over_load.visible != (alone and not guest) or game_over_guest.visible != (alone and guest) or game_over_text.text != text:
		game_over_load.visible = alone and not guest
		game_over_guest.visible = alone and guest
		game_over_text.text = text
		game_over_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if alone else HORIZONTAL_ALIGNMENT_CENTER
		game_over_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	game_over_panel.visible = true

## "Day 2  14:30": the day part maps to 06:00-20:00, the night to 20:00-06:00. The time is the citizens town log's
## own (sim/citizens/defs_cit.gd clock_text), so the log and this clock never disagree (QA 12-10).
static func clock_text(day: int, t: int) -> String:
	return "Day %d  %s" % [day, DC.clock_text(t)]

## Lane sun-l6: the clock at tile column x: the local day and time there while the real sun is on (sim/sun.gd), else the
## shared clock, so with the sun off every x reads exactly clock_text(sim.day, sim.day_time).
static func clock_at(sim, x: int) -> String:
	if not sim.sun_on:
		return clock_text(int(sim.day), int(sim.day_time))
	return clock_text(Sun.local_day(int(sim.day), int(sim.day_time), x), int(sim.local_time_at(x)))

## A past moment, planet day `day` and time `t`, on the clock at tile column x (sun off: the shared clock).
static func clock_then(sim, day: int, t: int, x: int) -> String:
	if not sim.sun_on:
		return clock_text(day, t)
	return clock_text(Sun.local_day(day, t, x), Sun.local_time(t, x))

## "Dawn" / "Day" / "Dusk" / "Night" at local time lt (sun on only; the shared clock never says Dawn). Dusk is the sim's
## dusk call; Dawn is as long, from sunrise (the view's dawn tint, game/night_overlay.gd, fades out over the same 15 s).
static func part_at(lt: int) -> String:
	if Sun.is_night(lt):
		return "Night"
	if Sun.dusk_call(lt):
		return "Dusk"
	return "Dawn" if lt < Defs.DUSK_CALL else "Day"

## lane qol-wp: the coordinates line under the clock ("" hides it). Called only when the text changes.
## Lane v021-topbar: kept, and shown only while show_coords(true) (game/qol_wp.gd: the M map, or the mouse over this
## card); the label is touched only when what it shows changes.
func set_coords(text: String) -> void:
	_coords_text = text
	_apply_coords()

func show_coords(on: bool) -> void:
	coords_shown = on
	_apply_coords()

func _apply_coords() -> void:
	var t := _coords_text if coords_shown else ""
	if coords_label.text == t and coords_label.visible == (t != ""):
		return
	coords_label.text = t
	coords_label.visible = t != ""
	_fit_card()

## The clock card's on-screen rect (empty while hidden): the HUD's toast keeps clear of it (v0.1.5).
func card_rect() -> Rect2:
	if _card == null or not visible or not _card.is_visible_in_tree():
		return Rect2()
	return Rect2(_card.global_position, _card.size.max(_card.get_combined_minimum_size()))

## v0.1.5: wrap the warning line at the card's text width (CARD_TEXT_W or the widest fixed line) instead of letting it
## widen the card, then shrink the card to its content (a Control never shrinks by itself: the card stayed wide
## after a long line went away). Wrapped by hand: an autowrap Label asks for one word a line until a container
## gives it a width, and the card grew ~1700 px tall from that first ask and never shrank back.
func _fit_card() -> void:
	if _card == null:
		return
	var cap := maxf(GameTheme.px(CARD_TEXT_W), maxf(_text_w(clock_label), _text_w(planet_label)))
	if coords_label.visible:
		cap = maxf(cap, _text_w(coords_label))
	_chip_w = weather_chip.reserve_width() if _wx else 0.0   # the longest line it can show: the card never changes width with it
	cap = maxf(cap, _chip_w)
	if _top.custom_minimum_size.x != _chip_w:
		_top.custom_minimum_size.x = _chip_w
	weather_label.text = _wrap(weather_label, _weather_raw, cap)
	# look-lk5 #10: the red "Sheltered ..." line ran to 4-5 wrapped lines down the screen. It now shows at most
	# SHELTER_LINES: look-fix: the fullest wording that fits (shelter_forms), never "..."; the full text is its tooltip.
	var wrapped := _wrap(shelter_label, _shelter_raw, cap)
	shelter_label.text = clip_lines(shelter_label, wrapped, SHELTER_LINES, cap)
	if shelter_label.text != wrapped:
		for f in _shelter_forms:
			var short := _wrap(shelter_label, f, cap)
			if short.count("\n") < SHELTER_LINES:
				shelter_label.text = short
				break
	var cut := shelter_label.text != wrapped
	shelter_label.tooltip_text = _shelter_raw if cut else ""
	shelter_label.mouse_filter = Control.MOUSE_FILTER_PASS if cut else Control.MOUSE_FILTER_IGNORE   # hover = the full line
	_card.reset_size()
	_bar_follow()

## Lane first-hour: main refreshes the goods bar before this card, so a card that grew (storm, night) lay over the bar's
## left end until the bar's next refresh. The bar moves over with the card at once.
func _bar_follow() -> void:
	var hc = get_parent().get("hud_colony") if get_parent() != null else null
	if hc != null and is_instance_valid(hc) and hc.has_method("follow_card"):
		hc.follow_card()

const DAY_TIP := "A new day starts at 06:00 in the morning."
const SHELTER_LINES := 2

## `wrapped` (already broken into lines no wider than `width`) kept to `n` lines; a cut ends its last line with
## "..." (words dropped from that line until the "..." fits).
static func clip_lines(l: Label, wrapped: String, n: int, width: float) -> String:
	var lines := wrapped.split("\n")
	if lines.size() <= n:
		return wrapped
	var f := l.get_theme_font(&"font")
	var fs := l.get_theme_font_size(&"font_size")
	var last := lines[n - 1]
	while f != null and last.contains(" ") and f.get_string_size(last + "...", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > width:
		last = last.substr(0, last.rfind(" "))
	var keep := lines.slice(0, n - 1)
	keep.append(last.trim_suffix(",").trim_suffix(":").trim_suffix(".") + "...")
	return "\n".join(keep)

## Greedy word wrap of `text` to `width` px in the label's font (existing line breaks kept).
static func _wrap(l: Label, text: String, width: float) -> String:
	var f := l.get_theme_font(&"font")
	if f == null or text == "":
		return text
	var fs := l.get_theme_font_size(&"font_size")
	var out := PackedStringArray()
	for para: String in text.split("\n"):
		var line := ""
		for word: String in para.split(" "):
			var cand := word if line == "" else line + " " + word
			if line != "" and f.get_string_size(cand, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > width:
				out.append(line)
				line = word
			else:
				line = cand
		out.append(line)
	return "\n".join(out)

## Unwrapped width of a label's text in its own font (widest line).
static func _text_w(l: Label) -> float:
	var f := l.get_theme_font(&"font")
	if f == null or l.text == "":
		return 0.0
	return f.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x

## The planet's name in the corner card (set by main when a world starts).
func set_planet(name: String) -> void:
	planet_label.text = name
	planet_label.visible = name != ""

## The controls card. seconds > 0 (the world-start show): hides itself after that long, paused or not;
## 0 (More > Controls): stays until closed (Esc, More > Controls again, its x, any menu-bar key).
## qa-1210: the world-start show is the short starter card; More > Controls (seconds 0) is the full list.
func show_help(seconds := HELP_SECONDS) -> void:
	help.visible = true
	set_help_full(seconds <= 0.0)
	_help_t = seconds

## Starter card <-> the full list (the card's "More keys" / "Fewer keys"). Opening the full list from the timed
## world-start card stops its timer: it stays until closed, like More > Controls.
func set_help_full(full: bool) -> void:
	help_full = full
	help_label.text = _card_text()
	help_more.text = "Fewer keys" if full else "More keys"
	help_more.tooltip_text = "Back to the short list" if full else "Show every control"
	if full:
		_help_t = 0.0
	_place_help()
	if banner.visible:
		_place_banner(false)

## More > Controls: opens the card with no timer, or closes it if it is up.
func toggle_help() -> void:
	if not close_help():
		show_help(0.0)

## v021-simp-names: cit_ui says when the world's citizens flip, so the full list names slot 6 / G right.
func set_citizens(on: bool) -> void:
	if citizens == on:
		return
	citizens = on
	if help_full:
		help_label.text = _card_text()
		_place_help()

## Hides the card. True if it was up on screen (so Esc stops there).
func close_help() -> bool:
	var was: bool = help.visible and visible
	help.visible = false
	_help_t = 0.0
	if banner.visible:
		_place_banner(false)
	return was

func _process(delta: float) -> void:
	if help.visible and _help_t > 0.0:
		_help_t -= delta
		if _help_t <= 0.0:
			help.visible = false
			if banner.visible:
				_place_banner(false)

## The one knock-out countdown ("" when the hero is up). `waits`: ko_waits.
static func ko_text(down_ticks: int, waits := false) -> String:
	if down_ticks <= 0:
		return ""
	if waits:
		return "Knocked out: waiting for new people at home"
	return "Knocked out: back at base in %d s" % ceili(down_ticks / float(Defs.TICK_RATE))

## SPACE, Hard: player `me` is down on a planet and nobody lives in any town of his (Sim.kept): he gets up when home has
## people again.
static func ko_waits(sim, me: int) -> bool:
	if sim.kept.get(me, true):
		return false
	var p = sim.player(me)
	return p != null and p.colony != null and p.colony.population() == 0

## Lane fs-fix-ui (play-1216b R6): a game minute before dark, on a difficulty with night stalkers, a plain warning.
static func dusk_text(day_time: int, difficulty: int) -> String:
	if int(Defs.STALKER_PER_ZONE[difficulty]) <= 0 or day_time >= Defs.NIGHT_START or day_time < Defs.NIGHT_START - Defs.NIGHT_WARN:
		return ""
	return "Night soon: stalkers come out. Stay near light."

func refresh(sim) -> void:
	_sim = sim
	var c = Contract.colony(sim)
	var night: bool = sim.is_night()
	var part := "Night" if night else ("Dusk" if sim.day_time >= Defs.NIGHT_START - Defs.DUSK_CALL else "Day")
	var lt: int = sim.day_time                       # the time the clock, the dial and the dusk warning read
	var hx: int = Contract.hero_tile(sim).x if sim.sun_on else 0
	if sim.sun_on:                                   # lane sun-l6: the sun where MY hero stands
		lt = sim.local_time_at(hx)
		night = Sun.is_night(lt)
		part = part_at(lt)
	_dial_t = lt
	_dial_night = night
	clock_label.text = "%s   %s   %s" % [clock_at(sim, hx), part, Defs.DIFFICULTY_NAMES[sim.difficulty]]
	var w := ""
	var warn: int = sim.storm_warning()
	if sim.weather_on:                               # lane sun-l6: the chip says it (which storm, from where, for how long)
		pass
	elif sim.storm_t > 0:
		w = "STORM (%d s): everyone slower%s" % [sim.storm_t / Defs.TICK_RATE, ", hurts outside shelters" if Defs.STORM_DMG[sim.difficulty] > 0 else ""]
	elif warn >= 0:
		w = "Storm coming in %d s: colonists will take shelter" % warn
	var dusk := dusk_text(lt, sim.difficulty)
	if dusk != "":
		w += ("\n" if w != "" else "") + dusk
	var sh := ""
	var forms := PackedStringArray()
	var call: bool = false if c == null else c.night_call if sim.sun_on or sim.weather_on else sim.shelter_call()   # lane sun-l6: MY home's call (night, or a Hard storm)
	var need := 0 if c == null else night_people(c)
	if call and need > 0:
		var cap: int = c.shelter_capacity()
		var inside: int = c.sheltered_count()
		var out := shelter_out(c.agents, c) if inside < need else {}
		forms = shelter_forms(inside, need, cap, shelter_why(out))
		sh = forms[0]
		var red := shelter_short(inside, need) and shelter_bad(out, cap, need)
		if red != _shelter_red:   # only on a change (a theme override re-lays the label out)
			_shelter_red = red
			if red:
				shelter_label.add_theme_color_override("font_color", WEATHER_RED)
			else:
				shelter_label.remove_theme_color_override("font_color")   # the clock line's ink
	if c != null and c.downed_count() > 0:
		w += ("\n" if w != "" else "") + hurt_text(c.downed_count())
	var chip_was := weather_chip.visible
	weather_chip.refresh(sim, c, Contract.hero_tile(sim))
	if _wx != sim.weather_on:
		_wx = sim.weather_on
		_fit_card()
	elif chip_was != weather_chip.visible:
		_card.reset_size()
		_bar_follow()
	weather_label.visible = w != ""
	shelter_label.visible = sh != ""
	if _weather_raw != w or _shelter_raw != sh:
		_weather_raw = w
		_shelter_raw = sh
		_shelter_forms = forms
		_fit_card()
	var ko := ko_text(Contract.hero_down(sim), ko_waits(sim, Contract.me(sim)))
	ko_label.visible = ko != "" and hp_bar.visible
	if ko != "":
		ko_label.text = ko
		hp_label.text = "Knocked out"
	else:
		hp_label.text = health_text(Contract.hero_hp(sim), Contract.hero_cold(sim) > 0)
	var ride: String = BoardPanel.hero_status(sim)
	if ride != "":
		hp_label.text += "\n" + ride
	if ride != "" and _ride_was == "":   # v0.2.3 polish: just boarded, so a lingering "Walk to the dock first." is stale
		var th = get_parent().get("hud") if get_parent() != null else null
		if th != null and th.has_method("drop_toast"):
			th.drop_toast("%s." % TLines.reason_text(TLines.R_HERO_FAR, 0))
	_ride_was = ride
	if c != null and not box_waits and goods_room(c) <= 0:       # lane ui-follow: as the colony stores (room_for), not the raw stock/capacity
		banner.visible = true
		banner_button.visible = true
		var strip := _map != null and _map.visible
		var bt := storage_strip_text(c) if strip else storage_full_text(c)
		if not strip and not _banner_fits_window(bt):   # lane v023-phonebanner: phone widths (393 / 320) take the short text
			bt = storage_short_text(c)
		if _bcol.vertical == strip:      # v0.2.1 polish: on the map a one-line strip under the bar, not a block on the map
			_bcol.vertical = not strip
			GameTheme.set_sep(_bcol, 4 if strip else 1)
			banner_label.text = ""         # re-placed below
		if banner_label.text != bt:
			banner_label.text = bt
			_place_banner(true)
		else:
			_place_banner(false)
	elif c != null:
		_show_short(c, sim)
	else:                                                        # SPACE: a planet with no town of mine yet
		banner.visible = false
	if c != null:
		_warn_storage(c)
	if help.visible and _bar_rect() != _help_bar:   # the bar re-laid out (chips came, a row widened): re-place the card
		_place_help()
	var lost: bool = Contract.defeated(sim)
	if lost:
		_open_game_over(sim)
	elif not lost:
		game_over_panel.visible = false
	away_card.refresh(sim, lost)
	(hp_bar as ProgressBar).value = Contract.hero_hp(sim)
	_update_breath(sim)
	clock_bar.queue_redraw()

## The banner: centred under the resource bar, else in the free stretch of its line nearest the centre: clear of
## the Controls card (qa-1210: at 1366x768 it hid the card's x), the open building panel and the rest of the right
## column (colony HUD side_rects: it covered the panel's title, "odcutter" at 1280) and the Speed/Zoom badge. With no
## stretch wide enough its text wraps to the widest one. Sits under the resource bar when the bar is taller than
## usual (a 5-row bar). `force` re-places it; otherwise only when one of those rects changed (a few rect reads).
func _place_banner(force: bool) -> void:
	var k := float(GameTheme.ui_scale)
	var inputs := _banner_inputs()
	if not force and inputs == _banner_dodge:
		return
	_banner_dodge = inputs
	var view_w: float = inputs[0]
	var top: float = inputs[1]
	var offs: Array = inputs[2]
	var dock := build_dock_rect()
	# v0.2.3 polish3: a narrow window with a side panel open (the build list at 320 wide) leaves less than
	# BANNER_MIN_W: the banner wraps to what is left (down to BANNER_NARROW_W) rather than centring over the panel.
	var min_w := BANNER_NARROW_W if dock.has_area() else BANNER_MIN_W
	var x := _fit_banner(offs, top, view_w, min_w * k)
	if x < 0.0 and dock.has_area():
		# Still no room beside the build list (393 / 320 wide with a building panel open on the right): drop below the
		# rects that share its line right of the list, then try again; last resort, hug the list's right edge. Never
		# centre over the open list.
		var below := _drop_below(offs, top, banner.get_combined_minimum_size().y, dock)
		if below > top:
			top = below
			x = _fit_banner(offs, top, view_w, min_w * k)
		if x < 0.0:
			x = dock.end.x + 2.0 * k
			_banner_wrap(maxf(view_w - 4.0 * k - x - (banner.get_combined_minimum_size().x - banner_label.get_combined_minimum_size().x), 1.0))
	elif x < 0.0 and not offs.is_empty() and view_w < 480.0 * k:
		# Lane v023-phonebanner: a phone-width window (393 / 320) leaves no stretch beside the minimap wide enough: drop
		# below the rects that share its line (the minimap) and try again, rather than centring over the minimap and
		# past both window edges. Phone widths only (under 480 art px): desktop placement is unchanged.
		var below := _drop_below(offs, top, banner.get_combined_minimum_size().y, Rect2())
		if below > top:
			top = below
			x = _fit_banner(offs, top, view_w, min_w * k)
	var sz := banner.get_combined_minimum_size()
	if x < 0.0:
		x = floorf((view_w - sz.x) * 0.5)
	banner.set_anchors_preset(Control.PRESET_TOP_LEFT)
	banner.position = Vector2(floorf(x), top)
	banner.size = sz

## The first line at or below `top` (h tall) that none of `offs` shares, dropping below each rect on the line in turn
## (v023-phonebanner: one pass left it on the Speed/Zoom badge just under the minimap at 320 wide). With `dock`, only
## the rects right of the dock count (the banner hugs the dock's right edge).
func _drop_below(offs: Array, top: float, h: float, dock: Rect2) -> float:
	var k := float(GameTheme.ui_scale)
	for i in 8:
		var below := top
		for r: Rect2 in offs:
			if dock.has_area() and (r == dock or r.end.x <= dock.end.x):
				continue
			if r.position.y < top + h + 2.0 * k and r.end.y > top:
				below = maxf(below, r.end.y + 3.0 * k)
		if below <= top:
			break
		top = below
	return top

## Left x for the banner on the line at `top` clear of `offs` (text wrapped to the widest free stretch when none
## fits on one line and that stretch is at least `min_px` wide); -1 when nothing fits. Leaves the label wrapped as placed.
func _fit_banner(offs: Array, top: float, view_w: float, min_px: float) -> float:
	var k := float(GameTheme.ui_scale)
	_banner_wrap(0.0)
	var sz := banner.get_combined_minimum_size()
	if offs.is_empty() and sz.x <= view_w - 8.0 * k:
		return -1.0                  # centred by the caller; wider than the window (a phone, minimap off): wrap below
	var x := banner_free_x(offs, top, sz, view_w, 4.0 * k, 2.0 * k)
	if x < 0.0:                  # no stretch fits it: wrap the text to the widest one (taller, narrower)
		var span := banner_widest(offs, top, sz.y, view_w, 4.0 * k, 2.0 * k)
		var pad := sz.x - banner_label.get_combined_minimum_size().x
		if span.y - span.x >= min_px:
			_banner_wrap(span.y - span.x - pad)
			sz = banner.get_combined_minimum_size()
			x = banner_free_x(offs, top, sz, view_w, 4.0 * k, 2.0 * k)
			if x < 0.0:
				x = span.x
		else:
			_banner_wrap(0.0)
	return x

## [view width, top of the banner's line, the rects it keeps clear of], compared to skip re-placing when unchanged.
func _banner_inputs() -> Array:
	var k := float(GameTheme.ui_scale)
	var view_w := root.size.x if root.size.x > 0.0 else float(get_viewport().get_visible_rect().size.x)
	var top := 60.0 * k
	var offs: Array = []
	var h := help_rect()
	if h.has_area():
		offs.append(h)
	# Lane fs-fix-ui (play-1216b, govqa crew at 1920x1080): the clock card's storm / shelter lines ran under the centred
	# banner. The banner keeps clear of the card like of the Controls card under it.
	var cr := card_rect()
	if cr.has_area():
		offs.append(cr)
	# v0.2.3 polish3: Build mode's docked picker (the left column, while the mode is on): at 1280x720 the banner sat
	# centred over the top of the open build list. It now keeps clear of the dock like of the right column.
	var dr := build_dock_rect()
	if dr.has_area():
		offs.append(dr)
	var hc = get_parent().get("hud_colony") if get_parent() != null else null
	if hc != null and is_instance_valid(hc):
		if hc.has_method("top_rect"):
			var bar: Rect2 = hc.top_rect()
			if bar.has_area():
				top = maxf(top, bar.end.y + 3.0 * k)
		if hc.has_method("side_rects"):
			for r: Rect2 in hc.side_rects():
				if r.has_area():
					offs.append(r)
		if hc.has_method("badge_rects"):
			for b: Rect2 in hc.badge_rects():
				if b.has_area():
					offs.append(b)
	# Lane v021-names: in multiplayer the session chip ("Hosting: invite code ...") sits in a strip under the bar; the HUD's
	# _bars().x counts it (ui/hud.gd _place_session_line). Start below that strip. Single player (no line) is unchanged.
	var mh = get_parent().get("hud") if get_parent() != null else null
	if mh != null and is_instance_valid(mh) and mh.has_method("_bars"):
		var lh = mh.get("_line_h")
		if (lh is float or lh is int) and float(lh) > 0.0:
			top = maxf(top, float(mh._bars().x) + 3.0 * k)
	# Map cards (the army panel, the waypoint list) join the "banner_dodge" group; the banner keeps clear of them too.
	for n in get_tree().get_nodes_in_group(&"banner_dodge") if is_inside_tree() else []:
		if n is Control and n.is_visible_in_tree():
			var gr: Rect2 = (n as Control).get_global_rect()
			if gr.has_area():
				offs.append(gr)
	return [view_w, top, offs]

## Build mode's docked picker on screen (empty while Build mode is off or the dock hidden).
func build_dock_rect() -> Rect2:
	var bm = get_parent().get("build_mode") if get_parent() != null else null
	if bm != null and is_instance_valid(bm) and bm.get("active") == true:
		var dk = bm.get("dock")
		if dk is Control and is_instance_valid(dk) and (dk as Control).is_visible_in_tree():
			return (dk as Control).get_global_rect()
	return Rect2()

## The banner text on one line per sentence (w <= 0), or wrapped to w screen px.
func _banner_wrap(w: float) -> void:
	var on := w > 0.0
	banner_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if on else TextServer.AUTOWRAP_OFF
	banner_label.custom_minimum_size.x = floorf(w) if on else 0.0
	# look-fix 4: a wrapped label counts its lines at the width it HAS, which the box sets a frame later: the red box was
	# sized for fewer lines and "Place storage" hung out of it below. It takes its width now.
	banner_label.size = Vector2(banner_label.custom_minimum_size.x, 0.0)
	banner_label.update_minimum_size()
	banner.reset_size()

## The x intervals (from, to) the rects leave free on the line [top, top + h], between the screen margins.
static func _banner_spans(offs: Array, top: float, h: float, view_w: float, margin: float, gap: float) -> Array:
	var cut: Array = []
	for r: Rect2 in offs:
		if r.position.y < top + h + gap and r.end.y + gap > top:
			cut.append(Vector2(r.position.x - gap, r.end.x + gap))
	cut.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	cut.append(Vector2(view_w - margin, view_w - margin))
	var out: Array = []
	var from := margin
	for c: Vector2 in cut:
		var to := minf(c.x, view_w - margin)
		if to > from:
			out.append(Vector2(from, to))
		from = maxf(from, c.y)
	return out

## Left x of a `size` banner on the line at `top` in the free stretch nearest the screen centre; -1 when none fits.
static func banner_free_x(offs: Array, top: float, size: Vector2, view_w: float, margin: float, gap: float) -> float:
	var want := (view_w - size.x) * 0.5
	var best := -1.0
	var best_d := INF
	for s: Vector2 in _banner_spans(offs, top, size.y, view_w, margin, gap):
		if s.y - s.x >= size.x:
			var x := clampf(want, s.x, s.y - size.x)
			if absf(x - want) < best_d:
				best_d = absf(x - want)
				best = x
	return best

## The widest free stretch (from, to) on the line at `top`, h tall; (0, 0) when the line is all taken.
static func banner_widest(offs: Array, top: float, h: float, view_w: float, margin: float, gap: float) -> Vector2:
	var best := Vector2.ZERO
	for s: Vector2 in _banner_spans(offs, top, h, view_w, margin, gap):
		if s.y - s.x > best.y - best.x:
			best = s
	return best

## The Controls card's on-screen rect (empty while hidden): the banner and the HUD's toast keep clear of it.
func help_rect() -> Rect2:
	if help == null or not help.visible or not visible:
		return Rect2()
	return Rect2(help.global_position, help.size.max(help.get_combined_minimum_size()))

## The banner's on-screen rect (empty while hidden): the HUD's toast keeps clear of it (qa-1210: "Saved" sat on it).
func banner_rect() -> Rect2:
	if banner == null or not banner.visible or not visible:
		return Rect2()
	return Rect2(banner.global_position, banner.size.max(banner.get_combined_minimum_size()))

## "Place storage": storage in hand (main.set_hand, the Build picker's own path), so a left click places it. The
## signal is for main to take over later; until something connects it, the parent (main) is called by duck typing.
func _on_place_storage() -> void:
	place_storage_pressed.emit()
	if place_storage_pressed.get_connections().size() > 0:
		return
	var m = get_parent()   # main (untyped: set_hand is its own method)
	if m != null and m.has_method("set_hand"):
		m.set_hand("storage")

## The storage-full banner: generic (every gatherer and recipe building stops, not one kind).
## Lane ui-follow: storage is full for goods well before stock = capacity: room_for keeps food_room free for food
## (QA: "583/740" with Deposit all refused: the 157 free were held for food). Then the banner says so.
static func storage_full_text(c) -> String:
	var kept := food_kept(c)
	if kept > 0 and c.storage_free() > 0:
		return ("STORAGE FULL (%s%s, the last %s kept for food): gathering and production of everything but food"
			+ " have stopped.\nBuild more storage.") % [_stock_text(c), _coming_text(c), EUI.short(kept)]
	return "STORAGE FULL (%s%s): gathering and production have stopped.\nBuild more storage." % [_stock_text(c), _coming_text(c)]

## look-fix 4: "215k/4,140", the numbers as the top bar writes them. The banner's button says how to build storage.
static func _stock_text(c) -> String:
	return "%s/%s" % [EUI.short(c.stock_total()), EUI.short(c.capacity())]

## Lane v023-phonebanner: does `text` (the full banner text) fit the window on its own lines, unwrapped, inside the
## window margins? No (393 / 320 wide at ui scale 1): the banner takes storage_short_text. Desktop sizes always fit.
func _banner_fits_window(text: String) -> bool:
	var k := float(GameTheme.ui_scale)
	var view_w := root.size.x if root.size.x > 0.0 else float(get_viewport().get_visible_rect().size.x)
	var f: Font = banner_label.get_theme_font("font")
	var fs := banner_label.get_theme_font_size("font_size")
	var sb: StyleBox = banner.get_theme_stylebox("panel")
	var pad := sb.get_minimum_size().x if sb != null else 0.0
	var w := 0.0
	for line in text.split("\n"):
		w = maxf(w, f.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	return w + pad <= view_w - 8.0 * k

## Lane v023-phonebanner: the banner at phone widths: the strip's count line plus one short line (the Place storage
## button under it says what to do).
static func storage_short_text(c) -> String:
	var kept := food_kept(c)
	if kept > 0 and c.storage_free() > 0:
		return storage_strip_text(c) + "\nEverything but food has stopped."
	return storage_strip_text(c) + "\nGathering and production have stopped."

## v0.2.1 polish: the banner as a strip while the map is up (the full text covered the map's centre; QA map-command
## shots). The Place storage button stays beside it.
static func storage_strip_text(c) -> String:
	var kept := food_kept(c)
	if kept > 0 and c.storage_free() > 0:
		return "STORAGE FULL (%s%s, %s kept for food)" % [_stock_text(c), _coming_text(c), EUI.short(kept)]
	return "STORAGE FULL (%s%s)" % [_stock_text(c), _coming_text(c)]

## words-1222: a basic good stands at 0 and something waits for it: one line where STORAGE FULL shows (that one goes
## first), after SHORT_HOLD_TICKS at 0 so a good that only passes through 0 says nothing. Not on the map.
const SHORT_HOLD_TICKS := 100    # 5 s at 1x
var _short_good := -1            # the good at 0 now (Defs.Res), -1 none
var _short_from := 0             # since this tick
func _show_short(c, sim) -> void:
	var r := short_good(c)
	if r != _short_good or sim.tick < _short_from:
		_short_good = r
		_short_from = sim.tick
	var on: bool = r >= 0 and sim.tick - _short_from >= SHORT_HOLD_TICKS and not (_map != null and _map.visible)
	banner.visible = on
	if not on:
		return
	var text := short_text(c, r)
	var swap := banner_button.visible or _bcol.vertical or banner_label.text != text
	banner_button.visible = false
	_bcol.vertical = false
	banner_label.text = text
	_place_banner(swap)

## What the town's own store holds of r (with citizens the families' goods are theirs, not the town's).
static func _town_has(c, r: int) -> int:
	return int(c.stock[r]) if c.get("cit_host") == null else int(c.cit_host.cit.held(0, r))

## The town's own open sites that still need r (none delivered or on the way for the rest of it).
static func sites_waiting(c, r: int) -> int:
	var n := 0
	for b in c.buildings:
		if b.done or int(b.get("own", 0)) != 0:
			continue
		var cost: Array = Defs.cost_of(b)
		if r < cost.size() and int(cost[r]) > int(b.delivered[r]) + int(b.incoming[r]):
			n += 1
	return n

## "3 sites wait for it: mill, stone house." (the sites sites_waiting counts; three names at most, each once). "" = none.
static func waiting_text(c, r: int) -> String:
	var n := sites_waiting(c, r)
	if n == 0:
		return ""
	var names: Array = []
	for b in c.buildings:
		if b.done or int(b.get("own", 0)) != 0:
			continue
		var cost: Array = Defs.cost_of(b)
		var nm := String(Defs.bdef(String(b.kind)).name).to_lower()
		if r < cost.size() and int(cost[r]) > int(b.delivered[r]) + int(b.incoming[r]) and not names.has(nm):
			names.append(nm)
	return "%s for it: %s." % ["1 site waits" if n == 1 else "%d sites wait" % n,
		", ".join(names) if names.size() <= 3 else ", ".join(names.slice(0, 3)) + " and more"]

## The basic good to speak about: food with none left at all, else stone, logs or planks at 0 with sites waiting.
static func short_good(c) -> int:
	if c.sandbox or c.agents.is_empty():
		return -1
	if c.food_stored() <= 0:
		return Defs.Res.FOOD
	for r: int in [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.PLANKS]:
		if _town_has(c, r) <= 0 and sites_waiting(c, r) > 0:
			return r
	return -1

## "No stone. 3 sites wait for it. Build a quarry on grey rock."
static func short_text(c, r: int) -> String:
	if r == Defs.Res.FOOD:
		return "No food left. People go hungry. Build a forager near bushes, or a farm."
	var n := sites_waiting(c, r)
	return "No %s. %s for %s. %s" % [Defs.RES_NAMES[r], "1 site waits" if n == 1 else "%d sites wait" % n,
		"it" if r == Defs.Res.STONE else "them", _short_advice(c, r)]

const SHORT_FROM := {Defs.Res.LOGS: ["woodcutter", "near trees", "trees"], Defs.Res.STONE: ["quarry", "on grey rock", "rock"],
	Defs.Res.PLANKS: ["sawmill", "", ""]}
static func _short_advice(c, r: int) -> String:
	var kind: String = SHORT_FROM[r][0]
	var spot: String = SHORT_FROM[r][1]
	var place := " " + spot if spot != "" else ""
	var open := 0      # the town's own, by what holds each one up
	var idle := 0
	var dry := 0
	var shut := false       # lane closed-off: one of those has buildings all round it: opening it is the answer
	var works := 0
	var posts := false      # lane way-words: one of them has room for more workers
	for b in c.buildings:
		if String(b.kind) != kind or int(b.get("own", 0)) != 0:
			continue
		if not b.done:
			open += 1
		elif int(b.get("dry", 0)) != 0:
			dry += 1
			shut = shut or ShutIn.shut_in(c, b)
		else:
			posts = posts or (int(b.workers) < Levels.crew_max(b) and not c._skip_unreachable(b))
			if int(b.workers) <= 0:
				idle += 1
			else:
				works += 1
	if works > 0 and r == Defs.Res.PLANKS and _town_has(c, Defs.Res.LOGS) <= 0:
		return "The sawmill needs logs first."
	if r == Defs.Res.STONE and c.rock.has("none") and idle == 0 and open == 0:   # stone-dry: no "build one on grey rock" that can't be done
		return "No rock is left near home: %s." % c.rock_way()
	if works > 0 and posts:
		return "Put more workers in the %s." % kind
	if works > 0:
		return "Your %s is too slow: build another one%s." % [kind, place]
	if idle > 0:
		return "Put workers in the %s." % kind
	if open > 0:
		return "Finish the %s first." % kind
	if shut:
		return "The %s is shut in by buildings: take one away." % kind
	if dry > 0:
		return "The %s has no %s left in reach: build a new one%s." % [kind, SHORT_FROM[r][2], place]
	return "Build a %s%s." % [kind, place]

## Free space held back for food right now (colony.room_for: non-food goods never fill it).
static func food_kept(c) -> int:
	return mini(maxi(0, c.storage_free()), maxi(0, c.food_room() - c.food_stored()))

## Room for goods other than food (= colony.room_for of any non-food resource).
static func goods_room(c) -> int:
	return maxi(0, c.storage_free() - maxi(0, c.food_room() - c.food_stored()))

## Lane play-fix: goods being carried to storage hold their space already (colony.storage_incoming), so it is full at
## 543/550 with 7 on the way. Every "full" text says so: count + on the way + kept for food = the capacity.
static func on_the_way(c) -> int:
	return maxi(0, c.capacity() - c.stock_total() - c.storage_free())

static func _coming_text(c) -> String:
	var n := on_the_way(c)
	return ", %s on the way" % EUI.short(n) if n > 0 else ""

## The one storage word for the resource bar: "FULL" exactly when the banner is up, "Nearly full" from
## NEARLY_FULL_PCT of room left, else "". `room` = goods_room(c).
## words-1222: 10, not 15: a new world opens with 70 of 490 free (14%) and said "Nearly full" on its first second.
const NEARLY_FULL_PCT := 10
static func storage_word(c, room: int) -> String:
	if room <= 0:
		return "FULL"
	return "Nearly full" if room * 100 <= c.capacity() * NEARLY_FULL_PCT else ""

## Why the word is up although the count is below the capacity: "7 on the way, 40 kept for food" ("" = nothing held).
static func storage_held(c) -> String:
	var parts := PackedStringArray()
	if on_the_way(c) > 0:
		parts.append("%d on the way" % on_the_way(c))
	if food_kept(c) > 0:
		parts.append("%d kept for food" % food_kept(c))
	return ", ".join(parts)

## A toast the moment storage gets nearly full, before the banner: said once, and again only after twice that room was
## free in between. A world opened already nearly full keeps the bar's word only.
var _store_low := -1             # -1 not looked yet, 0 room enough, 1 said
func _warn_storage(c) -> void:
	if box_waits:
		_store_low = -1
		return
	var room := goods_room(c)
	var cap: int = c.capacity()
	if _store_low == 1:
		if room * 100 > cap * NEARLY_FULL_PCT * 2:
			_store_low = 0
		return
	var low := storage_word(c, room) != ""
	if low and _store_low == 0 and room > 0:
		var h = get_parent().get("hud") if get_parent() != null else null
		if h != null and h.has_method("toast"):
			h.toast("Storage is nearly full: room for %d more. Build more storage (1 or E)." % room)
	_store_low = 1 if low else 0

func _draw_clock() -> void:
	if _sim == null:
		return
	var w := clock_bar.size.x
	var h := clock_bar.size.y
	var nf := float(Defs.NIGHT_START) / Defs.DAY_TICKS
	var k := GameTheme.px(0.5)       # geometry below was tuned in 720p screen px (= art px x 2)
	clock_bar.draw_rect(Rect2(0, 3 * k, w, h - 6 * k), Color(0, 0, 0, 0.6))
	clock_bar.draw_rect(Rect2(k, 4 * k, (w - 2 * k) * nf, h - 8 * k), Color(0.55, 0.75, 0.95))
	clock_bar.draw_rect(Rect2(k + (w - 2 * k) * nf, 4 * k, (w - 2 * k) * (1.0 - nf), h - 8 * k), Color(0.12, 0.14, 0.32))
	var x := k + (w - 2 * k) * float(_dial_t) / Defs.DAY_TICKS
	if _dial_night:
		clock_bar.draw_circle(Vector2(x, h * 0.5), 5.0 * k, Color(0.92, 0.94, 1.0))
		clock_bar.draw_circle(Vector2(x + 2 * k, h * 0.5 - k), 4.0 * k, Color(0.12, 0.14, 0.32))
	else:
		clock_bar.draw_circle(Vector2(x, h * 0.5), 5.0 * k, Color(1.0, 0.85, 0.25))
	if weather_chip.storm() if _sim.weather_on else (_sim.storm_t > 0 or _sim.storm_warning() >= 0):
		clock_bar.draw_rect(Rect2(0, 0, w, h), Color(1.0, 0.7, 0.3), false, k)
