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
## Lane v021-sleepvote (Owen 12-12: "your recs for all"): in a multiplayer session (main.net) the night skip is a vote
## in the sim (sim/sleep_vote.gd, net/MP_CONTRACT.md "Sleep vote"): only YOUR hero, at night, by one of YOUR shelters.
## Sleep / Z sends `sleep_ready {on}`; once anyone pressed, every player sees "Sleeping r/n" here; when all online
## players pressed, the sim sets `sleeping` and lockstep runs more ticks a turn for everyone (this layer only dims).
## Wake / any key while the world sleeps sends `sleep_ready {on: false}`. The single-player path below is unchanged.

const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const MeView = preload("res://game/me_view.gd")
const SleepVote = preload("res://sim/sleep_vote.gd")   # lane v021-sleepvote
const Commands = preload("res://sim/commands.gd")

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
## MP-VIEW: the sim has no shared sleep yet (net/MP_CONTRACT.md reserves `sleep_ready` / `Sim.can_sleep(pid)` /
## `sim.sleeping` for phase 2). Stepping faster on one machine would leave the others behind, so in a shared world
## sleep is refused with this toast and never offered.
const MP_BLOCKED := "Sleep is single player for now: the shared world keeps everyone's time."
const MP_WOKE := "Woke up: the world is shared now."
const MP_HINT := "Sleep: stand by one of your shelters at night."   # lane v021-sleepvote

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
var _pct := -1                   # the asleep card's "% of the night" shown (relabel only on change)
var budget_usec := SLEEP_BUDGET_USEC   # bench / tests only (tools/qa/sleep_bench.gd); the game never changes it
# lane v021-sleepvote: the multiplayer vote (main.net != null). View state only; the vote itself lives in the sim.
var mp_dark := false             # the shared world sleeps (sim.sleeping) as of this frame
var mp_text := ""                # the vote card's text ("" = no card), tests / QA
var _offer_label: Label
var _mp_key := "-"               # the card state last shown (relayout only on change)
var _mp_can := false             # SleepVote.can_sleep(sim, me), refreshed every CHECK_S
var _mp_mine := false            # my sleep_ready mark is set
var _mp_ready := ""              # the ready set last seen (the Tab list's moons rebuild on change)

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
	_offer_label = l
	_sleep_btn = Button.new()
	_sleep_btn.theme_type_variation = &"GameButton"
	GameTheme.set_font(_sleep_btn, 1)
	_sleep_btn.text = "Sleep (Z)"
	_sleep_btn.focus_mode = Control.FOCUS_NONE
	_sleep_btn.pressed.connect(func(): _offer_pressed())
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
	wake.pressed.connect(func(): _wake_pressed())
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

## The Sleep button / Z. True if sleep started (multiplayer: the vote was sent).
func request() -> bool:
	if _net_mp():
		return _mp_request()     # lane v021-sleepvote
	if not sleeping and main != null and main.sim != null and (MeView.is_mp(main.sim) or main.get("net") != null):
		if main.hud != null and main.sim.is_night():
			main.hud.toast(MP_BLOCKED)   # MP-VIEW: Z at night in a shared world says why instead of doing nothing
		return false
	if sleeping or main == null or not can_sleep(main.sim):
		return false
	sleeping = true
	woke_reason = ""
	_hp0 = main.sim.hero_hp
	_pct = -1
	_asleep_label.text = "Sleeping until dawn..."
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
	return (sleeping or mp_dark) and _fade >= 1.0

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
	for a in sim.colony.agents:
		if not a.inside:
			return "Woke up: someone went outside."
	return ""

func _process(delta: float) -> void:
	if main == null or main.title == null or main.hud == null:
		return
	var target := 1.0 if sleeping or mp_dark else 0.0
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
	if _net_mp():
		_mp_process(delta)       # lane v021-sleepvote
		return
	if mp_dark or _mp_key != "-":
		_mp_leave()              # the session ended (back to single player)
	_check_t -= delta
	if _check_t > 0.0:
		return
	_check_t = CHECK_S
	var show: bool = main.playing and not main.title.visible and not main.hud_hidden and not main.map_view.visible \
		and not main.hud.menu_open() and not main.sim.paused and can_sleep(main.sim) and main.get("net") == null \
		and not screen_up()   # lane lockstep: no sleep offer in a shared world; look-lk5: never on a full screen's panel
	if show != offer_visible:
		offer_visible = show
		_sync()

## The asleep card: how far through the night ("Sleeping until dawn... 40%"); relabels only when the percent moves.
func _show_progress() -> void:
	var sim = main.sim
	if sim == null or not sim.is_night():
		return
	var p: int = clampi((sim.day_time - Defs.NIGHT_START) * 100 / maxi(1, Defs.DAY_TICKS - Defs.NIGHT_START), 0, 99)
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
	if mp_dark and not sleeping and e is InputEventKey and e.pressed and not e.echo:
		_mp_key_wake(e)          # lane v021-sleepvote: the shared world sleeps: a key sends Wake
		return
	if not sleeping or not (e is InputEventKey) or not e.pressed or e.echo:
		return
	var k: Key = e.physical_keycode
	if k in [KEY_F1, KEY_F2, KEY_F3, KEY_P, KEY_MINUS, KEY_EQUAL, KEY_KP_ADD, KEY_KP_SUBTRACT, KEY_SHIFT, KEY_CTRL, KEY_ALT]:
		return
	wake_up("You got up.")
	get_viewport().set_input_as_handled()

# ---- lane v021-sleepvote: the multiplayer vote (view side; rules in sim/sleep_vote.gd) ----

## A multiplayer session runs (lockstep): the vote replaces local sleep. A local --mp-players world without a session
## keeps the old refusal (MP_BLOCKED), since nothing would run its turns faster.
func _net_mp() -> bool:
	return main != null and main.sim != null and main.get("net") != null

func _me() -> int:
	return int(main.get("me")) if main.get("me") != null else 0

func _send(on: bool) -> void:
	main._enq(Commands.sleep_ready(main.sim.tick, on))

## Sleep / Z in a session: press (or, already pressed, take it back). True if "on" was sent.
func _mp_request() -> bool:
	var sim = main.sim
	var me := _me()
	if sim.sleep_ready.has(me):
		_send(false)
		return false
	if not SleepVote.can_sleep(sim, me):
		if main.hud != null and sim.is_night():
			main.hud.toast(MP_HINT)
		return false
	_send(true)
	_mp_mine = true          # shown at once; the sim's mark lands with the turn
	if main.has_method("_release_hands"):
		main._release_hands()
	return true

func _offer_pressed() -> void:
	if _net_mp() and _mp_mine:
		_send(false)
	else:
		request()

func _wake_pressed() -> void:
	if _net_mp():
		_send(false)
	else:
		wake_up("You got up.")

func _mp_key_wake(e: InputEventKey) -> void:
	var k: Key = e.physical_keycode
	if k in [KEY_F1, KEY_F2, KEY_F3, KEY_P, KEY_MINUS, KEY_EQUAL, KEY_KP_ADD, KEY_KP_SUBTRACT, KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_TAB, KEY_QUOTELEFT]:
		return
	_send(false)
	get_viewport().set_input_as_handled()

func _mp_process(delta: float) -> void:
	var sim = main.sim
	var me := _me()
	var c: Array = SleepVote.counts(sim)
	_mp_mine = sim.sleep_ready.has(me)
	if bool(sim.sleeping) != mp_dark:
		mp_dark = bool(sim.sleeping)
		if mp_dark:
			if main.has_method("_release_hands"):
				main._release_hands()
		elif main.hud != null and String(sim.sleep_note) != "":
			main.hud.toast(String(sim.sleep_note))
	var keys: Array = sim.sleep_ready.keys()
	keys.sort()
	var sig := str(keys)
	if sig != _mp_ready:
		_mp_ready = sig
		var tl = main.hud.get("tab_list") if main.hud != null else null
		if tl != null and is_instance_valid(tl) and tl.has_method("rebuild"):
			tl.rebuild()     # the moons by who pressed
	_check_t -= delta
	if _check_t <= 0.0:
		_check_t = CHECK_S
		_mp_can = SleepVote.can_sleep(sim, me)
	var open: bool = main.playing and not main.title.visible and not main.hud_hidden and not main.map_view.visible \
		and not main.hud.menu_open() and not screen_up()   # look-lk5: the card never sits on a full screen's panel
	var key := ""
	if mp_dark:
		var p: int = clampi((sim.day_time - Defs.NIGHT_START) * 100 / maxi(1, Defs.DAY_TICKS - Defs.NIGHT_START), 0, 99) if sim.is_night() else 99
		key = "a|Sleeping %d/%d... %d%%" % [c[0], c[1], p]
	elif int(c[0]) > 0 and open:
		key = "c|Sleeping %d/%d|%s" % [c[0], c[1], "Wake (Z)" if _mp_mine else ("Sleep (Z)" if _mp_can else "")]
	elif _mp_can and open:
		key = "c|By your shelter.|Sleep (Z)"
	if key == _mp_key:
		return
	_mp_key = key
	var parts := key.split("|")
	mp_text = parts[1] if parts.size() > 1 else ""
	_offer.visible = parts[0] == "c"
	_asleep_card.visible = parts[0] == "a"
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP if mp_dark else Control.MOUSE_FILTER_IGNORE
	if _offer.visible:
		_offer_label.text = parts[1]
		_sleep_btn.text = parts[2]
		_sleep_btn.visible = parts[2] != ""
		_offer.reset_size()
		_place(_offer)
	if _asleep_card.visible:
		_asleep_label.text = parts[1]
		_asleep_card.reset_size()
		_place(_asleep_card)

## Left the session: back to the single-player cards.
func _mp_leave() -> void:
	mp_dark = false
	mp_text = ""
	_mp_key = "-"
	_mp_mine = false
	_mp_ready = ""
	_offer_label.text = "Everyone is sheltered."
	_sleep_btn.text = "Sleep (Z)"
	_sleep_btn.visible = true
	offer_visible = false
	_sync()
