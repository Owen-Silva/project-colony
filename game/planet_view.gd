extends Node
## SPACE: which planet is on my screen, and where my eye is while my hero is not on it. game/space_ui.gd owns this one
## (space_ui.view); main.gd calls step() first in its frame and asks hero_away().
##   main.show_body(id)  points every view at planet `id`
##   the planet button under the minimap (only once I have two planets) goes to my next one
## My hero is here: nothing changes, the camera follows him. He is elsewhere (another planet, a ship): the camera is
## free (WASD or the arrow keys, Shift = faster), starts at my town, and hero-only things say where he is.
## View only: nothing here writes to a sim.

const GT = preload("res://ui/game_theme.gd")
const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const MeView = preload("res://game/me_view.gd")
const Commands = preload("res://sim/commands.gd")
const Art = preload("res://ui/space_map_art.gd")
const ShipView = preload("res://game/ship_view.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const SpaceArt = preload("res://game/art/space_art.gd")
const WORLD_PX := float(Defs.WORLD_W * Defs.TILE_PX)
const SUB_PER_PX := Defs.SUB / Defs.TILE_PX
const NOWHERE := -999
const PAN_SPEED := 1.1                # game/command_mode.gd's: viewport heights per second
const PAN_FAST := 2.5
const PAN_SMOOTH := 16.0
const STAY_EVERY := 60.0              # seconds between two words to the planet I look at from afar
const RIDE_K := 5.0                   # how fast the camera catches up with a ship, per second
const RIDE_UP_S := ShipView.LOOK_AWAY_S + 0.5   # a moment longer than it takes until the flight screen opens
const CUT_MS := 600
const TURN_WAIT_MS := 8000            # so long a turn waits for the ground's picture; then the loading cover shows
const RIDE_DOWN_S := 1.8              # the camera stays with a ship that has landed so long
const BUTTON_H := 14                  # art px, right under the minimap
const ICON_R := 4
const LATE_MAX := 6                   # lines from other planets that wait for their turn on the screen: the oldest go first
const LATE_MS := 2500                 # so long a line has the screen to itself (hud.toast), and the next one waits
const READ_MS := 1200                 # covered sooner than this by another line, it is shown again

var main
var afar := false                     # my hero is not on the planet I look at
var _bars_off := false                # and his Health and Pack bars were put away for it
var eye_x := 0.0                      # the camera while afar, world px (x wrapped)
var eye_y := 0.0
var button: Button

var _seen := 0                        # the planet on my screen, also in the moment it sleeps
var _called := -1                     # the sleeping planet I asked for
var _call_t := 0.0                    # seconds until I ask again
var _where := NOWHERE                 # Universe.where(me) at the last step
var _eyes := {}                       # body id -> Vector2: where I last looked there
var _vx := 0.0
var _vy := 0.0
var _moves := false                   # I steer the camera with the keys right now
var _aboard := 0                      # the ship my hero is on, or was on until he landed just now
var _sent := 0                        # the ship I sent off with my own Launch button
var _ride := 0                        # the ship the camera goes along with, 0 = none
var _off := {}                        # ship id -> true: I moved, the camera is mine for the rest of this flight
var _shift := Vector2.ZERO            # how far the camera is from where it would be without a ship, world px
var _err := Vector2.ZERO              # and how much of it still has to be caught up
var _cut_ms := -CUT_MS                # when another place came on the screen: the camera is there at once, no glide
var _turn := -1                       # the planet my eyes go to at the end of a flight, -1 = no turn now
var _turn_at := Vector2i(-1, -1)      # the place there, (-1, -1) = my town
var _turn_step := 0
var _turn_ms := 0
var _shown := -1                      # what the button says: body, next body, ui scale
var _next := -1
var _scale := 0
var _late: Array = []                 # my news from planets I am not looking at, oldest first, not shown yet
var _late_ms := 0                     # since when the first of them waits
var _said := ""                       # the last of them that was shown, and when
var _said_ms := 0

func setup(p_main) -> void:
	name = "PlanetView"
	main = p_main
	button = Button.new()
	button.name = "PlanetButton"
	button.theme_type_variation = "GameButton"
	button.focus_mode = Control.FOCUS_NONE
	button.clip_text = true
	button.visible = false
	button.pressed.connect(press_next)
	main.hud_colony.root.add_child(button)

## Another game, or back at the title.
func reset() -> void:
	afar = false
	MeView.eye = Vector2i(-1, -1)
	_where = NOWHERE
	_seen = 0
	_called = -1
	_eyes.clear()
	_late.clear()
	_said = ""
	_vx = 0.0
	_vy = 0.0
	_aboard = 0
	_sent = 0
	_turn = -1
	_off.clear()
	_let_go()
	button.visible = false

# ---------------------------------------------------------------- where I look

## The planet on my screen. One that fell asleep just now is still the one (its last picture stands until it is back).
func body() -> int:
	var id: int = main.uni.id_of(main.sim)
	return id if id >= 0 else _seen

## Once a frame, before anything reads the hero or the camera.
func step(delta: float) -> void:
	if main.sim == null or not main.playing:
		return
	if _turn >= 0:
		_turn_on()
	var at: int = main.uni.where(main.me)
	_moves = false
	if at < 0:
		_aboard = -at
	if at == 0 and _where == 0 and not afar and not _bars_off and not main.uni.has_away() and _called < 0:
		return                            # one planet, my hero on it
	_wake(delta)
	if at != _where:
		var flew := _where < 0 and _where != NOWHERE
		_where = at
		if at >= 0 and at != body():
			if flew:
				turn(at)                  # he stepped out on another planet: my eyes go with him
			else:
				_go(at)
	var away := at != body()
	if away and not afar:
		_look(main.render_px)             # he just went aboard: the camera stays where it is
	if away != afar:
		afar = away
		_vx = 0.0
		_vy = 0.0
		main._hud_timer = 0.0
	if away != _bars_off:                 # not with `afar`: turned() has set that already when the picture changed
		_bars_off = away
		main.build_mode.sync_hero_bars()
	if afar:
		_pan(delta)
		MeView.eye = tile()
	else:
		MeView.eye = Vector2i(-1, -1)

# ---------------------------------------------------------------- the turn at the end of a flight

## My eyes go to planet `id` (tile `t`, or my town there): not at once, but as soon as the picture of its ground is
## painted, and one piece of the work per frame while the screen is dark. Until then the flight stays on the screen.
func turn(id: int, t := Vector2i(-1, -1)) -> void:
	if _turn == id:
		return
	_turn = id
	_turn_at = t
	_turn_step = 0
	_turn_ms = Time.get_ticks_msec()

func turning() -> bool:
	return _turn >= 0

func _turn_on() -> void:
	var s = main.uni.bodies.get(_turn)
	var flight = main.space_ui.flight
	if s == null or (s == main.sim and _turn_step < 3):   # it fell asleep again, or I see it already
		var gone := _turn
		var t := _turn_at
		_end_turn()
		if s == null:
			flight.arrive()
			_go(gone)
		elif t.x >= 0:
			look_at(t)
		return
	var threads: bool = main.chunks.async_bake
	match _turn_step:
		0:
			if threads and Time.get_ticks_msec() - _turn_ms < TURN_WAIT_MS:
				if main.chunks.bake_pending() and not flight.is_open():
					return                    # I still look at a planet that is being painted itself
				if not Bake.recipes_ready() or not Bake.ready(Bake.begin_for(s.world)):
					return
			main.space_ui.close()
			flight.hold()                     # the sky goes dark, and the ground comes up out of it
		1:
			var p = Bake.begin_for(s.world, threads)
			if Bake.ready(p):
				Bake.finish(p)
		2:
			if _turn_at.x >= 0:
				_eyes[_turn] = (Vector2(_turn_at) + Vector2(0.5, 0.5)) * Defs.TILE_PX
			main.show_body(_turn)
		_:
			_end_turn()
			return
	_turn_step += 1

func _end_turn() -> void:
	_turn = -1
	if main.space_ui.flight.held:
		main.space_ui.flight.arrive()

func _look(p: Vector2) -> void:
	eye_x = fposmod(p.x, WORLD_PX)
	eye_y = clampf(p.y, 0.0, float(Defs.WORLD_H * Defs.TILE_PX))

func tile() -> Vector2i:
	return Vector2i(posmod(floori(eye_x / Defs.TILE_PX), Defs.WORLD_W), clampi(floori(eye_y / Defs.TILE_PX), 0, Defs.WORLD_H - 1))

## The eye in sub units, as the sims count.
func sub_x() -> int:
	return floori(eye_x * SUB_PER_PX) % Defs.WORLD_W_SUB

func sub_y() -> int:
	return floori(eye_y * SUB_PER_PX)

func _pan(delta: float) -> void:
	var w := Vector2.ZERO
	if main._free_cam() == null and not main._modal() and not main.map_view.visible and not main.title.visible:
		w.x = int(main._key(KEY_D) or main._key(KEY_RIGHT)) - int(main._key(KEY_A) or main._key(KEY_LEFT))
		w.y = int(main._key(KEY_S) or main._key(KEY_DOWN)) - int(main._key(KEY_W) or main._key(KEY_UP))
	var vs: Vector2 = main.get_viewport().get_visible_rect().size
	_moves = w != Vector2.ZERO
	if w != Vector2.ZERO:
		w = w.normalized() * PAN_SPEED * vs.y * (PAN_FAST if main._key(KEY_SHIFT) else 1.0)
	var k := 1.0 - exp(-delta * PAN_SMOOTH)
	_vx = lerpf(_vx, w.x, k)
	_vy = lerpf(_vy, w.y, k)
	if w == Vector2.ZERO and absf(_vx) + absf(_vy) < 1.0:
		_vx = 0.0
		_vy = 0.0
		return
	var z := float(main.zoom)
	var x := eye_x + _vx * delta / z
	var y := eye_y + _vy * delta / z
	if main.world_fog != null:
		var c: PackedFloat64Array = main.world_fog.clamp_center(x, y, eye_x, eye_y, vs, z)
		x = c[0]
		y = c[1]
	eye_x = fposmod(x, WORLD_PX)
	eye_y = clampf(y, 0.0, float(Defs.WORLD_H * Defs.TILE_PX))

## Command mode or Build mode steers the camera: leaving it, I stay where it was.
func follow(cp: Vector2) -> void:
	_look(cp)

# ---------------------------------------------------------------- along with a ship

## I pressed Launch: my eyes go up with this ship, also when my hero stays here.
func sent(ship: int) -> void:
	_sent = ship

## Called by main every frame with the middle of the picture (world px): how far it moves so that a ship of mine that
## starts or lands stands in the free part of the window, between the top bar and the bottom bar. When I move, the camera is
## mine again. View only.
func ride(base: Vector2, delta: float) -> Vector2:
	if _aboard == 0 and _sent == 0 and _shift == Vector2.ZERO:
		return Vector2.ZERO               # no ship of mine goes anywhere
	var id := _aboard if _aboard != 0 else _sent
	var s: Dictionary = main.space_ui.ships.ride_spot(id)
	var sky: bool = main.space_ui.flight.covers()
	var on: bool = not sky and not s.is_empty() and s.t < (RIDE_UP_S if s.up else RIDE_DOWN_S) and (s.up or id == _aboard)
	if id == _aboard and _where >= 0 and main.space_ui.ships.looked() and not turning() and not (on and not s.up):
		_aboard = 0                       # he is down and has seen it
	if id == _sent and (id == _aboard or (not s.is_empty() and s.t >= RIDE_UP_S)):
		_sent = 0
	if s.is_empty() or (s.up and s.t < 0.5):
		_off.erase(id)
	if (_ride != 0 or on) and (_moves or main._sent_move != Vector2i.ZERO):
		_off[id] = true
		if _ride != 0 and afar:
			_look(base + _shift)          # I go on from what I see
			_let_go()
			return _look_shift(base)
	var cut := Time.get_ticks_msec() - _cut_ms < CUT_MS
	if on and not _off.has(id):
		var want := _ride_shift(s, base)
		if _ride != id:
			_err = Vector2.ZERO if cut else _shift - want
			_ride = id
			var vs: Vector2 = main.get_viewport().get_visible_rect().size / float(main.zoom)
			if absf(_err.x) > vs.x or absf(_err.y) > vs.y:
				_err = Vector2.ZERO
		_err *= exp(-delta * RIDE_K)
		_shift = want + _err
	elif _shift != Vector2.ZERO:
		_ride = 0
		_shift *= exp(-delta * RIDE_K)
		if cut or sky or _shift.length() * float(main.zoom) < 0.5:
			_let_go()
	return _shift

## A ship of mine starts or lands before my eyes: nothing else is drawn over it (pins, the red storage box).
func riding() -> bool:
	return _ride != 0

## My hero was still aboard when I last looked (the sim can be a frame ahead: he is down, and my eyes are not there yet).
func flies() -> bool:
	return _where < 0 and _where != NOWHERE

func _let_go() -> void:
	_ride = 0
	_shift = Vector2.ZERO
	_err = Vector2.ZERO

func _look_shift(base: Vector2) -> Vector2:
	return Vector2(wrapf(eye_x - base.x, -WORLD_PX * 0.5, WORLD_PX * 0.5), eye_y - base.y)

## The middle of the picture that puts the ship in the middle of the free part. Going up the camera climbs with it; for a
## landing it stands still over the place, and the ship comes in from above.
func _ride_shift(s: Dictionary, base: Vector2) -> Vector2:
	var z := float(main.zoom)
	var vs: Vector2 = main.get_viewport().get_visible_rect().size
	var bar: Rect2 = main.hud_colony.top_rect()
	var foot: Rect2 = main.hud_colony.bottom_rect()
	var top := bar.end.y if bar.size.y > 0.0 else 0.0
	var low := foot.position.y if foot.size.y > 0.0 else vs.y
	var y := maxf((top + low) * 0.5, top + (SpaceArt.ROCKET_H * 0.5 + 4.0) * z)   # a window too low for it all: its nose shows
	var at: Vector2 = s.at - Vector2(0, s.rise if s.up else 0.0)
	var cam := at.y - (y - vs.y * 0.5) / z
	cam = maxf(cam, minf(base.y, vs.y * 0.5 / z))
	return Vector2(wrapf(at.x - base.x, -WORLD_PX * 0.5, WORLD_PX * 0.5), cam - base.y)

## main.show_body is about to show planet `id` instead of `from`: keep where I looked, and look at my town there.
func turned(from: int, id: int) -> void:
	if _turn >= 0 and _turn != id:
		_end_turn()                       # he went somewhere else by himself
	_seen = id
	_called = -1
	_cut_ms = Time.get_ticks_msec()
	_let_go()
	if from >= 0:
		_eyes[from] = main.render_px
	afar = _where != id
	_vx = 0.0
	_vy = 0.0
	_look(_eyes[id] if _eyes.has(id) else _town(main.uni.bodies[id]))
	MeView.eye = tile() if afar else Vector2i(-1, -1)

func _town(s) -> Vector2:
	var c = MeView.colony(s, main.me)
	var t: Vector2 = Vector2(MeView.hero_tile(s, main.me))
	if c != null and not c.buildings.is_empty():
		t = Vector2(c.center(c.buildings[0]))
	elif c != null and c.home.x >= 0:
		t = Vector2(c.home)
	return (t + Vector2(0.5, 0.5)) * Defs.TILE_PX

# ---------------------------------------------------------------- words

## Where my hero is, for everything only he can do.
func hero_line() -> String:
	return "Your hero is on %s." % main.uni.body_name(_where) if _where >= 0 else "Your hero is on a ship."

## My news from the planets I am not looking at, with the planet's name in front. The answer to an order without a planet
## (land, a ship's name) is said where my hero is, so it comes this way when I look elsewhere: only this machine knows
## which planet I look at. The screen has room for one line: they take turns, after what the planet I look at has to say.
func other_news() -> void:
	var now := Time.get_ticks_msec()
	if _late.is_empty():
		_late_ms = now
	for id: int in main.uni.ids:
		var s = main.uni.bodies[id]
		if s == main.sim or s.events.is_empty():
			continue
		var from := "%s: " % main.uni.body_name(id)
		if main.helper != null:
			main.helper.events.feed(main.sim, main.me, s, from)
		for i in s.events.size():
			var line := from + Contract.hide_unmet(s, String(s.events[i]))
			if MeView.event_is_mine(s, i, main.me) and not _late.has(line):
				_late.append(line)
		s.events.clear()
		s.event_to.clear()
		s.answers.clear()
	var up: String = main.hud.toast_text()
	if _said != "" and up != _said:
		if now - _said_ms < READ_MS and up != "":
			_late.push_front(_said)
			_late_ms = now
		_said = ""
	if _late.size() > LATE_MAX:
		_late = _late.slice(-LATE_MAX)
	if _late.is_empty() or not main.sim.events.is_empty() or (up != "" and now - _late_ms < LATE_MS):
		return
	_said = _late.pop_front()
	_said_ms = now
	_late_ms = now
	main.hud.toast(_said)

## A line still waits: main asks other_news also when no planet besides home is awake any more.
func has_late() -> bool:
	return not _late.is_empty()

# ---------------------------------------------------------------- the planet button

## Under the minimap, as wide as it; at its place while it is off. -1 = no button now, else the bottom of it (screen px).
func place_button(show: bool) -> float:
	var mine: Array = main.uni.planets_of(main.me) if show and main.uni.has_others() else []
	var mm = main.minimap
	button.visible = mine.size() > 1 and mm is Control and (mm.visible or not main.hud_colony.panel.visible)
	if not button.visible:
		return -1.0
	var r: Rect2 = mm.get_global_rect()
	var h := roundf(GT.px(BUTTON_H))
	var top: float = r.end.y + GT.px(1) if mm.visible else r.position.y
	button.position = Vector2(r.position.x, top)
	button.size = Vector2(r.size.x, h)
	var b := body()
	var next := _after(mine, b)
	if b != _shown or next != _next or _scale != GT.ui_scale:
		_shown = b
		_next = next
		_scale = GT.ui_scale
		button.text = main.uni.body_name(b)
		button.icon = _icon(b)
		button.tooltip_text = "You see %s. Press to see %s." % [main.uni.body_name(b), main.uni.body_name(next)]
	return top + h

func _icon(b: int) -> Texture2D:
	var im: Image = Art.planet(main.uni.gal().body(b), ICON_R).get_image()
	var k := maxi(1, roundi(GT.ui_scale))
	im = im.duplicate()
	im.resize(im.get_width() * k, im.get_height() * k, Image.INTERPOLATE_NEAREST)
	return ImageTexture.create_from_image(im)

static func _after(mine: Array, b: int) -> int:
	return int(mine[(mine.find(b) + 1) % mine.size()])

## Show planet `id` with tile `t` in the middle (it is awake: something of mine stands there).
func show_at(id: int, t: Vector2i) -> void:
	if not main.uni.bodies.has(id):
		visit(id)
		return
	_eyes[id] = (Vector2(t) + Vector2(0.5, 0.5)) * Defs.TILE_PX
	visit(id)

## The same without a word: a ship is about to land there.
func watch(id: int, t: Vector2i) -> void:
	if id == body():
		_cut_ms = Time.get_ticks_msec()
		look_at(t)
	else:
		turn(id, t)

func look_at(t: Vector2i) -> void:
	_look((Vector2(t) + Vector2(0.5, 0.5)) * Defs.TILE_PX)

func press_next() -> void:
	var mine: Array = main.uni.planets_of(main.me)
	if mine.size() > 1:
		visit(_after(mine, body()))

## Show planet `id`. One that sleeps is woken first, which takes about a second.
func visit(id: int) -> void:
	if id == body() or not (main.uni.bodies.has(id) or main.uni.asleep(id)):
		return
	if main.uni.bodies.has(id):
		_go(id)
		main.hud.toast("You see %s now. %s" % [main.uni.body_name(id), hero_line() if afar else "Your hero is here."])
		return
	_called = id
	_call_t = 0.0
	main.hud.toast("%s wakes up. One moment." % main.uni.body_name(id))

func _go(id: int) -> void:
	if main.uni.bodies.has(id):
		main.show_body(id)
	else:
		_called = id
		_call_t = 0.0

## A planet nobody needs sleeps (sim/space/rest.gd) and an order wakes it for a few minutes. The one I look at, or want to
## look at, gets a word from me that changes nothing in the town, so that it stays.
func _wake(delta: float) -> void:
	var b := body()
	if _called >= 0 and main.uni.bodies.has(_called):
		var id := _called
		main.show_body(id)
		main.hud.toast("You see %s now. %s" % [main.uni.body_name(id), hero_line() if _where != id else "Your hero is here."])
		return
	var want := _called
	if want < 0 and b > 0 and main.uni.id_of(main.sim) < 0:
		if main.uni.bodies.has(b):
			main.show_body(b)             # back already, and nothing else was on
			return
		want = b
	if want < 0 and b > 0 and _where != b:
		_call_t -= delta
		if _call_t <= 0.0:
			_call_t = STAY_EVERY
			_word(b)
		return
	if want < 0:
		return
	if not main.uni.asleep(want):
		_called = -1                      # it is gone
		if b == want:
			main.show_body(0)
		return
	_call_t -= delta
	if _call_t <= 0.0:
		_call_t = 4.0
		_word(want)

func _word(id: int) -> void:
	var cmd := Commands.goal_op(main.uni.tick, "look")
	if main.me != 0 and main.uni.home.net_out == null:
		cmd["by"] = main.me
	main.uni.send(id, cmd)

