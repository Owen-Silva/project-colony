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
##   0  REAL Build mode at the hero zoom (build_mode.enter: the brass frame + dock AND the
##      world-space build-zone preview, whose outline draw state is its own compile; its enter glide is held)
##   1  the world at MID_ZOOM, Build still on   (the 1..1.5x band the glide crosses, and the first zoom out)
##   2  the world at FAR_ZOOM, Build still on   (the < 1x band, mipmapped: what Build's enter lands on)
##   3+ Build left (instant, its own zoom restore), the map (world hidden, as a real open) until its region queue is
##      empty (MAP_MIN..MAP_MAX frames)
##   then the zoom and the map are put back and the cover goes: the first frame the player sees is the normal hero
##   view, already compiled.
##   No Build mode to enter (title up, no sim): stage 0 shows only build_mode.ui, as before.
##   A planet whose land is still being painted (chunk_renderer's landing bake): the stages above run meanwhile with
##   the land left out (no stage 1: nothing else draws differently there), then
##   WAIT        until the land is in,
##   LAND_HERO, LAND_MID, LAND_FAR  the land in its three ways, one frame each. See below.
## Lane small-4 (WAIT, LAND_*): the stages used to run while the bake was out and the view still drew the stand-in
## plains. They warmed the wrong land: the planet's own material was drawn below 1.5x for the first time on the player's
## press (llvmpipe, empty caches: 1.35 s for Build or Command, 1.24 s for the first zoom out). So the land has stages of
## its own once it is in and complete (the landing cover's own end, and its own time cap). The stand-in land is never
## drawn (compiling it costs seconds and nobody sees it), and all the rest is warmed while the bake is out: doing it
## afterwards too makes the loading longer. At the end the landing cover takes over once more for its fade.
## Lane save-safe: the landing cover's time cap can end while the land is still being painted. Then this node's cover goes too
## (the player gets the world he waited for) and it does not come back: a cover during play would swallow a key he presses
## then (W held: the hero stands until it is pressed again). So done is kept twice: a land that got no warm-up has it when
## the next world opens, without Build's part.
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
## Lane prewarm7 (the SWATCH): what the FAR_ZOOM stage cannot warm by itself is a draw state that is not on screen at load: the
## llvmpipe probe (tools/perf/spike_soak.gd's draw-class inventory) found the cold Build open's new classes, all at the
## < 1x filter: the tunic shader on the art atlas (citizens with a crest), objects.gdshader on the atlas (object rows
## still queued at load; decor is off at that zoom), the crew sash (an NPOT mipmapped strip, no material), and the
## citizen labels layer's own draws (tags: rects, leader lines, the pixel fonts; bubbles: polygons, atlas icons; a
## banner at the parent filter). So the FAR_ZOOM stage also draws one tiny, near-transparent SWATCH of each of those classes at
## the screen centre (under the cover, the world and the labels layer each), and it is freed before the map's frame.
## Nothing of it is ever seen (the cover is on top, and it is gone before the cover goes). COLONY_PREWARM_SWATCH=0
## turns it off (perf A/B only); a string of part letters keeps only those parts (probe attribution; SWATCH_PARTS
## lists them; unset = all). COLONY_PREWARM_LOG=1 prints what the swatch put and its build ms (the probe sets it).
## Lane space-left (part f): the see-through fade of tall art (tall_fade.gdshader) is on no screen at load; its first use
## was the first landing (llvmpipe: ~100 ms in that picture) or, at home, the first walk behind a tall building. Those
## are drawn at >= 1x, so this one piece takes the nearest filter although the FAR_ZOOM stage's world is mipmapped.
## Part g: dusk can be the first time the night pass reads an L8 mask instead of the default white texture.

const FAR_ZOOM := 0.5          # = command_mode.ENTER_ZOOM (every zoom < 1 shares its draw state)
const MID_ZOOM := 1.0          # (every zoom from 1 to chunk_renderer.OFFSCREEN_ZOOM shares its draw state)
const MAP_MIN := 2             # map frames at least ...
const MAP_MAX := 10            # ... and at most (while map_view.regions still has chunks to blit)
const COVER_LAYER := 100       # above every game layer (title 20, Build 5, map 3)
const ALPHA := 0.01            # main.badge_zoom: a map at or under 2x this is not "up" (a slide's first frames)
const LABEL_MS := 250          # the cover's "Loading world..." label shows once the cover has been up this long
const LandingCover = preload("res://game/landing_cover.gd")
const LABEL_TEXT := LandingCover.LABEL_TEXT    # one loading screen: same words, same place
const GameTheme = preload("res://ui/game_theme.gd")
const CitArt = preload("res://game/art/citizens_art.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const SWATCH_PX := 6.0         # world px per swatch piece (3 screen px at FAR_ZOOM)
const SWATCH_ALPHA := 0.05     # near-transparent as well as under the cover (0 would be culled: no draw, no compile)
const TALL_FADE = preload("res://game/art/tall_fade.gdshader")
const SWATCH_PARTS := "toswflbg"      # world: t tunic, o objects, s sash, w draws, f tall fade; labels: l draws, b banner; g night grade

static var done := false          # this process has prewarmed Build and the map (tests reset it)
static var ground_done := false   # ... and a planet's land
static var force := false         # tests: prewarm on the headless display too

var main
var stage := -1                   # -1 = not started; see the table above; DONE_STAGE = finished
const DONE_STAGE := 99
const WAIT := 10                  # all but the land is warm, the planet's land is not in yet
const LAND_HERO := 11             # the planet's land: through the offscreen buffer,
const LAND_MID := 12              # ... straight to the screen,
const LAND_FAR := 13              # ... and mipmapped
var map_frames := 0
var cover: CanvasLayer = null
var _f0 := 0                      # Engine.get_frames_drawn() when the current stage was set up
var _s0 := 0                      # ... and Time.get_ticks_msec() then
var _build_root: Control = null   # build_mode.ui's root while this node shows it (no real Build mode: fallback)
var _own_build := false           # this node entered Build mode (and has not left it yet)
var _map := false                 # this node opened map_view
var _zoom0 := -1.0                # main.zoom before this node moved it (-1 = not moved)
var _floor0 := -1.0               # main._zoom_floor_at then (the overscroll beat; _set_zoom touches it)
var _over := false
var _t0 := 0                      # Time.get_ticks_msec() when the cover went up
var label: Label = null           # the cover's "Loading world..." (made once the cover is LABEL_MS old)
var bar: ProgressBar = null       # ... with the landing bake's progress, as on the landing cover
var _waited := false              # there was a landing to wait for
var _land_ok := false             # the land was drawn in its three ways
var _land_off := false            # the renderer skips the ground (its node stays as it is)
var _world_off := false           # ... and everything else in the world
var _swatch: Array = []           # the FAR_ZOOM stage's swatch roots (the world one, the labels one); freed after that frame
static var _sash_tex: ImageTexture = null   # the swatch's NPOT mipmapped strip stand-in (made once)

## One swatch piece that draws as the labels layer does (citizen_view._draw: tag boxes, leader lines, the two pixel
## fonts; bubbles: polygons, an atlas icon). Same draw calls, so the same draw states; the size does not matter.
class SwatchDraw extends Node2D:
	var icon: Texture2D = null
	func _draw() -> void:
		var s := 1.0
		draw_rect(Rect2(0, 0, 4 * s, 3 * s), Color(0.1, 0.1, 0.1))
		draw_line(Vector2(0, 0), Vector2(4 * s, 3 * s), Color(0.1, 0.1, 0.1, 0.75), s)
		draw_line(Vector2(0, 3 * s), Vector2(4 * s, 0), Color(0.1, 0.1, 0.1, 0.75), -1.0)
		draw_colored_polygon(PackedVector2Array([Vector2(0, 0), Vector2(4 * s, 0), Vector2(2 * s, 3 * s)]), Color(0.9, 0.8, 0.6))
		draw_string(PixelFont.get_font(), Vector2(0, 4 * s), "A1", HORIZONTAL_ALIGNMENT_LEFT, -1, PixelFont.SIZE, Color(0.9, 0.8, 0.6))
		draw_string(PixelFont.get_font_outlined(), Vector2(0, 4 * s), "A1", HORIZONTAL_ALIGNMENT_LEFT, -1, PixelFont.SIZE, Color(0.9, 0.8, 0.6))
		if icon != null:
			draw_texture_rect(icon, Rect2(0, 0, 4 * s, 4 * s), false)

## Should a world entry prewarm now? Not twice per process, never on the headless display.
static func wanted() -> bool:
	return not (done and ground_done) and (force or DisplayServer.get_name() != "headless") and OS.get_environment("COLONY_PREWARM") != "0"

func _init(p_main) -> void:
	main = p_main
	name = "Prewarm"
	process_priority = -1000   # before main._process: a zoom set here is the one main lays the chunks out for

## Main calls it right after add_child: the cover, then stage 0 (without the land while a planet's is not in yet).
func start() -> void:
	var build := not done
	done = true
	ground_done = true
	_put_cover()
	if _landing():
		_waited = true
		_draw(false, build)
	if build:
		_begin()
	else:                            # (only the land is left from an earlier world)
		stage = WAIT if _waited else LAND_HERO
		_mark()

func _mark() -> void:
	_f0 = Engine.get_frames_drawn()
	_s0 = Time.get_ticks_msec()

## A landing's loading cover is up and stays (the bake is out, or the screen's trees are not in yet).
func _landing() -> bool:
	var r = main.get("chunks")
	if r == null or not is_instance_valid(r) or r.get("cover") == null:
		return false
	var c = r.cover
	return is_instance_valid(c) and not c.is_queued_for_deletion() and not c.fading

## A planet's land is still being painted: the view draws the stand-in.
func _baking() -> bool:
	var r = main.get("chunks")
	return r != null and is_instance_valid(r) and r.has_method("bake_pending") and r.bake_pending()

## The landing cover's time is up and the land is not in: the world is shown as it is, and he plays. (The land's stages
## run when the next world opens; Build and the map again too if this comes earlier.)
func _let_go() -> void:
	if stage < WAIT:
		done = false
	ground_done = false
	finish()
	queue_free()

## Skip the ground, or the whole world, in the renderer only: no node changes, so main and the views under it notice
## nothing. (The ground is drawn in viewports of its own at the hero and the far zoom: it has its own switch.)
func _draw(land: bool, world: bool) -> void:
	if land and world and not _land_off and not _world_off:
		return
	_land_off = not land
	_world_off = not world
	for it in [[main.get("world_root"), world], [main.get("chunks"), land]]:
		var n = it[0]
		if is_instance_valid(n) and n is CanvasItem:
			RenderingServer.canvas_item_set_visible(n.get_canvas_item(), it[1] and n.is_visible_in_tree())

## Stage 0: the Build screen. Safe to call with parts missing.
func _begin() -> void:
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
	_mark()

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

## The cover's words on the landing cover's own plain dark (LandingCover.dress): over the still they sat on the
## title's buttons.
func _put_label() -> void:
	if cover == null or not is_instance_valid(cover) or label != null:
		return
	label = Label.new()
	label.name = "Loading"
	label.text = LABEL_TEXT
	var vp := main.get_viewport() as Viewport
	var sz: Vector2 = vp.get_visible_rect().size if vp != null else Vector2(1280, 720)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	LandingCover.dress(label, sz)
	var dark := ColorRect.new()
	dark.name = "Dark"
	dark.color = LandingCover.COLOR
	dark.mouse_filter = Control.MOUSE_FILTER_IGNORE     # the still under it eats the clicks
	dark.set_anchors_preset(Control.PRESET_FULL_RECT)
	cover.add_child(dark)
	cover.add_child(label)
	cover.add_child(LandingCover.note(sz))
	bar = LandingCover.new_bar()
	cover.add_child(bar)
	LandingCover.place_bar(bar, sz)
	_sync_bar()

func _sync_bar() -> void:
	if bar == null or not _waited or main.get("chunks") == null or not is_instance_valid(main.chunks):
		return
	var f: float = main.chunks.bake_progress()      # (-1 once the land is in: the bar stays full)
	bar.value = f if f >= 0.0 else 1.0
	bar.visible = true

## While the cover is up every key press stops here (this node is main's last child: it sees input before main and
## its other children). Releases go on (main's held keys, a Tab list's hold). Clicks / wheel: the still eats them.
func _input(e: InputEvent) -> void:
	if cover == null or _over:
		return
	if e is InputEventKey and e.pressed or e is InputEventMouseButton and e.pressed or e is InputEventAction and e.pressed:
		get_viewport().set_input_as_handled()

func _process(_d: float) -> void:
	if stage == -1 or stage == DONE_STAGE:
		return
	if label == null and cover != null and Time.get_ticks_msec() - _t0 >= LABEL_MS:
		_put_label()
	if _waited:
		if main.get("playing") == false:
			_let_go()                    # back at the title before all was warm (the host left): the next world warms
			return
		_sync_bar()
		if _land_off:
			_draw(false, not _world_off)  # again: a parent shown again (the map closed) shows its children too
	if stage == WAIT:
		if _landing():
			return
		if _baking():
			_let_go()
		else:
			_draw(true, true)
			stage = LAND_HERO
			_mark()
		return
	if Engine.get_frames_drawn() <= _f0:
		if Time.get_ticks_msec() - _s0 >= LandingCover.cap_ms:
			_let_go()                # ... and nothing is drawn at all: the cover would eat every key for as long
		return                       # the current stage has not been drawn yet
	step()
	if stage == DONE_STAGE:
		queue_free()

## Advance one stage (the last one was drawn). Tests call it by hand (no frames are drawn headless).
func step() -> void:
	_mark()
	match stage:
		0 when not _waited:
			_zoom_to(MID_ZOOM)
			stage = 1
		0, 1:
			_zoom_to(FAR_ZOOM)
			_sync_labels()
			_put_swatch()
			stage = 2
		2:
			_drop_swatch()
			_leave_build()
			_put_zoom_back()
			_sync_labels()
			_put_build_back()
			_open_map()
			stage = 3
			map_frames = 0
		3:
			map_frames += 1
			var mv = main.get("map_view")
			var busy: bool = mv != null and mv.visible and not mv.regions.pending.is_empty()
			if map_frames >= MAP_MAX or (map_frames >= MAP_MIN and not busy) or not _map:
				if _waited:
					_close_map()
					_draw(false, false)      # nothing more to warm in the world: the machine is the painters' now
					stage = WAIT
				else:
					_end()
		WAIT:
			pass
		LAND_HERO:
			_zoom_to(MID_ZOOM)
			stage = LAND_MID
		LAND_MID:
			_zoom_to(FAR_ZOOM)
			stage = LAND_FAR
		LAND_FAR:
			_land_ok = true
			_end()
		_:
			_end()

func _end() -> void:
	finish()
	if _waited and main.get("chunks") != null and is_instance_valid(main.chunks):
		main.chunks.cover_landing()   # the same loading screen again, for its fade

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
## in its own _process, which runs before this node's, so on the FAR_ZOOM stage's frame it still drew nearest and its < 1x
## (mipmapped) draw state was first compiled on the player's glide (s7 llvmpipe: ~165 ms of the cold Build open, with
## every world_root child hidden). Copy it now, as that _process would on the next frame.
func _sync_labels() -> void:
	var cv = main.get_node_or_null("CitizenLabels/CitizenView")
	if cv != null and main.world_root != null:
		cv.texture_filter = main.world_root.texture_filter

## Lane prewarm7: the swatch (see the header) for the FAR_ZOOM stage's frame. Null-safe: a missing part only skips its pieces.
func _put_swatch() -> void:
	_drop_swatch()
	var parts := OS.get_environment("COLONY_PREWARM_SWATCH")
	if parts == "0" or main.get("world_root") == null:
		return
	if parts == "" or parts == "1":
		parts = SWATCH_PARTS
	var t0 := Time.get_ticks_usec()
	var cam = main.get("camera")
	var c: Vector2 = cam.get_screen_center_position() if cam is Camera2D else Vector2.ZERO
	var icon: Texture2D = null
	var atlas: Texture2D = null
	var omat: Material = null
	var ol = main.get("objects")
	if ol != null and is_instance_valid(ol):
		atlas = ol.get("atlas")
		omat = ol.get("mat")
		var art = ol.get("art")
		if art != null and art.has_method("has") and art.has("icon/logs"):
			icon = art.tex("icon/logs")   # (a bubble icon: citizen_view._icon)
	if icon == null and atlas != null:
		var a := AtlasTexture.new()
		a.atlas = atlas
		a.region = Rect2(0, 0, 8, 8)
		icon = a
	# the world (y-sorted citizens, object rows, sashes; anything world-space that draws like the labels)
	var w := _swatch_root("PrewarmSwatch", c)
	if atlas != null:
		var at := AtlasTexture.new()
		at.atlas = atlas
		at.region = Rect2(0, 0, 8, 8)
		at.filter_clip = true
		if parts.contains("t"):
			_swatch_sprite(w, at, CitArt.tunic_material(1), 0)
		if omat != null and parts.contains("o"):
			_swatch_sprite(w, at, omat, 1)
	if parts.contains("s"):
		_swatch_sprite(w, _sash_strip(), null, 2)
	if parts.contains("w"):
		var wd := SwatchDraw.new()
		wd.icon = icon
		wd.position = Vector2(3, 0) * SWATCH_PX
		w.add_child(wd)
	if parts.contains("f"):   # (pad and rocket textures: mipmapped, not a power of two, as the strip)
		var fade := ShaderMaterial.new()
		fade.shader = TALL_FADE
		_swatch_sprite(w, _sash_strip(), fade, 3, CanvasItem.TEXTURE_FILTER_NEAREST)
	main.world_root.add_child(w)
	_swatch.append(w)
	# the citizen labels layer (its own filter, synced above): tags, bubbles, a banner at the parent filter
	var cv = main.get_node_or_null("CitizenLabels/CitizenView")
	if cv != null and (parts.contains("l") or parts.contains("b")):
		var l := _swatch_root("PrewarmSwatch", c)
		if parts.contains("l"):
			var ld := SwatchDraw.new()
			ld.icon = icon
			l.add_child(ld)
		if parts.contains("b"):
			_swatch_sprite(l, CitArt.banner(1), null, 1)
		cv.add_child(l)
		_swatch.append(l)
	if parts.contains("g") and main.get("night") != null:
		var g := _swatch_root("PrewarmGrade", Vector2.ZERO)
		var patch := ColorRect.new()
		patch.size = Vector2.ONE * SWATCH_PX
		patch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		patch.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		patch.material = _dusk_material(main.night.mat.shader)
		g.add_child(patch)
		main.night.add_child(g)   # share the night pass's screen copy; the cover hides even its opaque output
		_swatch.append(g)
	if OS.get_environment("COLONY_PREWARM_LOG") == "1":
		var n := 0
		for r in _swatch:
			n += r.get_child_count()
		print("SWATCH parts=%s pieces=%d build_ms=%.2f" % [parts, n, (Time.get_ticks_usec() - t0) / 1000.0])

## KeyMask at 1280x720 and 2x is 256x160 (power-of-two width only). Leave the live pass alone.
static func _dusk_material(shader: Shader) -> ShaderMaterial:
	var im := Image.create_empty(8, 6, false, Image.FORMAT_L8)
	im.fill(Color.WHITE)
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("key_mask", ImageTexture.create_from_image(im))
	mat.set_shader_parameter("keyed_on", 1)
	mat.set_shader_parameter("darkness", 0.1)
	mat.set_shader_parameter("key_inv", Vector2.ONE / SWATCH_PX)
	return mat

func _swatch_root(nm: String, at: Vector2) -> Node2D:
	var r := Node2D.new()
	r.name = nm
	r.modulate.a = SWATCH_ALPHA
	r.position = at   # (world_root and the follow-viewport labels layer: world px = their canvas px)
	return r

func _swatch_sprite(parent: Node2D, tex: Texture2D, mat: Material, slot: int, filt := CanvasItem.TEXTURE_FILTER_PARENT_NODE) -> void:
	if tex == null:
		return
	var sp := Sprite2D.new()
	sp.texture = tex
	sp.centered = false
	sp.material = mat
	sp.texture_filter = filt
	sp.position = Vector2(slot, 1) * SWATCH_PX
	sp.scale = Vector2.ONE * (SWATCH_PX / maxf(1.0, float(tex.get_width())))
	parent.add_child(sp)

## A 6x6 RGBA8 texture with mipmaps: both sides not a power of two, as the crew sash strip (citizens_art.sash_frames).
static func _sash_strip() -> ImageTexture:
	if _sash_tex == null:
		var im := Image.create_empty(6, 6, false, Image.FORMAT_RGBA8)
		im.fill(Color(0.6, 0.2, 0.2))
		im.generate_mipmaps()
		_sash_tex = ImageTexture.create_from_image(im)
	return _sash_tex

func _drop_swatch() -> void:
	for n in _swatch:
		if n != null and is_instance_valid(n):
			n.visible = false
			n.queue_free()
	_swatch.clear()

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
			if cm != null and cm.has_method("is_active") and cm.is_active() and "_restore_zoom" in cm and (is_equal_approx(float(cm._restore_zoom), FAR_ZOOM) or is_equal_approx(float(cm._restore_zoom), MID_ZOOM)):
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
	if _waited and not _land_ok:
		ground_done = false
	stage = DONE_STAGE
	_draw(true, true)
	_drop_swatch()
	_leave_build()
	_put_zoom_back()
	_put_build_back()
	_close_map()
	_drop_cover()

func _drop_cover() -> void:
	if cover != null and is_instance_valid(cover):
		cover.queue_free()
	cover = null
	label = null
	bar = null

func _close_map() -> void:
	if not _map:
		return
	_map = false
	var mv = main.map_view
	if mv != null and is_instance_valid(mv) and mv.visible:
		main.close_map()   # (the world shown again, no slide state)

func _exit_tree() -> void:
	finish()   # (freed early: a quit to the title inside the prewarm frames)
