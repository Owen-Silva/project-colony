extends CanvasLayer
## Lane qol (2026-12-08): sleep through the night (Owen 12-06: "skip the night if all your people are sheltered").
## At night, with every colonist inside a shelter and the hero by one, a small "Sleep" card shows above the bottom
## HUD (button or Z). Sleeping runs the SAME sim ticks as fast as the frame budget allows (up to SLEEP_MAX_STEPS a
## frame instead of 1x..3x) under a dimmed screen until sunrise, so saves, seeds and the state hash stay exact: it
## only changes how many ticks a frame steps, never what a tick does. Any key, a click on Wake, the pause menu, the
## hero getting hurt or leaving the shelter, or a colonist stepping out wakes you. Multiplayer (later): every
## player has to press it, like Minecraft beds; this file is single player.
##
## Perf: the check runs CHECK_S apart (O(colonists), no allocation); per frame only a float or two.
##
## Lane v021-qol2 (Owen 12-11: "sleeping through the night needs to skip the night way faster"): asleep, a frame is
## mostly sim. Ticks step one at a time until SLEEP_BUDGET_USEC of wall time is spent (was 8 ms and at most 36 ticks a
## frame, from an average tick cost), and once the dim is fully dark (DARK_ALPHA) main stops drawing and updating the
## world and the HUD under it (world_hidden()), so the frame's time goes to ticks, not to pixels nobody sees. Wake
## reasons are checked after every tick (the hero-by-a-shelter walk every SHELTER_EVERY ticks and on any hero move).
## Sunrise: waking shows the world again on that same frame (a full view update) while the dark fades out.
##
## Lane sun-l2 (Owen: "you can't skip the night"): the multiplayer sleep vote (lane v021-sleepvote) is retired with the
## real sun (net/MP_CONTRACT.md "Sun"). A shared world never skips the night: Sleep / Z there says why (MP_BLOCKED) and
## nothing else. Single player is unchanged: sleeping runs ticks until `sim.is_night()` is false.

const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const MeView = preload("res://game/me_view.gd")
const Colony = preload("res://sim/colony.gd")
const Rest = preload("res://sim/space/rest.gd")

const CHECK_S := 0.25            # seconds between "can sleep?" checks while awake
const SLEEP_MAX_STEPS := 3000    # sim ticks a frame at most while asleep (a cheap early tick: ~40 ms of them)
## ... and no new tick starts after this much wall time in a frame (~22 FPS asleep: the card, the fade and the Wake
## button stay responsive; input is read every frame).
const SLEEP_BUDGET_USEC := 40000
const SLEEP_FLOOR_SPEED := 3     # ... but never fewer than plain play at this (top) speed: a slow PC still sleeps >= 3x
const SHELTER_EVERY := 12        # ticks between the hero-by-a-shelter walks (O(buildings)) while the hero stands still
const DIM_ALPHA := 0.6           # the dim while fading (the world still shows through)
const DARK_ALPHA := 1.0          # ... and fully asleep: opaque, so the world under it isn't drawn (world_hidden)
const FADE_S := 0.5
## MP-VIEW / lane sun-l2: a shared world never skips the night (the MP vote is retired). Stepping faster on one
## machine would leave the others behind, so in a shared world sleep is refused with this toast and never offered.
const MP_BLOCKED := "Sleep is single player only: in a shared world the night can't be skipped."
const MP_WOKE := "Woke up: the world is shared now."
## first-hour job 5: why there is no Sleep card tonight, and what to do about it.
const HINT_BUILD := "Build a shelter first. Then you can sleep until morning."
const HINT_NO_TOWN := "You have no town on this planet, so you can't sleep here."
const HINT_NEAR := "Stand by a finished shelter to sleep."
const HINT_OUTSIDE := "You can sleep once everyone is inside."
const TELL_NIGHTS := 3           # nights per world the hint comes by itself (after that only Z says it)
const FAR_TROUBLE := "Woke up: your town on %s is in danger!"   # SPACE

var main
var sleeping := false
var offer_visible := false
var woke_reason := ""            # last wake reason (tests / toast)
var _check_t := 0.0
var _hp0 := 0
var _dim: ColorRect
var _offer: PanelContainer
var _asleep_card: PanelContainer
var _asleep_label: Label
var _sleep_btn: Button
var _fade := 0.0                 # 0..1 dim amount
var _cover := 0                  # lane v021-ownerflags: frames the dark stays opaque after a wake (main refreshes under it)
var _owed := 0.0                 # ticks the SLEEP_FLOOR_SPEED floor has earned but sleep hasn't stepped yet
var _told := 0                   # first-hour: the world (instance id) that got tonight's hint (0 = none yet; day clears it)
var _told_here := {}             # stands in for main.prefs.sleep_told where there are no prefs
var _pct := -1                   # the asleep card's "% of the night" shown (relabel only on change)
var budget_usec := SLEEP_BUDGET_USEC   # bench / tests only (tools/qa/sleep_bench.gd); the game never changes it

func _init() -> void:
	layer = 20                   # over the world, the HUD (10) and full screens (8): the night is dark
	name = "Sleep"

func setup(m) -> void:
	main = m
	var root := Control.new()
	root.name = "SleepRoot"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	GameTheme.apply(root)
	_dim = ColorRect.new()
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.color = Color(0.02, 0.03, 0.08, 0.0)
	_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dim.visible = false
	root.add_child(_dim)

	_offer = _card(root)
	_offer.name = "SleepOffer"
	var row := HBoxContainer.new()
	GameTheme.set_sep(row, 6)
	_offer.add_child(row)
	var l := Label.new()
	GameTheme.set_font(l, 1)
	l.text = "Everyone is sheltered."
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(l)
	_sleep_btn = Button.new()
	_sleep_btn.theme_type_variation = &"GameButton"
	GameTheme.set_font(_sleep_btn, 1)
	_sleep_btn.text = "Sleep (Z)"
	_sleep_btn.focus_mode = Control.FOCUS_NONE
	_sleep_btn.pressed.connect(func(): request())
	row.add_child(_sleep_btn)

	_asleep_card = _card(root)
	_asleep_card.name = "AsleepCard"
	var row2 := HBoxContainer.new()
	GameTheme.set_sep(row2, 6)
	_asleep_card.add_child(row2)
	_asleep_label = Label.new()
	GameTheme.set_font(_asleep_label, 1)
	_asleep_label.text = "Sleeping until dawn..."
	_asleep_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row2.add_child(_asleep_label)
	var wake := Button.new()
	wake.theme_type_variation = &"GameButton"
	GameTheme.set_font(wake, 1)
	wake.text = "Wake"
	wake.focus_mode = Control.FOCUS_NONE
	wake.name = "WakeButton"
	wake.pressed.connect(func(): wake_up("You got up."))
	row2.add_child(wake)

func _card(root: Control) -> PanelContainer:
	var c := PanelContainer.new()
	c.theme_type_variation = &"GamePanel"
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	c.visible = false
	root.add_child(c)
	return c

## Bottom centre, above the HUD's bottom cluster (bar 4..30, pack / health row 58..76 art px up).
func _place(c: Control) -> void:
	var k := GameTheme.ui_scale
	var sz := c.get_combined_minimum_size()
	c.anchor_left = 0.5
	c.anchor_right = 0.5
	c.anchor_top = 1.0
	c.anchor_bottom = 1.0
	c.offset_left = -floorf(sz.x * 0.5)
	c.offset_right = c.offset_left + sz.x
	c.offset_bottom = -84 * k
	c.offset_top = c.offset_bottom - sz.y

## look-lk5 (#9): a full screen (Army, Economy, Storage, Tech, the console...), an open menu-bar screen or the
## overview covers the middle of the window, and the bottom-centre card sat on its panel ("Sleep (Z)" over the
## Army panel). Owen: "clean and bright", nothing covering. The card waits while such a screen is up and comes
## back the moment it closes (the world, not a menu, is where you sleep).
func screen_up() -> bool:
	if main == null:
		return false
	if main.has_method("_modal") and main._modal():
		return true
	var menus = main.get("menus")
	if menus != null and menus.has_method("open_slot") and menus.open_slot() >= 0:
		return true
	var ov = main.get("overview")
	return ov != null and ov.has_method("is_open") and ov.is_open()

## The read-only "may we sleep?" query (no sim state touched): night, the hero up and by a finished shelter,
## and every colonist inside one. No colonists = the hero alone decides.
static func can_sleep(sim) -> bool:
	if sim != null and MeView.is_mp(sim):
		return false             # MP-VIEW: no local fast-forward in a shared world (MP_BLOCKED)
	if sim == null or sim.game_over or sim.hero_down > 0 or not sim.is_night():
		return false
	if sim.player(0) != null and not sim.players[0].present:
		return false             # SPACE: he is aboard a rocket, or on another planet than the one on the screen
	for a in (sim.colony.agents if sim.colony != null else []):
		if not a.inside:
			return false
	return sim.hero_near_shelter()

## first-hour job 5: what keeps the hero from sleeping tonight, as what to do ("" = by day, hurt, or nothing does).
static func sleep_hint(sim) -> String:
	if sim == null or MeView.is_mp(sim) or sim.game_over or sim.hero_down > 0 or not sim.is_night():
		return ""
	if sim.player(0) != null and not sim.players[0].present:
		return ""                # SPACE: he is not on the planet on the screen
	if not sim.hero_near_shelter():
		if sim.colony == null:
			return HINT_NO_TOWN
		for b in sim.colony.buildings:
			if b.done and Colony.is_housing_kind(b.kind):
				return HINT_NEAR
		return HINT_BUILD
	return "" if can_sleep(sim) else HINT_OUTSIDE

## Once a night, by itself: only what the player has to do. People still walking home at dusk is no news (Z says it).
func _tell_once(sim) -> void:
	if not sim.is_night():
		_told = 0
		# A new world on an old seed starts over (saved with the next hint): the clock went back to day 1. Day 1 alone is no
		# sign of it: under the real sun a home can see night and then morning on the same day 1.
		if int(sim.day) <= 1 and _told_here_before().y > 1:
			_nights_told().erase(_world_key())
		return
	if _told == sim.get_instance_id() or main.hud.toast_text() != "":
		return
	var h := sleep_hint(sim)
	if h == HINT_BUILD or h == HINT_NEAR:
		_told = sim.get_instance_id()
		var told := _nights_told()
		var n: int = _told_here_before().x
		if n >= TELL_NIGHTS:
			return
		told[_world_key()] = Vector2i(n + 1, int(sim.day))
		if main.get("prefs") != null:
			main.prefs.save_cfg()
		main.hud.toast(h)

## This world's entry: x = nights told, y = the day of the last one (0, 0 = none yet).
func _told_here_before() -> Vector2i:
	var v: Variant = _nights_told().get(_world_key())
	return v if v is Vector2i else Vector2i.ZERO

## World key -> (nights told, day of the last one), in the UI prefs (a view thing: no sim field). The key is the goal
## cards': the world's folder name, or its seed.
func _nights_told() -> Dictionary:
	var p = main.get("prefs")
	return p.sleep_told if p != null else _told_here

func _world_key() -> String:
	var id := String(main.world_id) if "world_id" in main else ""
	return id if id != "" else "seed_%d" % int(main.sim.seed)

## Why sleep stopped / can't go on ("" = it can).
static func wake_reason(sim, hp0: int) -> String:
	if sim == null or sim.game_over:
		return "The game ended."
	if not sim.is_night():
		return "Good morning."
	if sim.hero_down > 0 or sim.hero_hp < hp0:
		return "Woke up: you were hurt!"
	if not sim.hero_near_shelter():
		return "Woke up: you left the shelter."
	for a in (sim.colony.agents if sim.colony != null else []):
		if not a.inside:
			return "Woke up: someone went outside."
	return ""

## The Sleep button / Z. True if sleep started (never in a shared world).
func request() -> bool:
	if not sleeping and main != null and main.sim != null and (MeView.is_mp(main.sim) or main.get("net") != null):
		if main.hud != null and main.sim.is_night():
			main.hud.toast(MP_BLOCKED)   # MP-VIEW: Z at night in a shared world says why instead of doing nothing
		return false
	if sleeping or main == null:
		return false
	if not can_sleep(main.sim):
		var h := sleep_hint(main.sim)   # first-hour: Z at night always answers
		if h != "" and main.hud != null:
			main.hud.toast(h)
		return false
	sleeping = true
	woke_reason = ""
	_hp0 = main.sim.hero_hp
	_far0 = _far()
	_pct = -1
	_asleep_label.text = "Sleeping until dawn..."
	if main.has_method("_release_hands"):
		main._release_hands()
	_sync()
	return true

## SPACE: the other planets where his town is in danger right now; one that is new wakes him (the ones he went to sleep
## with don't).
var _far0: Array = []

func _far() -> Array:
	var uni = main.get("uni")
	return Rest.trouble(uni, 0, uni.id_of(main.sim)) if uni != null and uni.ids.size() > 1 else []

func _far_reason() -> String:
	for id: int in _far():
		if not _far0.has(id):
			return FAR_TROUBLE % main.uni.body_name(id)
	return ""

## MP-VIEW: the world became shared (another player in it, or a net session attached).
func _shared() -> bool:
	return main != null and main.sim != null and (MeView.is_mp(main.sim) or main.get("net") != null)

func wake_up(reason: String) -> void:
	if not sleeping:
		return
	sleeping = false
	woke_reason = reason
	_check_t = 0.0
	if main != null and main.hud != null and reason != "":
		main.hud.toast(reason)
	_sync()

## Asleep, one more tick this frame? `stepped` ticks so far, `owed` = what plain play at SLEEP_FLOOR_SPEED owes,
## `elapsed_usec` = wall time spent stepping this frame. Always >= 1 tick and the floor, never past SLEEP_MAX_STEPS,
## otherwise as many as the budget buys (a deadline, not an estimate: an expensive tick just ends the frame sooner).
static func keep_stepping(stepped: int, owed: float, elapsed_usec: int, budget: int = SLEEP_BUDGET_USEC) -> bool:
	if stepped >= SLEEP_MAX_STEPS:
		return false
	if stepped < maxi(1, int(owed + 0.001)):   # +0.001: 1.5 + 0.5 owes 2, not 1.999...
		return true
	return elapsed_usec < budget

## main, the frame a full-dark sleep ends: hold the opaque dark this one frame (the world, HUD and minimap refresh under
## it), so the first frame shown after the sleep is the dawn, not the last night frame (lane v021-ownerflags).
func cover_wake_frame() -> void:
	if _fade >= 1.0:
		_cover = 1

## True while fully asleep: the dark is opaque, so main skips the world and the HUD under it (drawing and updating).
func world_hidden() -> bool:
	return sleeping and _fade >= 1.0

## main._process: the clock step for this frame. Awake = clock.advance(delta) as always. Asleep = whole ticks one at a
## time via the same SimClock (stop_at_tick = the next tick), so a frame steps the same sim.step() calls plain play
## would, just more of them; after every tick the wake reasons are checked, so a wake stops on the tick it happened.
## Only a wake or a pause stops it early.
func advance(clock, delta: float) -> float:
	if sleeping and _shared():
		wake_up(MP_WOKE)         # MP-VIEW: never fast-forward a shared world (this frame steps as plain play)
	if not sleeping or main.sim.paused:
		_owed = 0.0
		return clock.advance(delta)
	var sim = main.sim
	var speed: int = maxi(1, sim.speed)
	_owed = minf(_owed + delta * float(maxi(speed, SLEEP_FLOOR_SPEED)) / Defs.TICK_DT, float(SLEEP_MAX_STEPS))
	var one: float = Defs.TICK_DT * 1.01 / float(speed)   # exactly one tick of clock time (stop_at_tick caps it)
	var t0: int = sim.tick
	var u0 := Time.get_ticks_usec()
	var hero0: Vector2i = sim.hero_tile()
	var alpha := 1.0
	while sleeping and keep_stepping(sim.tick - t0, _owed, Time.get_ticks_usec() - u0, budget_usec):
		var t1: int = sim.tick
		alpha = clock.advance(one, t1 + 1)
		if sim.tick == t1:
			break                # paused (a pause command landed)
		var why := _quick_reason(sim)
		if why == "":
			var h: Vector2i = sim.hero_tile()
			if h != hero0 or (sim.tick - t0) % SHELTER_EVERY == 0:
				hero0 = h
				why = wake_reason(sim, _hp0)
				if why == "":
					why = _far_reason()
		if why != "":
			wake_up(why)
	if sleeping and sim.tick != t0:
		var why := wake_reason(sim, _hp0)   # the full check once more at the frame's end (a shelter lost mid-frame)
		if why != "":
			wake_up(why)
	_owed = maxf(0.0, _owed - float(sim.tick - t0))
	return alpha

## wake_reason() without the hero-by-a-shelter walk (O(buildings)): what can change on any tick. Same order and text.
func _quick_reason(sim) -> String:
	if sim == null or sim.game_over:
		return "The game ended."
	if not sim.is_night():
		return "Good morning."
	if sim.hero_down > 0 or sim.hero_hp < _hp0:
		return "Woke up: you were hurt!"
	for a in (sim.colony.agents if sim.colony != null else []):
		if not a.inside:
			return "Woke up: someone went outside."
	return ""

func _process(delta: float) -> void:
	if main == null or main.title == null or main.hud == null:
		return
	var target := 1.0 if sleeping else 0.0
	if _cover > 0:
		_cover -= 1              # the wake frame: still opaque while main redraws the world and HUD under it
	elif _fade != target:
		_fade = move_toward(_fade, target, delta / FADE_S)
		# lane v021-qol2: in to DIM_ALPHA quickly, then on to fully dark; out the same way (sunrise)
		_dim.color.a = minf(DIM_ALPHA * _fade * 2.0, DIM_ALPHA) if _fade < 0.5 else lerpf(DIM_ALPHA, DARK_ALPHA, _fade * 2.0 - 1.0)
		_dim.visible = _fade > 0.0
	if sleeping:
		if _shared():
			wake_up(MP_WOKE)     # MP-VIEW: someone joined (or a session attached) while asleep
		else:
			_show_progress()
		return
	_check_t -= delta
	if _check_t > 0.0:
		return
	_check_t = CHECK_S
	var clear: bool = main.playing and not main.title.visible and not main.hud_hidden and not main.map_view.visible \
		and not main.hud.menu_open() and not main.sim.paused and main.get("net") == null \
		and not screen_up()   # lane lockstep: no sleep offer in a shared world; look-lk5: never on a full screen's panel
	var show: bool = clear and can_sleep(main.sim)
	if clear and not show:
		_tell_once(main.sim)
	if show != offer_visible:
		offer_visible = show
		_sync()

## The asleep card: how far through the night ("Sleeping until dawn... 40%"); relabels only when the percent moves.
func _show_progress() -> void:
	var sim = main.sim
	if sim == null or not sim.is_night():
		return
	var p: int = clampi((sim.local_time_at(sim.colony.home.x if sim.colony != null else sim.hero_tile().x) - Defs.NIGHT_START) * 100 / maxi(1, Defs.DAY_TICKS - Defs.NIGHT_START), 0, 99)
	if p != _pct:
		_pct = p
		_asleep_label.text = "Sleeping until dawn... %d%%" % p
		_place(_asleep_card)     # the card is centred by offsets: re-centre for the new width

func _sync() -> void:
	_offer.visible = offer_visible and not sleeping
	_asleep_card.visible = sleeping
	if _offer.visible:
		_place(_offer)
	if sleeping:
		_dim.mouse_filter = Control.MOUSE_FILTER_STOP   # clicks don't reach the world while asleep
		_place(_asleep_card)
	else:
		_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE

## While asleep a key wakes you (and does nothing else); F1-F3 and the speed keys still work as usual.
func _input(e: InputEvent) -> void:
	if not sleeping or not (e is InputEventKey) or not e.pressed or e.echo:
		return
	var k: Key = e.physical_keycode
	if k in [KEY_F1, KEY_F2, KEY_F3, KEY_P, KEY_MINUS, KEY_EQUAL, KEY_KP_ADD, KEY_KP_SUBTRACT, KEY_SHIFT, KEY_CTRL, KEY_ALT]:
		return
	wake_up("You got up.")
	get_viewport().set_input_as_handled()
