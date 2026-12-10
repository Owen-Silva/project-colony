extends Node
## Lane prewarm (the "day-2 hitch"): the first Build open and the first map open each cost one very long frame
## (llvmpipe: ~1160 ms and ~650 ms of GL draw time) because their shaders and materials are compiled on first use.
## This node pays that cost at world load instead: for PREWARM_FRAMES drawn frames right after the world comes up it
## shows the real Build mode screen (build_mode.ui: the brass frame + the Build dock) and the real map (map_view: the
## terrain shader, the fog material, the map's panels) at ALPHA, then puts both back and frees itself.
## ALPHA, not 0 and not visible = false: the canvas renderer skips fully transparent items, so nothing would compile.
## At 1% over the world (and behind the Landing laws card on a new citizens world) nothing shows.
## View only: no sim state, no commands, so replay and hashes cannot move. Once per process (compiled GL programs live
## as long as the process; Godot's shader cache keeps them on disk for the next launch where the driver allows).
## Skipped on the headless display (tests, servers: nothing is drawn there). main._enter_world adds it (main.prewarm()).
## If the player opens Build or the map during these frames, theirs wins: the restore only undoes what this node did.

const PREWARM_FRAMES := 2
const ALPHA := 0.01

static var done := false          # this process has prewarmed (tests reset it)
static var force := false         # tests: prewarm on the headless display too

var main
var _until := -1                  # Engine.get_frames_drawn() at which to restore (-1 = not started)
var _build_root: Control = null   # build_mode.ui's root while this node holds it at ALPHA
var _map := false                 # this node opened map_view at ALPHA
var _over := false

## Should a world entry prewarm now? Not twice per process, never on the headless display.
static func wanted() -> bool:
	return not done and (force or DisplayServer.get_name() != "headless")

func _init(p_main) -> void:
	main = p_main
	name = "Prewarm"

## Show both screens at ALPHA (main calls it right after add_child). Safe to call with parts missing.
func start() -> void:
	done = true
	_until = Engine.get_frames_drawn() + PREWARM_FRAMES
	var bm = main.get("build_mode")
	if bm != null and bm.get("ui") is CanvasLayer and not bm.ui.visible and not bm.is_active() and bm.ui.get_child_count() > 0:
		var root = bm.ui.get_child(0)
		if root is Control:
			_build_root = root
			_build_root.modulate.a = ALPHA
			bm.ui.visible = true
			if bm.has_method("_layout"):
				bm._layout()            # (refreshes the dock's rows for this sim: the first open draws the same)
	var mv = main.get("map_view")
	if mv != null and not mv.visible and main.sim != null:
		var c: Vector2 = main.map_centre()
		mv.modulate.a = ALPHA
		mv.open(main.sim, c.x, c.y)
		if "_world_under_map" in main:
			main._world_under_map = true   # the world keeps drawing under it (as under a sliding map)
		_map = true

func _process(_d: float) -> void:
	if _until >= 0 and Engine.get_frames_drawn() >= _until:
		finish()
		queue_free()

## Put back what start() changed (once). The player's own open since then is left alone: an open Build mode keeps
## its screen (only the 1% goes); a map the player opened is at full alpha (open_map ends any fade).
func finish() -> void:
	if _over:
		return
	_over = true
	if _build_root != null and is_instance_valid(_build_root):
		_build_root.modulate.a = 1.0
		var bm = main.build_mode
		if bm != null and not bm.is_active():
			bm.ui.visible = false
	_build_root = null
	if _map:
		var mv = main.map_view
		if mv != null and is_instance_valid(mv) and mv.visible and is_equal_approx(mv.modulate.a, ALPHA):
			main.close_map()   # (back to full alpha, the world shown, _world_under_map off)
		_map = false

func _exit_tree() -> void:
	finish()   # (freed early: a quit to the title inside the prewarm frames)
