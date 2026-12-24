extends RefCounted
## v0.2.4 LV-E: level sprites (game/art/levels_ladder.gd) are drawn lazily, the first time a building wants one, on a
## WorkerThreadPool task, and adopted into a band at the bottom of the ONE main atlas (ArtSet.atlas: the same
## ImageTexture, so every sprite of the world still batches together). The band is reserved in BAND_MIN-row steps so
## most adoptions only update() the texture in place (no re-allocation); the worker does all the image work (draw,
## copy of the atlas rows, blits, mipmaps), the main thread only swaps the image in (pump(), once per frame).
## Nobody waits on art: until a level's sprite is in the atlas, resolve() hands out the highest ready level below it
## (down to today's building sprite), and the view draws the scaffold over it.
## Planet extras (ArtSet.set_extras) pack below the base rows; ArtSet calls strip() before and restore() after, so the
## band always sits under the extras and every AtlasTexture handed out keeps working (regions updated in place).
## Same seed -> same pixels: a sprite's image depends only on its name and the seed; only its place in the band
## depends on the order buildings asked for it.

const LL = preload("res://game/art/levels_ladder.gd")
const Px = preload("res://game/art/px.gd")
const KeyMask = preload("res://game/key_mask.gd")
const PAD := 4
const BAND_MIN := 1024        # rows the band grows by (whole mip levels; most adoptions then fit and only update())
const MAX_H := 16384          # GPU texture height limit we allow; past it a level keeps its fallback sprite
const BATCH := 6              # sprites per worker job

# The ArtSet, held weakly: the ArtSet owns this atlas through .levels, and a strong ref both ways is a RefCounted
# cycle that never frees (the atlas texture leaked at exit, ~22-28 MB).
var art:
	get:
		return _art_ref.get_ref() if _art_ref != null else null
	set(v):
		_art_ref = weakref(v) if v != null else null
var _art_ref: WeakRef = null
var seed := LL.SEED
var tall := {}                # adopted sprite name -> art px above its lot's back edge (0 = not tall)
var stamps := {}              # adopted sprite name -> its lit cells (game/key_mask.gd stamps(); {} = nothing keyed)
var failed := {}              # names with no image (never asked again)
var adopted := 0              # sprites adopted so far (tests, bench)
var ms := {"draw": 0.0, "pack": 0.0, "adopt": 0.0, "rebase": 0.0}
var _want := {}               # name -> true: asked for, not in the atlas yet
var near := {}                # name -> px from the screen (0 = on it): when more wait than one job takes, nearest go first
var _drawn := {}              # name -> Image drawn by a job whose pack went stale (re-packed without redrawing)
var _imgs := {}               # adopted name -> Image
var _band := {}               # adopted name -> Rect2i relative to the band top
var _order: Array = []        # adoption order
var _shelf := Vector3i(PAD, PAD, 0)   # next free x, y (band-relative), current row height
var _below: Image = null      # atlas image without the band (null until the first adoption)
var _band_h := 0              # rows in the band
var _stripped: Image = null   # atlas image with the band while set_extras runs (strip/restore)
var _task := -1
var _job := {}

func _init(p_art = null, p_seed: int = LL.SEED) -> void:
	art = p_art
	seed = p_seed
	KeyMask.lut()                 # made here, only read by the worker

## The sprite to draw for a building of family `fam` at level `l` (kind `kind`): the level's own sprite when it is in
## the atlas, else (asking for it) the highest ready level below it, down to today's building sprite.
func resolve(fam: String, l: int, kind: String) -> String:
	var first := true
	for lv in range(l, -1, -1):
		var name := LL.sprite_name("%s_%d:%s" % [fam, lv, kind], kind)
		if art.has(name):
			return name
		if name.begins_with("lv/"):
			if first:
				request(name)
				first = false
			continue
	var plain := "building/" + kind
	return plain if art.has(plain) or not LL.NEW_L1.has(kind) else "site/2x2"   # no picture but its level art: a site until that is drawn

## The sprite a level wants, ready or not.
static func wanted(fam: String, l: int, kind: String) -> String:
	return LL.sprite_name("%s_%d:%s" % [fam, l, kind], kind)

func is_ready(name: String) -> bool:
	return art.has(name)

## Not one the worker is drawing now: asked for again meanwhile, it would be drawn and packed twice.
func request(name: String) -> void:
	if not art.has(name) and not failed.has(name) and not _job.get("names", []).has(name):
		_want[name] = true

func busy() -> bool:
	return _task >= 0 or not _want.is_empty()

## More sprites wait than the next job takes: who goes first matters (game/levels_view.gd begin() fills `near`).
func crowded() -> bool:
	return _want.size() > BATCH and (_task < 0 or WorkerThreadPool.is_task_completed(_task))

## The next job's sprites: nearest the screen first (names not in `near` last), then by name.
func next_names() -> Array:
	var names: Array = _want.keys()
	names.sort()
	if names.size() > BATCH and not near.is_empty():
		names.sort_custom(func(a, b):
			var da: float = near.get(a, INF)
			var db: float = near.get(b, INF)
			return da < db if da != db else a < b)
	return names.slice(0, BATCH)

## Main thread, once a frame: adopt a finished job, start the next one. Never blocks on an unfinished task.
func pump() -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		_finish()
	if _want.is_empty() or _stripped != null:
		return
	var names := next_names()
	for n in names:
		_want.erase(n)
	_job = _plan_job(names)
	_task = WorkerThreadPool.add_task(_run.bind(_job), false, "levels_atlas")

## Draw + pack synchronously (tests, the sheet tool, bench warm-up): every wanted sprite is in the atlas on return.
func flush() -> void:
	while busy():
		if _task >= 0:
			_finish()
		pump()

## Wait for the running job (a task id is spent once waited on: never ask is_task_completed about it again) and adopt it.
func _finish() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	_adopt(_job)
	_job = {}

func _plan_job(names: Array) -> Dictionary:
	var cur: Image = art.atlas_image
	if _imgs.is_empty():
		_below = cur
	var drawn := {}
	for n in names:
		if _drawn.has(n):
			drawn[n] = _drawn[n]
			_drawn.erase(n)
	return {"names": names, "drawn": drawn, "seed": seed, "cur": cur, "below_h": _below.get_height(),
		"shelf": _shelf, "band_h": _band_h, "out": {}, "stamps": {}, "rects": {}, "im": null, "ms_draw": 0.0, "ms_pack": 0.0}

## Worker: reads only `job` (and the immutable images it references), writes only `job`.
func _run(job: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var out: Dictionary = job.out
	for n: String in job.names:
		var im: Image = job.drawn.get(n, null)
		if im == null:
			im = LL.image_for(n, job.seed)
		if im != null:
			out[n] = im
			job.stamps[n] = KeyMask.stamps(im, LL.origin(im))
	var t1 := Time.get_ticks_usec()
	job.ms_draw = (t1 - t0) / 1000.0
	var order: Array = out.keys()
	order.sort_custom(func(a, b):
		var ha: int = out[a].get_height()
		var hb: int = out[b].get_height()
		return ha > hb if ha != hb else a < b)
	var sh: Vector3i = job.shelf
	var rects := {}
	for n in order:
		var s: Vector2i = out[n].get_size()
		if sh.x + s.x + PAD > 1024:
			sh = Vector3i(PAD, sh.y + sh.z + PAD, 0)
		rects[n] = Rect2i(sh.x, sh.y, s.x, s.y)
		sh = Vector3i(sh.x + s.x + PAD, sh.y, maxi(sh.z, s.y))
	var need := sh.y + sh.z + PAD
	var band_h: int = job.band_h
	while band_h < need:
		band_h += BAND_MIN
	job.rects = rects
	job.shelf_out = sh
	job.band_h_out = band_h
	var below_h: int = job.below_h
	if below_h + band_h > MAX_H:
		job.im = null
		job.ms_pack = (Time.get_ticks_usec() - t1) / 1000.0
		return
	var cur: Image = job.cur
	var im := Px.img(1024, below_h + band_h)
	var keep := mini(cur.get_height(), below_h + band_h)
	im.blit_rect(cur, Rect2i(0, 0, 1024, keep), Vector2i.ZERO)
	for n in rects:
		var r: Rect2i = rects[n]
		im.blit_rect(out[n], Rect2i(Vector2i.ZERO, r.size), Vector2i(r.position.x, below_h + r.position.y))
	im.generate_mipmaps()
	job.im = im
	job.ms_pack = (Time.get_ticks_usec() - t1) / 1000.0

func _adopt(job: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	ms.draw += job.ms_draw
	ms.pack += job.ms_pack
	var out: Dictionary = job.out
	for n: String in job.names:
		if not out.has(n):
			failed[n] = true
	if job.im == null:
		for n in out:
			failed[n] = true          # the atlas would pass MAX_H: the level keeps its fallback sprite
		push_warning("LevelsAtlas: atlas full (%d rows); %d level sprites keep their fallback" % [MAX_H, out.size()])
		return
	if not is_same(art.atlas_image, job.cur) or _stripped != null:
		for n in out:                 # the atlas changed under the job (planet extras): re-pack, no redraw
			_drawn[n] = out[n]
			_want[n] = true
		return
	var im: Image = job.im
	if art.atlas != null and art.atlas.get_width() == im.get_width() and art.atlas.get_height() == im.get_height():
		art.atlas.update(im)
	elif art.atlas != null:
		art.atlas.set_image(im)
	else:
		art.atlas = ImageTexture.create_from_image(im)
	art.atlas_image = im
	_shelf = job.shelf_out
	_band_h = job.band_h_out
	var y0 := _below.get_height()
	for n: String in job.rects:
		var r: Rect2i = job.rects[n]
		var img: Image = out[n]
		_imgs[n] = img
		stamps[n] = job.stamps[n]
		_band[n] = r
		_order.append(n)
		_put(n, img, Rect2i(r.position + Vector2i(0, y0), r.size))
		tall[n] = LL.tall_px(img) if img.get_width() >= LL.W else 0
		adopted += 1
	ms.adopt += (Time.get_ticks_usec() - t0) / 1000.0

func _put(n: String, img: Image, region: Rect2i) -> void:
	art.images[n] = img
	art.origins[n] = LL.origin(img)
	art.regions[n] = region
	if art._tex_cache.has(n):
		art._tex_cache[n].region = Rect2(region)

## ArtSet.set_extras calls this first: the atlas image without the band, and no level names in the set.
func strip() -> void:
	if _imgs.is_empty() or _stripped != null:
		return
	_stripped = art.atlas_image
	art.atlas_image = _below
	for n in _imgs:
		art.images.erase(n)
		art.origins.erase(n)
		art.regions.erase(n)

## ...and this last: put the band back under whatever atlas set_extras made (re-packed here when it changed).
func restore() -> void:
	if _stripped == null:
		return
	var t0 := Time.get_ticks_usec()
	var with_band := _stripped
	_stripped = null
	if is_same(art.atlas_image, _below):
		art.atlas_image = with_band   # set_extras changed nothing
	else:
		_below = art.atlas_image
		if _below.get_height() + _band_h > MAX_H:
			push_warning("LevelsAtlas: no room for the level band under the planet extras; levels fall back")
			_imgs.clear(); _band.clear(); _order.clear(); tall.clear()
			_shelf = Vector3i(PAD, PAD, 0); _band_h = 0
			return
		var im := Px.img(1024, _below.get_height() + _band_h)
		im.blit_rect(_below, Rect2i(0, 0, 1024, _below.get_height()), Vector2i.ZERO)
		for n in _band:
			var r: Rect2i = _band[n]
			im.blit_rect(_imgs[n], Rect2i(Vector2i.ZERO, r.size), Vector2i(r.position.x, _below.get_height() + r.position.y))
		im.generate_mipmaps()
		art.atlas_image = im
		art.atlas.set_image(im)
	var y0 := _below.get_height()
	for n in _imgs:
		var r: Rect2i = _band[n]
		_put(n, _imgs[n], Rect2i(r.position + Vector2i(0, y0), r.size))
	ms.rebase += (Time.get_ticks_usec() - t0) / 1000.0

## The atlas image without the band (ArtSet.base_snapshot: planet extras pack under the base rows, not the band).
func below_image(a: Image) -> Image:
	return _below if not _imgs.is_empty() and _stripped == null else a

## Level sprite names in the atlas now (adoption order).
func names() -> Array:
	return _order
