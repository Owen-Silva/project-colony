extends CanvasLayer
## Lane bio-flash: the landing cover. A gen 2 planet's biomes bake on the worker threads after a landing (new world,
## load, MP join, a planet switch: chunk_renderer._sync_planet). Until the swap the view could only draw the art it
## already had (today's gen 1 plains: ground, trees and objects), and the player saw that plains world for the whole
## bake, then a pop. So chunk_renderer puts this plain dark screen over the world (and the HUD) the moment the bake
## starts, and fades it out (FADE_S) on the swap frame: the first world frame the player sees is the real biomes.
## View only: the sim, lockstep and the renderer's own streaming keep running under it (nothing is paused or held),
## and it takes no input (keys and clicks reach the game exactly as without it; a few seconds at most).
## Shown only while the renderer is drawn (world_root visible: not under the title, a full map or the sleep dark).
## Safety cap: a bake still not ready after cap_ms drops the cover anyway ("landing cover timeout"), so a slow machine
## never stares at a dark screen. Gen 1 worlds never bake, so they never get a cover. Layer: above the world, the
## night grade (1), the map (3), every HUD and full screen (5..11); under the sleep dark and the title (20), the
## prewarm still (100) and the busy card (120). The prewarm still (once per process) sits on top of it when both
## are up and uses the same "Loading world..." words, so the hand-over reads as one loading screen.

const LAYER := 19
const FADE_S := 0.25
const CAP_MS := 20000
const COLOR := Color(0.07, 0.08, 0.1)          # main._busy_card's dark, opaque
const LABEL_TEXT := "Loading world..."    # ASCII dots: the pixel font has no U+2026 (shots drew a 2026 box)
const GameTheme = preload("res://ui/game_theme.gd")

static var cap_ms := CAP_MS    # tests: a short cap
static var timeouts := 0       # tests: caps hit in this process

var view: CanvasItem           # the chunk renderer: the cover is drawn only while it is visible in the tree
var bg: ColorRect
var label: Label
var fading := false
var timed_out := false
var _t0 := 0                   # Time.get_ticks_msec() of the landing (up())
var _a := 1.0

func _init(p_view: CanvasItem) -> void:
	view = p_view
	name = "LandingCover"
	layer = LAYER
	bg = ColorRect.new()
	bg.name = "Dark"
	bg.color = COLOR
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE   # view only: input reaches the game as without the cover
	add_child(bg)
	label = Label.new()
	label.name = "Loading"
	label.text = LABEL_TEXT
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.modulate.a = 0.85
	bg.add_child(label)
	up()

func _ready() -> void:
	var vp := get_viewport()
	var sz: Vector2 = vp.get_visible_rect().size if vp != null else Vector2(1280, 720)
	var s: int = GameTheme.scale_for(sz)
	label.theme = GameTheme.get_theme(s)              # cached per scale (the title built it already)
	# explicit PAPER on INK: the first shots drew the words as a dim purple smudge on the dark
	label.add_theme_color_override("font_color", GameTheme.PAPER)
	label.add_theme_color_override("font_outline_color", GameTheme.INK)
	label.offset_right = -12.0 * s
	label.offset_bottom = -12.0 * s
	_sync_visible()

## (Re)start: opaque, the cap counts from now. A second landing while up (or fading) keeps the same node.
func up() -> void:
	_t0 = Time.get_ticks_msec()
	fading = false
	timed_out = false
	_a = 1.0
	bg.modulate.a = 1.0
	_sync_visible()

## The swap frame (or the cap): fade out over FADE_S, then the node frees itself.
func fade() -> void:
	fading = true

## Fully up (opaque, not fading) and drawn over the world.
func covering() -> bool:
	return visible and not fading

func _sync_visible() -> void:
	visible = view != null and is_instance_valid(view) and view.is_visible_in_tree()

## Runs after main._process (a child of the renderer under main), so it reads this frame's world_root visibility.
func _process(delta: float) -> void:
	_sync_visible()
	if not fading and Time.get_ticks_msec() - _t0 >= cap_ms:
		print("landing cover timeout (%d ms, the bake is still on the workers; showing the world)" % cap_ms)
		timed_out = true
		timeouts += 1
		fade()
	if fading:
		_a -= minf(delta, FADE_S) / FADE_S
		bg.modulate.a = maxf(_a, 0.0)
		if _a <= 0.0:
			queue_free()
