extends CanvasLayer
## The warm colour grade + day/night tint + point lights over the world (layer 5: above the world,
## below the HUD). Lights are world-space Node2Ds (campfires) converted to viewport px every frame,
## with a little flicker. `set_day_time(t)` takes the sim's day fraction (0 = midnight, 0.5 = noon).

const P = preload("res://game/art/palette.gd")
const MAX_LIGHTS := 32

var rect: ColorRect
var mat: ShaderMaterial
var day_time := 0.45
var warmth := 1.0
var keyed_on := false        # v0.2.4 LV-E: light the level art's KEYED colours at night (a caller with level sprites sets it)
var _lights: Array = []      # [Node2D, radius world px, strength, flicker]
var _t := 0.0
var _last_time := NAN
var _last_keyed := false
var _last_zoom := NAN
var _last_warmth := NAN
var _last_size := Vector2(-1, -1)
var _last_count := -1

## v0.2.4 LV-E: the KEYED colours and what grade.gdshader's keyed() precomputes from them (shared with
## night_overlay.gd). The floors are proofs, not tuning: exact mode needs every channel within 0.025 of a key, so the
## pixel's brightest channel is >= max(key) - 0.025; the window mode needs luma >= lk - 0.18 and chroma within 0.09,
## so its brightest channel is >= (lk - 0.18) * (max(key) / lk - 0.09). Below the lowest floor nothing can match.
static func set_keys(m: ShaderMaterial) -> void:
	var keys := PackedVector3Array()
	var ch := PackedVector3Array()
	var lum := PackedFloat32Array()
	var fx := 1.0
	var fs := 1.0
	for k: Color in P.KEYED:
		var v := Vector3(k.r, k.g, k.b)
		var lk := maxf(0.299 * k.r + 0.587 * k.g + 0.114 * k.b, 0.05)
		var mk := maxf(k.r, maxf(k.g, k.b))
		keys.append(v)
		ch.append(v / lk)
		lum.append(lk)
		fx = minf(fx, mk - 0.025)
		fs = minf(fs, maxf(lk - 0.18, 0.0) * maxf(mk / lk - 0.09, 0.0))
	m.set_shader_parameter("keys", keys)
	m.set_shader_parameter("key_ch", ch)
	m.set_shader_parameter("key_l", lum)
	m.set_shader_parameter("key_floor_x", fx - 0.002)
	m.set_shader_parameter("key_floor_s", fs - 0.002)

func _ready() -> void:
	layer = 5
	rect = ColorRect.new()
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	mat = ShaderMaterial.new()
	mat.shader = load("res://game/art/grade.gdshader")
	mat.set_shader_parameter("light_col", P.GLOW)
	set_keys(mat)                      # v0.2.4 LV-E: KEYED colours (level art) glow at night once keyed_on is set
	rect.material = mat
	add_child(rect)

func add_light(node: Node2D, radius: float, strength: float = 1.0, flicker: float = 0.08) -> void:
	_lights.append([node, radius, strength, flicker])

func clear_lights() -> void:
	_lights.clear()

func set_day_time(t: float) -> void:
	day_time = fposmod(t, 1.0)

## Key frames over the day fraction: [t, tint, darkness].
static func curve(t: float) -> Array:
	var keys := [
		[0.00, P.TINT_NIGHT, 0.78], [0.20, P.TINT_NIGHT, 0.74], [0.27, P.TINT_DAWN, 0.22],
		[0.33, P.TINT_DAY, 0.0], [0.66, P.TINT_DAY, 0.0], [0.74, P.TINT_DUSK, 0.18],
		[0.81, P.TINT_NIGHT, 0.72], [1.00, P.TINT_NIGHT, 0.78]]
	for i in keys.size() - 1:
		var a: Array = keys[i]
		var b: Array = keys[i + 1]
		if t <= b[0]:
			var k: float = (t - a[0]) / maxf(b[0] - a[0], 0.0001)
			k = k * k * (3.0 - 2.0 * k)
			return [(a[1] as Color).lerp(b[1], k), lerpf(a[2], b[2], k)]
	return [P.TINT_NIGHT, 0.78]

func _process(delta: float) -> void:
	_t += delta
	if day_time != _last_time or keyed_on != _last_keyed:
		_last_time = day_time
		_last_keyed = keyed_on
		var c := curve(day_time)
		var tint: Color = c[0]
		var dark: float = c[1]
		mat.set_shader_parameter("tint", tint.lerp(Color.WHITE, 0.55 if dark < 0.3 else 0.0))
		mat.set_shader_parameter("darkness", dark)
		mat.set_shader_parameter("keyed_on", 1 if keyed_on and dark > 0.01 else 0)
	var vs := get_viewport().get_visible_rect().size
	var ct := get_viewport().get_canvas_transform()
	var zoom := ct.get_scale().x
	if zoom != _last_zoom:
		_last_zoom = zoom
		mat.set_shader_parameter("key_exact", 1.0 if zoom >= 0.99 else 0.0)
		mat.set_shader_parameter("win_px", zoom)
	if warmth != _last_warmth:
		_last_warmth = warmth
		mat.set_shader_parameter("warmth", warmth)
	if vs != _last_size:
		_last_size = vs
		mat.set_shader_parameter("view_size", vs)
	if _lights.is_empty() and _last_count == 0:
		return
	var arr := PackedVector4Array()
	var i := 0
	for L in _lights:
		var n: Node2D = L[0]
		if not is_instance_valid(n) or not n.is_visible_in_tree():
			continue
		var p: Vector2 = ct * n.global_position
		var r: float = L[1] * zoom
		if p.x < -r or p.y < -r or p.x > vs.x + r or p.y > vs.y + r:
			continue
		var fl: float = L[3] * (sin(_t * 11.0 + i * 3.1) * 0.5 + sin(_t * 17.3 + i) * 0.5)
		arr.append(Vector4(p.x, p.y, r * (1.0 + fl * 0.5), clampf(L[2] * (1.0 + fl), 0.0, 1.0)))
		i += 1
		if i >= MAX_LIGHTS:
			break
	if i > 0:
		arr.resize(MAX_LIGHTS)
		mat.set_shader_parameter("lights", arr)
	if i != _last_count:
		_last_count = i
		mat.set_shader_parameter("light_count", i)
