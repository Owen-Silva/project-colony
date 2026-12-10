extends Node
## Lane prewarm (the "day-2 hitch"): the first Build open and the first map open each cost one very long frame
## (llvmpipe, seed 7: ~1.3 s and ~0.7 s) because the GL driver compiles their draw state on first use. That state is
## not only shaders: llvmpipe (and real drivers too) build a fragment program per shader x sampler filter x render
## target, so the world itself costs a new compile at each zoom band Build's enter tween passes through:
##   >= 1.5x  terrain drawn through chunk_renderer's offscreen buffer, nearest (the normal hero view, warm by then);
##   1..1.5x  terrain drawn straight to the screen, nearest;
##   < 1x     straight to the screen, mipmapped linear (world_root.texture_filter), the strategy view Build lands on.
## Lane prewarm2: so this node pays all of it at world load, behind a COVER: a full-screen still of the last frame the
## player saw (the title / the create screen), frozen on top of everything while the real screens draw under it at
## full alpha (the 2D renderer draws every item; nothing is culled under an opaque one). One stage per drawn frame:
##   0  (the world's first frame)  REAL Build mode at the hero zoom (build_mode.enter: the brass frame + dock AND the
##      world-space build-zone preview, whose outline draw state is its own compile; its enter glide is held)
##   1  the world at FAR_ZOOM, Build still on   (the < 1x band, mipmapped: what Build's enter lands on)
##   2+ Build left (instant, its own zoom restore), the map (world hidden, as a real open) until its region queue is
##      empty (MAP_MIN..MAP_MAX frames)
##   then the zoom and the map are put back and the cover goes: the first frame the player sees is the normal hero
##   view, already compiled. (The 1..1.5x band the glide crosses measured warm already: 104 ms on s7, no stage.)
##   No Build mode to enter (title up, no sim): stage 0 shows only build_mode.ui, as before.
## While Build is on under the cover its _input is off (keys and clicks reach nothing hidden); the cover eats clicks.
## View only: no sim state, no commands (Build's enter/leave send none; the menu registry reads build_mode.is_active),
## so replay and hashes cannot move. The camera zoom is not
## saved (world meta has none) and is put back before anything is shown. Once per process (compiled GL programs live
## as long as the process; Godot's shader cache keeps them on disk for the next launch where the driver allows).
## Skipped on the headless display (tests, servers: nothing is drawn there). main._enter_world adds it (main.prewarm()).
## If the player opens Build or the map during these frames, theirs wins: the restore only undoes what this node did.
## Lane prewarm3: while the cover is up this node takes every key press first (_input; releases pass, so main's held
## keys stay true) so no menu, camera or mode key changes what the player cannot see; a quiet "Loading world..." label
## shows on the still once it has been up LABEL_MS (a fast machine never sees it). COLONY_PREWARM=0 in the environment
## turns the whole thing off (perf A/B only; unset = shipped behaviour).
## Round 3 probe (removed): also warming the menu press path (bar SlotSelected + name bubble) left the cold s7 Build
## open at ~466 ms vs ~465 without (draw ~430 ms either way): the residual is not the bar; it is Build's own first frame.

const FAR_ZOOM := 0.5          # = command_mode.ENTER_ZOOM (every zoom < 1 shares its draw state)
const MAP_MIN := 2             # map frames at least ...
const MAP_MAX := 10            # ... and at most (while map_view.regions still has chunks to blit)
const COVER_LAYER := 100       # above every game layer (title 20, Build 5, map 3)
const ALPHA := 0.01            # main.badge_zoom: a map at or under 2x this is not "up" (a slide's first frames)
const LABEL_MS := 250          # the cover's "Loading world..." label shows once the cover has been up this long
const LABEL_TEXT := "Loading world\u2026"
const GameTheme = preload("res://ui/game_theme.gd")

static var done := false          # this process has prewarmed (tests reset it)
static var force := false         # tests: prewarm on the headless display too

var main
var stage := -1                   # -1 = not started; see the table above; DONE_STAGE = finished
const DONE_STAGE := 99
var map_frames := 0
var cover: CanvasLayer = null
var _f0 := 0                      # Engine.get_frames_drawn() when the current stage was set up
var _build_root: Control = null   # build_mode.ui's root while this node shows it (no real Build mode: fallback)
var _own_build := false           # this node entered Build mode (and has not left it yet)
var _map := false                 # this node opened map_view
var _zoom0 := -1.0                # main.zoom before this node moved it (-1 = not moved)
var _floor0 := -1.0               # main._zoom_floor_at then (the overscroll beat; _set_zoom touches it)
var _over := false
var _t0 := 0                      # Time.get_ticks_msec() when the cover went up
var label: Label = null           # the cover's "Loading world..." (made once the cover is LABEL_MS old)

## Should a world entry prewarm now? Not twice per process, never on the headless display.
static func wanted() -> bool:
	return not done and (force or DisplayServer.get_name() != "headless") and OS.get_environment("COLONY_PREWARM") != "0"

func _init(p_main) -> void:
	main = p_main
	name = "Prewarm"
	process_priority = -1000   # before main._process: a zoom set here is the one main lays the chunks out for

## Stage 0 (main calls it right after add_child): the cover, then the Build screen. Safe to call with parts missing.
func start() -> void:
	done = true
	_put_cover()
	var bm = main.get("build_mode")
	if bm != null and bm.has_method("enter") and not bm.is_active():
		bm.enter()
		if bm.is_active():
			_own_build = true
			bm.set_process_input(false)   # under the cover: no key / click reaches a Build screen nobody sees
			if "_z_t" in bm:
				bm._z_t = 1.0              # hold its enter glide: this frame is Build at the hero zoom
	if not _own_build and bm != null and bm.get("ui") is CanvasLayer and not bm.ui.visible and not bm.is_active() and bm.ui.get_child_count() > 0:
		var root = bm.ui.get_child(0)
		if root is Control:
			_build_root = root
			bm.ui.visible = true
			if bm.has_method("_layout"):
				bm._layout()            # (refreshes the dock's rows for this sim: the first open draws the same)
	stage = 0
	_f0 = Engine.get_frames_drawn()

## A still of the last drawn frame, on top of everything (no still, e.g. no renderer: the window's clear colour).
func _put_cover() -> void:
	cover = CanvasLayer.new()
	cover.name = "PrewarmCover"
	cover.layer = COVER_LAYER
	var tex: Texture2D = null
	var vp := main.get_viewport() as Viewport
	if vp != null and DisplayServer.get_name() != "headless":
		var img: Image = vp.get_texture().get_image()
		if img != null and not img.is_empty():
			tex = ImageTexture.create_from_image(img)
	var c: Control
	if tex != null:
		var tr := TextureRect.new()
		tr.texture = tex
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_SCALE
		c = tr
	else:
		var cr := ColorRect.new()
		cr.color = RenderingServer.get_default_clear_color()
		c = cr
	c.name = "Still"
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_STOP   # no click lands on a screen the player cannot see
	cover.add_child(c)
	add_child(cover)
	_t0 = Time.get_ticks_msec()

## The cover's quiet label, bottom right, in the game's own UI theme (PAPER on an INK outline; no new assets).
func _put_label() -> void:
	if cover == null or not is_instance_valid(cover) or label != null:
		return
	label = Label.new()
	label.name = "Loading"
	label.text = LABEL_TEXT
	var vp := main.get_viewport() as Viewport
	var sz: Vector2 = vp.get_visible_rect().size if vp != null else Vector2(1280, 720)
	label.theme = GameTheme.get_theme(GameTheme.scale_for(sz))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	var m: float = 12.0 * GameTheme.scale_for(sz)
	label.offset_right = -m
	label.offset_bottom = -m
	label.modulate.a = 0.85
	cover.add_child(label)

## While the cover is up every key press stops here (this node is main's last child: it sees input before main and
## its other children). Releases go on (main's held keys, a Tab list's hold). Clicks / wheel: the still eats them.
func _input(e: InputEvent) -> void:
	if cover == null or _over:
		return
	if e is InputEventKey and e.pressed or e is InputEventMouseButton and e.pressed or e is InputEventAction and e.pressed:
		get_viewport().set_input_as_handled()

func _process(_d: float) -> void:
	if stage < 0 or stage == DONE_STAGE:
		return
	if label == null and cover != null and Time.get_ticks_msec() - _t0 >= LABEL_MS:
		_put_label()
	if Engine.get_frames_drawn() <= _f0:
		return                       # the current stage has not been drawn yet
	step()
	if stage == DONE_STAGE:
		queue_free()

## Advance one stage (the last one was drawn). Tests call it by hand (no frames are drawn headless).
func step() -> void:
	_f0 = Engine.get_frames_drawn()
	match stage:
		0:
			_zoom_to(FAR_ZOOM)
			_sync_labels()
			stage = 1
		1:
			_leave_build()
			_put_zoom_back()
			_sync_labels()
			_put_build_back()
			_open_map()
			stage = 2
			map_frames = 0
		2:
			map_frames += 1
			var mv = main.get("map_view")
			var busy: bool = mv != null and mv.visible and not mv.regions.pending.is_empty()
			if map_frames >= MAP_MAX or (map_frames >= MAP_MIN and not busy) or not _map:
				finish()
		_:
			finish()

func _steering() -> bool:
	var bm = main.get("build_mode")
	if bm != null and (bm.is_active() or bm.has_method("steering") and bm.steering()) and not (_own_build and bm.is_active()):
		return true                  # the player's Build (or its glide home after they left this node's)
	var cm = main.get("command")
	return cm != null and cm != bm and cm.has_method("steering") and cm.steering()

## Leave the Build mode this node entered (instant: its zoom goes back to the one it found). If the player left it
## on one of these frames (B / Esc), there is nothing to undo.
func _leave_build() -> void:
	if not _own_build:
		return
	_own_build = false
	var bm = main.get("build_mode")
	if bm != null and is_instance_valid(bm) and bm.is_active():
		bm.leave(true)

func _zoom_to(z: float) -> void:
	if _steering() or main.get("map_view") != null and main.map_view.visible:
		return                       # the player took the camera (or opened the map): leave it
	if _zoom0 < 0.0:
		_zoom0 = float(main.zoom)
		_floor0 = float(main._zoom_floor_at)
	main._set_zoom(z)

## Lane prewarm6: the citizen labels layer (CitizenView: crests, ghosts, bubbles, tunics) takes world_root's filter
## in its own _process, which runs before this node's, so on stage 1's frame it still drew nearest and its < 1x
## (mipmapped) draw state was first compiled on the player's glide (s7 llvmpipe: ~165 ms of the cold Build open, with
## every world_root child hidden). Copy it now, as that _process would on the next frame.
func _sync_labels() -> void:
	var cv = main.get_node_or_null("CitizenLabels/CitizenView")
	if cv != null and main.world_root != null:
		cv.texture_filter = main.world_root.texture_filter

func _put_zoom_back() -> void:
	if _zoom0 < 0.0:
		return
	if not _steering():
		main._set_zoom(_zoom0)
		main._zoom_floor_at = _floor0
	else:
		# The player entered Build / command mode on one of these frames: it keeps its camera, but its way back
		# (leave() restores the zoom it found at enter) goes to the player's zoom, not this node's.
		for cm in [main.get("build_mode"), main.get("command")]:
			if cm != null and cm.has_method("is_active") and cm.is_active() and "_restore_zoom" in cm and is_equal_approx(float(cm._restore_zoom), FAR_ZOOM):
				cm._restore_zoom = _zoom0
	_zoom0 = -1.0

func _put_build_back() -> void:
	if _build_root != null and is_instance_valid(_build_root):
		var bm = main.build_mode
		if bm != null and not bm.is_active():
			bm.ui.visible = false
	_build_root = null

func _open_map() -> void:
	var mv = main.get("map_view")
	if mv == null or mv.visible or main.sim == null:
		return
	var c: Vector2 = main.map_centre()
	mv.open(main.sim, c.x, c.y)
	main.world_root.visible = false   # as main.open_map (main._process keeps it so while the map is up)
	_map = true

## Put back what this node changed (once) and drop the cover. The player's own open since then is left alone:
## an open Build mode keeps its screen and its camera; a map the player opened stays (theirs closed ours first).
func finish() -> void:
	if _over:
		return
	_over = true
	stage = DONE_STAGE
	_leave_build()
	_put_zoom_back()
	_put_build_back()
	if _map:
		var mv = main.map_view
		if mv != null and is_instance_valid(mv) and mv.visible:
			main.close_map()   # (the world shown again, no slide state)
		_map = false
	if cover != null and is_instance_valid(cover):
		cover.queue_free()
	cover = null
	label = null

func _exit_tree() -> void:
	finish()   # (freed early: a quit to the title inside the prewarm frames)
