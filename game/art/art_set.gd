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
var levels = null           # v0.2.4 LV-E: game/art/levels_atlas.gd once the view made one (lazy level sprites)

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

# ---- Planet extras (game/art/biome_bake.gd): a gen 2 planet's own biome sprites and ground layers ----------------

var _base_atlas: Image = null              # the packed base atlas while extras are on (restored by set_extras([]))
var _base_ground_tex: Texture2DArray = null
var _base_grounds := -1                    # ground layer count of the base set
var _extra: Array = []                     # sprite names the current extras added
var _extra_anims: Array = []

## Replace the planet extras with every sprite, animation and ground layer of `parts` (ArtSets that biome
## recipes built into). The base sprites keep their atlas regions: the extras pack below them into the SAME
## ImageTexture (`atlas.set_image`), so every AtlasTexture, region and `atlas` reference already handed out stays
## valid. Ground layers append after the base layers (a new `ground_tex`; terrain materials must be remade).
## A name the base set already has is skipped. `set_extras([])` restores the base set exactly. `packed` = a
## pack_extras() of the same parts made off the main thread (biome_bake.gd); used when it still matches.
## v0.2.4 LV-E: the lazy level-sprite band (game/art/levels_atlas.gd) sits under the extras: it steps aside first.
func set_extras(parts: Array, mipmaps: bool = true, packed: Dictionary = {}) -> void:
	if levels != null:
		levels.strip()
	_set_extras(parts, mipmaps, packed)
	if levels != null:
		levels.restore()

func _set_extras(parts: Array, mipmaps: bool = true, packed: Dictionary = {}) -> void:
	var t0 := Time.get_ticks_usec()
	if _base_grounds < 0:
		if parts.is_empty():
			return
		_base_atlas = atlas_image
		_base_ground_tex = ground_tex
		_base_grounds = ground_names.size()
	for n in _extra:
		images.erase(n); origins.erase(n); regions.erase(n); windows.erase(n); _tex_cache.erase(n)
	for a in _extra_anims:
		anims.erase(a)
	_extra = []
	_extra_anims = []
	ground_names.resize(_base_grounds)
	ground_images.resize(_base_grounds)
	for p in parts:
		for n: String in p.images:
			if images.has(n):
				continue
			images[n] = p.images[n]
			origins[n] = p.origins[n]
			if p.windows.has(n):
				windows[n] = p.windows[n]
			_extra.append(n)
		for a: String in p.anims:
			if not anims.has(a):
				anims[a] = p.anims[a]
				_extra_anims.append(a)
		for i in p.ground_names.size():
			if ground_names.find(p.ground_names[i]) < 0:
				ground_names.append(p.ground_names[i])
				ground_images.append(p.ground_images[i])
	if _extra.is_empty() and ground_names.size() == _base_grounds:
		atlas_image = _base_atlas
		if atlas != null and _base_atlas != null:
			atlas.set_image(_base_atlas)
		ground_tex = _base_ground_tex
		_base_atlas = null
		_base_ground_tex = null
		_base_grounds = -1
		ms["extras"] = (Time.get_ticks_usec() - t0) / 1000.0
		return
	# the image work: a pack made on a worker from the same base and parts, else here (same function, same result)
	if packed.is_empty() or not is_same(packed.base, _base_atlas) or packed.mipmaps != mipmaps \
			or packed.names != _extra or packed.grounds != ground_names.size():
		packed = pack_extras(base_snapshot(), parts, mipmaps)
	var reg: Dictionary = packed.regions
	for n in reg:
		regions[n] = reg[n]
	atlas_image = packed.atlas
	if atlas == null:
		atlas = ImageTexture.create_from_image(atlas_image)
	else:
		atlas.set_image(atlas_image)
	if not (packed.layers as Array).is_empty():
		ground_tex = Texture2DArray.new()
		ground_tex.create_from_images(packed.layers)
	else:
		ground_tex = _base_ground_tex
	ms["extras"] = (Time.get_ticks_usec() - t0) / 1000.0

var _snap := {}                            # base_snapshot() cache (the base set never changes)

## What pack_extras needs of the base set (main thread; cached): its atlas image, its sprite names (a name -> Image
## copy), its ground layer names and images. Nothing in it is ever written again, so a worker may read it.
func base_snapshot() -> Dictionary:
	var on := _base_grounds >= 0
	var a: Image = _base_atlas if on else atlas_image
	if not on and levels != null:
		a = levels.below_image(a)
	var g := _base_grounds if on else ground_names.size()
	if not _snap.is_empty() and is_same(_snap.atlas, a) and _snap.gimages.size() == g:
		return _snap
	var names := images.duplicate()
	if on:
		for n in _extra:
			names.erase(n)
	if levels != null:
		for n in levels.names():
			names.erase(n)
	var gn: Array = []
	var gi: Array = []
	for i in g:
		gn.append(ground_names[i])
		gi.append(ground_images[i])
	_snap = {"atlas": a, "names": names, "gnames": gn, "gimages": gi}
	return _snap

## The image work of set_extras(parts) on top of a base_snapshot() (any thread: reads only `snap` and the parts):
## the extra sprite names in set_extras' order, their atlas regions (shelf-packed below the base rows, same order
## rule as pack()), the new atlas image (base rows + extras, mipmapped) and the ground layers (base + extras,
## mipmapped; empty when the parts add none). "base" / "mipmaps" / "names" / "grounds" let set_extras check that a
## pack made on a worker still matches.
static func pack_extras(snap: Dictionary, parts: Array, mipmaps: bool = true) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var base_names: Dictionary = snap.names
	var imgs := {}
	var names: Array = []
	var gn: Array = (snap.gnames as Array).duplicate()
	var gi: Array = (snap.gimages as Array).duplicate()
	for p in parts:
		for n: String in p.images:
			if base_names.has(n) or imgs.has(n):
				continue
			imgs[n] = p.images[n]
			names.append(n)
		for i in p.ground_names.size():
			if gn.find(p.ground_names[i]) < 0:
				gn.append(p.ground_names[i])
				gi.append(p.ground_images[i])
	var base_atlas: Image = snap.atlas
	var order: Array = names.duplicate()
	order.sort_custom(func(a, b):
		var ha: int = imgs[a].get_height()
		var hb: int = imgs[b].get_height()
		return ha > hb if ha != hb else a < b)
	var regions := {}
	var y0 := base_atlas.get_height() if base_atlas != null else 0
	var x := PAD
	var y := y0 + PAD
	var row_h := 0
	for n in order:
		var s: Vector2i = imgs[n].get_size()
		if x + s.x + PAD > ATLAS_W:
			x = PAD; y += row_h + PAD; row_h = 0
		regions[n] = Rect2i(x, y, s.x, s.y)
		x += s.x + PAD
		row_h = maxi(row_h, s.y)
	var h := y + row_h + PAD
	h = (h + 255) / 256 * 256                 # whole mip levels for the base rows
	var im := Px.img(ATLAS_W, h)
	if base_atlas != null:
		im.blit_rect(base_atlas, Rect2i(0, 0, ATLAS_W, y0), Vector2i.ZERO)
	for n in order:
		var r: Rect2i = regions[n]
		im.blit_rect(imgs[n], Rect2i(Vector2i.ZERO, r.size), r.position)
	if mipmaps:
		im.generate_mipmaps()
	var ls: Array[Image] = []                  # empty: the parts add no ground layer (the base ground_tex stays)
	if gn.size() > (snap.gimages as Array).size():
		var sz: Vector2i = gi[0].get_size()
		for g: Image in gi:
			var c := g.duplicate() as Image
			if c.get_size() != sz:
				push_warning("ArtSet.set_extras: ground layer %s resized to %s" % [c.get_size(), sz])
				c.resize(sz.x, sz.y, Image.INTERPOLATE_NEAREST)
			if mipmaps:
				c.generate_mipmaps()
			ls.append(c)
	return {"base": base_atlas, "mipmaps": mipmaps, "names": names, "grounds": gn.size(), "regions": regions,
		"atlas": im, "layers": ls, "ms": (Time.get_ticks_usec() - t0) / 1000.0}

## Sprite names the current planet extras added (empty for the base set).
func extra_names() -> Array:
	return _extra
