extends Control
## Strategic map view (M): the explored world at small scale, the colony's buildings as icons,
## the hero, colonists and creatures as dots. Pan with WASD or a drag, zoom with the wheel,
## click a building to open its panel, place buildings when zoomed in (>= 2 px per tile).
## Visual only: reads the sim; main.gd turns clicks into the same commands as the world view.
##
## Cheap by design: terrain is never drawn tile by tile. Each explored chunk's terrain ids
## (the World's own 32x32 byte arrays) are blitted into 256x256-tile R8 region images (one
## texel per tile), uploaded once, and drawn as a handful of textured rects through a palette
## shader (map.gdshader). Edits re-blit only the touched chunk (World.map_dirty).
## The region cache (`regions`, class Regions below) and the marks layer (`draw_marks`) are
## shared with the minimap (game/minimap.gd).
##
## Fog of exploration (sim/explore.gd, DESIGN "Map: explored only"): only explored land is drawn, as it
## looked when last seen. Each region also holds an RG8 fog image (one texel per 4x4-tile vision cell:
## explored, live) drawn by a second pass of map.gdshader over the terrain: unexplored = parchment with a
## burnt, ink-lined, dithered edge; remembered = washed toward the paper; live = full colour. That pass
## shades each pixel once outside the coast: unbuilt regions in view get one deep-fog rect, built ones
## their chunk runs (Regions.fog_runs: uniform chunks as flat 1x1 textures, fully live ones skipped); a
## parchment underlay goes under the terrain of mixed runs only (the coast can uncover unblitted tiles).
## Changes arrive as chunk keys (explore.fog_dirty / view_chunks) and only those cells / chunks are redone.
##
## Waypoints (sim/explore.gd, DESIGN "Waypoints"): a pixel-art pin per visible waypoint (draw_waypoints, in the
## shared marks layer under the hero; the minimap pins off-rect ones to its edge with an arrow), names next to
## the pins from 1 px per tile, and a list on the left (WaypointPanel: colour, name, distance, hide, edit,
## click = centre on it). main.gd sets `wp_dialog` (ui/waypoint_dialog.gd) and calls waypoint_right_click.
## Other civilizations (lane worldview, game/civ_marks.gd): each settlement site you have explored, drawn at its
## LAST-SEEN state (size, ruins) in the shared marks layer under the waypoint pins, its name under it on the map;
## hovering one shows a GameTooltip note (name, people, last seen) above-right of the cursor (civ_tip_text()).
## Left column (below the HUD's clock card): power toggle, its legend card, the waypoint list (_layout_ui); the key
## list (MapKeys) is a parchment card bottom right.

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const P = preload("res://game/art/palette.gd")
const PowerOverlay = preload("res://ui/power_overlay.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const REGION := 256                         # tiles per region side (8x8 chunks)
const REGIONS_X := Defs.WORLD_W / REGION
const ZOOMS := [0.5, 1.0, 2.0, 3.0, 4.0, 6.0, 8.0]   # screen px per tile
const PLACE_MIN_PPT := 2.0
const PAN_PX_PER_S := 700.0
const BUILD_BUDGET_USEC := 3000

## Terrain colours by Defs.Terrain id, all from the art palette (game/art/palette.gd).
const MAP_COLORS := [
	P.GRASS[2], P.LEAF[1], P.STONE[2], P.SAND[2],              # grass forest rock sand
	P.WATER[2], P.MOUNTAIN[2], P.ICE[2], P.BERRY[2],           # water mountain ice bush
	P.STONE[3], P.WOOD[2], P.DIRT[2], P.GRAVEL[2],             # boulder stump dirt gravel
	P.FARMLAND[2], P.GRASS[3], P.WHEAT[2], P.LEAF[2],          # farmland crop ripe picked bush
]
const UNEXPLORED := Color("#120f1a")
## Building colours (small map marks / minimap), from the palette; every Defs.BUILDINGS kind.
const KIND_COLORS := {
	"crate": P.WOOD[4], "shelter": P.CANVAS[2], "house": P.ROOF[3], "stone_house": P.STONE[4],
	"storage": P.WOOD[3], "warehouse": P.PLANK[3], "campfire": P.FIRE[3], "woodcutter": P.LEAF[3],
	"quarry": P.GRAVEL[3], "forager": P.BERRY[2], "farm": P.WHEAT[3], "ranch": P.WOOL[2],
	"sawmill": P.PLANK[2], "mill": P.THATCH[3], "bakery": P.FIRE[2], "weaver": P.CLOTH_TEAL[3],
	"mason": P.METAL[3],
	# stage 3
	"research_hut": P.CLOTH_TEAL[3], "mine": P.LEAF_AUTUMN[2], "smelter": P.FIRE[2], "machine_shop": P.METAL[2],
	"coal_generator": P.STONE[1], "wind_turbine": P.WOOL[3], "power_pole": P.WOOD[2], "well": P.WATER[3],
	"town_hall": P.BRASS[2],   # lane charter
	"launch_pad": P.CONCRETE[3],   # SPACE
	"electronics_plant": P.STAMINA[2], "alloy_foundry": P.SCIFI[2],
	"glassworks": P.WATER[4], "cement_works": P.CONCRETE[2], "kiln": P.BRICK[2],
}
## Ore deposits: each region has a second R8 layer drawn over the terrain with the same palette (so the
## map, the minimap and every zoom get them for free): id = dep_tile_id(kind, used): iron/coal DEP_ID + kind - 1,
## + 2 when used up; v0.2.1 saltpeter/oil after them (DEP_ID + 4 + kind - 3, + 2 when used up), DEP_NONE
## (transparent) elsewhere. The terrain id image stays exactly the World's tiles.
const DEP_ID := 40
## Palette rows: one per biome id (Biomes.B, 27 today; room to append). Regions keep each tile's biome in the lower
## half of their terrain image; the shader picks the row.
const PAL_ROWS := 32
const TERRAIN_SRC := Rect2(0, 0, REGION, REGION)   # a region texture's terrain half (the lower half = biome ids)
const PAL_STEPS_PER_FRAME := 1              # refresh_palette: ground layers / tree lists measured per call
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const BiomeBake = preload("res://game/art/biome_bake.gd")
const PlanetWater = preload("res://game/art/planet_water.gd")
const TM = preload("res://game/art/terrain_material.gd")
const OCEAN_DEEP := 36                      # OCEANS (gen 2): a deep ocean water tile on the map / minimap
const DEP_NONE := 39                        # deposit layer "no ore" = a transparent palette entry
const DEP_COLORS := [Color("#d0683a"), Color("#2a2236"), Color("#7d6660"), Color("#58525e"),   # iron, coal, iron spent, coal spent
	Color("#e4dcc0"), Color("#3a3018"), Color("#a8a396"), Color("#5e584a")]   # v0.2.1: saltpeter, oil, saltpeter spent, oil spent
const SPENT_CHECK_FRAMES := 30              # how often (frames) the region cache looks for newly used-up deposits
const Explore = preload("res://sim/explore.gd")
const CivMarks = preload("res://game/civ_marks.gd")
const CivHosts = preload("res://game/civ_hosts.gd")
const MeView = preload("res://game/me_view.gd")
const Levels = preload("res://sim/levels.gd")       # v024-simp 6a: the placement ghost at the held level's size
const MapSun = preload("res://game/map_sun.gd")   # lane sun-l5: the terminator + weather washes on the map
const Outposts = preload("res://sim/outposts.gd")   # v0.2.3 outposts (lane out-ui): land borders on the map
const CourierLayer = preload("res://game/courier_layer.gd")   # letters: CourierLayer.letters_of(sim) (sim.letters, or a test override)
var _bm_script: GDScript = null           # game/build_mode.gd, cached on first outpost ghost (claim_centre / outpost_r)
const Commands = preload("res://sim/commands.gd")
const CHUNKS_PER_REGION := REGION / Defs.CHUNK_SIZE
const FOG_CELLS := REGION / Explore.CELL    # vision cells per region side (64)
const FOG_N := FOG_CELLS + 2                # + a 1-cell apron each side (neighbours' edge cells)
const FOG_SRC := Rect2(1, 1, FOG_CELLS, FOG_CELLS)
## Fog draw kinds of a region's chunks (Regions.fog_runs, cached in reg[7]), from the chunk bits in reg[6].
const FOG_DEEP := 0                         # no explored cell within reach: flat parchment
const FOG_MIXED := 1                        # anything else: the shader filters the region's fog image
const FOG_LIVE := 2                         # every cell within reach explored and live (alpha 0: not drawn)
const FOG_REM := 3                          # every cell within reach explored, none live (a flat wash)
const FOG_ST_W := CHUNKS_PER_REGION + 2     # chunk-bits grid side (the region's chunks + a 1-chunk ring)
const VOID := Color("#2a1f26")              # beyond the poles (the map clamps its centre to the world's rows)

var sim
## MP-VIEW: my pid (main._push_me sets it; never derived here). My fog, waypoints and colony in a shared world;
## the region cache (shared with the minimap) follows it.
var me := 0:
	set(v):
		me = v
		if regions != null:
			regions.me = v
var ppt := 3.0                 # screen px per tile
var mcx := 0.0                 # map centre, unwrapped tiles (float64)
var mcy := 0.0
var selected_id := 0
var ghost: Array = []          # [kind, top-left tile, ok] while placing (set by main)

var regions := Regions.new()   # terrain region cache, shared with the minimap
var chunks_built: int:         # debug/bench
	get:
		return regions.chunks_built

var power_overlay := false    # stage 3: networks / wires / short machines (toggle_power_overlay; P in main)
var _power_btn: Button
var space_btn: Button             # SPACE: "Space map" beside it, shown by show_space (game/space_ui.gd answers it)
var show_space := Callable()      # () -> bool, asked when the map opens
var _power_legend: Label
const DEFAULT_ZI := 3            # ZOOMS[3] = 3 px per tile: the zoom every open starts at
var _zi := DEFAULT_ZI
var _terrain: Control
var _overlay: Control
var _fogbg: Control
var _fog: Control
var _sun: MapSun              # lane sun-l5 (game/map_sun.gd): feeds the sun and the weather to the map's materials
var _fog_mat: ShaderMaterial
var _fog_last := PackedFloat32Array([NAN, NAN, NAN, NAN])
var _hint: Label                    # first label of the key list (MapKeys)
var _keys_panel: PanelContainer     # the map's key list card, bottom right (V-9)
var _keys_btn: Button               # reach-3: in a narrow window the card is folded to this
var _keys_fold: Control             # the card's holder: hidden = folded
var _keys_open := false             # ... until it is pressed
var _key_labels: Array[Label] = []  # key | action labels, row by row
var army_keys := false              # main, every frame: squads are picked on the map, so the card lists ARMY_KEYS
var _keys_army := false             # what the labels show now
var _no_colony := false             # lane space2: I have no colony in this world (_sync_colony)
var _power_box: PanelContainer      # the power legend's card (holds _power_legend + the colour key)
var _power_swatches: Array[Control] = []
var _legend_src := ""               # PowerOverlay.summary the legend was last built from
static var _tex := {}

# --- Waypoints UI ---
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const WP_TEXT_SEP := 2              # art px between a row's name and its distance
const WP_PANEL_W := 150.0           # art px (x HUD scale), clamped left of the health bar
const WP_ROW_H := 13.0              # art px per list row
const WP_ROW_SEP := 1.0             # art px between rows
## ui/waypoint_dialog.gd (set by main.gd): open_new(sim, x, y) / open_edit(sim, id). null = New / Edit do nothing.
var wp_dialog = null
var _wp_panel: PanelContainer
var _wp_scroll: ScrollContainer
var _wp_rows: VBoxContainer         # one Button per waypoint (name "WaypointRows"; waypoint_rows() counts them)
var _wp_empty: Label
var _wp_ver := -1                   # explore.version the rows were checked against
var _wp_sim = null
var _row_ids := PackedInt32Array()
var _row_cols := PackedInt32Array()
var _row_x := PackedInt32Array()
var _row_y := PackedInt32Array()
var _row_hidden := PackedByteArray()
var _row_names := PackedStringArray()
var _row_room := 0.0               # art px a row has for its name and distance together (_stack_names)
var _row_dist := PackedInt32Array()
var _row_parts: Array = []          # per row: [row Button, swatch Control, name Label, distance Label, eye TextureButton]
var _laid_for := Vector2(-1, -1)    # viewport size the left column / hint were laid out for
var _laid_top := -1.0
var _laid_legend := false
var _hud_card: Control              # the survival HUD's clock card (found duck-typed via main)

func _ready() -> void:
	# Anchors AND offsets: set_anchors_preset() alone keeps the current rect (zero here, as the
	# node is already in the tree), which left the whole map view 0x0 and drew nothing (stage 1B).
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE     # main.gd routes all map input
	var bg := ColorRect.new()
	bg.color = VOID
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	_fog_mat = make_fog_material()
	_fogbg = Control.new()          # parchment under the terrain of mixed chunks (Regions.draw_fog under)
	_fogbg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fogbg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fogbg.material = _fog_mat
	_fogbg.draw.connect(_draw_fogbg)
	add_child(_fogbg)
	_terrain = Control.new()
	_terrain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_terrain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = load("res://game/map.gdshader")
	mat.set_shader_parameter("palette", palette_texture())
	_terrain.material = mat
	_terrain.draw.connect(_draw_terrain)
	add_child(_terrain)
	_fog = Control.new()
	_fog.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fog.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fog.material = _fog_mat
	_fog.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR     # smooth cell edges
	_fog.draw.connect(_draw_fog)
	add_child(_fog)
	_sun = MapSun.new()
	_sun.setup([mat, _fog_mat])
	add_child(_sun)
	_overlay = Control.new()
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.draw.connect(_draw_overlay)
	add_child(_overlay)
	# The map's key list (uifix-map V-9): a parchment card bottom right (right of the pack box) with two columns,
	# key | action, in the game's pixel font at the HUD scale (was 13 px default-font text with a black outline).
	_keys_panel = PanelContainer.new()
	_keys_panel.name = "MapKeys"
	_keys_panel.theme_type_variation = &"GamePanel"
	_keys_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# lane fix-map-opts: anchored to the bottom-right corner and grown up / left, so a minimum size that changes after
	# the last layout (a fresh theme's font sizes reach the labels a frame late) still leaves the card on screen. It was
	# placed at (viewport - stale minimum) and then grew rightwards off the edge at 1920 / 2560 (MapKeys @1550 495 wide).
	_keys_panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_keys_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_keys_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	# in a full-screen holder like PowerUI below (every direct child of the map view fills the screen)
	var kui := Control.new()
	kui.name = "KeysUI"
	kui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	kui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(kui)
	# reach-3: its own holder folds the card (the card's own `visible` is the AIR panel's, see ui/air_panel.gd _dodge_keys)
	_keys_fold = Control.new()
	_keys_fold.name = "KeysFold"
	_keys_fold.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_keys_fold.mouse_filter = Control.MOUSE_FILTER_IGNORE
	kui.add_child(_keys_fold)
	_keys_fold.add_child(_keys_panel)
	_keys_btn = Button.new()
	_keys_btn.name = "MapKeysBtn"
	_keys_btn.text = "Keys"
	_keys_btn.toggle_mode = true
	_keys_btn.focus_mode = Control.FOCUS_NONE
	_keys_btn.theme_type_variation = &"GameButton"
	_keys_btn.visible = false
	_keys_btn.toggled.connect(func(on: bool): _keys_open = on; _layout_ui())
	kui.add_child(_keys_btn)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_keys_panel.add_child(grid)
	for row in MAP_KEYS:
		for j in 2:
			var l := Label.new()
			l.text = row[j]
			l.mouse_filter = Control.MOUSE_FILTER_IGNORE
			if j == 0:
				l.add_theme_color_override("font_color", KEY_COL)
			grid.add_child(l)
			_key_labels.append(l)
	_hint = _key_labels[0]
	# Left column below the HUD's clock card (_layout_ui): power overlay toggle + its legend line, then
	# the waypoint list, in a full-screen holder that lets every other click through to main's map input.
	var pui := Control.new()
	pui.name = "PowerUI"
	pui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(pui)
	_power_btn = Button.new()
	_power_btn.name = "PowerToggle"
	_power_btn.text = "Power overlay (P)"
	_power_btn.toggle_mode = true
	_power_btn.focus_mode = Control.FOCUS_NONE
	_power_btn.theme = GameTheme.get_theme(GameTheme.scale_for(get_viewport_rect().size))
	_power_btn.theme_type_variation = &"GameButton"
	_power_btn.toggled.connect(set_power_overlay)
	pui.add_child(_power_btn)
	space_btn = Button.new()
	space_btn.name = "SpaceMapButton"
	space_btn.text = "Space map"
	space_btn.focus_mode = Control.FOCUS_NONE
	space_btn.theme_type_variation = &"GameButton"
	space_btn.visible = false
	pui.add_child(space_btn)
	# Its legend (uifix-map V-9): a parchment card under the toggle, the summary in lines + a colour key, in the
	# game's pixel font (was one long 13 px default-font line over the dimmed map).
	_power_box = PanelContainer.new()
	_power_box.name = "PowerLegendBox"
	_power_box.theme_type_variation = &"GamePanel"
	_power_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_power_box.visible = false
	pui.add_child(_power_box)
	var pv := VBoxContainer.new()
	pv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_power_box.add_child(pv)
	_power_legend = Label.new()
	_power_legend.name = "PowerLegend"
	_power_legend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_power_legend.visible = false
	pv.add_child(_power_legend)
	for it in [[PowerOverlay.OK_COL, "Green: enough"], [PowerOverlay.LOW_COL, "Amber: brownout"], [PowerOverlay.OFF_COL, "Red: no power"]]:
		var hb := HBoxContainer.new()
		hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pv.add_child(hb)
		var sw := Control.new()
		sw.mouse_filter = Control.MOUSE_FILTER_IGNORE
		sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sw.set_meta(&"col", it[0])
		sw.draw.connect(_draw_key_swatch.bind(sw))
		hb.add_child(sw)
		_power_swatches.append(sw)
		var kl := Label.new()
		kl.text = it[1]
		kl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.add_child(kl)
	_build_wp_panel(pui)
	_build_civ_tip()
	_layout_ui()

## The waypoint list (left column): header + "+ New (B)", then one row per waypoint in a ScrollContainer.
func _build_wp_panel(holder: Control) -> void:
	_wp_panel = PanelContainer.new()
	_wp_panel.name = "WaypointPanel"
	_wp_panel.add_to_group(&"banner_dodge")   # the STORAGE FULL banner keeps clear of the list
	GameTheme.apply(_wp_panel)
	_wp_panel.theme_type_variation = &"GamePanel"
	_wp_panel.mouse_filter = Control.MOUSE_FILTER_STOP     # clicks on the list never reach the map
	holder.add_child(_wp_panel)
	var vb := VBoxContainer.new()
	GameTheme.set_sep(vb, 3)
	_wp_panel.add_child(vb)
	var head := HBoxContainer.new()
	GameTheme.set_sep(head, 2)
	vb.add_child(head)
	var title := Label.new()
	title.text = "Waypoints"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(title)
	var nb := Button.new()
	nb.name = "NewWaypoint"
	nb.text = "+ New (B)"
	nb.theme_type_variation = &"GameButton"
	nb.focus_mode = Control.FOCUS_NONE
	nb.pressed.connect(_on_wp_new)
	head.add_child(nb)
	_wp_empty = Label.new()
	_wp_empty.text = "None yet.
Right-click the map."     # two fixed lines (no autowrap: exact min height)
	_wp_empty.modulate = Color(1, 1, 1, 0.7)
	vb.add_child(_wp_empty)
	_wp_scroll = ScrollContainer.new()
	_wp_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_wp_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(_wp_scroll)
	_wp_rows = VBoxContainer.new()
	_wp_rows.name = "WaypointRows"
	_wp_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(_wp_rows, int(WP_ROW_SEP))
	_wp_scroll.add_child(_wp_rows)
	_wp_scroll.visible = false

static var _palette_tex: ImageTexture
static var _palette_img: Image
static var _pal_planet = null                   # the BiomeBake planet the palette rows follow (null: fallbacks)
static var _pal_todo: Array = []                # biome ids whose rows wait for their baked looks
static var _pal_work: Array = []                # the row being measured (_measure)
static var _pal_known := {}                     # biome | palette << 8 -> its measured row, of every planet seen or painted ahead
static var _pal_drawn := PackedByteArray()      # biome id -> the palette value its row was last painted for (PlanetParams.pal)
static var _pal_avg := {}                       # ground image instance id / tree image ids -> mean Color

## A ShaderMaterial for the fog passes (map.gdshader mode 1), colours from the art palette.
static func make_fog_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://game/map.gdshader")
	m.set_shader_parameter(&"mode", 1)
	m.set_shader_parameter(&"world_w", float(Defs.WORLD_W))
	m.set_shader_parameter(&"uv_per_tile", float(FOG_CELLS) / float(FOG_N) / float(REGION))
	m.set_shader_parameter(&"paper", P.PARCHMENT[2])
	m.set_shader_parameter(&"paper_dark", P.PARCHMENT[1])
	m.set_shader_parameter(&"paper_burn", P.PARCHMENT[0])
	m.set_shader_parameter(&"ink", P.INK_SOFT)
	m.set_shader_parameter(&"faded", Color(P.CANVAS[2], 0.34))
	return m

## Per frame: where the view is (the fog's patterns are anchored to the world). px = dither block size.
## Only changed values are sent: `last` = the caller's PackedFloat32Array(4) of what it sent last
static func set_fog_view(m: ShaderMaterial, last: PackedFloat32Array, view_size: Vector2, cx: float, cy: float, p_ppt: float, px: float) -> void:
	var ox := cx - view_size.x * 0.5 / p_ppt
	var oy := cy - view_size.y * 0.5 / p_ppt
	if ox != last[0] or oy != last[1] or p_ppt != last[2] or px != last[3]:
		m.set_shader_parameter(&"block0", Vector2(roundf(ox * p_ppt / px), roundf(oy * p_ppt / px)))
	if ox != last[0] or oy != last[1]:
		last[0] = ox
		last[1] = oy
		m.set_shader_parameter(&"origin", Vector2(ox, oy))
	if p_ppt != last[2]:
		last[2] = p_ppt
		m.set_shader_parameter(&"ppt", p_ppt)
	if px != last[3]:
		last[3] = px
		m.set_shader_parameter(&"px", px)

## The parchment backdrop: one rect over the world's rows in view (fog texture of zeros = unexplored).
## Only for a view without a region cache (the minimap before setup); Regions.draw_fog covers every
## region in view itself (unbuilt ones as deep fog), so the fog is shaded once per pixel.
static func draw_fog_backdrop(ci: CanvasItem, view_size: Vector2, cy: float, p_ppt: float) -> void:
	var top := maxf(0.0, view_size.y * 0.5 - cy * p_ppt)
	var bottom := minf(view_size.y, view_size.y * 0.5 + (Defs.WORLD_H - cy) * p_ppt)
	if bottom > top:
		ci.draw_texture_rect(Regions.fog_flat(FOG_DEEP), Rect2(0.0, top, view_size.x, bottom - top), false)

## Palette id of a deposit tile (Defs.Deposit kind > 0): iron/coal keep their v0.2.0 ids 40..43; saltpeter/oil
## take 44..47 (they collided with the used-up iron/coal ids before).
static func dep_tile_id(kind: int, used: bool) -> int:
	var base := kind - 1 if kind <= 2 else kind + 1
	return DEP_ID + base + (2 if used else 0)

## The 256 x PAL_ROWS terrain palette: column = terrain id (255 and unknown ids = UNEXPLORED), row = the tile's biome
## (Biomes.B; the region image's lower half, see Regions). Row 0 (TEMPERATE, every gen 1 tile) = MAP_COLORS exactly,
## as before biomes; the other rows recolour the biome kinds (Biomes.kind_of) the way the world draws them there:
## first from Biomes.MAP_RGB (palette_row_fallback), then, once the planet's looks are baked (BiomeBake.current()),
## from its own ground layers and trees (refresh_palette, a few layers a frame). Edit kinds, ore deposits and the
## deep ocean are the same in every row. View only: never saved, never hashed.
static func palette_texture() -> ImageTexture:
	if _palette_tex == null:
		_palette_img = Image.create_empty(256, PAL_ROWS, false, Image.FORMAT_RGBA8)
		_palette_img.fill(UNEXPLORED)
		for b in PAL_ROWS:
			_palette_row(b, palette_row_fallback(b))
		_palette_tex = ImageTexture.create_from_image(_palette_img)
	return _palette_tex

## Terrain id -> colour (MAP_COLORS.size() entries) for biome b before its looks are baked: row 0's colours with
## the biome's kinds tinted by its MAP_RGB (TEMPERATE, BARREN and unknown ids: MAP_COLORS). pal (planet-look): the
## planet's palette value for the biome; each kind shifts the way the recipe's colours do (BiomeBake.map_tints).
static func palette_row_fallback(b: int, pal: int = 0) -> Array:
	var out: Array = MAP_COLORS.duplicate()
	if b <= 0 or b >= Biomes.COUNT:
		return out
	var c := Color.hex((Biomes.map_rgb(b) << 8) | 0xff)
	var by_kind := [c, c.darkened(0.38).lerp(P.LEAF[1], 0.2), P.STONE[2].lerp(c, 0.25), P.SAND[2].lerp(c, 0.3),
		P.WATER[2].lerp(c, 0.12), P.MOUNTAIN[2].lerp(c, 0.2), P.ICE[2], c]
	if pal != 0:
		var by := BiomeBake.map_tints(b, pal)
		for k in by_kind.size():
			by_kind[k] = BiomeBake.shifted(by_kind[k], by[k])
		var w := Biomes.Kind.WATER                  # planet-shore: off its shore and its ground, as the baked water is
		var lava := BiomeBake.lava(b, pal)
		if not lava.is_empty():
			by_kind[w] = lava[0]
		by_kind[w] = PlanetWater.moved(by_kind[w], PlanetWater.shift(by_kind[w], by_kind[Biomes.Kind.SHORE],
			by_kind[Biomes.Kind.OPEN], Color.BLACK if lava.is_empty() else lava[1]))
	return _row_from_kinds(by_kind)

## A palette row from one colour per Biomes.Kind: the kind terrains take their kind's colour; the objects on open
## ground (bush, boulder, stump, picked bush) keep their own colour blended into the biome's open ground, so berry
## bushes and boulders still read on the map; edit kinds keep MAP_COLORS.
static func _row_from_kinds(by_kind: Array) -> Array:
	var out: Array = MAP_COLORS.duplicate()
	for t in MAP_COLORS.size():
		var k := Biomes.kind_of(t)
		if k < 0:
			continue
		if t == Defs.Terrain.BUSH or t == Defs.Terrain.BOULDER or t == Defs.Terrain.STUMP or t == Defs.Terrain.BUSH_PICKED:
			out[t] = (MAP_COLORS[t] as Color).lerp(by_kind[Biomes.Kind.OPEN], 0.35)
		else:
			out[t] = by_kind[k]
	return out

static func _palette_row(b: int, cols: Array, im: Image = _palette_img) -> void:
	for i in cols.size():
		im.set_pixel(i, b, cols[i])
	for i in DEP_COLORS.size():
		im.set_pixel(DEP_ID + i, b, DEP_COLORS[i])
	im.set_pixel(DEP_NONE, b, Color(0, 0, 0, 0))
	im.set_pixel(OCEAN_DEEP, b, P.WATER[0].lerp(P.WATER[1], 0.35))
	im.set_pixel(255, b, Color(0, 0, 0, 0))       # never blitted: transparent (the fog pass covers it)

## Biome b's row on planet p (a BiomeBake.Planet, painted or only planned; null = gen 1): the one word on what colour a
## tile has on any map. Measured from the planet's own ground once that was painted, until then its fallback in its own
## palette. A biome without a recipe draws row 0's looks in the world, so its map row is MAP_COLORS too.
static func planet_row(p, b: int) -> Array:
	var row := _row_in(p, b)
	if row <= 0:
		return palette_row_fallback(b)
	if BiomeBake.recipes_ready() and BiomeBake.recipe_for(b) == null:
		return MAP_COLORS
	var pv: int = p.row_pal[row]
	return _pal_known[b | pv << 8] if _pal_known.has(b | pv << 8) else palette_row_fallback(b, pv)

static func _row_in(p, b: int) -> int:
	if p == null or p.gen1 or b >= 256:
		return 0
	var row: int = p.row_of[b]
	return row if row < p.row_pal.size() else 0

## The palette of a planet that is not on the screen, as palette_texture's picture (the picker of a landing place).
static func palette_of(p) -> Image:
	var im := Image.create_empty(256, PAL_ROWS, false, Image.FORMAT_RGBA8)
	im.fill(UNEXPLORED)
	for b in PAL_ROWS:
		if b == 0 or p.biomes.has(b):
			_palette_row(b, planet_row(p, b), im)
	return im

## For palette_of(p) without a stop: works out the colours of one landscape nobody asked for yet (all of them at once took
## 110 ms in the cloud, the first time). The recipes are loaded. True = none is left.
static func palette_ahead(p) -> bool:
	for b: int in p.biomes:
		var row := _row_in(p, b)
		if row <= 0 or b <= 0 or b >= Biomes.COUNT or p.row_pal[row] == 0:
			continue
		var key: int = b | p.row_pal[row] << 8
		if not _pal_known.has(key) and not BiomeBake._tints.has(key) and BiomeBake.recipe_for(b) != null:
			planet_row(p, b)
			return false
	return true

## One look of a planet that is not on the screen is measured, once its pictures are painted (BiomeBake.painted). `work`
## is the caller's, empty at first. True = palette_of(plan) has no fallback colours any more.
static func measure_ahead(plan, work: Array) -> bool:
	if not BiomeBake.recipes_ready():
		return false
	if work.is_empty():
		for b: int in plan.row_biome:
			var row := _row_in(plan, b)
			if row > 0 and not _pal_known.has(b | plan.row_pal[row] << 8) and BiomeBake.recipe_for(b) != null:
				work.append_array([b, 0, [], []])
				break
		if work.is_empty():
			return true
	var p = BiomeBake.painted(plan)
	if p != null and _measure(p, work):
		work.clear()
	return false

## The next look of the row `work` = [biome, next Biomes.Kind, colour per kind, BiomeBake.looks]; true = the row is known.
static func _measure(p, work: Array) -> bool:
	var b: int = work[0]
	var k: int = work[1]
	var cols: Array = work[2]
	var row: int = p.row_of[b]
	if k == 0:
		work[3] = BiomeBake.looks(p, row)
	var ground := _image_avg(work[3][0][k])
	if ground.a <= 0.0:
		ground = palette_row_fallback(b, p.row_pal[row])[TM.KIND_REP[k]]
	if k == Biomes.Kind.FOREST:                           # trees stand on the forest ground: the trees' colour
		var tree := _trees_avg(work[3][1])
		if tree.a > 0.0:
			ground = tree.lerp(ground, 0.15)
		else:
			ground = ground.darkened(0.3)
	cols.append(ground)
	work[1] = k + 1
	if k + 1 < Biomes.Kind.SPARE:
		return false
	cols.append(cols[Biomes.Kind.OPEN])
	_pal_known[b | p.row_pal[row] << 8] = _row_from_kinds(cols)
	return true

## Follow the planet's baked looks (main thread; the map and the minimap call it before Regions.update). A new
## planet resets every row to planet_row and queues the biome rows not measured yet; then each call measures at most
## PAL_STEPS_PER_FRAME ground layers / tree lists (cached by image) and uploads a row once it is complete. A biome in
## another palette than its row was painted in (planet-look) gets the shifted fallback at once, not the last planet's.
## budget_usec > 0 (under the landing cover): more steps, for about that long. One a frame shows a joiner the fallback
## colours (an orange autumn plain) for a second and more after the cover is gone.
static func refresh_palette(budget_usec := 0) -> void:
	var t0 := Time.get_ticks_usec()
	palette_texture()
	var p = BiomeBake.current()
	if p != _pal_planet:
		_pal_planet = p
		_pal_todo.clear()
		_pal_work = []
		var dirty := false
		if _pal_drawn.is_empty():
			_pal_drawn.resize(PAL_ROWS)
		for b in PAL_ROWS:
			var row := _row_in(p, b)
			var pv: int = p.row_pal[row] if row > 0 else 0
			if row > 0 and p.baked[row] and not _pal_known.has(b | pv << 8):
				_pal_todo.append(b)
				if pv == _pal_drawn[b]:
					continue
			_palette_row(b, planet_row(p, b))
			_pal_drawn[b] = pv
			dirty = true
		if dirty:
			_palette_tex.update(_palette_img)
	var steps := 0
	while (steps < PAL_STEPS_PER_FRAME or Time.get_ticks_usec() - t0 < budget_usec) and palette_waits():
		if _pal_work.is_empty():
			_pal_work = [_pal_todo.pop_front(), 0, [], []]
		steps += 1
		if _measure(p, _pal_work):
			_palette_row(_pal_work[0], planet_row(p, _pal_work[0]))
			_palette_tex.update(_palette_img)
			_pal_work = []

## The map still shows some of this planet's biomes in their fallback colours (call refresh_palette first).
static func palette_waits() -> bool:
	return not _pal_todo.is_empty() or not _pal_work.is_empty()

## Mean colour of an art ground layer by name (its 1x1 mip: a box average), cached by image; alpha 0 = no layer.
static func _layer_avg(name: String) -> Color:
	if name == "":
		return Color(0, 0, 0, 0)
	var set = Art.get_set()
	var li: int = set.ground_layer(name)
	if li < 0 or li >= set.ground_images.size():
		return Color(0, 0, 0, 0)
	return _image_avg(set.ground_images[li])

static func _image_avg(im) -> Color:
	if im == null:
		return Color(0, 0, 0, 0)
	var key: int = im.get_instance_id()
	if _pal_avg.has(key):
		return _pal_avg[key]
	var c := Color(0, 0, 0, 0)
	if not im.is_compressed() and im.get_width() > 0:
		var d := (im as Image).duplicate() as Image
		if d.get_format() != Image.FORMAT_RGBA8:
			d.convert(Image.FORMAT_RGBA8)
		if not d.has_mipmaps():
			d.generate_mipmaps()
		var n := d.get_mipmap_count()
		var bytes := d.get_data()
		var off := d.get_mipmap_offset(n)
		if off + 3 < bytes.size():
			c = Color8(bytes[off], bytes[off + 1], bytes[off + 2])
	_pal_avg[key] = c
	return c


static func _sum(a: PackedFloat32Array) -> float:
	var t := 0.0
	for v in a:
		t += v
	return t

## Mean colour of the opaque pixels of up to 3 tree sprites (~1k samples each), cached by the images (two
## planets draw the same names in different palettes); alpha 0 = none.
static func _trees_avg(ims: Array) -> Color:
	if ims.is_empty():
		return Color(0, 0, 0, 0)
	var key := ""
	for im in ims:
		key += "%d," % (im.get_instance_id() if im is Image else 0)
	if _pal_avg.has(key):
		return _pal_avg[key]
	# The canopy reads by its dominant hue (an autumn wood is red-orange in the world, but a plain RGB mean of
	# its red, orange and green trees is mud brown): sum the sampled pixels into 12 hue buckets weighted by
	# saturation squared (vivid leaves over shade), take the heaviest bucket's mean colour, leaning it a tenth toward
	# the overall mean.
	var br := PackedFloat32Array(); br.resize(12)
	var bg := PackedFloat32Array(); bg.resize(12)
	var bb := PackedFloat32Array(); bb.resize(12)
	var bw := PackedFloat32Array(); bw.resize(12)
	for im in ims:
		if not (im is Image) or (im as Image).is_compressed():
			continue
		var d: Image = im
		if d.get_format() != Image.FORMAT_RGBA8:
			d = d.duplicate()
			d.convert(Image.FORMAT_RGBA8)
		var bytes := d.get_data()
		var px := d.get_width() * d.get_height()
		for i in range(0, px, maxi(2, px / 1024)):            # ~1k samples a sprite: one palette step stays cheap
			var a: int = bytes[i * 4 + 3]
			if a < 128:
				continue
			var pr: int = bytes[i * 4]
			var pg: int = bytes[i * 4 + 1]
			var pb: int = bytes[i * 4 + 2]
			if pr + pg + pb < 150:                              # outlines, trunks, deep shade: not the canopy colour
				continue
			var hc := Color8(pr, pg, pb)
			var k := 0.1 + hc.s * hc.s
			var bi := int(hc.h * 12.0) % 12
			br[bi] += pr * k
			bg[bi] += pg * k
			bb[bi] += pb * k
			bw[bi] += k
	var w := 0.0
	var top := 0
	for bi in 12:
		w += bw[bi]
		if bw[bi] > bw[top]:
			top = bi
	var c := Color(0, 0, 0, 0)
	if w > 0.0:
		var mean := Color(_sum(br) / w / 255.0, _sum(bg) / w / 255.0, _sum(bb) / w / 255.0)
		c = Color(br[top] / bw[top] / 255.0, bg[top] / bw[top] / 255.0, bb[top] / bw[top] / 255.0).lerp(mean, 0.1)
	_pal_avg[key] = c
	return c

## New world (new game / load): drop every cached region. keep: the same world loaded again (Regions.reset).
func reset(p_sim, keep := false) -> void:
	sim = p_sim
	regions.reset(p_sim, keep)

func open(p_sim, center_x: float, center_y: float) -> void:
	if p_sim != sim:
		reset(p_sim)
	mcx = center_x
	mcy = center_y
	# lane fix-map-opts: every open starts at the default zoom (3 px per tile). It kept the last zoom, so after a
	# far zoom-out the next open showed the island as a ~40 px blob with no waypoint labels. zoom_out_to_map
	# (main.gd) sets its own zoom right after this.
	set_zoom_index(DEFAULT_ZI)
	visible = true
	var sky: bool = show_space.is_valid() and show_space.call()
	if space_btn.visible != sky:
		space_btn.visible = sky
		_layout_ui()

func center_on(x: float, y: float) -> void:
	mcx = x
	mcy = y

# --- Coordinates -------------------------------------------------------------------------

func _c() -> Vector2:
	return size * 0.5

## Tile coordinates (unwrapped floats) under a screen point: [x, y].
func screen_to_tile_f(sp: Vector2) -> Array:
	var c := _c()
	return [mcx + (sp.x - c.x) / ppt, mcy + (sp.y - c.y) / ppt]

func screen_to_tile(sp: Vector2) -> Vector2i:
	var f := screen_to_tile_f(sp)
	return Vector2i(posmod(floori(f[0]), Defs.WORLD_W), floori(f[1]))

## Screen point of a tile position (fractional tiles), at the wrapped copy nearest the centre.
func tile_pos_to_screen(tx: float, ty: float) -> Vector2:
	var w := float(Defs.WORLD_W)
	var d := fposmod(tx - mcx + w * 0.5, w) - w * 0.5
	var c := _c()
	return Vector2(c.x + d * ppt, c.y + (ty - mcy) * ppt)

func tile_to_screen(t: Vector2i) -> Vector2:
	return tile_pos_to_screen(t.x + 0.5, t.y + 0.5)

func can_place() -> bool:
	return ppt >= PLACE_MIN_PPT

# --- Input (called by main.gd) ------------------------------------------------------------

func pan(dir: Vector2, delta: float) -> void:
	mcx += dir.x * PAN_PX_PER_S * delta / ppt
	mcy = clampf(mcy + dir.y * PAN_PX_PER_S * delta / ppt, 0.0, Defs.WORLD_H)

func drag(rel: Vector2) -> void:
	mcx -= rel.x / ppt
	mcy = clampf(mcy - rel.y / ppt, 0.0, Defs.WORLD_H)

## Zoom one step in (+1) or out (-1), keeping the tile under the cursor where it is.
func zoom_at(sp: Vector2, step: int) -> void:
	var before := screen_to_tile_f(sp)
	_zi = clampi(_zi + step, 0, ZOOMS.size() - 1)
	ppt = ZOOMS[_zi]
	var after := screen_to_tile_f(sp)
	mcx += before[0] - after[0]
	mcy += before[1] - after[1]

## Lane qol (zoom slides into the map): jump to ZOOMS[i] (no anchor: the caller sets the centre).
func set_zoom_index(i: int) -> void:
	_zi = clampi(i, 0, ZOOMS.size() - 1)
	ppt = ZOOMS[_zi]

## Lane qol: the closest zoom step (ZOOMS) is showing: one more step in leaves the map for the world.
func at_closest_zoom() -> bool:
	return _zi >= ZOOMS.size() - 1

## My colony exists and keeps a power grid (false for a player with no colony).
func has_power() -> bool:
	var c = _my_colony()
	return c != null and "power" in c

func _my_colony():
	return MeView.colony(sim, me) if is_mp(sim) else sim.colony

## The building under a screen point (exact footprint, else the nearest icon within 6 px), or 0.
func pick_building(sp: Vector2) -> int:
	var t := screen_to_tile(sp)
	var bid = sim.world.blocked.get(Defs.tkey(t.x, t.y))
	var mp := is_mp(sim)
	var c = MeView.colony(sim, me) if mp else sim.colony
	if c == null:
		return 0                     # no colony: nothing of mine to open
	if bid != null and (not mp or c.building(int(bid)) != null):   # MP: only my colony's buildings open
		return bid
	var best := 0
	var best_d := 6.0
	for b in c.buildings:
		var r := _building_rect(b)
		var d := maxf(maxf(r.position.x - sp.x, sp.x - r.end.x), maxf(r.position.y - sp.y, sp.y - r.end.y))
		if d < best_d:
			best_d = d
			best = b.id
	return best

func _building_rect(b: Dictionary) -> Rect2:
	return building_rect(self, b)

## A building's screen rect in view `v` (at least 5x5 px so tiny icons stay visible/clickable).
static func building_rect(v, b: Dictionary) -> Rect2:
	var p: Vector2 = v.tile_pos_to_screen(b.x, b.y)
	var s := Vector2(b.w, b.h) * float(v.ppt)
	if s.x < 5.0:                     # tiny at low zoom: keep icons clickable
		var c := p + s * 0.5
		return Rect2(c - Vector2(2.5, 2.5), Vector2(5, 5))
	return Rect2(p, s)

# --- Per frame ------------------------------------------------------------------------------

## Power overlay on/off (the map's button, or main's P key in part B).
func set_power_overlay(on: bool) -> void:
	if _no_colony:
		on = false                         # lane space2: the overlay shows my own grid
	power_overlay = on
	if _power_btn != null:
		_power_btn.set_pressed_no_signal(on)
	if _power_legend != null:
		_power_legend.visible = on
		_power_box.visible = on
	if _overlay != null:
		_overlay.queue_redraw()

func toggle_power_overlay() -> void:
	set_power_overlay(not power_overlay)

## Lane space2: a player with no colony has no power grid and no colony to centre on: their button and key lines hide.
func _sync_colony() -> void:
	_no_colony = not _no_colony
	_power_btn.visible = not _no_colony
	if _no_colony:
		set_power_overlay(false)
	_key_rows()
	_laid_for = Vector2.ZERO                   # lay out again below

## The key list's words (the map's own keys, or the army's while squads are picked).
func _key_rows() -> void:
	if _key_labels.size() != MAP_KEYS.size() * 2:
		return
	var rows: Array = ARMY_KEYS if _keys_army else MAP_KEYS
	for i in rows.size():
		var gone: bool = _no_colony and not _keys_army and rows[i][0] == "P"
		for j in 2:
			_key_labels[i * 2 + j].text = rows[i][j]
			_key_labels[i * 2 + j].visible = not gone
		if _no_colony and rows[i][0] == "C / H":
			_key_labels[i * 2].text = "H"
			_key_labels[i * 2 + 1].text = "hero"

func update_frame(_delta: float) -> void:
	if sim != null and _power_btn != null and _no_colony != (_my_colony() == null):
		_sync_colony()
	refresh_palette()
	regions.update(mcx, mcy, BUILD_BUDGET_USEC)
	set_fog_view(_fog_mat, _fog_last, size, mcx, mcy, ppt, float(maxi(1, GameTheme.scale_for(size) - 1)))
	_fogbg.queue_redraw()
	_fog.queue_redraw()
	_sun.update(sim, mcx, mcy, ppt, size, _delta, _terrain.get_global_transform())
	if power_overlay and _power_legend != null and sim != null and has_power():
		var src := PowerOverlay.summary(sim, me)
		if src != _legend_src:
			_legend_src = src
			_power_legend.text = legend_text(src)
			_laid_legend = not _power_legend.visible    # the card's height may change: lay out again
	if army_keys != _keys_army and _key_labels.size() == MAP_KEYS.size() * 2:
		_keys_army = army_keys
		_key_rows()
	# lane worldview2: also when the key card's minimum size moved after its last layout. A window resize lays out
	# with the new theme before the labels' new font size reaches the card's minimum, and a Control never shrinks
	# on its own: at 1080 -> 720 the card kept its 1080 size and slid left under the Pack bar.
	if get_viewport_rect().size != _laid_for or _power_legend.visible != _laid_legend or _left_top() != _laid_top \
			or (_keys_fold.visible and (_keys_panel.size != _keys_panel.get_combined_minimum_size() or _keys_panel.get_rect().end != _keys_end())) \
			or (_keys_btn.visible and (_keys_btn.position != _keys_btn_at() or _keys_btn.size != _keys_btn.get_combined_minimum_size())):
		_layout_ui()
	_update_wp_list()
	_update_civ_tip()
	_terrain.queue_redraw()
	_overlay.queue_redraw()

# --- Left column, hint, waypoint list --------------------------------------------------------

## Top of the left column: 4 art px below the survival HUD's clock card (main.hud_survival._card, found
## duck-typed: map_view -> map_layer -> main; the card is ~145-150 px tall and covers the old y = 36),
## else 80 art px.
func _left_top() -> float:
	var k := float(GameTheme.scale_for(get_viewport_rect().size))
	if _hud_card != null and not is_instance_valid(_hud_card):
		_hud_card = null
	if _hud_card == null:
		var layer := get_parent()
		var m = layer.get_parent() if layer != null else null
		var hud = m.get(&"hud_survival") if m != null else null
		var card = hud.get(&"_card") if hud != null else null
		if card is Control:
			_hud_card = card
	var top := 80.0 * k
	if _hud_card != null:
		top = floorf(_hud_card.get_global_rect().end.y + 4.0 * k)
	if GameTheme.narrow(get_viewport_rect().size):   # reach-3: the goods bar lies across the whole window, under the clock
		var hc = _colony_hud()
		var bar: Rect2 = hc.top_rect() if hc != null else Rect2()
		if bar.has_area():
			top = maxf(top, floorf(bar.end.y + 4.0 * k))
	return top

## v024-simp 6a: the placement ghost's lot in tiles: the held level's size (Levels.size; the Build dock's level strip,
## main.build_lv) when the ghost is main's building in hand, else the kind's own. `ghost[3]`, when given, is the level.
func ghost_size() -> Vector2i:
	if ghost.is_empty():
		return Vector2i.ZERO
	var kind := String(ghost[0])
	var lv := -1
	if ghost.size() > 3:
		lv = int(ghost[3])
	else:
		var layer := get_parent()
		var m = layer.get_parent() if layer != null else null
		if m != null and String(m.get(&"build_kind")) == kind and m.get(&"build_lv") != null:
			lv = int(m.get(&"build_lv"))
	if lv >= 0:                               # the same rule as main.hand_size
		return Levels.size(kind, lv)
	return Vector2i(Defs.bdef(kind).size)

## Lays out the left column (the key list card sits bottom right: _layout_keys) at x = 8:
## the power toggle, its legend when shown, then the waypoint list down to
## the bottom margin (8 art px), never wider than the gap left of the health bar (centre - 131 art px - 8).
## Re-run by update_frame when the viewport size, the legend's visibility or the card's bottom changes.
func _layout_ui() -> void:
	var vs := get_viewport_rect().size
	var ki := GameTheme.scale_for(vs)
	var k := float(ki)
	_laid_for = vs
	_laid_legend = _power_legend.visible
	_laid_top = _left_top()
	var x := 8.0
	var y := _laid_top
	var th := GameTheme.get_theme(ki)
	_power_btn.theme = th
	_power_btn.position = Vector2(x, y)
	_power_btn.reset_size()
	space_btn.theme = th
	space_btn.reset_size()
	space_btn.position = Vector2(x + (_power_btn.size.x + 4.0 * k if _power_btn.visible else 0.0), y)
	if _power_btn.visible or space_btn.visible:
		y += _power_btn.size.y + 4.0 * k
	var w := maxf(0.0, minf(WP_PANEL_W * k, vs.x * 0.5 - 131.0 * k - 8.0 - x))
	_power_box.theme = th
	for sw in _power_swatches:
		sw.custom_minimum_size = Vector2(6, 6) * k
	if _power_legend.visible:
		_power_box.position = Vector2(x, y)
		var pm := _power_box.get_combined_minimum_size()
		_power_box.size = Vector2(maxf(w, pm.x), pm.y)
		y += _power_box.size.y + 4.0 * k
	_layout_keys(vs, th, k)
	var n := _wp_rows.get_child_count()
	_wp_empty.visible = n == 0
	_wp_scroll.visible = n > 0
	_wp_scroll.custom_minimum_size = Vector2.ZERO
	var least := _wp_panel.get_combined_minimum_size()
	var chrome := least.y
	var sh := 0.0
	if n > 0:
		var most := maxf(0.0, vs.y - 8.0 * k - y - chrome)
		var inner := maxf(w, least.x) - _wp_panel.get_theme_stylebox(&"panel").get_minimum_size().x
		_stack_names(inner, k)
		if _wp_rows.get_combined_minimum_size().y > most:   # the list scrolls: its bar takes room too
			_stack_names(inner - _wp_scroll.get_v_scroll_bar().get_combined_minimum_size().x, k)
		sh = clampf(_wp_rows.get_combined_minimum_size().y, 0.0, most)
	_wp_scroll.custom_minimum_size = Vector2(0, sh)
	_wp_panel.position = Vector2(x, y)
	_wp_panel.size = Vector2(w, chrome + sh)

## A name that does not fit beside its distance ("Last kn...") stands whole above it: that row gets as many lines as it
## needs. `inner` = the rows' width in px.
func _stack_names(inner: float, k: float) -> void:
	var font := PixelFont.get_font()
	for parts: Array in _row_parts:
		var nm: Label = parts[2]
		var tx := nm.get_parent() as BoxContainer
		var fixed: float = tx.get_parent().get_combined_minimum_size().x - tx.get_combined_minimum_size().x
		_row_room = floorf((inner - fixed) / k)
		var stack := _name_cut(parts)
		tx.vertical = stack
		nm.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING if stack else TextServer.OVERRUN_TRIM_ELLIPSIS
		nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if stack else TextServer.AUTOWRAP_OFF
		(parts[3] as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if stack else HORIZONTAL_ALIGNMENT_RIGHT
		var h := WP_ROW_H
		var name_h := 0.0   # set here: a wrapping label's own minimum height belongs to its width before this layout
		if stack:
			var line := font.get_height(PixelFont.SIZE)
			var lines := roundf(font.get_multiline_string_size(nm.text, HORIZONTAL_ALIGNMENT_LEFT, _row_room, PixelFont.SIZE, -1,
				TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE).y / line)
			name_h = ceilf(lines * (line + 1.0))   # + 1: the labels' line spacing
			h = maxf(h, name_h + WP_TEXT_SEP + ceilf(line + 1.0))
		GameTheme.set_min(nm, Vector2(0, name_h))
		GameTheme.set_min(parts[0], Vector2(0, h))

## True = the row's name and distance do not fit side by side.
func _name_cut(parts: Array) -> bool:
	return PixelFont.text_width((parts[2] as Label).text) + WP_TEXT_SEP + PixelFont.text_width((parts[3] as Label).text) + 2 > _row_room

## The key list card: bottom right, 4 art px from the edges (right of the pack box at every size).
func _layout_keys(vs: Vector2, th: Theme, k: float) -> void:
	_keys_btn.theme = th
	_keys_btn.visible = GameTheme.narrow(vs)
	_keys_fold.visible = _keys_open or not _keys_btn.visible
	if _keys_btn.visible:
		_keys_btn.reset_size()
		_keys_btn.position = _keys_btn_at()
	_keys_panel.theme = th
	var grid := _keys_panel.get_child(0) as GridContainer
	grid.add_theme_constant_override("h_separation", int(6.0 * k))
	grid.add_theme_constant_override("v_separation", 0)
	var ms := _keys_panel.get_combined_minimum_size()
	var m := floorf(4.0 * k)
	# offsets from the bottom-right anchors (lane fix-map-opts): the card ends 4 art px from both edges whatever its size
	var b := m + keys_lift(ms, m)
	_keys_panel.offset_right = -m
	_keys_panel.offset_bottom = -b
	_keys_panel.offset_left = -m - ms.x
	_keys_panel.offset_top = -b - ms.y

## Where the key card's bottom-right corner belongs: 4 art px in from its full-screen holder's corner (in the
## holder's coordinates, like get_rect()), above the menu bar where that reaches under it.
## (In a narrow window: above the "Keys" button, which has that corner.)
func _keys_end() -> Vector2:
	var holder := _keys_panel.get_parent() as Control
	var m := floorf(4.0 * float(GameTheme.scale_for(get_viewport_rect().size)))
	return holder.size - Vector2(m, m + keys_lift(_keys_panel.get_combined_minimum_size(), m))

## Where the "Keys" button of a narrow window stands: the key card's corner.
func _keys_btn_at() -> Vector2:
	var m := floorf(4.0 * float(GameTheme.scale_for(get_viewport_rect().size)))
	var ms := _keys_btn.get_combined_minimum_size()
	return get_viewport_rect().size - ms - Vector2(m, m + keys_lift(ms, m, false))

## Lane reach-3: the key card and its button where they are on screen now (the tool's hint keeps off them).
func key_rects() -> Array[Rect2]:
	var out: Array[Rect2] = []
	for c: Control in [_keys_panel, _keys_btn]:
		if c.is_visible_in_tree():
			out.append(c.get_global_rect())
	return out

## nits-3: how far (px) the key card of size `ms` goes up from its corner so nothing of the bottom cluster lies over it
## (the menu bar, the pack, the recent buildings: in a narrow window they reach the right edge). 0 where it stands clear.
func keys_lift(ms: Vector2, m: float, over_btn := true) -> float:
	var hc = _colony_hud()
	var vs := get_viewport_rect().size
	var rects: Array = []
	if hc != null:
		rects.append(hc.menu_bar_rect())
		rects.append_array(hc.bottom_rects())
	if over_btn and _keys_btn.visible:
		rects.append(Rect2(_keys_btn_at(), _keys_btn.get_combined_minimum_size()))
	var at := Rect2(vs - Vector2(m, m) - ms, ms)
	for _pass in rects.size():
		var y := at.end.y
		for r: Rect2 in rects:
			if r.has_area() and r.intersects(at):
				y = minf(y, r.position.y - m)
		if y >= at.end.y:
			break
		at.position.y = y - ms.y
	return floorf(vs.y - m - at.end.y)

## main's colony HUD (map_view -> map_layer -> main, like _left_top); null in a bare test.
func _colony_hud():
	var layer := get_parent()
	var m = layer.get_parent() if layer != null else null
	var hc = m.get(&"hud_colony") if m != null else null
	return hc if hc != null and is_instance_valid(hc) and hc.has_method(&"bottom_rects") else null

## The power legend's lines from PowerOverlay.summary ("POWER  1 network   supply 9 / demand 6   1 machine
## short   (green enough, ...)"): one fact per line; the colour key is drawn under them (swatches), so the
## bracketed key is dropped.
static func legend_text(summary: String) -> String:
	var out := PackedStringArray()
	for part in summary.split("   ", false):
		var p := part.strip_edges()
		if p.begins_with("("):
			continue
		if p.begins_with("supply"):
			p = "S" + p.substr(1)
		out.append(p)
	return "\n".join(out)

func _draw_key_swatch(sw: Control) -> void:
	var r := Rect2(Vector2.ZERO, sw.size)
	sw.draw_rect(r, P.INK)
	sw.draw_rect(r.grow(-maxf(1.0, floorf(sw.size.x / 6.0))), sw.get_meta(&"col"))

## The map's own zoom for the speed / zoom badge: screen px per tile (0.5x .. 8x; 3x when it opens).
## The badge text is main.status_text(paused, speed, z); while the map is open main should pass this.
func zoom_readout() -> float:
	return ppt

## Rows follow sim.explore.waypoints: nothing happens unless explore.version moved (then rows are compared
## field by field and only a changed id list rebuilds them); distances re-text only when the rounded value changes.
func _update_wp_list() -> void:
	var ex = sim_explore(sim, me)
	if ex == null:
		if _wp_rows.get_child_count() > 0:
			_rebuild_rows([])
		return
	if ex.version != _wp_ver or sim != _wp_sim:
		_wp_ver = ex.version
		_wp_sim = sim
		_sync_rows(ex.waypoints)
	if _row_ids.is_empty():
		return
	var mp := is_mp(sim)
	var hx := floorf((MeView.hero_x(sim, me) if mp else sim.hero_x) / float(Defs.SUB)) + 0.5
	var hy := floorf((MeView.hero_y(sim, me) if mp else sim.hero_y) / float(Defs.SUB)) + 0.5
	if MeView.eye.x >= 0:   # SPACE: my hero is on another planet: from where I look
		hx = MeView.eye.x + 0.5
		hy = MeView.eye.y + 0.5
	var wps: Array = ex.waypoints
	var again := false
	for i in _row_ids.size():
		var d := roundi(Explore.wp_offset(hx, hy, wps[i]).length())
		if d != _row_dist[i]:
			_row_dist[i] = d
			(_row_parts[i][3] as Label).text = ("%d tile" if d == 1 else "%d tiles") % d
			again = again or _name_cut(_row_parts[i]) != (_row_parts[i][2].get_parent() as BoxContainer).vertical
	if again:
		_layout_ui()

func _sync_rows(wps: Array) -> void:
	var n := wps.size()
	if n != _row_ids.size():
		_rebuild_rows(wps)
		return
	for i in n:
		if int(wps[i].id) != _row_ids[i]:
			_rebuild_rows(wps)
			return
	var renamed := false
	for i in n:
		var w: Dictionary = wps[i]
		var parts: Array = _row_parts[i]
		if w.name != _row_names[i]:
			_row_names[i] = w.name
			(parts[2] as Label).text = w.name
			(parts[0] as Control).tooltip_text = _row_tip(w.name)
			renamed = true
		if int(w.color) != _row_cols[i]:
			_row_cols[i] = int(w.color)
			(parts[1] as Control).set_meta(&"col", int(w.color))
			(parts[1] as Control).queue_redraw()
		var hid := 1 if w.hidden else 0
		if hid != _row_hidden[i]:
			_row_hidden[i] = hid
			_style_row_hidden(parts, w.hidden)
		if int(w.x) != _row_x[i] or int(w.y) != _row_y[i]:
			_row_x[i] = int(w.x)
			_row_y[i] = int(w.y)
			_row_dist[i] = -1
	if renamed:
		_layout_ui()

func _rebuild_rows(wps: Array) -> void:
	for ch in _wp_rows.get_children():
		_wp_rows.remove_child(ch)
		ch.queue_free()
	var n := wps.size()
	_row_ids.resize(n)
	_row_cols.resize(n)
	_row_x.resize(n)
	_row_y.resize(n)
	_row_dist.resize(n)
	_row_hidden.resize(n)
	_row_names.resize(n)
	_row_parts.resize(n)
	for i in n:
		var w: Dictionary = wps[i]
		_row_ids[i] = int(w.id)
		_row_cols[i] = int(w.color)
		_row_x[i] = int(w.x)
		_row_y[i] = int(w.y)
		_row_dist[i] = -1
		_row_hidden[i] = 1 if w.hidden else 0
		_row_names[i] = w.name
		_row_parts[i] = _make_row(w)
	_layout_ui()

## One list row: a WorldListItem button (click = centre the map on the waypoint) holding the colour pin,
## the name, the distance from the hero (beside it, or under it when both do not fit: _stack_names), the hide/show eye and the edit pencil.
func _make_row(w: Dictionary) -> Array:
	var id := int(w.id)
	var row := Button.new()
	row.theme_type_variation = &"WorldListItem"
	row.focus_mode = Control.FOCUS_NONE
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_min(row, Vector2(0, WP_ROW_H))
	row.tooltip_text = _row_tip(w.name)   # lane fix-map-opts: the row had no text and no tooltip (QA icon-only audit)
	row.pressed.connect(_on_wp_row.bind(id))
	_wp_rows.add_child(row)
	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.anchor_right = 1.0
	hb.anchor_bottom = 1.0
	GameTheme.set_sep(hb, 2)
	row.add_child(hb)
	var pad := Control.new()
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(pad, Vector2(1, 0))
	hb.add_child(pad)
	var sw := Control.new()
	sw.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GameTheme.set_min(sw, _WP_SMALL_SIZE)
	sw.set_meta(&"col", int(w.color))
	sw.set_meta(&"home", w.auto == "home")   # lane qol-wp: the house glyph in the list too
	sw.draw.connect(_draw_swatch.bind(sw))
	hb.add_child(sw)
	var tx := BoxContainer.new()
	tx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tx.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tx.alignment = BoxContainer.ALIGNMENT_CENTER
	GameTheme.set_sep(tx, WP_TEXT_SEP)
	hb.add_child(tx)
	var nm := Label.new()
	nm.text = w.name
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nm.clip_text = true
	nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	nm.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	tx.add_child(nm)
	var dl := Label.new()
	dl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	dl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	tx.add_child(dl)                 # full UI_TEXT (V-14: the 0.7 alpha "0 t" read faint on parchment)
	var eye := _glyph_button(id, "Eye")
	eye.pressed.connect(_on_wp_eye.bind(id))
	hb.add_child(eye)
	var ed := _glyph_button(id, "Edit")
	ed.texture_normal = _glyph(4)
	ed.texture_hover = _glyph(5)
	ed.texture_pressed = _glyph(5)
	ed.tooltip_text = "Edit name and colour"
	ed.pressed.connect(_on_wp_edit.bind(id))
	hb.add_child(ed)
	var parts := [row, sw, nm, dl, eye]
	_style_row_hidden(parts, w.hidden)
	return parts

static func _row_tip(nm: String) -> String:
	return "Centre the map on %s" % nm

func _glyph_button(_id: int, nm: String) -> TextureButton:
	var b := TextureButton.new()
	b.name = nm
	b.focus_mode = Control.FOCUS_NONE
	b.ignore_texture_size = true
	b.stretch_mode = TextureButton.STRETCH_SCALE
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GameTheme.set_min(b, Vector2(_glyph(0).get_size()) if nm == "Eye" else Vector2(_glyph(4).get_size()))
	return b

func _style_row_hidden(parts: Array, hid: bool) -> void:
	var dim := Color(1, 1, 1, 0.45 if hid else 1.0)
	(parts[1] as Control).modulate = dim
	(parts[2] as Control).modulate = dim
	var eye: TextureButton = parts[4]
	eye.texture_normal = _glyph(2 if hid else 0)
	eye.texture_hover = _glyph(3 if hid else 1)
	eye.texture_pressed = eye.texture_hover
	eye.tooltip_text = "Show on the map" if hid else "Hide from the map"

func _draw_swatch(sw: Control) -> void:
	var tex := _wp_atlas()
	var si := 8 if bool(sw.get_meta(&"home", false)) else 2
	var src: Rect2 = _wp_src[si]
	var s := maxf(1.0, floorf(sw.size.y / src.size.y))
	var r := Rect2(((sw.size - src.size * s) * 0.5).round(), src.size * s)
	sw.draw_texture_rect_region(tex, r, src, _wp_color(int(sw.get_meta(&"col", 0))))
	sw.draw_texture_rect_region(tex, r, _wp_src[si + 1], Color.WHITE)

func _on_wp_new() -> void:
	if wp_dialog != null and sim != null:
		var mp := is_mp(sim)
		var hx: int = MeView.hero_x(sim, me) if mp else sim.hero_x
		var hy: int = MeView.hero_y(sim, me) if mp else sim.hero_y
		if MeView.eye.x >= 0:
			hx = MeView.eye.x * Defs.SUB
			hy = MeView.eye.y * Defs.SUB
		wp_dialog.open_new(sim, posmod(floori(hx / float(Defs.SUB)), Defs.WORLD_W), floori(hy / float(Defs.SUB)))

func _on_wp_row(id: int) -> void:
	var ex = sim_explore(sim, me)
	var w: Dictionary = ex.waypoint(id) if ex != null else {}
	if not w.is_empty():
		center_on(mcx + Explore.wp_offset(mcx, mcy, w).x, float(w.y) + 0.5)

func _on_wp_eye(id: int) -> void:
	var ex = sim_explore(sim, me)
	var w: Dictionary = ex.waypoint(id) if ex != null else {}
	if not w.is_empty():
		sim.enqueue(Commands.waypoint_hide(sim.tick, id, not w.hidden))

func _on_wp_edit(id: int) -> void:
	if wp_dialog != null and sim != null:
		wp_dialog.open_edit(sim, id)

# --- Waypoint API (main.gd, tests) ----------------------------------------------------------

## Rows in the waypoint list (= children of the "WaypointRows" VBoxContainer; hidden waypoints included).
func waypoint_rows() -> int:
	return _wp_rows.get_child_count() if _wp_rows != null else 0

## Font scale of the waypoint names on the map: the HUD's (2 at 720p, 3 at 1080p; V-14: they were drawn at the
## pin's 1 px = 9 px text at 720p).
func wp_label_scale() -> int:
	return GameTheme.scale_for(get_viewport_rect().size)

## Screen px per pin pixel on the map: 1 up to 1079p, 2 at 1080p (the fog's pixel size).
func _wp_px() -> int:
	return maxi(1, GameTheme.scale_for(get_viewport_rect().size) - 1)

## Id of the visible (not hidden) waypoint whose pin is under screen point sp (the pin's rect grown
## WP_HIT_GROW px; the nearest pin centre wins, the later one = drawn on top on a tie), or 0.
## Lane late-clarity (QA F10): while a building is in hand (ghost set) only a drawn pixel of the pin counts. Since
## simp-a (one place rule) main drops the hand on a right click before it asks here, and places with a left click,
## so this is a second guard: only a drawn pixel of the pin counts (no grow, not its clear corners): at 3 px a tile the grown
## rect took a click 2 tiles from the pin and opened its editor instead of placing. Editing stays: right-click
## the pin itself (in hand or not), anywhere on the grown rect with nothing in hand, or the waypoint list's pencil.
const WP_HIT_GROW := 3.0
func waypoint_at(sp: Vector2) -> int:
	var ex = sim_explore(sim, me)
	if ex == null:
		return 0
	var s := float(_wp_px())
	var placing := not ghost.is_empty()
	var best := 0
	var best_d := INF
	for w in ex.waypoints:
		if w.hidden:
			continue
		var r := pin_rect(tile_pos_to_screen(float(w.x) + 0.5, float(w.y) + 0.5), s)
		if placing:
			if not _pin_pixel_at(WP_HOME if w.auto == "home" else WP_PIN, r, s, sp):
				continue
		else:
			r = r.grow(WP_HIT_GROW)
			if not r.has_point(sp):
				continue
		var d := sp.distance_squared_to(r.get_center())
		if d <= best_d:
			best_d = d
			best = int(w.id)
	return best

## True when sp is on a drawn (not '.') pixel of bitmap bm placed in rect r at s screen px per pin pixel.
static func _pin_pixel_at(bm: Array, r: Rect2, s: float, sp: Vector2) -> bool:
	if not r.has_point(sp):
		return false
	var row := int((sp.y - r.position.y) / s)
	var col := int((sp.x - r.position.x) / s)
	if row < 0 or row >= bm.size():
		return false
	var line := String(bm[row])
	return col >= 0 and col < line.length() and line[col] != "."

## Right-click on the map (main.gd): edit the waypoint under sp, else a new one on the tile under sp.
## Does nothing while wp_dialog is null.
func waypoint_right_click(sp: Vector2) -> void:
	if wp_dialog == null or sim == null:
		return
	var id := waypoint_at(sp)
	if id != 0:
		wp_dialog.open_edit(sim, id)
		return
	var t := screen_to_tile(sp)
	wp_dialog.open_new(sim, t.x, t.y)

## Terrain region cache: 256x256-tile R8 images (one texel per tile, terrain ids straight from
## World.get_chunk, 255 = not explored) and their textures. Owned by the map view, shared with
## the minimap; whoever is on screen calls update() (it drains World.map_dirty, so keep one per sim).
class Regions extends RefCounted:
	var sim
	var me := 0                # MP-VIEW: my pid (the map view's `me`): in a shared world the cache shows MY fog

	## MeView.is_mp, tolerant of stand-in sims without `players` (tests).
	static func _mp(s) -> bool:
		var ps = s.get(&"players") if s != null else null
		return ps != null and ps.size() > 1
	var regions := {}          # Vector2i(region x wrapped, region y) -> [terrain Image, its texture, deposit Image,
	                           # its texture, fog Image, its texture, chunk bits (_fog_build), fog runs (null = redo),
	                           # ore rects {chunk's Vector2i texel corner: [Rect2i]}, their ArrayMesh (null = no ore)]
	var built := {}            # chunk key -> true
	var pending: Array = []    # chunk keys waiting to be blitted
	var queued := {}           # the same keys, for O(1) lookups
	var explored_seen := -1
	var chunks_built := 0
	var spent := {}            # deposit id -> true once drawn as used up
	var dep_marks := {}        # deposit id -> [Vector2 centre (tiles), kind] for explored deposit centres
	var _spent_tick := 0
	var ex                     # sim.explore (null: a sim without exploration = everything shown)
	var fog_updates := 0       # fog texture uploads (debug/bench)
	var ore_updates := 0       # deposit textures re-uploaded (tests)
	var _spare_meshes: Array[ArrayMesh] = []   # empty ore meshes, kept alive for what still draws them (_ore_mesh)
	var resets := 0            # reset() calls (the world fog's cache starts over)
	var fog_log = null         # world fog (lane world-fog2): {} -> chunk key: mask of explored cells changed since
	                           # its last read (bit = cy * 8 + cx; -1 = the whole chunk). null = off
	var _fog_touched := {}
	var _drawn_me := 0         # whose view the drawn regions show (reset)
	var _cell_buf := PackedByteArray()
	var _cell_img := Image.create_empty(Explore.CPC, Explore.CPC, false, Image.FORMAT_RG8)
	static var _flat: Array = []   # 1x1 RG8 fog textures by draw kind (fog_flat)
	static var _reach := PackedInt64Array()   # _reach_masks

	func _init() -> void:
		_cell_buf.resize(Explore.CPC * Explore.CPC * 2)

	## Paint the ore deposit tiles of the n x n chunk at world tile (x0, y0) into `dep` (the region's
	## deposit layer, chunk at texel (ox, oy)): DEP_NONE everywhere, DEP_ID + kind - 1 on ore tiles
	## (+ 2 once the colony used the deposit up). Pure world data (seeded, wrap-safe). The terrain
	## id image stays exactly the World's tiles; the layer is drawn over it with the same palette.
	## Returns the texel rects that hold ore, one per deposit: only those are drawn (_ore_mesh).
	func stamp_deposits(dep: Image, x0: int, y0: int, n: int, ox: int, oy: int) -> Array:
		var rects: Array = []
		dep.fill_rect(Rect2i(ox, oy, n, n), Color(DEP_NONE / 255.0, 0, 0))
		if not sim.world.has_method("deposits_in_rect"):
			return rects
		var dc = _dep_colony()
		for d in sim.world.deposits_in_rect(x0 - Defs.DEPOSIT_CELL, y0 - Defs.DEPOSIT_CELL, n + 2 * Defs.DEPOSIT_CELL, n + 2 * Defs.DEPOSIT_CELL):
			var used: bool = dc != null and dc.deposit_left(int(d.id)) <= 0
			if used:
				spent[int(d.id)] = true
			var dk := int(d.kind)   # = MapView.dep_tile_id(dk, used), inlined (inner class)
			var id: int = DEP_ID + (dk - 1 if dk <= 2 else dk + 1) + (2 if used else 0)
			var clx := posmod(int(d.cx) - x0, Defs.WORLD_W)
			if clx < n and int(d.cy) >= y0 and int(d.cy) < y0 + n:
				dep_marks[int(d.id)] = [Vector2(int(d.cx) + 0.5, int(d.cy) + 0.5), int(d.kind)]
			var col := Color(id / 255.0, 0, 0)
			var lo := Vector2i(n, n)
			var hi := Vector2i(-1, -1)
			for t: Vector2i in d.tiles:
				var lx := posmod(t.x - x0, Defs.WORLD_W)
				var ly := t.y - y0
				if lx < n and ly >= 0 and ly < n:
					dep.set_pixel(ox + lx, oy + ly, col)
					lo = lo.min(Vector2i(lx, ly))
					hi = hi.max(Vector2i(lx, ly))
			if hi.x >= 0:
				rects.append(Rect2i(Vector2i(ox, oy) + lo, hi - lo + Vector2i.ONE))
		return rects

	## The region's ore as one mesh in tiles (a quad per rect of reg[8], drawn with the deposit texture). The layer
	## was a second full pass over the map, nearly all of it transparent: it cost as much as the terrain itself.
	## A drawn CanvasItem holds only the mesh's RID, and it draws that again until its next redraw (the minimap, the
	## map under a cover). So a mesh that was handed out never dies while this cache lives: a restamp refills it in
	## place, and one that is no longer needed waits empty in _spare_meshes (a freed one = "mesh is null" errors).
	func _ore_mesh(by_chunk: Dictionary, m: ArrayMesh) -> ArrayMesh:
		var v := PackedVector2Array()
		var uv := PackedVector2Array()
		var ix := PackedInt32Array()
		for rects: Array in by_chunk.values():
			for r: Rect2i in rects:
				var a := Vector2(r.position)
				var b := Vector2(r.end)
				var k := v.size()
				for c: Vector2 in [a, Vector2(b.x, a.y), b, Vector2(a.x, b.y)]:
					v.append(c)
					uv.append(c / REGION)
				ix.append_array([k, k + 1, k + 2, k, k + 2, k + 3])
		if m != null:
			m.clear_surfaces()
		if v.is_empty():
			if m != null:
				_spare_meshes.append(m)
			return null
		if m == null:
			m = ArrayMesh.new() if _spare_meshes.is_empty() else _spare_meshes.pop_back()
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = v
		arr[Mesh.ARRAY_TEX_UV] = uv
		arr[Mesh.ARRAY_INDEX] = ix
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		return m

	## Deposit id at world tile (x, y) as drawn on the map (DEP_NONE = none / not built yet).
	func dep_texel(x: int, y: int) -> int:
		var wx := posmod(x, Defs.WORLD_W)
		var reg = regions.get(Vector2i(wx / REGION, y / REGION))
		if reg == null or reg[2] == null:
			return DEP_NONE
		return roundi((reg[2] as Image).get_pixel(wx % REGION, y % REGION).r * 255.0)

	## Deposits the colony used up since the last look: re-blit the chunks they cover (cheap: only
	## mined deposits are checked, every SPENT_CHECK_FRAMES calls).
	## The colony whose mining marks deposits used up: mine in a shared world (deposits are per colony).
	func _dep_colony():
		return MeView.colony(sim, me) if _mp(sim) else sim.colony

	## The explored-chunk set the cache follows: sim.explored (= the acting player's masks) at N=1, as
	## before; in a shared world MY explore's masks (between steps sim.explored is player 0's).
	func _masks() -> Dictionary:
		return ex.masks if ex != null and _mp(sim) else sim.explored

	func _queue_spent() -> void:
		_spent_tick += 1
		var col = _dep_colony()
		if _spent_tick < SPENT_CHECK_FRAMES or col == null or not ("mined" in col):
			return
		_spent_tick = 0
		var wc := Defs.WORLD_WIDTH_CHUNKS
		for id in col.mined:
			if spent.has(int(id)) or col.deposit_left(int(id)) > 0:
				continue
			spent[int(id)] = true
			for t: Vector2i in sim.world.deposit(int(id)).get("tiles", []):
				var ck: int = (t.y / Defs.CHUNK_SIZE) * wc + posmod(t.x, Defs.WORLD_W) / Defs.CHUNK_SIZE
				if built.has(ck):
					built.erase(ck)
					queued[ck] = true
					pending.push_front(ck)

	## keep (a re-attach after a join: the same world, loaded again): the drawn regions stay up, so the minimap never goes
	## blank. Every chunk is stamped again from the new World (_build_some, nearest first) and only fog cells that differ
	## are painted again. Regions drawn for somebody else (`me` changed) are dropped all the same.
	func reset(p_sim, keep := false) -> void:
		keep = keep and sim != null and p_sim != null and me == _drawn_me
		_drawn_me = me
		sim = p_sim
		ex = p_sim.get("explore") if p_sim != null else null
		if ex != null and _mp(p_sim):     # MP-VIEW: my fog (N=1: the sim's explore, as before)
			ex = MeView.explore(p_sim, me)
		if not keep:
			for reg: Array in regions.values():
				if reg[9] != null:
					reg[9].clear_surfaces()
					_spare_meshes.append(reg[9])
			regions.clear()
			dep_marks.clear()
			fog_updates = 0
		built.clear()
		pending.clear()
		queued.clear()
		explored_seen = -1
		spent.clear()
		resets += 1
		if ex != null:              # a fresh cache: every region's fog is built from the explore state
			ex.fog_dirty.clear()
			ex.view_chunks.clear()
			if keep:
				_fog_differs()

	## Marks (explore.fog_dirty) the chunks of the kept regions, and of the ring round them, whose fog is not the one drawn.
	func _fog_differs() -> void:
		var n := CHUNKS_PER_REGION
		for rk: Vector2i in regions:
			var g: PackedInt64Array = regions[rk][6]
			for y in range(-1, n + 1):
				var cy := rk.y * n + y
				if cy < 0 or cy >= Defs.WORLD_HEIGHT_CHUNKS:
					continue
				for x in range(-1, n + 1):
					var ck := cy * Defs.WORLD_WIDTH_CHUNKS + posmod(rk.x * n + x, Defs.WORLD_WIDTH_CHUNKS)
					var bits: Array = ex.chunk_bits(ck)
					var gi := 2 * ((y + 1) * FOG_ST_W + x + 1)
					if g[gi] != bits[0] or g[gi + 1] != bits[1]:
						ex.fog_dirty[ck] = true

	## Queue newly explored / edited chunks (nearest tile (cx, cy) first), blit some of them within
	## budget_usec (at least one chunk), and repaint the fog cells that changed (sim.explore.fog_dirty).
	func update(cx: float, cy: float, budget_usec: int) -> void:
		if sim == null:
			return
		if ex != null and _mp(sim) and ex != MeView.explore(sim, me):   # MP: me arrived / changed (or a player joined)
			reset(sim)
		var fresh := _drain_explore()
		_queue_new_chunks(cx, cy, fresh)
		_queue_spent()
		_build_some(budget_usec)

	## Drains sim.explore: re-blits chunks whose remembered terrain changed (view_chunks), repaints the
	## fog cells of changed chunks in every built region whose window holds them (fog_dirty), and queues
	## chunks that just got their first explored cells (nearest first). Returns how many were queued.
	func _drain_explore() -> int:
		if ex == null:
			return 0
		var vc: Dictionary = ex.view_chunks
		if not vc.is_empty():
			for ck in vc:
				if built.has(ck):
					built.erase(ck)
					queued[ck] = true
					pending.push_front(ck)
			vc.clear()
		var fd: Dictionary = ex.fog_dirty
		if fd.is_empty():
			return 0
		var fresh := 0
		var wc := Defs.WORLD_WIDTH_CHUNKS
		for ck in fd:
			if not built.has(ck) and not queued.has(ck) and ex.masks.has(ck):
				queued[ck] = true
				pending.push_front(ck)
				fresh += 1
			var bits: Array = ex.chunk_bits(ck)
			var e: int = bits[0]
			var l: int = bits[1]
			var ccx: int = ck % wc
			var ccy: int = ck / wc
			var rx := ccx / CHUNKS_PER_REGION
			var ry := ccy / CHUNKS_PER_REGION
			var lcx := ccx % CHUNKS_PER_REGION
			var lcy := ccy % CHUNKS_PER_REGION
			if fog_log != null:         # world fog: which explored cells changed (its own region's grid, before the update)
				var own = regions.get(Vector2i(rx, ry))
				var ch := -1
				if own != null and own[5] != null:
					ch = (own[6] as PackedInt64Array)[2 * ((lcy + 1) * FOG_ST_W + lcx + 1)] ^ e
				if ch != 0:
					fog_log[ck] = int(fog_log.get(ck, 0)) | ch
			# its own region, plus the neighbours whose 1-cell apron it borders
			for dy in range(-1, 2):
				if (dy == -1 and lcy != 0) or (dy == 1 and lcy != CHUNKS_PER_REGION - 1):
					continue
				for dx in range(-1, 2):
					if (dx == -1 and lcx != 0) or (dx == 1 and lcx != CHUNKS_PER_REGION - 1):
						continue
					var rk := Vector2i(posmod(rx + dx, REGIONS_X), ry + dy)
					var reg = regions.get(rk)
					if reg != null:
						_fog_paint(reg[4], rk, ck, e, l)
						_fog_state(reg, rk, ck, e, l)
						_fog_touched[rk] = true
		fd.clear()
		for rk in _fog_touched:
			var reg: Array = regions[rk]
			if reg[5] != null:
				(reg[5] as ImageTexture).update(reg[4])
				fog_updates += 1
		_fog_touched.clear()
		return fresh

	func _queue_new_chunks(mcx: float, mcy: float, fresh: int) -> void:
		var wd: Dictionary = sim.world.map_dirty
		if not wd.is_empty():
			for ck in wd:
				if built.has(ck):
					built.erase(ck)
					queued[ck] = true
					pending.push_front(ck)
			wd.clear()
		# Chunks explored through sim.explore were queued by _drain_explore; a full scan only when
		# something else added explored chunks (old code / tests set sim.explored[ck] = true directly).
		var exd: Dictionary = _masks()
		var n: int = exd.size()
		if n == explored_seen:
			return
		if explored_seen >= 0 and n == explored_seen + fresh:
			explored_seen = n
			return
		explored_seen = n
		var add: Array = []
		for ck in exd:
			if not built.has(ck) and not queued.has(ck):
				add.append(ck)
				queued[ck] = true
		var wc := Defs.WORLD_WIDTH_CHUNKS
		var ccx := posmod(floori(mcx / Defs.CHUNK_SIZE), wc)
		var ccy := floori(mcy / Defs.CHUNK_SIZE)
		add.sort_custom(func(a, b):
			var ax := absi(posmod(a % wc - ccx + wc / 2, wc) - wc / 2) + absi(a / wc - ccy)
			var bx := absi(posmod(b % wc - ccx + wc / 2, wc) - wc / 2) + absi(b / wc - ccy)
			return ax < bx)
		pending.append_array(add)

	func _build_some(budget_usec: int) -> void:
		if pending.is_empty():
			return
		var t0 := Time.get_ticks_usec()
		var exd: Dictionary = _masks()
		var touched := {}
		var ore := {}                  # regions whose deposit layer changed (true: their rects too)
		var n := Defs.CHUNK_SIZE
		var wc := Defs.WORLD_WIDTH_CHUNKS
		while not pending.is_empty() and (touched.is_empty() or Time.get_ticks_usec() - t0 < budget_usec):
			var ck: int = pending.pop_front()
			queued.erase(ck)
			if not exd.has(ck):               # never explored (e.g. an edit next to the fog): not generated
				continue
			var cx := ck % wc
			var cy := ck / wc
			var data: PackedByteArray = sim.world.get_chunk(cx, cy)
			if ex != null:                    # remembered tiles show what was last seen there
				var patch: PackedInt32Array = ex.seen_patch(sim.world, ck)
				if not patch.is_empty():
					data = data.duplicate()
					for i in range(0, patch.size(), 2):
						data[patch[i]] = patch[i + 1]
			data = _deep_ocean(data, cx * n, cy * n, n)
			var img := Image.create_from_data(n, n, false, Image.FORMAT_R8, data)
			var rk := Vector2i(cx * n / REGION, cy * n / REGION)
			var reg = regions.get(rk)
			if reg == null:
				var ri := Image.create_empty(REGION, 2 * REGION, false, Image.FORMAT_R8)
				ri.fill(Color(1, 0, 0))                     # id 255: not blitted (transparent: fog shows)
				ri.fill_rect(Rect2i(0, REGION, REGION, REGION), Color(0, 0, 0))   # biome half: TEMPERATE
				var di := Image.create_empty(REGION, REGION, false, Image.FORMAT_R8)
				di.fill(Color(DEP_NONE / 255.0, 0, 0))
				reg = [ri, null, di, null, null, null, null, null, {}, null]
				_fog_build(rk, reg)                         # fog image (reg[4]) + chunk bits (reg[6])
				regions[rk] = reg
			var ox := (cx * n) % REGION
			var oy := (cy * n) % REGION
			(reg[0] as Image).blit_rect(img, Rect2i(0, 0, n, n), Vector2i(ox, oy))
			_stamp_biomes(reg[0], cx, cy, ox, oy, n)
			var ok := Vector2i(ox, oy)
			var had: Array = reg[8].get(ok, [])
			var rects := stamp_deposits(reg[2], cx * n, cy * n, n, ox, oy)
			if not rects.is_empty() or not had.is_empty():
				ore[rk] = ore.get(rk, false) or rects != had
				reg[8][ok] = rects
			touched[rk] = true
			built[ck] = true
			chunks_built += 1
		for rk in touched:
			var reg: Array = regions[rk]
			if reg[1] == null:
				reg[1] = ImageTexture.create_from_image(reg[0])
				reg[3] = ImageTexture.create_from_image(reg[2])
				reg[5] = ImageTexture.create_from_image(reg[4])
			else:
				(reg[1] as ImageTexture).update(reg[0])
				if ore.has(rk):
					(reg[3] as ImageTexture).update(reg[2])
					ore_updates += 1
			if ore.get(rk, false):
				reg[9] = _ore_mesh(reg[8], reg[9])

	## The chunk's biome ids into the region image's lower half (the palette row per tile; view only). A chunk in
	## one biome (most of them) is one fill_rect; gen 1 worlds (no biome layer, every tile TEMPERATE) keep the
	## region's TEMPERATE fill. biome_chunk is the world's own cache (adopted with the terrain by get_chunk).
	func _stamp_biomes(ri: Image, cx: int, cy: int, ox: int, oy: int, n: int) -> void:
		var w = sim.world
		if w == null or not w.has_method("biome_chunk"):
			return
		var bio: PackedByteArray = w.biome_chunk(cx, cy)
		if bio.size() != n * n:
			return
		var b0: int = bio[0]
		if bio.count(b0) == bio.size():
			ri.fill_rect(Rect2i(ox, REGION + oy, n, n), Color(b0 / 255.0, 0, 0))
		else:
			ri.blit_rect(Image.create_from_data(n, n, false, Image.FORMAT_R8, bio), Rect2i(0, 0, n, n), Vector2i(ox, REGION + oy))

	# --- Fog (sim.explore) ----------------------------------------------------------------
	# Each region has an RG8 fog image at vision-cell resolution (4x4 tiles a texel) with a 1-cell apron
	# copied from its neighbours, so the LINEAR-filtered edge is smooth across region borders:
	# FOG_N x FOG_N texels, texel (1, 1) = the region's first cell. R = explored, G = live (0 / 255).
	# Built whole when the region is made; afterwards only the cells of chunks in explore.fog_dirty.

	## Fills reg[4] (the fog image) and reg[6] (explored / live bits of the region's chunks and the ring
	## round them: PackedInt64Array, [e, l] per chunk, FOG_ST_W x FOG_ST_W; outside the world = 0).
	func _fog_build(rk: Vector2i, reg: Array) -> void:
		var img := Image.create_empty(FOG_N, FOG_N, false, Image.FORMAT_RG8)
		var g := PackedInt64Array()
		g.resize(FOG_ST_W * FOG_ST_W * 2)
		reg[7] = null
		if ex == null:                  # no exploration in this sim: everything explored and live
			img.fill(Color(1, 1, 0))
			g.fill(-1)
			reg[4] = img
			reg[6] = g
			return
		var wc := Defs.WORLD_WIDTH_CHUNKS
		for dy in range(-1, CHUNKS_PER_REGION + 1):
			var cy := rk.y * CHUNKS_PER_REGION + dy
			if cy < 0 or cy >= Defs.WORLD_H / Defs.CHUNK_SIZE:
				continue
			for dx in range(-1, CHUNKS_PER_REGION + 1):
				var ck := cy * wc + posmod(rk.x * CHUNKS_PER_REGION + dx, wc)
				if not ex.masks.has(ck) and not ex.live.has(ck):
					continue
				var bits: Array = ex.chunk_bits(ck)
				_fog_paint(img, rk, ck, bits[0], bits[1])
				var gi := 2 * ((dy + 1) * FOG_ST_W + dx + 1)
				g[gi] = bits[0]
				g[gi + 1] = bits[1]
		reg[4] = img
		reg[6] = g

	## Record chunk ck's bits in region rk's grid (when ck is one of its chunks or in the ring round
	## them) and drop the region's cached draw runs.
	func _fog_state(reg: Array, rk: Vector2i, ck: int, e: int, l: int) -> void:
		var wc := Defs.WORLD_WIDTH_CHUNKS
		var gx := posmod(ck % wc - rk.x * CHUNKS_PER_REGION + 1, wc)
		var gy := ck / wc - rk.y * CHUNKS_PER_REGION + 1
		if gx >= FOG_ST_W or gy < 0 or gy >= FOG_ST_W:
			return
		var g: PackedInt64Array = reg[6]
		g[2 * (gy * FOG_ST_W + gx)] = e
		g[2 * (gy * FOG_ST_W + gx) + 1] = l
		reg[6] = g                      # packed arrays copy on write: store the edited one back
		reg[7] = null

	## The region's fog as runs of chunks along each chunk row, [kind, x0, x1, y0, y1] in chunks (runs
	## with the same span on consecutive rows merged; FOG_LIVE chunks left out). The fog pass reads the
	## field at most ~2.25 cells from a pixel (4 taps of +-1.5 texels round the dither block's centre,
	## itself < 0.75 cell away up to px 3 at 0.5 px per tile), so a chunk's kind looks at its own 8x8
	## cells and the 3 nearest cell rows / columns of its 8 neighbours (`g` = reg[6]).
	static func fog_runs(g: PackedInt64Array) -> PackedInt32Array:
		var n := CHUNKS_PER_REGION
		var out := PackedInt32Array()
		var open := {}                  # (kind, x0, x1) -> index in out of the run ending on the row above
		for y in n:
			var row_open := {}
			var x := 0
			while x < n:
				var k := chunk_kind(g, x, y)
				var x1 := x + 1
				while x1 < n and chunk_kind(g, x1, y) == k:
					x1 += 1
				if k != FOG_LIVE:
					var key := Vector3i(k, x, x1)
					var at: int = open.get(key, -1)
					if at >= 0:
						out[at + 4] = y + 1
					else:
						at = out.size()
						out.append_array(PackedInt32Array([k, x, x1, y, y + 1]))
					row_open[key] = at
				x = x1
			open = row_open
		return out

	## Masks of the cells within reach of a chunk in each chunk of its 3x3 block (bit = y * 8 + x),
	## index (dy + 1) * 3 + dx + 1: the chunk itself whole, neighbours their 3 nearest rows / columns.
	static func _reach_masks() -> PackedInt64Array:
		if _reach.is_empty():
			var cpc := Explore.CPC
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var m := 0
					for cy in cpc:
						for cx in cpc:
							var in_y := dy == 0 or (dy == -1 and cy >= cpc - 3) or (dy == 1 and cy < 3)
							var in_x := dx == 0 or (dx == -1 and cx >= cpc - 3) or (dx == 1 and cx < 3)
							if in_x and in_y:
								m |= 1 << (cy * cpc + cx)
					_reach.append(m)
		return _reach

	## Draw kind of chunk (x, y) of a region (FOG_DEEP, FOG_MIXED, FOG_LIVE, FOG_REM) from its bits grid.
	static func chunk_kind(g: PackedInt64Array, x: int, y: int) -> int:
		var rm := _reach_masks()
		var any_e := false
		var all_e := true
		var any_l := false
		var all_l := true
		for dy in 3:
			var row := (y + dy) * FOG_ST_W + x
			for dx in 3:
				var m: int = rm[dy * 3 + dx]
				var e: int = g[2 * (row + dx)] & m
				var l: int = g[2 * (row + dx) + 1] & m
				any_e = any_e or e != 0
				all_e = all_e and e == m
				any_l = any_l or l != 0
				all_l = all_l and l == m
		if not any_e:
			return FOG_DEEP
		if all_e and all_l:
			return FOG_LIVE
		if all_e and not any_l:
			return FOG_REM
		return FOG_MIXED

	## A 1x1 fog texture of one uniform field (FOG_DEEP, FOG_REM): the shader reads it with one tap
	## (TEXTURE_PIXEL_SIZE 1) instead of filtering a region's fog image.
	static func fog_flat(state: int) -> ImageTexture:
		if _flat.is_empty():
			for k in 4:
				var img := Image.create_empty(1, 1, false, Image.FORMAT_RG8)
				img.fill(Color(0.0 if k == FOG_DEEP else 1.0, 1.0 if k == FOG_LIVE else 0.0, 0.0))
				_flat.append(ImageTexture.create_from_image(img))
		return _flat[state]

	## Paint chunk ck's cells (explored bits e, live bits l) where they fall in region rk's fog window.
	func _fog_paint(img: Image, rk: Vector2i, ck: int, e: int, l: int) -> void:
		var wc := Defs.WORLD_WIDTH_CHUNKS
		var cpc := Explore.CPC
		var lx0 := posmod((ck % wc) * cpc - (rk.x * FOG_CELLS - 1), Explore.CELLS_W)
		if lx0 > Explore.CELLS_W - cpc:      # the chunk just left of the window (wrapped)
			lx0 -= Explore.CELLS_W
		var ly0 := (ck / wc) * cpc - (rk.y * FOG_CELLS - 1)
		var x0 := maxi(lx0, 0)
		var x1 := mini(lx0 + cpc, FOG_N)
		var y0 := maxi(ly0, 0)
		var y1 := mini(ly0 + cpc, FOG_N)
		if x0 >= x1 or y0 >= y1:
			return
		if (e == 0 or e == -1) and (l == 0 or l == -1):      # uniform chunk: one fill
			img.fill_rect(Rect2i(x0, y0, x1 - x0, y1 - y0), Color(1.0 if e != 0 else 0.0, 1.0 if l != 0 else 0.0, 0.0))
			return
		# mixed chunk: its 8x8 cells as RG8 bytes into a reused scratch image, then one blit
		var buf := _cell_buf
		for i in cpc * cpc:
			var bit := 1 << i
			buf[2 * i] = 255 if e & bit != 0 else 0
			buf[2 * i + 1] = 255 if l & bit != 0 else 0
		_cell_img.set_data(cpc, cpc, false, Image.FORMAT_RG8, buf)
		img.blit_rect(_cell_img, Rect2i(x0 - lx0, y0 - ly0, x1 - x0, y1 - y0), Vector2i(x0, y0))

	## Fog state drawn for a tile: 0 unexplored, 1 remembered, 2 live (reads the region's fog image;
	## -1 when the tile's region isn't built). For tests and tools.
	func fog_texel(x: int, y: int) -> int:
		var wx := posmod(x, Defs.WORLD_W)
		var reg = regions.get(Vector2i(wx / REGION, y / REGION))
		if reg == null:
			return -1
		var c: Color = (reg[4] as Image).get_pixel(1 + (wx % REGION) / Explore.CELL, 1 + (y % REGION) / Explore.CELL)
		if c.r < 0.5:
			return 0
		return 2 if c.g >= 0.5 else 1

	## OCEANS (gen 2): the chunk's deep ocean water tiles drawn as OCEAN_DEEP (a copy; `data` is returned as is
	## when there are none). Pure world data, like the deposits.
	func _deep_ocean(data: PackedByteArray, x0: int, y0: int, n: int) -> PackedByteArray:
		var g = sim.world.get(&"gen")
		if g == null or g.gen_ver < 2 or not data.has(Defs.Terrain.WATER):
			return data
		var m: PackedByteArray = g.ocean_deep_rect(x0, y0, n, n)
		var out := data
		var copied := false
		for i in m.size():
			if m[i] != 0 and data[i] == Defs.Terrain.WATER:
				if not copied:
					out = data.duplicate()
					copied = true
				out[i] = OCEAN_DEEP
		return out

	## Terrain id drawn for a tile (255 = not blitted; -1 = region not built; OCEAN_DEEP = deep ocean). For tests and tools.
	func terrain_texel(x: int, y: int) -> int:
		var wx := posmod(x, Defs.WORLD_W)
		var reg = regions.get(Vector2i(wx / REGION, y / REGION))
		if reg == null:
			return -1
		return roundi((reg[0] as Image).get_pixel(wx % REGION, y % REGION).r * 255.0)

	## Draw the regions that overlap a view of `view_size` px centred on tile (mcx, mcy) at ppt px
	## per tile, onto `ci` (whose material is map.gdshader, mode 0). One textured rect per region
	## (+ one mesh for its ore deposits, only where there is ore).
	func draw(ci: CanvasItem, view_size: Vector2, mcx: float, mcy: float, ppt: float) -> void:
		var c := view_size * 0.5
		var x0 := mcx - c.x / ppt
		var x1 := mcx + c.x / ppt
		var y0 := maxf(0.0, mcy - c.y / ppt)
		var y1 := minf(float(Defs.WORLD_H) - 0.001, mcy + c.y / ppt)
		for ry in range(floori(y0 / REGION), floori(y1 / REGION) + 1):
			for rx in range(floori(x0 / REGION), floori(x1 / REGION) + 1):
				var reg = regions.get(Vector2i(posmod(rx, REGIONS_X), ry))
				if reg == null or reg[1] == null:
					continue
				var p := Vector2(c.x + (rx * REGION - mcx) * ppt, c.y + (ry * REGION - mcy) * ppt)
				ci.draw_texture_rect_region(reg[1], Rect2(p, Vector2(REGION, REGION) * ppt), TERRAIN_SRC)   # its biomes: the lower half
				if reg[9] != null:
					ci.draw_mesh(reg[9], reg[3], Transform2D(0.0, Vector2(ppt, ppt), 0.0, p))   # ore deposits

	## The fog pass over the terrain (material map.gdshader mode 1, LINEAR filter), the only fog layer:
	## every region in view. A built region = its fog runs (fog_runs): mixed chunks show their part of
	## the region's fog image (inner 64x64 cells over the region; the apron only feeds the filter),
	## uniform ones a flat 1x1 texture, fully live ones nothing. An unbuilt region = one deep-fog rect.
	## under = true: the underlay, drawn before the terrain: deep parchment under the mixed runs only. Their
	## coast noise reaches into chunks never blitted (transparent terrain), where the explored side of the
	## edge must show paper, not the void (the old full-screen backdrop did that everywhere).
	func draw_fog(ci, view_size: Vector2, mcx: float, mcy: float, ppt: float, under: bool = false) -> void:
		var c := view_size * 0.5
		var x0 := mcx - c.x / ppt
		var x1 := mcx + c.x / ppt
		var y0 := maxf(0.0, mcy - c.y / ppt)
		var y1 := minf(float(Defs.WORLD_H) - 0.001, mcy + c.y / ppt)
		var cs := Defs.CHUNK_SIZE * ppt
		var cpc := float(Explore.CPC)
		for ry in range(floori(y0 / REGION), floori(y1 / REGION) + 1):
			for rx in range(floori(x0 / REGION), floori(x1 / REGION) + 1):
				var reg = regions.get(Vector2i(posmod(rx, REGIONS_X), ry))
				var p := Vector2(c.x + (rx * REGION - mcx) * ppt, c.y + (ry * REGION - mcy) * ppt)
				if reg == null or reg[5] == null:
					if not under:
						ci.draw_texture_rect(fog_flat(FOG_DEEP), Rect2(p, Vector2(REGION, REGION) * ppt), false)
					continue
				if under and not pending.is_empty():
					# Explored chunks still waiting to be blitted are transparent terrain; under a live or
					# remembered run (no parchment drawn there) they showed the void. While anything is
					# pending, paper goes under the whole region (one rect); the steady state is unchanged.
					ci.draw_texture_rect(fog_flat(FOG_DEEP), Rect2(p, Vector2(REGION, REGION) * ppt), false)
					continue
				if reg[7] == null:
					reg[7] = fog_runs(reg[6])
				var runs: PackedInt32Array = reg[7]
				for i in range(0, runs.size(), 5):
					var k: int = runs[i]
					var ax := p.x + runs[i + 1] * cs
					var ay := p.y + runs[i + 3] * cs
					var r := Rect2(ax, ay, p.x + runs[i + 2] * cs - ax, p.y + runs[i + 4] * cs - ay)
					if under:
						if k == FOG_MIXED:
							ci.draw_texture_rect(fog_flat(FOG_DEEP), r, false)
					elif k == FOG_MIXED:
						# clip_uv off: it clamps UV half a texel inside the source rect, which bent the field
						# (and so the coast) near every rect edge; the shader's taps read past the rect on purpose
						ci.draw_texture_rect_region(reg[5], r, Rect2(1.0 + runs[i + 1] * cpc, 1.0 + runs[i + 3] * cpc,
							(runs[i + 2] - runs[i + 1]) * cpc, (runs[i + 4] - runs[i + 3]) * cpc), Color.WHITE, false, false)
					else:
						ci.draw_texture_rect(fog_flat(k), r, false)

# --- Drawing ------------------------------------------------------------------------------

func _draw_terrain() -> void:
	regions.draw(_terrain, size, mcx, mcy, ppt)

func _draw_fogbg() -> void:
	regions.draw_fog(_fogbg, size, mcx, mcy, ppt, true)

func _draw_fog() -> void:
	regions.draw_fog(_fog, size, mcx, mcy, ppt)

## A building's map mark when zoomed in: its kind colour + its 16 px icon from the art atlas.
static func _draw_icon(o, kind: String, rect: Rect2, col: Color, a: float) -> void:
	o.draw_rect(rect, Color(col.darkened(0.35), a))
	var art = Art.get_set()
	var name: String = _ICON_NAMES.get(kind, "")
	if name == "":
		name = "icon/" + kind                 # once per kind (no string building per frame)
		_ICON_NAMES[kind] = name
	if not art.has(name):
		return
	var side := floorf(minf(rect.size.x, rect.size.y) / 16.0) * 16.0
	if side < 16.0:
		side = minf(rect.size.x, rect.size.y)
	var dst := Rect2(rect.get_center() - Vector2(side, side) * 0.5, Vector2(side, side)).abs()
	o.draw_texture_rect_region(art.atlas, Rect2(dst.position.round(), dst.size), Rect2(art.regions[name]), Color(1, 1, 1, a))

## The colony's build radius on the map (screen rect, whole px), or an empty rect: shown only while a building
## is being placed (ghost set). Drawn always, its 1 px edges ran straight across the map, the edge of a
## 2 x COLONY_RADIUS square (384 px at the default 3 px per tile, 1024 at 8): at most zooms only one or two
## of its sides are on screen, a stray 1 px vertical line (lane hudfix2, 12-05).
func colony_outline_rect() -> Rect2:
	if sim == null or ghost.is_empty():
		return Rect2()
	var c = MeView.colony(sim, me) if is_mp(sim) else sim.colony
	if c == null:
		return Rect2()
	var r := float(Defs.COLONY_RADIUS)
	var p0 := tile_pos_to_screen(c.home.x + 0.5 - r, c.home.y + 0.5 - r).round()
	var p1 := tile_pos_to_screen(c.home.x + 0.5 + r, c.home.y + 0.5 + r).round()
	return Rect2(p0 + Vector2(0.5, 0.5), p1 - p0)

func _draw_overlay() -> void:
	if sim == null:                 # drawn before the first open (e.g. added visible by a tool)
		return
	var o := _overlay
	var c = MeView.colony(sim, me) if is_mp(sim) else sim.colony
	if c != null and ppt >= ROAD_MIN_PPT and "roads" in c and not c.roads.is_empty():
		_draw_roads(o, c.roads)
	var cr := colony_outline_rect()
	if cr.has_area():
		o.draw_rect(cr, Color(1, 1, 1, 0.25), false, 1.0)
	_draw_borders(o)   # v0.2.3 outposts: every player's land (mine always; others' where I explored it)
	draw_marks(o, self, sim, selected_id, ppt >= 1.0, _wp_px(), Rect2(), false, wp_label_scale())
	if power_overlay and c != null and "power" in c:
		var th := GameTheme.get_theme(GameTheme.scale_for(get_viewport_rect().size))
		PowerOverlay.draw(o, self, sim, size, th.default_font, GameTheme.scale_for(get_viewport_rect().size) * 9, me)
	if not ghost.is_empty():
		var gp := tile_pos_to_screen(ghost[1].x, ghost[1].y)
		var gr := Rect2(gp, Vector2(ghost_size()) * ppt)     # v024-simp 6a: the chosen level's lot
		o.draw_rect(gr, Color(0.3, 1.0, 0.4, 0.35) if ghost[2] else Color(1.0, 0.25, 0.2, 0.4))
		o.draw_rect(gr, Color(0.3, 1.0, 0.4) if ghost[2] else Color(1.0, 0.3, 0.2), false, 1.0)
		if String(ghost[0]) == Outposts.KIND:     # v0.2.3: the outpost's claim ring, green fits / red doesn't
			if _bm_script == null:                # loaded once, not per frame (a preload would make a cycle risk via main)
				_bm_script = load("res://game/build_mode.gd")
			_border_ring(o, _bm_script.claim_centre(ghost[1]), _bm_script.outpost_r(), false,
				Color(0.35, 1.0, 0.45) if ghost[2] else Color(1.0, 0.3, 0.22), null, true)
	# The hero last: on top of the power overlay and the placement ghost (which follows the mouse, so it
	# sat on the hero whenever the cursor did, e.g. a map opened with the mouse at the screen centre).
	draw_hero(o, self, sim)

## v0.2.3 outposts (lane out-ui; design rule 9): each player's home square (Chebyshev COLONY_RADIUS) and outpost
## claims (circles) as thin rings in the player's colour. Mine always; others' only the segments whose inside tile
## I have explored. AI territory is the civ marks' job (game/civ_marks.gd). Rings whose box misses the map are skipped.
func _draw_borders(o: Control) -> void:
	if sim == null or not ("players" in sim):
		return
	var mine := me if is_mp(sim) else 0
	var ex = sim_explore(sim, me)
	for p in sim.players:
		if p.colony != null:
			var own: bool = int(p.pid) == mine
			_border_ring(o, p.colony.home, Defs.COLONY_RADIUS, true, MeView.color(sim, int(p.pid)), null if own else ex, own)
	for e in Outposts.claims(sim):
		var own: bool = int(e.pid) == mine
		_border_ring(o, e.c, int(e.r), false, MeView.color(sim, int(e.pid)), null if own else ex, own)

## One ring on the map (square: tiles c-r .. c+r; circle: radius r + 0.5 round the centre tile's middle). ex = the
## explore to gate segments on (null with own = no gate; null without own = not drawn).
func _border_ring(o: Control, c: Vector2i, r: int, square: bool, col: Color, ex, own: bool) -> void:
	if ex == null and not own:
		return
	var ctr := tile_pos_to_screen(c.x + 0.5, c.y + 0.5)
	var half := (r + 0.5) * ppt
	if not Rect2(ctr - Vector2(half, half), Vector2(half, half) * 2.0).intersects(Rect2(Vector2.ZERO, size).grow(2.0)):
		return
	var cl := Color(col.r, col.g, col.b, 0.85)
	var n := 64 if square else maxi(24, mini(160, ceili(TAU * half / 6.0)))
	var pts := PackedVector2Array()
	for i in n + 1:
		var f := float(i) / n
		var q: Vector2                          # unit ring point (square: walked edge by edge)
		if square:
			var u := f * 4.0
			var sd := mini(int(u), 3)
			var v := u - sd
			q = [Vector2(-1 + 2 * v, -1), Vector2(1, -1 + 2 * v), Vector2(1 - 2 * v, 1), Vector2(-1, 1 - 2 * v)][sd]
		else:
			q = Vector2(cos(f * TAU), sin(f * TAU))
		pts.append(ctr + q * half)
	for i in n:
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[i + 1]
		if ex != null:
			var m := (a + b) * 0.5
			var inside := ctr + (m - ctr) * maxf(0.0, (half - ppt * 0.75) / half)
			var tx := floori(c.x + 0.5 + (inside.x - ctr.x) / ppt)
			var ty := floori(c.y + 0.5 + (inside.y - ctr.y) / ppt)
			if not ex.is_explored(posmod(tx, Defs.WORLD_W), ty):
				continue
		o.draw_line(a, b, Color(0, 0, 0, 0.35), 3.0)
		o.draw_line(a, b, cl, 1.5)

const ROAD_MIN_PPT := 3.0                        # roads show once a tile is 3 px (zoom 3x and closer)
const ROAD_COL := Color(0.80, 0.65, 0.42)        # packed dirt, the world's road tiles
const ROAD_SHADE := Color(0.55, 0.40, 0.25)      # the lower lip (6x and closer)

## My colony's roads, so a blockade can be aimed across one (v0.2.1 map-command: the map showed no roads).
## One rect per road tile in view; the nearest wrapped copy, as every map mark.
func _draw_roads(o: Control, roads: Dictionary) -> void:
	var w := Defs.WORLD_W
	var view := Rect2(Vector2(-ppt, -ppt), size + Vector2(ppt, ppt))
	var cell := Vector2(ppt, ppt)
	var lip := floorf(ppt / 6.0)
	for k in roads:
		var key := int(k)
		var sp := tile_pos_to_screen(float(key % w), float(key / w))
		if not view.has_point(sp):
			continue
		o.draw_rect(Rect2(sp, cell), ROAD_COL)
		if lip > 0.0:
			o.draw_rect(Rect2(sp + Vector2(0, ppt - lip), Vector2(ppt, lip)), ROAD_SHADE)

const DEP_ICON_PPT := 3.0
static var _ICON_NAMES := {}
## Hero mark: a diamond (unit points; drawn with a transform so nothing is allocated per frame).
## The map's key list (MapKeys card): key, action.
const MAP_KEYS := [["WASD, drag", "pan"], ["Wheel", "zoom"], ["Click", "place / open"], ["Shift-click", "pick a squad"],
	["Right-click", "drop / waypoint"], ["B", "new waypoint"], ["C / H", "colony / hero"],
	["P", "power overlay"], ["M, Esc", "close the map"], FAMILY_NOTE]
## map-1222: the white chips on building sites (citizen_view tags), named once. Last row of both cards. It was a row
## "G F E B H X, squads: map only", which gave B and H twice in one list; ARMY_KEYS says what those letters do.
const FAMILY_NOTE := ["Chip 3", "Family 3's site"]
## v0.2.1 fix: the same card while squads are picked (map_overlays.map_key: B / H / ... are then the army's tools, not
## new waypoint / hero). Same row count as MAP_KEYS, so the labels only change text.
const ARMY_KEYS := [["WASD, drag", "pan; wheel zoom"], ["Right-click", "order the squads"], ["Shift-click", "add a squad"],
	["G / F / E", "move / attack / scout"], ["B / R", "blockade / patrol"], ["H / X / K", "hold / home / shell"],
	["Ctrl+A", "all my squads"], ["Planes", "AIR panel orders"], ["M, Esc", "close the map"], FAMILY_NOTE]
const KEY_COL: Color = P.WOOD[1]        # the key column: warm wood brown on parchment (actions = UI_TEXT)
const HERO_MIN_PX := 9.0    # half-size floor of the hero diamond (px)
const HERO_HALO_PX := 3.0   # light rim around it
const HERO_PTS := [Vector2(0, -1), Vector2(1, 0), Vector2(0, 1), Vector2(-1, 0), Vector2(0, -1)]
static var _hero_poly := PackedVector2Array(HERO_PTS.slice(0, 4))
static var _hero_line := PackedVector2Array(HERO_PTS)
const DEP_ICONS := ["", "icon/iron ore", "icon/coal"]     # by Defs.Deposit kind

## An ore icon (16 px, x2 from 8 px per tile) on every explored deposit's centre tile in view (the
## centre's vision cell explored); used-up deposits are drawn faded and grey.
static func draw_deposit_icons(o, v, regs) -> void:
	var art = Art.get_set()
	var ex = sim_explore(regs.sim, regs.me)
	var side := 16.0 * maxf(1.0, floorf(float(v.ppt) / 8.0))
	var view := Rect2(Vector2(-side, -side), (o as Control).size + Vector2(side, side) * 2.0) if o is Control else Rect2(-1e9, -1e9, 2e9, 2e9)
	for id in regs.dep_marks:
		var m: Array = regs.dep_marks[id]
		var name: String = DEP_ICONS[int(m[1])] if int(m[1]) >= 0 and int(m[1]) < DEP_ICONS.size() else ""   # no saltpeter/oil icon yet
		if name == "" or not art.has(name):
			continue
		var p: Vector2 = v.tile_pos_to_screen(m[0].x, m[0].y)
		if not view.has_point(p):
			continue
		if ex != null and not ex.is_explored(floori(m[0].x), floori(m[0].y)):
			continue
		var used: bool = regs.spent.has(id)
		var dst := Rect2((p - Vector2(side, side) * 0.5).round(), Vector2(side, side))
		o.draw_texture_rect_region(art.atlas, dst, Rect2(art.regions[name]), Color(0.6, 0.6, 0.66, 0.6) if used else Color.WHITE)

## MP-VIEW: `me` = whose fog / waypoints (my pid). N=1 (or a sim without players): the sim's explore, as before.
static func sim_explore(s, me: int = 0):
	if s == null:
		return null
	var ex = s.get(&"explore")
	if ex != null and is_mp(s):
		return MeView.explore(s, me)
	return ex

## MeView.is_mp for duck-typed callers (tests pass stand-in sims without `players`).
static func is_mp(s) -> bool:
	var ps = s.get(&"players") if s != null else null
	return ps != null and ps.size() > 1

## My pid as the view `v` holds it (MapView / Minimap `me`; a stand-in view without one = 0).
static func me_of(v) -> int:
	var m = v.get(&"me") if v is Object else null
	return int(m) if m != null else 0

## The marks layer, shared with the minimap: campfire light circles, buildings (icons from 4 px per
## tile, else kind-coloured rects), colonist / creature dots and the hero. `v` is the view: it has
## `ppt` and `tile_pos_to_screen(tx, ty)` (MapView or Minimap). Draws onto `o` inside its _draw
## (`o` is untyped so tests can pass a recorder with the same draw_* methods).
## Fog: your own things (colonists, buildings, the hero) always show; creatures only inside live
## vision; ore deposits only where explored (draw_deposit_icons; the deposit tiles are under the fog).
## wp_labels / wp_px / wp_edge: passed to draw_waypoints (map: labels from 1 px per tile; minimap: its rect).
## hero = false: the caller draws the hero itself (draw_hero) after its own layers (the map's ghost).
static func draw_marks(o, v, sim, selected: int = 0, wp_labels: bool = false, wp_px: int = 1, wp_edge: Rect2 = Rect2(), hero: bool = true, wp_label_k: int = 0) -> void:
	var c = sim.colony
	var ppt: float = v.ppt
	# MP-VIEW: in a shared world every colony is drawn, each building framed in its owner's colour; my pid from
	# the view. N = 1: one colony (sim.colony), no frame: exactly as before.
	var mp := is_mp(sim)
	var me := me_of(v) if mp else 0
	var np: int = sim.players.size() if mp else 1
	var ex = sim_explore(sim, me)
	# Ore deposits (stage 3): the tiles are in the terrain; zoomed in, an ore icon on each centre.
	if ppt >= DEP_ICON_PPT and v.regions != null:
		draw_deposit_icons(o, v, v.regions)
	# Campfire light = where night creatures won't go.
	for pid in np:
		if mp:
			c = sim.players[pid].colony
		if c == null:
			continue                             # a player with no colony has only a hero
		for b in c.buildings:
			if b.done and b.kind == "campfire":
				if mp and pid != me and not sees_built_b(ex, b):
					continue                     # MP (PvP fog): a rival's fire only where I have explored
				var fp: Vector2 = v.tile_pos_to_screen(b.x + 0.5, b.y + 0.5)
				o.draw_circle(fp, (Defs.LIGHT_RADIUS + 0.5) * ppt, Color(1.0, 0.6, 0.2, 0.16))
	for pid in np:
		var oc := Color.WHITE
		if mp:
			c = sim.players[pid].colony
			oc = MeView.color(sim, pid)
		if c == null:
			continue
		for b in c.buildings:
			if mp and pid != me and not sees_built_b(ex, b):
				continue                         # MP (PvP fog): a rival's building only where I have explored
			var rect := building_rect(v, b)
			var col: Color = KIND_COLORS.get(b.kind, Color.WHITE)
			if ppt >= 4.0:
				_draw_icon(o, b.kind, rect, col, 1.0 if b.done else 0.45)
				if mp:
					o.draw_rect(rect, oc, false, 1.0)
			else:
				o.draw_rect(rect, col if b.done else Color(col, 0.45))
				o.draw_rect(rect, oc if mp else Color(0.08, 0.06, 0.05), false, 1.0)
			if not b.done:
				o.draw_rect(rect.grow(1), Color(1, 1, 1, 0.6), false, 1.0)
			if b.id == selected:
				o.draw_rect(rect.grow(2), Color(1, 0.95, 0.4), false, 2.0)
				var d: Dictionary = Defs.bdef(b.kind)
				if d.has("radius"):
					var rr := float(d.radius)
					var tl: Vector2 = v.tile_pos_to_screen(b.x + b.w / 2 - rr, b.y + b.h / 2 - rr)
					o.draw_rect(Rect2(tl, Vector2(2 * rr + 1, 2 * rr + 1) * ppt), Color(1, 0.95, 0.4, 0.5), false, 1.0)
	var dot := maxf(2.0, ppt * 0.8)
	for pid in np:
		var mine := pid == me
		var oc := Color(0.55, 0.8, 1.0)
		if mp:
			c = sim.players[pid].colony
			if not mine:
				oc = MeView.color(sim, pid)
		if c == null:
			continue
		for a in c.agents:
			if a.inside:
				continue
			if not mine and not MeView.sees_live(ex, a.x / Defs.SUB, a.y / Defs.SUB):
				continue                         # MP: another colony's people show only inside my live vision
			var p: Vector2 = v.tile_pos_to_screen(a.x / float(Defs.SUB), a.y / float(Defs.SUB))
			var col := Color(0.95, 0.3, 0.25) if a.down else oc
			o.draw_rect(Rect2(p - Vector2(dot, dot) * 0.5, Vector2(dot, dot)), col)
	# Foreign things (creatures now; other civilizations' units, buildings and borders in later lanes)
	# show only where the player sees them now: check ex.is_live(tile) for every foreign mark.
	for cr in sim.creatures.list:
		if ex != null and not ex.is_live(cr.x / Defs.SUB, cr.y / Defs.SUB):
			continue
		var p: Vector2 = v.tile_pos_to_screen(cr.x / float(Defs.SUB), cr.y / float(Defs.SUB))
		if cr.k == Defs.Creature.STALKER:
			o.draw_circle(p, dot * 0.9 + 1.0, Color(0, 0, 0))
			o.draw_circle(p, dot * 0.9, Color(0.9, 0.15, 0.25))
		else:
			o.draw_circle(p, dot * 0.7, Color(0.85, 0.7, 0.45))
	CivMarks.draw(o, v, sim, wp_px + 1, wp_labels and not wp_edge.has_area(), wp_label_k)   # lane worldview: remembered settlements
	draw_waypoints(o, v, sim, wp_labels, wp_px, wp_edge, wp_label_k)
	if mp:                                       # letters (v0.2.0): sender-colony marks and couriers; MP only
		draw_letters(o, v, sim, me, ex, wp_labels and not wp_edge.has_area(), wp_px, wp_edge, wp_label_k)
	if hero:
		draw_hero(o, v, sim)

## MP (PvP fog): a rival building shows only when I have explored its centre tile (MeView.sees_built).
static func sees_built_b(ex, b: Dictionary) -> bool:
	return MeView.sees_built(ex, int(b.x) + int(b.w) / 2, int(b.y) + int(b.h) / 2)

## The hero: an orange diamond (grey when knocked out), in its exact colour over everything below it.
## MP-VIEW (shared world): every present hero, each in its owner's colour (grey when down); the others first,
## a little smaller and without the halo, then mine (the view's `me`) on top with the halo.
static func draw_hero(o, v, sim) -> void:
	var ppt: float = v.ppt
	var hs := maxf(HERO_MIN_PX, ppt * 1.2)     # integ4: never the old 5 px speck at far zooms
	var hh := hs + HERO_HALO_PX
	if is_mp(sim):
		_draw_heroes_mp(o, v, sim, hs, hh)
		return
	if not MeView.present(sim, 0):
		return   # SPACE: my hero is on another planet
	var hp: Vector2 = v.tile_pos_to_screen(sim.hero_x / float(Defs.SUB), sim.hero_y / float(Defs.SUB))
	o.draw_set_transform(hp, 0.0, Vector2(hh, hh))
	o.draw_colored_polygon(_hero_poly, Color(1.0, 0.96, 0.85))   # light halo: reads on dark forest and on water
	o.draw_set_transform(hp, 0.0, Vector2(hs, hs))
	o.draw_colored_polygon(_hero_poly, Color(0.5, 0.5, 0.5) if sim.hero_down > 0 else Color(1.0, 0.55, 0.15))
	o.draw_polyline(_hero_line, Color(0.1, 0.06, 0.04), 2.0 / hs)
	o.draw_set_transform(Vector2.ZERO)

const OTHER_HERO_K := 0.75   # MP: another player's diamond, relative to mine

static func _draw_heroes_mp(o, v, sim, hs: float, hh: float) -> void:
	var me := me_of(v)
	var n: int = sim.players.size()
	var ex = sim_explore(sim, me)
	for pass_mine in 2:
		for pid in n:
			if (pid == me) != (pass_mine == 1) or not MeView.present(sim, pid):
				continue
			var hx: int
			var hy: int
			var down: int
			if pid == 0:                        # player 0: the compat fields (live between steps)
				hx = sim.hero_x
				hy = sim.hero_y
				down = sim.hero_down
			else:
				var h = sim.players[pid].hero
				hx = h.x
				hy = h.y
				down = h.down
			if pid != me and not MeView.sees_live(ex, hx / Defs.SUB, hy / Defs.SUB):
				continue                        # PvP fog: a rival hero only inside my live vision
			var hp: Vector2 = v.tile_pos_to_screen(hx / float(Defs.SUB), hy / float(Defs.SUB))
			var s := hs if pass_mine == 1 else hs * OTHER_HERO_K
			if pass_mine == 1:
				o.draw_set_transform(hp, 0.0, Vector2(hh, hh))
				o.draw_colored_polygon(_hero_poly, Color(1.0, 0.96, 0.85))
			o.draw_set_transform(hp, 0.0, Vector2(s, s))
			o.draw_colored_polygon(_hero_poly, Color(0.5, 0.5, 0.5) if down > 0 else MeView.color(sim, pid))
			o.draw_polyline(_hero_line, Color(0.1, 0.06, 0.04), 2.0 / s)
	o.draw_set_transform(Vector2.ZERO)

# --- Waypoint marks (static: shared with the minimap) ----------------------------------------

## Pixel-art bitmaps ('#' INK outline, 'o' fill = the waypoint colour, 'h' light highlight, 's' shade,
## '.' clear). The pin's tip is the bottom row's middle pixel; it sits on the waypoint's tile centre.
const WP_PIN := ["..#####..", ".#hhooo#.", "#hhooooo#", "#hoooooo#", "#oooooos#", "#oooooos#",
	".#oooss#.", "..#oos#..", "..#oos#..", "...#o#...", "...#s#...", "....#...."]
const WP_PIN_SMALL := ["..###..", ".#hoo#.", "#hoooo#", "#ooooo#", "#oooos#", ".#oos#.", "..#o#..",
	"..#s#..", "...#..."]
const WP_DISC := ["..###..", ".#hoo#.", "#hoooo#", "#ooooo#", "#oooos#", ".#oss#.", "..###.."]
const _WP_SMALL_SIZE := Vector2(7, 9)
## lane qol-wp: the Home / Capital marker (auto "home"): a little house on a post, same size and tip as the
## pin / small pin (so pin_rect and the hit test hold). 'o' roof = the waypoint colour, 'w' wall, 'd' door.
const WP_HOME := ["....#....", "...#o#...", "..#hoo#..", ".#hooos#.", "#hooooos#", "#########",
	".#wwwww#.", ".#wwdww#.", ".#wwdww#.", ".#######.", "...#s#...", "....#...."]
const WP_HOME_SMALL := ["...#...", "..#o#..", ".#hoo#.", "#hooos#", "#######", ".#wdw#.", ".#wdw#.",
	".#####.", "...#..."]
## Letters (v0.2.0): a courier's envelope ('o' body = the SENDER's colour, 'h' the light flap above the V, '#' INK
## outline and V flap line, 's' shade), map and minimap size; drawn centred on the courier.
const WP_ENV := ["#########", "##hhhhh##", "#o#hhh#o#", "#oo#h#oo#", "#ooo#ooo#", "#oooooss#", "#########"]
const WP_ENV_SMALL := ["#######", "##hhh##", "#o#h#o#", "#oo#os#", "#######"]
## The sender-colony marker: the envelope on a post ('d' post wood), the same size and tip as the pin / small
## pin (pin_rect, the label rule and the tip-on-tile-centre placement hold).
const WP_LETTER := ["#########", "##hhhhh##", "#o#hhh#o#", "#oo#h#oo#", "#ooo#ooo#", "#oooooss#", "#########",
	"...#d#...", "...#d#...", "...#d#...", "...#d#...", "....#...."]
const WP_LETTER_SMALL := ["#######", "##hhh##", "#o#h#o#", "#oo#os#", "#######", "..#d#..", "..#d#..",
	"..#d#..", "...#..."]
const _SRC_ENV := 10                            # _wp_src index of each letters bitmap's fill (+ 1 = its ink layer)
const _SRC_ENV_SMALL := 12
const _SRC_LETTER := 14
const _SRC_LETTER_SMALL := 16
## List glyphs ('#' ink, y / r / w = pencil wood, eraser, lead): eye, pencil.
const WP_EYE := ["....###....", "..##...##..", ".#..###..#.", "#..#####..#", ".#..###..#.", "..##...##..",
	"....###...."]
const WP_PENCIL := [".......##", "......#rr", ".....#yy#", "....#yy#.", "...#yy#..", "..#yy#...", ".#ww#....",
	".#w#.....", ".##......"]
const WP_LABEL_COL := Color("#fbf1d8")          # P.UI_TEXT_LIGHT on the HUD's outlined pixel font
static var _wp_tex: ImageTexture
static var _wp_src: Array = []                  # Rect2: pin fill, pin ink, small fill, small ink, disc fill, disc ink,
                                                # home fill, home ink, small home fill, small home ink (lane qol-wp),
                                                # then letters: envelope, small envelope, marker, small marker (_SRC_*)
static var _wp_cols: Array = []                 # Color per Explore.WP_COLORS (parsed once)
static var _glyphs: Array = []                  # ImageTexture: eye, eye hover, eye shut, eye shut hover, pencil, pencil hover
## Minimap edge arrow: unit triangle, base on x = 0, tip at x = 1 (drawn with a transform).
static var _wp_arrow_poly := PackedVector2Array([Vector2(1, 0), Vector2(0, -0.8), Vector2(0, 0.8)])
static var _wp_arrow_line := PackedVector2Array([Vector2(1, 0), Vector2(0, -0.8), Vector2(0, 0.8), Vector2(1, 0)])

## One atlas for every waypoint mark: per bitmap a white fill mask (tinted by the colour) and its ink /
## highlight layer drawn over it untinted. Built once.
static func _wp_atlas() -> ImageTexture:
	if _wp_tex != null:
		return _wp_tex
	var bms := [WP_PIN, WP_PIN_SMALL, WP_DISC, WP_HOME, WP_HOME_SMALL, WP_ENV, WP_ENV_SMALL, WP_LETTER, WP_LETTER_SMALL]
	var iw := 0
	for bm in bms:
		iw += 2 * (String(bm[0]).length() + 1)
	var img := Image.create(iw, WP_PIN.size(), false, Image.FORMAT_RGBA8)
	var x := 0
	_wp_src.clear()
	for bm in bms:
		var bw := String(bm[0]).length()
		for yy in bm.size():
			var row: String = bm[yy]
			for xx in bw:
				var ch := row[xx]
				if ch == ".":
					continue
				if ch != "#":
					img.set_pixel(x + xx, yy, Color.WHITE)
				var oc := Color(0, 0, 0, 0)
				if ch == "#":
					oc = P.INK
				elif ch == "h":
					oc = Color(P.WHITE, 0.55)
				elif ch == "s":
					oc = Color(P.INK, 0.3)
				elif ch == "w":
					oc = P.PARCHMENT[3]
				elif ch == "d":
					oc = P.WOOD[1]
				if oc.a > 0.0:
					img.set_pixel(x + bw + 1 + xx, yy, oc)
		_wp_src.append(Rect2(x, 0, bw, bm.size()))
		_wp_src.append(Rect2(x + bw + 1, 0, bw, bm.size()))
		x += 2 * (bw + 1)
	_wp_tex = ImageTexture.create_from_image(img)
	return _wp_tex

static func _wp_color(i: int) -> Color:
	if _wp_cols.is_empty():
		for h in Explore.WP_COLORS:
			_wp_cols.append(Color(h))
	return _wp_cols[posmod(i, _wp_cols.size())]

## The list's eye / pencil glyphs (1 px clear border = a bigger click target). Built once.
static func _glyph(i: int) -> ImageTexture:
	if _glyphs.is_empty():
		for g in 6:
			var hover := g % 2 == 1
			var shut := g == 2 or g == 3
			var bm: Array = WP_PENCIL if g >= 4 else WP_EYE
			var ink: Color = P.ROOF[1] if hover else P.UI_TEXT
			var img := Image.create(String(bm[0]).length() + 2, bm.size() + 2, false, Image.FORMAT_RGBA8)
			for yy in bm.size():
				var row: String = bm[yy]
				for xx in row.length():
					var ch := row[xx]
					var c := Color(0, 0, 0, 0)
					if ch == "#":
						c = Color(ink, 0.35 if shut else 1.0)
					elif ch == "y":
						c = P.WHEAT[2]
					elif ch == "r":
						c = P.BERRY[2]
					elif ch == "w":
						c = P.SAND[3]
					if c.a > 0.0:
						img.set_pixel(xx + 1, yy + 1, c)
			if shut:                            # slash, bottom left to top right
				var h := img.get_height()
				for t in h:
					img.set_pixel(2 + t, h - 1 - t, ink)
			_glyphs.append(ImageTexture.create_from_image(img))
	return _glyphs[i]

## A big pin's screen rect for tip point p (its tip pixel's bottom centre on p), `s` px per pin pixel.
static func pin_rect(p: Vector2, s: float) -> Rect2:
	var sz := Vector2(String(WP_PIN[0]).length(), WP_PIN.size())
	return Rect2((p - Vector2(sz.x * 0.5, sz.y) * s).round(), sz * s)

## Waypoint marks (sim/explore.gd waypoints), shared by the map and the minimap; draw_marks calls it after
## the buildings and dots, before the hero (the hero stays on top). Each visible waypoint = a pixel-art
## map pin in its colour (INK outline, light highlight) whose tip sits on the tile centre; px = screen px
## per pin pixel. labels: the name right of the pin (the HUD's outlined pixel font at px). edge (the
## minimap: a rect with area) = smaller pins, and waypoints outside the rect become a disc pinned to its
## edge (arrow tip ~4 px inside) with an arrow pointing outward along the ray from the rect's centre, the
## shortest way round the wrap (Explore.wp_offset from v.mcx / v.mcy). Nothing is allocated per call.
static func draw_waypoints(o, v, sim, labels: bool = false, px: int = 1, edge: Rect2 = Rect2(), label_k: int = 0) -> void:
	_wp_taken.clear()                         # before the early out: draw_letters' names test against this call's boxes
	var ex = sim_explore(sim, me_of(v) if is_mp(sim) else 0)
	if ex == null or ex.waypoints.is_empty():
		return
	var tex := _wp_atlas()
	var s := float(maxi(1, px))
	var small := edge.has_area()
	var fsrc: Rect2 = _wp_src[2 if small else 0]
	var osrc: Rect2 = _wp_src[3 if small else 1]
	var half := Vector2(fsrc.size.x * 0.5, fsrc.size.y) * s
	var view := Rect2(-1e9, -1e9, 2e9, 2e9)
	if o is Control:
		view = Rect2(Vector2.ZERO, (o as Control).size).grow(fsrc.size.y * s)
	var font: Font = null
	var fs := 0
	var lk := maxi(maxi(1, px), label_k)      # label font scale: the HUD scale on the map (V-14), else the pin's
	if labels and not small:
		font = GameTheme.get_theme(lk).get_font(&"font", &"HudLabel")
		fs = PixelFont.size_for(lk)
	var centre := edge.get_center()
	for w in ex.waypoints:
		if w.hidden:
			continue
		var col := _wp_color(int(w.color))
		var home: bool = w.auto == "home"     # lane qol-wp: the house glyph
		var p: Vector2
		if small:
			var off: Vector2 = Explore.wp_offset(v.mcx, v.mcy, w) * float(v.ppt)
			p = centre + off
			if not edge.has_point(p):
				_draw_wp_edge(o, tex, centre, off, edge, col, s)
				continue
		else:
			p = v.tile_pos_to_screen(float(w.x) + 0.5, float(w.y) + 0.5)
			if not view.has_point(p):
				continue
		var r := Rect2((p - half).round(), fsrc.size * s)
		if home:
			var hi := 8 if small else 6
			o.draw_texture_rect_region(tex, r, _wp_src[hi], col)
			o.draw_texture_rect_region(tex, r, _wp_src[hi + 1], Color.WHITE)
		else:
			o.draw_texture_rect_region(tex, r, fsrc, col)
			o.draw_texture_rect_region(tex, r, osrc, Color.WHITE)
		if font != null:     # caps (7 font px) centred on the pin's head (head centre ~ 3.5 pin px down)
			var at := _wp_label_at(r, String(w.name), font, fs, float(lk), s)
			o.draw_string(font, at, w.name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, WP_LABEL_COL)

## Lane polish (10c): name boxes drawn this call (reused) and name widths (name -> [font size, width]).
static var _wp_taken: Array[Rect2] = []

## v0.2.1 polish (ui/map_overlays.gd): the waypoint name boxes drawn last frame, in _overlay's coordinates, and
## where _overlay sits on screen. The cursor label slides off them. Read only; the array is not copied.
func wp_label_boxes() -> Array[Rect2]:
	return _wp_taken

func overlay_origin() -> Vector2:
	return _overlay.global_position if _overlay != null else Vector2.ZERO
static var _wp_name_w := {}

## Lane polish (10c): where a waypoint's name goes (baseline start): right of its pin as before, unless that box
## overlaps a name drawn earlier this call ("QA camp" on "Home" when zoomed out); then left of the pin, a line
## under, a line over; all taken = right of the pin. The box is taken either way.
static func _wp_label_at(r: Rect2, nm: String, font: Font, fs: int, lk: float, s: float) -> Vector2:
	var c = _wp_name_w.get(nm)
	if c == null or int(c[0]) != fs:
		c = [fs, font.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x]
		_wp_name_w[nm] = c
	var w: float = c[1]
	var base := roundf(r.position.y + 3.5 * s + 3.5 * lk)
	var h := 8.0 * lk                    # caps (7 font px) + a px
	var right := r.end.x + 2.0 * lk
	var spots: Array = [Vector2(right, base), Vector2(r.position.x - 2.0 * lk - w, base), Vector2(right, base + h + lk),
		Vector2(right, base - h - lk)]
	var pick: Vector2 = spots[0]
	for sp: Vector2 in spots:
		var ok := true
		for t: Rect2 in _wp_taken:
			if t.intersects(Rect2(sp.x, sp.y - 7.0 * lk, w, h).grow(lk)):
				ok = false
				break
		if ok:
			pick = sp
			break
	_wp_taken.append(Rect2(pick.x, pick.y - 7.0 * lk, w, h))
	return pick

## Minimap: an off-rect waypoint as a disc on the edge (inset so the arrow's tip is ~4 px inside) and an
## arrow pointing along `off` (the waypoint's offset from the rect centre c, in screen px).
## src: the _wp_src fill index of the bitmap on the edge (4 = the disc; letters marks pass _SRC_ENV_SMALL).
static func _draw_wp_edge(o, tex: Texture2D, c: Vector2, off: Vector2, edge: Rect2, col: Color, s: float, src: int = 4) -> void:
	var dsrc: Rect2 = _wp_src[src]
	var r := dsrc.size.x * s * 0.5
	var al := 4.0 * s + 1.0                # arrow length (5 px at 720p)
	var inset := 4.0 + al + r + 1.0
	var hx := maxf(1.0, edge.size.x * 0.5 - inset)
	var hy := maxf(1.0, edge.size.y * 0.5 - inset)
	var t := minf(hx / maxf(absf(off.x), 0.001), hy / maxf(absf(off.y), 0.001))
	var q := c + off * t
	var dn := off.normalized()
	var dr := Rect2((q - dsrc.size * s * 0.5).round(), dsrc.size * s)   # centred on q (the disc: q - (r, r) as before)
	o.draw_set_transform(q + dn * (r + 0.5), dn.angle(), Vector2(al, al))
	o.draw_colored_polygon(_wp_arrow_poly, col)
	o.draw_polyline(_wp_arrow_line, P.INK, 1.0 / al)
	o.draw_set_transform(Vector2.ZERO)
	o.draw_texture_rect_region(tex, dr, dsrc, col)
	o.draw_texture_rect_region(tex, dr, _wp_src[src + 1], Color.WHITE)

# --- Letters (v0.2.0, multiplayer only; static: shared with the minimap) ------------------------

static var _courier_buf: Array = []             # courier_icons scratch for draw_letters (reused every call)
static var _lm_id := 0                          # marks cache key: the Letters object's instance id, its version,
static var _lm_ver := -1                        # its marks_list size and the pid it was made for
static var _lm_n := -1
static var _lm_me := -1
static var _lm_marks: Array = []                # sim.letters.marks(me) at that key: {from, x, y}
static var _lm_cols: Array = []                 # the sender's colour per mark
static var _lm_names: Array = []                # "Sam's colony" per mark

## The couriers I may see, for the map, the minimap and tests: clears `out`, fills it with [Vector2 tile pos
## (sim.letters.courier_pos at float(sim.tick)), Color sender colour] pairs and returns the count. Fog (PvP,
## the rule for every other player's walking units): my own couriers always; another sender's only where
## MeView.sees_live(ex, tile) (ex = MY explore). No letters yet (sim.letters null) = one null check.
static func courier_icons(sim, me: int, ex, out: Array) -> int:
	out.clear()
	var lt = CourierLayer.letters_of(sim)
	if lt == null or lt.couriers.is_empty():
		return 0
	var tf := float(sim.tick)
	for c in lt.couriers:
		var pr: Array = lt.courier_pos(c, tf)
		var p: Vector2 = pr[0]
		var pid := int(c.pid)
		if pid != me and not MeView.sees_live(ex, floori(p.x), floori(p.y)):
			continue
		out.append([p, MeView.color(sim, pid)])
	return out.size()

## sim.letters.marks(me) with each sender's colour and "<name>'s colony" label, rebuilt only when the letters
## object, its version, its marks count or `me` changes (no per-frame allocation). Returns the mark count.
static func _letter_marks(sim, lt, me: int) -> int:
	var id: int = lt.get_instance_id()
	var ver := int(lt.version)
	var n: int = lt.marks_list.size()
	if id == _lm_id and ver == _lm_ver and n == _lm_n and me == _lm_me:
		return _lm_marks.size()
	_lm_id = id
	_lm_ver = ver
	_lm_n = n
	_lm_me = me
	_lm_marks = lt.marks(me)
	_lm_cols.clear()
	_lm_names.clear()
	for m in _lm_marks:
		var fp := int(m.from)
		_lm_cols.append(MeView.color(sim, fp))
		_lm_names.append(MeView.label(sim, fp) + "'s colony")
	return _lm_marks.size()

## Letters on the map / minimap (draw_marks calls it after the waypoints, before the hero): each sender-colony
## mark (sim.letters.marks(me)) as the envelope-on-a-post pin in the sender's colour, tip on the sender's home
## tile, named like a waypoint ("Sam's colony", labels only); then every courier I may see (courier_icons) as an
## envelope in the sender's colour centred on it. edge (the minimap: a rect with area) = the small bitmaps, and
## a mark outside the rect = the small envelope pinned to its edge with an arrow (as waypoints do). Zero work
## beyond one null check until the first letter, and two is_empty checks while there are no couriers or marks.
static func draw_letters(o, v, sim, me: int, ex, labels: bool = false, px: int = 1, edge: Rect2 = Rect2(), label_k: int = 0) -> void:
	var lt = CourierLayer.letters_of(sim)
	if lt == null:
		return
	var nmk := 0
	if not lt.marks_list.is_empty():
		nmk = _letter_marks(sim, lt, me)
	if nmk == 0 and lt.couriers.is_empty():
		return
	var tex := _wp_atlas()
	var s := float(maxi(1, px))
	var small := edge.has_area()
	var view := Rect2(-1e9, -1e9, 2e9, 2e9)
	if small:
		view = edge
	elif o is Control:
		view = Rect2(Vector2.ZERO, (o as Control).size).grow(float(WP_LETTER.size()) * s)
	if nmk > 0:
		var fi := _SRC_LETTER_SMALL if small else _SRC_LETTER
		var fsrc: Rect2 = _wp_src[fi]
		var osrc: Rect2 = _wp_src[fi + 1]
		var half := Vector2(fsrc.size.x * 0.5, fsrc.size.y) * s
		var font: Font = null
		var fs := 0
		var lk := maxi(maxi(1, px), label_k)
		if labels and not small:
			font = GameTheme.get_theme(lk).get_font(&"font", &"HudLabel")
			fs = PixelFont.size_for(lk)
		var centre := edge.get_center()
		for i in nmk:
			var m: Dictionary = _lm_marks[i]
			var col: Color = _lm_cols[i]
			var p: Vector2
			if small:
				var off: Vector2 = Explore.wp_offset(v.mcx, v.mcy, m) * float(v.ppt)
				p = centre + off
				if not edge.has_point(p):
					_draw_wp_edge(o, tex, centre, off, edge, col, s, _SRC_ENV_SMALL)
					continue
			else:
				p = v.tile_pos_to_screen(float(m.x) + 0.5, float(m.y) + 0.5)
				if not view.has_point(p):
					continue
			var r := Rect2((p - half).round(), fsrc.size * s)
			o.draw_texture_rect_region(tex, r, fsrc, col)
			o.draw_texture_rect_region(tex, r, osrc, Color.WHITE)
			if font != null:
				var nm: String = _lm_names[i]
				var at := _wp_label_at(r, nm, font, fs, float(lk), s)
				o.draw_string(font, at, nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, WP_LABEL_COL)
	var n := courier_icons(sim, me, ex, _courier_buf)
	if n == 0:
		return
	var ei := _SRC_ENV_SMALL if small else _SRC_ENV
	var esrc: Rect2 = _wp_src[ei]
	var eink: Rect2 = _wp_src[ei + 1]
	var eh := esrc.size * s * 0.5
	for i in n:
		var it: Array = _courier_buf[i]
		var tp: Vector2 = it[0]
		var p: Vector2 = v.tile_pos_to_screen(tp.x, tp.y)
		if not view.has_point(p):
			continue
		var r := Rect2((p - eh).round(), esrc.size * s)
		o.draw_texture_rect_region(tex, r, esrc, it[1])
		o.draw_texture_rect_region(tex, r, eink, Color.WHITE)

# --- Civ hover note (lane worldview) ------------------------------------------------------------

var civ_hover_override = null       # Vector2: tests / tools stand in for the mouse (null = the real mouse)
var _civ_tip_ui: Control
var _civ_tip_box: PanelContainer
var _civ_tip_label: Label
var _civ_tip_sid := -1
var _civ_tip_seen := -2             # the mark's seen tick the text was made from

## The civ layer's hover note look: GameTooltip parchment + the pixel font, above everything on the map.
func _build_civ_tip() -> void:
	_civ_tip_ui = Control.new()
	_civ_tip_ui.name = "CivTipUI"
	_civ_tip_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_civ_tip_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.apply(_civ_tip_ui)
	add_child(_civ_tip_ui)
	_civ_tip_box = PanelContainer.new()
	_civ_tip_box.name = "CivTip"
	_civ_tip_box.theme_type_variation = &"GameTooltip"
	_civ_tip_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_civ_tip_box.visible = false
	_civ_tip_ui.add_child(_civ_tip_box)
	_civ_tip_label = Label.new()
	GameTheme.set_font(_civ_tip_label, 1)
	_civ_tip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_civ_tip_box.add_child(_civ_tip_label)

func _update_civ_tip() -> void:
	if _civ_tip_box == null or sim == null:
		return
	var sp: Vector2 = civ_hover_override if civ_hover_override != null else get_viewport().get_mouse_position()
	var inside := civ_hover_override != null or get_viewport_rect().has_point(sp)
	var m: Dictionary = CivMarks.mark_at(self, sim, sp, _wp_px() + 1) if inside else {}
	var sid := int(m.get("sid", -1))
	if sid != _civ_tip_sid or (sid >= 0 and int(m.seen) != _civ_tip_seen):
		_civ_tip_sid = sid
		_civ_tip_seen = int(m.get("seen", -2))
		var line: String = CivMarks.note(sim, m, me) if sid >= 0 else ""
		if sid >= 0 and m.known and not m.ruins:      # war-l2: how many of that nation could fight
			var fit := CivHosts.strength_line(sim, me, int(m.civ))
			line += "\n" + fit if fit != "" else ""
		GameTheme.set_note(_civ_tip_label, line)
	var show := sid >= 0
	if _civ_tip_box.visible != show:
		_civ_tip_box.visible = show
	if show:
		GameTheme.place_note(_civ_tip_box, sp, get_viewport_rect().size)

## The note shown now ("" when none). Tests / tools.
func civ_tip_text() -> String:
	return GameTheme.note_text(_civ_tip_label) if _civ_tip_box != null and _civ_tip_box.visible else ""

