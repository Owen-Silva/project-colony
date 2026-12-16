extends RefCounted
## Citizens look (lane cit-view, plan phase 2 CIT-VIEW; DESIGN "People run themselves"): families are NUMBERED CREST
## COLOURS, never names. All drawn in code from the palette (P), Tiny Swords-style team colours, built lazily the
## first time citizens are on (nothing is built or drawn while the flag is off).
##   Tunics: every family member wears the family's crest colour. A palette swap in a tiny shader (one shared
##     ShaderMaterial per crest colour): the colonist / child / elder teal cloth ramp (P.CLOTH_TEAL) maps tone for
##     tone onto the crest ramp, so the cel shading stays; hue-matched, so mip levels (zoom < 1) recolour too.
##   Sash: the works crew (government workers) wear a brass sash over the tunic, shoulder to hip. Overlay frames made
##     from the real colonist / elder frames (the band only touches tunic pixels, so it follows every pose and bob);
##     game/citizen_view.gd keeps a child AnimatedSprite2D in step with its person (frame_changed signal, no polling).
##   Banner: a small pennant with the family number planted at the front-left corner of every building a family
##     owns (sites too). Petition: a sealed scroll. Plan ghost tint: the crest's light tone.
## Crest n (1, 2, ...) uses ramp (n - 1) % crests().size(); the number on the banner tells families apart past that.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const CitUi = preload("res://ui/cit_ui.gd")

## Crest ramps, dark -> light (4 tones, the cloth ramp's length), one per entry of ui/cit_ui.gd CRESTS (the one crest
## list: lane cit-view2). Tone 2 (the mid tone) is EXACTLY that crest's colour (CitUi.crest_color), so a family looks
## the same in the world as on the Government and People screens; tones 0, 1 and 3 are its palette ramp's neighbours
## (made darker / lighter where the ramp ends). No crest is the colonists' teal, so every family wears a material.
static var _crests: Array = []

static func crests() -> Array:
	if _crests.is_empty():
		for e: Array in CitUi.CRESTS:
			_crests.append(ramp_of(e[0], int(e[1])))
	return _crests

## Four tones round index k of palette ramp `pr`: [k-2, k-1, k, k+1]; past the dark end each step is the previous tone
## darkened by 0.3, past the light end the mid tone lightened by 0.35.
static func ramp_of(pr: Array, k: int) -> Array:
	var r: Array = [pr[k]]
	for j in [k - 1, k - 2]:
		r.push_front(pr[j] if j >= 0 else (r[0] as Color).darkened(0.3))
	r.append(pr[k + 1] if k + 1 < pr.size() else (pr[k] as Color).lightened(0.35))
	return r

const SASH := [P.BRASS[1], P.BRASS[2], P.BRASS[3]]   # dark edge, body, top highlight
const SASH_KINDS := ["colonist", "elder"]            # children are never crew
const BANNER_SIZE := Vector2i(14, 22)
const BANNER_ORIGIN := Vector2i(1, 21)               # the pole's foot
const PETITION_SIZE := Vector2i(11, 12)
const CLEAR := Color(0, 0, 0, 0)

## 3x5 digits (rows top -> bottom, bit 2 = left column).
const DIGITS := [
	[7, 5, 5, 5, 7], [2, 6, 2, 2, 7], [7, 1, 7, 4, 7], [7, 1, 3, 1, 7], [5, 5, 7, 1, 1],
	[7, 4, 7, 1, 7], [7, 4, 7, 5, 7], [7, 1, 1, 2, 2], [7, 5, 7, 5, 7], [7, 5, 7, 1, 7],
]

const TUNIC_SHADER := """
shader_type canvas_item;
// Lane cit-view: the family crest palette swap. Teal cloth (hue 150..218 deg, saturated) maps by luminance onto
// the crest ramp: the four cloth tones land exactly on the four crest tones; blends (mips, edges) in between.
uniform vec4 crest0 : source_color;
uniform vec4 crest1 : source_color;
uniform vec4 crest2 : source_color;
uniform vec4 crest3 : source_color;
uniform vec4 lums;   // luminance of the four cloth tones, dark -> light

float lum(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

// In fragment() COLOR already holds texture * modulate: keep the bare modulate from vertex() instead.
varying vec4 tint;

void vertex() {
	tint = COLOR;
}

void fragment() {
	vec4 t = texture(TEXTURE, UV);
	vec3 p = t.rgb;
	float mx = max(p.r, max(p.g, p.b));
	float mn = min(p.r, min(p.g, p.b));
	float ch = mx - mn;
	vec3 o = p;
	if (t.a > 0.0 && mx > 0.0 && ch / mx > 0.28 && p.r < mx - 0.5 * ch) {
		float h;
		if (mx == p.g) { h = 60.0 * ((p.b - p.r) / ch) + 120.0; }
		else if (mx == p.b) { h = 60.0 * ((p.r - p.g) / ch) + 240.0; }
		else { h = 0.0; }
		if (h > 150.0 && h < 218.0) {
			float l = lum(p);
			if (l <= lums.x) { o = crest0.rgb * (l / max(lums.x, 0.001)); }
			else if (l <= lums.y) { o = mix(crest0.rgb, crest1.rgb, (l - lums.x) / (lums.y - lums.x)); }
			else if (l <= lums.z) { o = mix(crest1.rgb, crest2.rgb, (l - lums.y) / (lums.z - lums.y)); }
			else if (l <= lums.w) { o = mix(crest2.rgb, crest3.rgb, (l - lums.z) / (lums.w - lums.z)); }
			else { o = crest3.rgb; }
		}
	}
	COLOR = vec4(o, t.a) * tint;
}
"""

static var _shader: Shader = null
static var _mats := {}          # ramp index -> ShaderMaterial
static var _shared: ShaderMaterial = null
static var _mat_ramp := {}      # per-crest ShaderMaterial -> its ramp index (shared_tunic's crest_i)
static var _banners := {}       # crest number -> ImageTexture
static var _sash := {}          # "<art instance id>:<kind>" -> SpriteFrames
static var _petition: ImageTexture = null

static func ramp_index(n: int) -> int:
	return posmod(n - 1, crests().size())

static func ramp(n: int) -> Array:
	return crests()[ramp_index(n)]

## The crest's mid tone (UI chips, tag swatches) and light tone (ghost tint).
static func color(n: int) -> Color:
	return ramp(n)[2]

static func light(n: int) -> Color:
	return ramp(n)[3]

static func _lum(c: Color) -> float:
	return c.r * 0.299 + c.g * 0.587 + c.b * 0.114

## The shared tunic material for crest n (one per ramp; every member of every family with that colour shares it).
static func tunic_material(n: int) -> ShaderMaterial:
	var i := ramp_index(n)
	if _mats.has(i):
		return _mats[i]
	if _shader == null:
		_shader = Shader.new()
		_shader.code = TUNIC_SHADER
	var m := ShaderMaterial.new()
	m.shader = _shader
	var r: Array = crests()[i]
	for k in 4:
		m.set_shader_parameter("crest%d" % k, r[k])
	var t: Array = P.CLOTH_TEAL
	m.set_shader_parameter("lums", Vector4(_lum(t[0]), _lum(t[1]), _lum(t[2]), _lum(t[3])))
	_mats[i] = m
	_mat_ramp[m] = i
	return m

## fs-draw: ONE material for every crest (the same TUNIC_SHADER math; the ramp picked per sprite by the instance
## uniform crest_i). A colonist wearing tunic_material(n) draws through it instead (game/colony_view.gd:
## use_parent_material under the y-sort, which carries this material), so crowds of mixed families batch into
## a few draw calls instead of one per crest change along the y-sort order. Same picture.
static func shared_tunic() -> ShaderMaterial:
	if _shared != null:
		return _shared
	var code := TUNIC_SHADER.replace("uniform vec4 crest0 : source_color;\nuniform vec4 crest1 : source_color;\n"
			+ "uniform vec4 crest2 : source_color;\nuniform vec4 crest3 : source_color;\n",
			"uniform vec4 ramps[%d] : source_color;\ninstance uniform int crest_i = 0;\n" % (crests().size() * 4))
	code = code.replace("void fragment() {\n", "void fragment() {\n\tvec4 crest0 = ramps[crest_i * 4];\n"
			+ "\tvec4 crest1 = ramps[crest_i * 4 + 1];\n\tvec4 crest2 = ramps[crest_i * 4 + 2];\n"
			+ "\tvec4 crest3 = ramps[crest_i * 4 + 3];\n")
	var sh := Shader.new()
	sh.code = code
	var m := ShaderMaterial.new()
	m.shader = sh
	var all: Array = []
	for r: Array in crests():
		for k in 4:
			all.append(r[k])
	m.set_shader_parameter("ramps", all)
	var tl: Array = P.CLOTH_TEAL
	m.set_shader_parameter("lums", Vector4(_lum(tl[0]), _lum(tl[1]), _lum(tl[2]), _lum(tl[3])))
	_shared = m
	return m

## The ramp index a per-crest tunic_material draws with (-1 = not a tunic material).
static func ramp_of_material(m) -> int:
	return int(_mat_ramp.get(m, -1)) if m != null else -1

## CPU twin of the shader (tests and shots check the mapping without a renderer).
static func tunic_rgb(n: int, c: Color) -> Color:
	var mx := maxf(c.r, maxf(c.g, c.b))
	var mn := minf(c.r, minf(c.g, c.b))
	var ch := mx - mn
	if c.a <= 0.0 or mx <= 0.0 or ch / mx <= 0.28 or c.r >= mx - 0.5 * ch:
		return c
	var h := 0.0
	if mx == c.g:
		h = 60.0 * ((c.b - c.r) / ch) + 120.0
	elif mx == c.b:
		h = 60.0 * ((c.r - c.g) / ch) + 240.0
	if h <= 150.0 or h >= 218.0:
		return c
	var t: Array = P.CLOTH_TEAL
	var r: Array = ramp(n)
	var l := _lum(c)
	var ls := [_lum(t[0]), _lum(t[1]), _lum(t[2]), _lum(t[3])]
	var o: Color
	if l <= ls[0]:
		o = r[0] * (l / maxf(ls[0], 0.001))
	elif l <= ls[1]:
		o = r[0].lerp(r[1], (l - ls[0]) / (ls[1] - ls[0]))
	elif l <= ls[2]:
		o = r[1].lerp(r[2], (l - ls[1]) / (ls[2] - ls[1]))
	elif l <= ls[3]:
		o = r[2].lerp(r[3], (l - ls[2]) / (ls[3] - ls[2]))
	else:
		o = r[3]
	return Color(o.r, o.g, o.b, c.a)

# --- Sash ------------------------------------------------------------------------------------------------------

static func _is_cloth(c: Color) -> bool:
	if c.a < 0.5:
		return false
	for t: Color in P.CLOTH_TEAL:
		if absf(c.r - t.r) < 0.01 and absf(c.g - t.g) < 0.01 and absf(c.b - t.b) < 0.01:
			return true
	return false

## The sash overlay for one frame: brass band shoulder (top-left) to hip (bottom-right) through the tunic's centre,
## painted only on tunic pixels; transparent elsewhere. Same size and origin as the frame.
static func sash_image(frame: Image) -> Image:
	var w := frame.get_width()
	var h := frame.get_height()
	var out := Px.img(w, h)
	var sx := 0
	var sy := 0
	var n := 0
	for y in h:
		for x in w:
			if _is_cloth(frame.get_pixel(x, y)):
				sx += x
				sy += y
				n += 1
	if n == 0:
		return out
	var cx := int(round(float(sx) / n))
	var cy := int(round(float(sy) / n))
	for y in h:
		for x in w:
			if not _is_cloth(frame.get_pixel(x, y)):
				continue
			var d := (x - cx) - (y - cy)
			if d == -2:
				out.set_pixel(x, y, SASH[2])
			elif d >= -1 and d <= 0:
				out.set_pixel(x, y, SASH[1])
			elif d == 1:
				out.set_pixel(x, y, SASH[0])
	return out

## SpriteFrames of sash overlays for a person kind ("colonist" / "elder"), same anim names, speeds and frame count
## as the art set's, packed into one small mipmapped texture. Built once per art set and kind.
static func sash_frames(art, kind: String) -> SpriteFrames:
	var key := "%d:%s" % [art.get_instance_id(), kind]
	if _sash.has(key):
		return _sash[key]
	var names: Array = []
	for a: String in art.anims:
		if a.begins_with(kind + "/"):
			names.append(a)
	names.sort()
	var cells: Array = []        # [anim short name, Image]
	var cw := 0
	var ch := 0
	for a: String in names:
		for f: String in art.anims[a]["frames"]:
			var im: Image = art.images[f]
			cells.append([a.substr(kind.length() + 1), sash_image(im)])
			cw = maxi(cw, im.get_width())
			ch = maxi(ch, im.get_height())
	var sf := SpriteFrames.new()
	sf.remove_animation(&"default")
	if cells.is_empty():
		_sash[key] = sf
		return sf
	var pad := 2
	var sheet := Px.img(cells.size() * (cw + pad), ch)
	for i in cells.size():
		var im: Image = cells[i][1]
		sheet.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(i * (cw + pad), 0))
	sheet.generate_mipmaps()
	var tex := ImageTexture.create_from_image(sheet)
	for i in cells.size():
		var an: String = cells[i][0]
		if not sf.has_animation(an):
			sf.add_animation(an)
			var src: Dictionary = art.anims[kind + "/" + an]
			sf.set_animation_speed(an, float(src["fps"]))
			sf.set_animation_loop(an, bool(src["loop"]))
		var at := AtlasTexture.new()
		at.atlas = tex
		var im: Image = cells[i][1]
		at.region = Rect2(i * (cw + pad), 0, im.get_width(), im.get_height())
		at.filter_clip = true
		sf.add_frame(an, at)
	_sash[key] = sf
	return sf

# --- Banner, petition scroll -----------------------------------------------------------------------------------

static func _digit(im: Image, d: int, x: int, y: int, c: Color) -> void:
	var rows: Array = DIGITS[clampi(d, 0, 9)]
	for r in 5:
		for k in 3:
			if (int(rows[r]) >> (2 - k)) & 1:
				im.set_pixel(x + k, y + r, c)

## The family banner: a wooden pole with a brass knob, a swallow-tailed pennant in the crest ramp and the family
## number on it (two digits max shown; 100+ shows its last two). Foot of the pole = BANNER_ORIGIN.
static func banner(n: int) -> ImageTexture:
	if _banners.has(n):
		return _banners[n]
	var im := Px.img(BANNER_SIZE.x, BANNER_SIZE.y)
	var r: Array = ramp(n)
	for y in range(3, 22):
		im.set_pixel(1, y, P.WOOD[3] if y < 21 else P.WOOD[1])
		im.set_pixel(2, y, P.WOOD[1])
	Px.rect(im, 1, 1, 2, 2, P.BRASS[3])
	im.set_pixel(2, 2, P.BRASS[1])
	# pennant 10 x 10 off the pole, a notch in the fly end
	for y in range(3, 13):
		for x in range(3, 13):
			if (x == 12 and y >= 6 and y <= 9) or (x == 11 and y >= 7 and y <= 8):
				continue                              # the swallowtail notch
			var tone: int = 2
			if y == 3:
				tone = 3
			elif y >= 11 or x == 3:
				tone = 1
			im.set_pixel(x, y, r[tone])
	var num := n % 100
	var ink: Color = P.WHITE if _lum(r[2]) < 0.55 else P.INK
	if num >= 10:
		_digit(im, num / 10, 4, 5, ink)
		_digit(im, num % 10, 8, 5, ink)
	else:
		_digit(im, num, 6, 5, ink)
	Px.outline(im, P.INK)
	var t := ImageTexture.create_from_image(im)
	_banners[n] = t
	return t

## A sealed scroll: parchment roll, brass rods, a red wax seal (an open petition).
static func petition_icon() -> ImageTexture:
	if _petition != null:
		return _petition
	var im := Px.img(PETITION_SIZE.x, PETITION_SIZE.y)
	Px.rect(im, 2, 2, 7, 8, P.PARCHMENT[3])
	Px.rect(im, 2, 8, 7, 1, P.PARCHMENT[1])
	for x in range(3, 8):
		im.set_pixel(x, 4, P.PARCHMENT[1])
		im.set_pixel(x, 6, P.PARCHMENT[1])
	Px.rect(im, 1, 1, 9, 1, P.BRASS[2])
	Px.rect(im, 1, 10, 9, 1, P.BRASS[1])
	Px.rect(im, 6, 7, 3, 3, P.BERRY[2])
	im.set_pixel(6, 7, P.BERRY[3])
	Px.outline(im, P.INK)
	_petition = ImageTexture.create_from_image(im)
	return _petition
