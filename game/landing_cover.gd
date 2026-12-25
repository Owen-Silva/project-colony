extends CanvasLayer
## Lane bio-flash: the landing cover. A gen 2 planet's biomes bake on the worker threads after a landing (new world,
## load, MP join, a planet switch: chunk_renderer._sync_planet). Until the swap the view could only draw the art it
## already had (today's gen 1 plains: ground, trees and objects), and the player saw that plains world for the whole
## bake, then a pop. So chunk_renderer puts this plain dark screen over the world (and the HUD) the moment the bake
## starts, and fades it out (FADE_S) once the swap is in and the screen's trees are the planet's own
## (chunk_renderer._hold_step): the first world frame the player sees is the real biomes.
## View only: the sim, lockstep and the renderer's own streaming keep running under it (nothing is paused or held),
## and it takes no input (keys and clicks reach the game exactly as without it; a few seconds at most).
## Shown only while the renderer is drawn (world_root visible: not under the title, a full map or the sleep dark).
## Safety cap: a bake still not ready after cap_ms drops the cover anyway ("landing cover timeout"), so a slow machine
## never stares at a dark screen. Gen 1 worlds never bake, so they never get a cover. Layer: above the world, the
## night grade (1), the map (3), every HUD and full screen (5..11); under the sleep dark and the title (20), the
## prewarm still (100) and the busy card (120). The prewarm still (once per process) sits on top of it when both
## are up and uses the same "Loading world..." words, so the hand-over reads as one loading screen.
## Lane play-fix: the words stand in the middle at twice the size with a bar for the bake's finished rows (a friend
## who joined saw an almost black screen with tiny words in the corner).

const LAYER := 19
const FADE_S := 0.25
const CAP_MS := 20000
const COLOR := Color(0.07, 0.08, 0.1)          # main._busy_card's dark, opaque
const LABEL_TEXT := "Loading world..."    # ASCII dots: the pixel font has no U+2026 (shots drew a 2026 box)
const NOTE_TEXT := "Getting the land ready. This takes a few seconds."   # lane first-hour: a friend who joins knows what goes on
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const BAR := Vector2(160, 8)              # art px
const BAR_DROP := 16                      # art px from the middle of the screen (the words' middle) to the bar's top

static var cap_ms := CAP_MS    # tests: a short cap
static var timeouts := 0       # tests: caps hit in this process

var view: CanvasItem           # the chunk renderer: the cover is drawn only while it is visible in the tree
var bg: ColorRect
var label: Label
var bar: ProgressBar           # hidden while there is nothing to measure
var note_label: Label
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
	bg.add_child(label)
	bar = new_bar()
	bg.add_child(bar)
	up()

## The bar for the bake's finished rows, hidden until there is something to measure (game/prewarm.gd's cover has the same one).
static func new_bar() -> ProgressBar:
	var b := ProgressBar.new()
	b.name = "Progress"
	b.show_percentage = false
	b.max_value = 1.0
	b.step = 0.0
	b.visible = false
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.set_anchors_preset(Control.PRESET_CENTER)
	return b

## Its look and place under the words, for a full-rect parent `sz` px.
static func place_bar(b: ProgressBar, sz: Vector2) -> void:
	var s: int = GameTheme.scale_for(sz)
	b.theme = GameTheme.get_theme(s)
	b.offset_left = -BAR.x * s / 2.0
	b.offset_right = BAR.x * s / 2.0
	b.offset_top = BAR_DROP * s
	b.offset_bottom = (BAR_DROP + BAR.y) * s

## The loading words' look and place, for a full-rect parent `sz` px (game/prewarm.gd's cover shows the same words).
static func dress(l: Label, sz: Vector2) -> void:
	var s: int = GameTheme.scale_for(sz)
	l.theme = GameTheme.get_theme(s)              # cached per scale (the title built it already)
	l.add_theme_font_size_override("font_size", PixelFont.size_for(s, 2))
	# explicit PAPER on INK: the first shots drew the words as a dim purple smudge on the dark
	l.add_theme_color_override("font_color", GameTheme.PAPER)
	l.add_theme_color_override("font_outline_color", GameTheme.INK)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)     # offsets too: in the tree, anchors alone keep the old rect

## The small line under the words (and the bar): what goes on. For a full-rect parent `sz` px; prewarm.gd shows it too.
static func note(sz: Vector2) -> Label:
	var s: int = GameTheme.scale_for(sz)
	var l := Label.new()
	l.name = "Note"
	l.text = NOTE_TEXT
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.theme = GameTheme.get_theme(s)
	l.add_theme_font_size_override("font_size", PixelFont.size_for(s, 1))
	l.add_theme_color_override("font_color", GameTheme.PAPER)
	l.add_theme_color_override("font_outline_color", GameTheme.INK)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART     # a phone's width: two lines
	l.anchor_left = 0.0
	l.anchor_right = 1.0
	l.anchor_top = 0.5
	l.anchor_bottom = 0.5
	l.offset_left = 4 * s
	l.offset_right = -4 * s
	l.offset_top = (BAR_DROP + BAR.y + 8) * s
	l.offset_bottom = l.offset_top + 24 * s
	return l

func _ready() -> void:
	var vp := get_viewport()
	var sz: Vector2 = vp.get_visible_rect().size if vp != null else Vector2(1280, 720)
	dress(label, sz)
	note_label = note(sz)
	bg.add_child(note_label)
	place_bar(bar, sz)
	_sync_visible()
	_sync_bar()

func _sync_bar() -> void:
	var f: float = view.bake_progress() if view != null and is_instance_valid(view) and view.has_method("bake_progress") else -1.0
	if f >= 0.0 and not fading:                      # a finished bake (-1 while fading) keeps the bar as it was
		bar.value = f
		bar.visible = true

## (Re)start: opaque, the cap counts from now. A second landing while up (or fading) keeps the same node.
func up() -> void:
	_t0 = Time.get_ticks_msec()
	fading = false
	timed_out = false
	_a = 1.0
	bg.modulate.a = 1.0
	_say(true)
	_sync_visible()

## The screen is ready (or the cap): fade out over FADE_S, then the node frees itself. The words go at once: over the
## landing laws' cards two texts lay on top of each other (small-9).
func fade() -> void:
	fading = true
	_say(false)

func _say(on: bool) -> void:
	label.visible = on
	if note_label != null:
		note_label.visible = on
	if not on:
		bar.visible = false            # (_sync_bar shows it again)

## Fully up (opaque, not fading) and drawn over the world.
func covering() -> bool:
	return visible and not fading

func _sync_visible() -> void:
	visible = view != null and is_instance_valid(view) and view.is_visible_in_tree()

## Runs after main._process (a child of the renderer under main), so it reads this frame's world_root visibility.
func _process(delta: float) -> void:
	_sync_visible()
	_sync_bar()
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
