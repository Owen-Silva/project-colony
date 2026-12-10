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

const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const MeView = preload("res://game/me_view.gd")

const CHECK_S := 0.25            # seconds between "can sleep?" checks while awake
const SLEEP_MAX_STEPS := 36      # sim ticks a frame at most while asleep (3 x SimClock.MAX_STEPS_PER_FRAME)
const SLEEP_BUDGET_USEC := 8000  # ... and at most this much sim time a frame (keeps the fade and HUD smooth)
const SLEEP_FLOOR_SPEED := 3     # ... but never fewer than plain play at this (top) speed: a slow PC still sleeps >= 3x
const DIM_ALPHA := 0.6
const FADE_S := 0.5
## MP-VIEW: the sim has no shared sleep yet (net/MP_CONTRACT.md reserves `sleep_ready` / `Sim.can_sleep(pid)` /
## `sim.sleeping` for phase 2). Stepping faster on one machine would leave the others behind, so in a shared world
## sleep is refused with this toast and never offered.
const MP_BLOCKED := "Sleep is single player for now: the shared world keeps everyone's time."
const MP_WOKE := "Woke up: the world is shared now."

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
var _owed := 0.0                 # ticks the SLEEP_FLOOR_SPEED floor has earned but sleep hasn't stepped yet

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

## The read-only "may we sleep?" query (no sim state touched): night, the hero up and by a finished shelter,
## and every colonist inside one. No colonists = the hero alone decides.
static func can_sleep(sim) -> bool:
	if sim != null and MeView.is_mp(sim):
		return false             # MP-VIEW: no local fast-forward in a shared world (MP_BLOCKED)
	if sim == null or sim.game_over or sim.hero_down > 0 or not sim.is_night():
		return false
	for a in sim.colony.agents:
		if not a.inside:
			return false
	return sim.hero_near_shelter()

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
	for a in sim.colony.agents:
		if not a.inside:
			return "Woke up: someone went outside."
	return ""

## The Sleep button / Z. True if sleep started.
func request() -> bool:
	if not sleeping and main != null and main.sim != null and (MeView.is_mp(main.sim) or main.get("net") != null):
		if main.hud != null and main.sim.is_night():
			main.hud.toast(MP_BLOCKED)   # MP-VIEW: Z at night in a shared world says why instead of doing nothing
		return false
	if sleeping or main == null or not can_sleep(main.sim):
		return false
	sleeping = true
	woke_reason = ""
	_hp0 = main.sim.hero_hp
	if main.has_method("_release_hands"):
		main._release_hands()
	_sync()
	return true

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

## How many ticks one asleep frame steps: as many as SLEEP_BUDGET_USEC buys at the measured average tick cost, never
## fewer than the floor owes (plain play at SLEEP_FLOOR_SPEED), never fewer than 1, never more than SLEEP_MAX_STEPS.
static func plan_steps(avg_usec: float, owed: float) -> int:
	var by_budget := int(SLEEP_BUDGET_USEC / maxf(avg_usec, 20.0))
	return clampi(maxi(by_budget, int(owed + 0.001)), 1, SLEEP_MAX_STEPS)   # +0.001: 1.5 + 0.5 owes 2, not 1.999...

## main._process: the clock step for this frame. Awake = clock.advance(delta) as always. Asleep = plan_steps() whole
## ticks via the same SimClock in chunks of its own cap, stopping exactly at the planned tick (stop_at_tick), so a
## frame steps the same sim.step() calls plain play would, just more of them. Only a wake or a pause stops it early.
func advance(clock, delta: float) -> float:
	if sleeping and _shared():
		wake_up(MP_WOKE)         # MP-VIEW: never fast-forward a shared world (this frame steps as plain play)
	if not sleeping or main.sim.paused:
		_owed = 0.0
		return clock.advance(delta)
	var speed: int = maxi(1, main.sim.speed)
	_owed = minf(_owed + delta * float(maxi(speed, SLEEP_FLOOR_SPEED)) / Defs.TICK_DT, float(SLEEP_MAX_STEPS))
	var avg: float = float(clock.step_usec_total) / float(maxi(1, clock.steps_total))
	var t0: int = main.sim.tick
	var stop: int = t0 + plan_steps(avg, _owed)
	var alpha := 1.0
	while sleeping and main.sim.tick < stop:
		var t1: int = main.sim.tick
		var n := mini(stop - t1, clock.MAX_STEPS_PER_FRAME)
		alpha = clock.advance(Defs.TICK_DT * (float(n) + 0.01) / float(maxi(1, main.sim.speed)), stop)
		var why := wake_reason(main.sim, _hp0)
		if why != "":
			wake_up(why)
		if main.sim.tick == t1:
			break                # paused mid-way (a pause command landed)
	_owed = maxf(0.0, _owed - float(main.sim.tick - t0))
	return alpha

func _process(delta: float) -> void:
	if main == null or main.title == null or main.hud == null:
		return
	var target := 1.0 if sleeping else 0.0
	if _fade != target:
		_fade = move_toward(_fade, target, delta / FADE_S)
		_dim.color.a = DIM_ALPHA * _fade
		_dim.visible = _fade > 0.0
	if sleeping:
		if _shared():
			wake_up(MP_WOKE)     # MP-VIEW: someone joined (or a session attached) while asleep
		return
	_check_t -= delta
	if _check_t > 0.0:
		return
	_check_t = CHECK_S
	var show: bool = main.playing and not main.title.visible and not main.hud_hidden and not main.map_view.visible \
		and not main.hud.menu_open() and not main.sim.paused and can_sleep(main.sim) and main.get("net") == null   # lane lockstep: no sleep offer in a shared world
	if show != offer_visible:
		offer_visible = show
		_sync()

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
