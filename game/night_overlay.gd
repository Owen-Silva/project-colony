extends CanvasLayer
## Day/night darkness, light around campfires / the hero / shelters, and storm rain.
## Visual only: reads the sim, never writes it.
##  - "mask" (default): ONE full-screen ColorRect with night.gdshader (darkness with soft light
##    holes, up to MAX_LIGHTS, + procedural rain streaks). Cost: one full-screen fragment pass.
##  - "2d" (--lights=2d, kept for measuring): CanvasModulate + one PointLight2D per light in the
##    world canvas; rain still comes from the shader rect.

const Defs = preload("res://sim/defs.gd")
const TileArt = preload("res://game/tile_art.gd")
const MAX_LIGHTS := 32
const FIRE_STRENGTH := 1.0
const HERO_LIGHT_TILES := 3.5
const SHELTER_LIGHT_TILES := 1.8

var mode := "mask"
var rect: ColorRect
var mat: ShaderMaterial
var darkness := 0.0
var rain := 0.0
var light_count := 0             # lights drawn last frame (debug/bench)

var _world_root: Node2D
var _modulate: CanvasModulate
var _plights: Array = []
var _light_tex: Texture2D

func setup(world_root: Node2D, p_mode: String) -> void:
	layer = 1
	mode = p_mode
	_world_root = world_root
	rect = ColorRect.new()
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	mat = ShaderMaterial.new()
	mat.shader = load("res://game/night.gdshader")
	rect.material = mat
	add_child(rect)
	if mode == "2d":
		_modulate = CanvasModulate.new()
		world_root.add_child(_modulate)
		_light_tex = TileArt.build_light(128)

## How dark it is (0 day .. 1 night) at a time of day: dusk fades in from 40 s before nightfall,
## dawn fades out over the last 25 s of night and the first 15 s of day.
static func darkness_at(t: int) -> float:
	var n := Defs.NIGHT_START
	var d := Defs.DAY_TICKS
	var dusk0 := n - 30 * 40
	var dusk1 := n + 30 * 10
	var dawn0 := d - 30 * 25
	if t < 30 * 15:
		return 0.35 * (1.0 - t / (30.0 * 15.0))
	if t < dusk0:
		return 0.0
	if t < dusk1:
		return smoothstep(0.0, 1.0, float(t - dusk0) / (dusk1 - dusk0))
	if t < dawn0:
		return 1.0
	return lerpf(1.0, 0.35, float(t - dawn0) / (d - dawn0))

## main: for tile_to_screen / zoom / camera. visible = false hides it (map view, title).
func update_frame(sim, main, delta: float, visible_now: bool) -> void:
	darkness = darkness_at(sim.day_time)
	var want_rain := 1.0 if sim.storm_t > 0 else 0.0
	rain = move_toward(rain, want_rain, delta * 0.5)       # ~2 s fade in/out
	rect.visible = visible_now and (darkness > 0.001 or rain > 0.001)
	var lights := _collect(sim, main) if visible_now and darkness > 0.001 else []
	light_count = lights.size()
	if mode == "2d":
		_update_2d(lights, main, visible_now)
		mat.set_shader_parameter("darkness", 0.0)
		mat.set_shader_parameter("light_count", 0)
	else:
		mat.set_shader_parameter("darkness", darkness)
		var arr := PackedVector4Array()
		arr.resize(MAX_LIGHTS)
		for i in lights.size():
			arr[i] = lights[i]
		mat.set_shader_parameter("lights", arr)
		mat.set_shader_parameter("light_count", lights.size())
	mat.set_shader_parameter("rain", rain)

## Lights in viewport px: (x, y, radius px, strength). Campfires first (they matter most).
func _collect(sim, main) -> Array:
	var out: Array = []
	var z: float = main.zoom
	var size: Vector2 = main.get_viewport().get_visible_rect().size
	var margin := Defs.LIGHT_RADIUS * Defs.TILE_PX * z
	var view := Rect2(Vector2(-margin, -margin), size + Vector2(margin, margin) * 2.0)
	for kind in ["campfire", "shelter"]:
		for b in sim.colony.buildings:
			if not b.done or b.kind != kind or out.size() >= MAX_LIGHTS - 1:
				continue
			var p: Vector2 = main.tile_to_screen(Vector2i(b.x, b.y))
			if kind == "shelter":
				p += Vector2(0.5, 0.5) * Defs.TILE_PX * z      # centre of the 2x2 footprint
			if not view.has_point(p):
				continue
			if kind == "campfire":
				out.append(Vector4(p.x, p.y, (Defs.LIGHT_RADIUS + 0.5) * Defs.TILE_PX * z, FIRE_STRENGTH))
			else:
				out.append(Vector4(p.x, p.y, SHELTER_LIGHT_TILES * Defs.TILE_PX * z, 0.55))
	if sim.hero_down == 0:
		var hp: Vector2 = main.screen_center() + Vector2(0, -3) * z
		out.append(Vector4(hp.x, hp.y, HERO_LIGHT_TILES * Defs.TILE_PX * z, 0.85))
	return out

func _update_2d(lights: Array, main, visible_now: bool) -> void:
	var dark := darkness if visible_now else 0.0
	_modulate.color = Color(1, 1, 1).lerp(Color(0.16, 0.18, 0.32), dark * 0.9)
	while _plights.size() < lights.size():
		var l := PointLight2D.new()
		l.texture = _light_tex
		l.color = Color(1.0, 0.78, 0.5)
		l.energy = 1.2
		_world_root.add_child(l)
		_plights.append(l)
	var z: float = main.zoom
	for i in _plights.size():
		var l: PointLight2D = _plights[i]
		l.visible = i < lights.size()
		if not l.visible:
			continue
		var v: Vector4 = lights[i]
		# viewport px -> world_root local px (camera centred)
		l.position = main.camera.position + (Vector2(v.x, v.y) - main.screen_center()) / z
		l.texture_scale = (v.z / z) * 2.0 / 128.0
		l.energy = 1.2 * v.w
