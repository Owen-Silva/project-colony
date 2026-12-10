extends RefCounted
## Stage 3 view (lane s3view): ore deposits on the map / minimap region cache (a separate layer over
## the terrain ids, dimmed once used up) and the power overlay's pure parts (colours, flags, toggle).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const MapView = preload("res://game/map_view.gd")
const PowerOverlay = preload("res://ui/power_overlay.gd")

const SEED := 4242

func _sim():
	var s = Sim.new()
	s.new_game(SEED)
	s.step()
	return s

## A deposit near the hero, with its chunk marked explored so the map builds it.
func _explored_deposit(s) -> Dictionary:
	var ht: Vector2i = s.hero_tile()
	var deps: Array = s.world.deposits_in_rect(ht.x - 256, maxi(0, ht.y - 256), 512, 512)
	if deps.is_empty():
		return {}
	var d: Dictionary = deps[0]
	var wc := Defs.WORLD_WIDTH_CHUNKS
	for tl: Vector2i in d.tiles:
		var ck: int = (tl.y / Defs.CHUNK_SIZE) * wc + posmod(tl.x, Defs.WORLD_W) / Defs.CHUNK_SIZE
		s.explored[ck] = true
	return d

func test_s3view_map_draws_deposits(t) -> void:
	var s = _sim()
	var d := _explored_deposit(s)
	t.check(not d.is_empty(), "a deposit within 256 tiles of the hero")
	if d.is_empty():
		return
	var r = MapView.Regions.new()
	r.reset(s)
	for i in 200:
		r.update(d.cx, d.cy, 100000)
		if r.pending.is_empty():
			break
	var want: int = MapView.dep_tile_id(int(d.kind), false)
	var bad := 0
	for tl: Vector2i in d.tiles:
		if r.dep_texel(tl.x, tl.y) != want:
			bad += 1
		# the terrain id layer is untouched (the minimap / map tests read it)
		var reg = r.regions.get(Vector2i(posmod(tl.x, Defs.WORLD_W) / MapView.REGION, tl.y / MapView.REGION))
		var texel := roundi((reg[0] as Image).get_pixel(posmod(tl.x, Defs.WORLD_W) % MapView.REGION, tl.y % MapView.REGION).r * 255.0)
		if texel != int(s.world.tile(tl.x, tl.y)):
			bad += 1
	t.check(bad == 0, "%d of %d deposit tiles wrong on the map" % [bad, d.tiles.size()])
	# a tile next to the deposit that isn't ore stays clear
	var clear := 0
	for dx in range(-3, 4):
		var x: int = d.cx + dx
		if s.world.deposit_id_at(x, d.cy - 6) < 0 and r.dep_texel(x, d.cy - 6) == MapView.DEP_NONE:
			clear += 1
		elif s.world.deposit_id_at(x, d.cy - 6) < 0:
			bad += 1
	t.check(bad == 0, "non-ore tiles stay clear on the deposit layer")
	t.check(r.dep_marks.has(int(d.id)), "the deposit centre is marked for its map icon")
	# used up -> redrawn dimmed
	s.colony.mined[int(d.id)] = int(d.amount)
	t.check(s.colony.deposit_left(int(d.id)) == 0, "deposit used up")
	for i in MapView.SPENT_CHECK_FRAMES + 2:
		r.update(d.cx, d.cy, 100000)
	var tl0: Vector2i = d.tiles[0]
	t.check(r.dep_texel(tl0.x, tl0.y) == want + 2, "used-up deposit drawn dimmed: %d" % r.dep_texel(tl0.x, tl0.y))
	t.check(r.spent.has(int(d.id)), "remembered as spent")

func test_s3view_map_palette_has_deposits(t) -> void:
	var img: Image = MapView.palette_texture().get_image()
	t.check(img.get_pixel(MapView.DEP_NONE, 0).a == 0.0, "DEP_NONE is transparent")
	for i in MapView.DEP_COLORS.size():
		var c := img.get_pixel(MapView.DEP_ID + i, 0)
		t.check(c.a == 1.0 and c.is_equal_approx(MapView.DEP_COLORS[i]), "deposit palette entry %d" % i)
	t.check(not MapView.DEP_COLORS[0].is_equal_approx(MapView.DEP_COLORS[1]), "iron and coal differ")
	for i in [0, 1, 4, 5]:
		t.check(MapView.DEP_COLORS[i + 2].s < MapView.DEP_COLORS[i].s or MapView.DEP_COLORS[i + 2].v > MapView.DEP_COLORS[i].v,
			"spent colour %d is duller" % i)
	for kind in Defs.BUILD_ORDER_S3:
		t.check(MapView.KIND_COLORS.has(kind), "map colour for %s" % kind)

func test_s3view_power_overlay_parts(t) -> void:
	t.check(PowerOverlay.net_color({"supply": 10, "demand": 6, "ratio": 100}) == PowerOverlay.OK_COL, "enough = green")
	t.check(PowerOverlay.net_color({"supply": 3, "demand": 6, "ratio": 50}) == PowerOverlay.LOW_COL, "brownout = amber")
	t.check(PowerOverlay.net_color({"supply": 0, "demand": 6, "ratio": 0}) == PowerOverlay.OFF_COL, "none = red")
	t.check(PowerOverlay.net_color({"supply": 0, "demand": 0, "ratio": 100}) == PowerOverlay.IDLE_COL, "idle network")
	var s = _sim()
	var c = s.colony
	var ht: Vector2i = s.hero_tile()
	var shop: Dictionary = c._new_building("machine_shop", ht.x + 30, ht.y + 30)
	shop.done = true
	c._add_building(shop)
	c.power.refresh(c)
	var fl: Array = PowerOverlay.flags(s)
	t.check(fl.size() == 1 and fl[0][0].id == shop.id and fl[0][1] == "no power", "unconnected machine shop flagged: %s" % str(fl))
	t.check(PowerOverlay.summary(s).contains("1 machine short"), "summary: %s" % PowerOverlay.summary(s))

func scene_test_s3view_map_power_toggle(t) -> void:
	var s = _sim()
	var mv = MapView.new()
	t.root.add_child(mv)
	mv.open(s, s.hero_tile().x, s.hero_tile().y)
	t.check(not mv.power_overlay, "power overlay starts off")
	mv.toggle_power_overlay()
	mv.update_frame(0.016)
	t.check(mv.power_overlay and mv._power_btn.button_pressed and mv._power_legend.visible, "toggle on: button + legend")
	t.check(mv._power_legend.text.begins_with("POWER"), "legend: '%s'" % mv._power_legend.text)
	mv._power_btn.toggled.emit(false)
	t.check(not mv.power_overlay and not mv._power_legend.visible, "the map's button turns it off")
	mv.queue_free()
