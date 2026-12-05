extends RefCounted
## Everything one art build produced: named sprites + animations packed into ONE atlas texture
## (one draw batch, mipmapped for the zoomed-out strategy view), plus the ground material layers
## the terrain shader samples. Built by game/art/art.gd; recipes only call add/add_anim/add_ground.
##
## Naming contract (Phase 2 looks sprites up by these names; tests check them):
##   ground/<terrain>        32x32 swatch per ground material (also a layer in `ground_tex`)
##   tree/N, stump/N, bush/berries, bush/picked, boulder/N, crop/young, crop/ripe, tuft/N, flower/N
##   building/<kind> for every Defs.BUILDINGS kind, site/WxH
##   <char>/<anim> animations: colonist/idle|walk|chop|carry, hero/idle|walk|attack, sheep/idle|graze|walk
##   fx/*, shadow/*, icon/<res>
## An optional "<name>.shadow" sprite (same origin) is drawn on the shadow layer under the object.
## Origin = the sprite's foot point in its own pixels (where it touches the ground; y-sort key).

const Px = preload("res://game/art/px.gd")
const PAD := 4            # atlas gutter so mipmaps never bleed between sprites
const ATLAS_W := 1024

var images := {}          # name -> Image  (single sprites AND animation frames "anim#i")
var origins := {}         # name -> Vector2i
var anims := {}           # name -> {"frames": PackedStringArray, "fps": float, "loop": bool}
var regions := {}         # name -> Rect2i inside the atlas (after pack)
var ground_names: PackedStringArray = []   # layer order of ground_tex
var ground_images: Array[Image] = []
var atlas_image: Image
var atlas: ImageTexture
var ground_tex: Texture2DArray
var ms := {}              # recipe/step -> build milliseconds
var windows := {}         # lit building sprite name -> Rect2i of its glowing window pixels, relative to the origin (night glow)
var _tex_cache := {}

func add(name: String, im: Image, origin: Vector2i = Vector2i(-1, -1)) -> void:
	assert(not images.has(name), "duplicate sprite " + name)
	images[name] = im
	origins[name] = origin if origin.x >= 0 else Vector2i(im.get_width() / 2, im.get_height() - 1)

## Frames all share one origin (default: bottom-centre of the first frame). fps 10 = house style.
func add_anim(name: String, frames: Array, fps: float = 10.0, loop: bool = true, origin: Vector2i = Vector2i(-1, -1)) -> void:
	assert(not anims.has(name), "duplicate anim " + name)
	var names := PackedStringArray()
	for i in frames.size():
		var fname := "%s#%d" % [name, i]
		add(fname, frames[i], origin)
		names.append(fname)
	anims[name] = {"frames": names, "fps": fps, "loop": loop}

## A tileable ground material (any square power-of-two size, all layers the same size).
## Also registered as sprite "ground/<name>" (its top-left 32x32) for icons/tests.
func add_ground(name: String, im: Image) -> void:
	ground_names.append(name)
	ground_images.append(im)
	add("ground/" + name, im.get_region(Rect2i(0, 0, 32, 32)), Vector2i(16, 31))

func ground_layer(name: String) -> int:
	return ground_names.find(name)

func has(name: String) -> bool:
	return images.has(name) or anims.has(name)

func origin(name: String) -> Vector2i:
	if anims.has(name):
		return origins[anims[name]["frames"][0]]
	return origins.get(name, Vector2i.ZERO)

func size(name: String) -> Vector2i:
	if anims.has(name):
		return images[anims[name]["frames"][0]].get_size()
	return images[name].get_size() if images.has(name) else Vector2i.ZERO

## Shelf-pack every image into one atlas (tallest first, then by name: deterministic).
func pack(mipmaps: bool = true) -> void:
	var t0 := Time.get_ticks_usec()
	var names: Array = images.keys()
	names.sort_custom(func(a, b):
		var ha: int = images[a].get_height()
		var hb: int = images[b].get_height()
		return ha > hb if ha != hb else a < b)
	var x := PAD
	var y := PAD
	var row_h := 0
	for n in names:
		var s: Vector2i = images[n].get_size()
		if x + s.x + PAD > ATLAS_W:
			x = PAD; y += row_h + PAD; row_h = 0
		regions[n] = Rect2i(x, y, s.x, s.y)
		x += s.x + PAD
		row_h = maxi(row_h, s.y)
	var h := 64
	while h < y + row_h + PAD:
		h *= 2
	atlas_image = Px.img(ATLAS_W, h)
	for n in names:
		var r: Rect2i = regions[n]
		atlas_image.blit_rect(images[n], Rect2i(Vector2i.ZERO, r.size), r.position)
	if mipmaps:
		atlas_image.generate_mipmaps()
	atlas = ImageTexture.create_from_image(atlas_image)
	if not ground_images.is_empty():
		var layers: Array[Image] = []
		for g in ground_images:
			var c := g.duplicate() as Image
			if mipmaps:
				c.generate_mipmaps()
			layers.append(c)
		ground_tex = Texture2DArray.new()
		ground_tex.create_from_images(layers)
	ms["pack"] = (Time.get_ticks_usec() - t0) / 1000.0

## AtlasTexture for a sprite or an animation frame name (cached).
func tex(name: String) -> AtlasTexture:
	if _tex_cache.has(name):
		return _tex_cache[name]
	if anims.has(name):
		return tex(anims[name]["frames"][0])
	var t := AtlasTexture.new()
	t.atlas = atlas
	t.region = Rect2(regions.get(name, Rect2i(0, 0, 1, 1)))
	t.filter_clip = true
	_tex_cache[name] = t
	return t

## SpriteFrames with one Godot animation per entry: {"walk": "colonist/walk", ...}.
func sprite_frames(map: Dictionary) -> SpriteFrames:
	var sf := SpriteFrames.new()
	sf.remove_animation(&"default")
	for key in map:
		var a: Dictionary = anims[map[key]]
		sf.add_animation(key)
		sf.set_animation_speed(key, a["fps"])
		sf.set_animation_loop(key, a["loop"])
		for f in a["frames"]:
			sf.add_frame(key, tex(f))
	return sf

## Every animation under a prefix, e.g. frames_for("colonist") -> idle/walk/chop/carry.
func frames_for(prefix: String) -> SpriteFrames:
	var map := {}
	for n: String in anims:
		if n.begins_with(prefix + "/"):
			map[n.substr(prefix.length() + 1)] = n
	return sprite_frames(map)

## A Sprite2D placed by its foot point: set .position to the ground point.
func make_sprite(name: String) -> Sprite2D:
	var sp := Sprite2D.new()
	sp.texture = tex(name)
	sp.centered = false
	sp.offset = -Vector2(origin(name))
	return sp

func make_anim(prefix: String, start: String = "idle") -> AnimatedSprite2D:
	var a := AnimatedSprite2D.new()
	a.sprite_frames = frames_for(prefix)
	a.centered = false
	var first: String = anims.keys().filter(func(n): return n.begins_with(prefix + "/"))[0]
	a.offset = -Vector2(origin(first))
	if a.sprite_frames.has_animation(start):
		a.play(start)
	return a

## MD5 over every sprite in name order (determinism, independent of packing).
func digest() -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	var names: Array = images.keys()
	names.sort()
	for n in names:
		ctx.update(n.to_utf8_buffer())
		ctx.update(Px.digest(images[n]).to_utf8_buffer())
	for g in ground_images:
		ctx.update(Px.digest(g).to_utf8_buffer())
	return ctx.finish().hex_encode()
