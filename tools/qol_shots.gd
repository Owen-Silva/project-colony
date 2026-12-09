extends SceneTree
## Lane qol: screenshots of the 12-06 evening requests' UI in a running world. Usage (window size via --resolution):
##   godot --path . --resolution 1280x720 -s tools/qol_shots.gd --no-title --seed=424242 -- --out=shots --tag=720
## Prints "QOL SHOT <png> <size>" per shot and "QOL SHOTS errors: N" at the end.

const Defs = preload("res://sim/defs.gd")
const Orders = preload("res://sim/orders.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("QOL SHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var out := "shots"
var tag := "x"
var _t := 0.0
var _i := 0
var _errs := Errs.new()
var _steps: Array = []     # [setup callable, wait seconds, shot name ("" = no shot)]

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_steps = [
		[func(): pass, 4.0, ""],
		[_offhand, 0.8, "offhand"],
		[_shelter_short, 0.8, "shelter_short"],
		[_sleep_offer, 0.8, "sleep_offer"],
		[_sleeping, 1.0, "sleeping"],
		[_wake, 1.0, ""],
		[_map_mid, 0.12, "map_slide_mid"],
		[func(): pass, 0.8, "map_slide_done"],
		[_coords_dialog, 0.8, "waypoint_coords"],
		[_alert, 0.5, "alert_toast"],
		[_storm_card, 0.5, "storm_toast"],
		[_command_erase, 1.2, "command_erase"],
		[_options, 1.0, "options"],
	]

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("qol_%s_%s.png" % [name, tag])
	img.save_png(p)
	print("QOL SHOT %s %s" % [p, img.get_size()])

func _process(d: float) -> bool:
	if _i >= _steps.size():
		print("QOL SHOTS errors: %d" % _errs.count)
		return true
	if _t == 0.0:
		_steps[_i][0].call()
	_t += d
	if _steps[_i][0] == _sleep_offer:
		_keep_sheltered()                   # colonists would walk about between frames: hold them in for the shot
	if _t >= float(_steps[_i][1]):
		if String(_steps[_i][2]) != "":
			_shot(String(_steps[_i][2]))
		_i += 1
		_t = 0.0
	return false

func _offhand() -> void:
	main.set_hand("storage")
	main.set_hand("shelter")

## Shelters by the hero until the hero is by one AND there is a bed for every colonist (v0.1.5: the shot had
## one shelter, 4 places for 5 colonists, yet showed all 5 inside, a state the game can't reach: only colonists
## with a bed go inside, the rest sit at a campfire; so the card said "build shelters" next to "Everyone is sheltered").
func _shelter_by_hero() -> void:
	var s = main.sim
	var h: Vector2i = s.hero_tile()
	for r in range(2, 12):
		for dx in range(-r, r + 1):
			for dy in [-r, r]:
				if s.hero_near_shelter() and s.colony.shelter_capacity() >= s.colony.population():
					return
				var id: int = s.colony.place("shelter", posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if id != 0:
					s.colony.debug_complete(id)

## Everyone in a bed: what the colonists reach on their own a few seconds into the night (each takes a place in a
## shelter with room, Colony._refuge), done at once so the shot doesn't wait for the walk.
## v0.1.5: night with one shelter (4 places) for 5 colonists: the clock card's red shelter line, wrapped at the
## card's width (it used to stretch the card over the resource bar). No sleep offer (not everyone has a bed).
func _shelter_short() -> void:
	main.set_hand("")
	main.sim.day_time = Defs.NIGHT_START + 60
	var s = main.sim
	var h: Vector2i = s.hero_tile()
	for r in range(2, 9):
		for dx in range(-r, r + 1):
			for dy in [-r, r]:
				if s.colony.shelter_capacity() > 0:
					return
				var id: int = s.colony.place("shelter", posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if id != 0:
					s.colony.debug_complete(id)

func _keep_sheltered() -> void:
	var c = main.sim.colony
	var free := {}
	for b in c.buildings:
		if b.done and c.is_housing_kind(b.kind):
			free[b.id] = int(c.def(b.kind).get("beds", 0))
	for a in c.agents:
		if a.sh != 0 and free.has(a.sh) and int(free[a.sh]) > 0:
			free[a.sh] = int(free[a.sh]) - 1
		else:
			a.sh = 0
	for a in c.agents:
		if a.sh == 0:
			for id in free:
				if int(free[id]) > 0:
					a.sh = id
					free[id] = int(free[id]) - 1
					break
		a.inside = a.sh != 0

func _sleep_offer() -> void:
	main.set_hand("")
	main.sim.day_time = Defs.NIGHT_START + 60
	_shelter_by_hero()
	_keep_sheltered()
	main.sleep._check_t = 0.0

func _sleeping() -> void:
	main.sim.paused = true                  # hold the night still for the shot (the dim + card are the point)
	main.sleep.sleeping = true
	main.sleep._sync()

func _wake() -> void:
	main.sleep.sleeping = false
	main.sleep._sync()
	main.sim.paused = false
	main.sim.day_time = Defs.NIGHT_START / 2

func _map_mid() -> void:
	main._set_zoom(main.ZOOM_MIN)
	main.zoom_out_to_map()

## Surveying researched: the clock card's coordinates line + the waypoint dialog's X / Y boxes (lane qol-wp).
func _coords_dialog() -> void:
	main.close_map()
	main.sim.colony.tech.unlock("surveying")
	main.open_waypoint_here()

## A "done" alert (lane qol-alerts): research finishing shows the toast (and plays the chime).
func _alert() -> void:
	if main.wp_dialog != null:
		main.wp_dialog.close()
	var al = main.get_node_or_null("Alerts")
	if al != null:
		al._raise([["research", "Research complete: Surveying."], ["building", "Shelter finished"]])

## v0.1.5 worst case for the clock card: coordinates (2 lines) + a storm line + a two-alert toast. The toast
## must stay clear of the card and the card of the resource bar.
func _storm_card() -> void:
	main.sim.storm_t = 40 * Defs.TICK_RATE
	_alert()

## Command mode with the erase tool armed (lane qol-zones), a chop area to erase on screen.
func _command_erase() -> void:
	main.sim.storm_t = 0
	var h: Vector2i = main.sim.hero_tile()
	main.sim.enqueue(Orders.cmd_area(main.sim.tick, "clear", posmod(h.x - 40, Defs.WORLD_W), h.y - 12, posmod(h.x - 18, Defs.WORLD_W), h.y + 4))
	main.press_menu(main.menus.slot_of("command"))
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_C
	ev.keycode = KEY_C
	ev.pressed = true
	main.command.handle_key(ev)

## The pause menu's Options (lane qol-alerts rows: Sounds, Alerts, Death waypoint).
func _options() -> void:
	if main.command != null and main.command.is_active():
		main.command.leave(true)
	main.open_menu()
	main.hud.open_options()
