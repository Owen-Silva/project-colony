extends RefCounted
## Art phase 2 (the real game drawn with game/art): seamless chunk terrain across chunk borders and the
## east-west wrap, the object layer's y-sort rows, a sprite for every building kind (and its site), nothing
## left pending, and no colonist ever named in event text.

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Sim = preload("res://sim/sim.gd")
const Art = preload("res://game/art/art.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")
const ObjectLayer = preload("res://game/object_layer.gd")
const ColonyView = preload("res://game/colony_view.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const GameThemeT = preload("res://ui/game_theme.gd")
const Main = preload("res://game/main.gd")
const PERIOD := 4096          # terrain.gdshader noise period (px)

## Each chunk's 34x34 id map carries a 1-tile apron that must equal its neighbours' edge tiles (incl. the
## wrap: chunk W-1's east apron = chunk 0's west column), and the shader's world-px origin must agree
## across the border modulo the noise period: then every border pixel is computed exactly like the
## pixels around it (no seam).
func test_chunk_borders_and_wrap_seamless(t) -> void:
	var cr = ChunkRenderer.new()
	cr.world = World.new(4242)
	var n := Defs.CHUNK_SIZE
	var m := n + 2
	var bad := 0
	t.check(Defs.WORLD_W * Defs.TILE_PX % PERIOD == 0, "noise period does not divide the world width in px")
	for k: Vector2i in [Vector2i(3, 40), Vector2i(Defs.WORLD_WIDTH_CHUNKS - 1, 41), Vector2i(-1, 42)]:
		var a: PackedByteArray = cr.id_map(k)
		var e: PackedByteArray = cr.id_map(k + Vector2i(1, 0))
		var s: PackedByteArray = cr.id_map(k + Vector2i(0, 1))
		for i in m:
			# east apron of k == first real column of k+1; k's last real column == west apron of k+1
			if a[i * m + m - 1] != e[i * m + 1] or a[i * m + m - 2] != e[i * m]: bad += 1
			if a[(m - 1) * m + i] != s[m + i] or a[(m - 2) * m + i] != s[i]: bad += 1
		for ly in n:
			for lx in n:
				if a[(ly + 1) * m + lx + 1] != cr.world.tile(k.x * n + lx, k.y * n + ly): bad += 1
		var wx_a := posmod(k.x, Defs.WORLD_WIDTH_CHUNKS) * n - 1
		var wx_e := posmod(k.x + 1, Defs.WORLD_WIDTH_CHUNKS) * n - 1
		t.check(posmod((wx_a + n) * Defs.TILE_PX, PERIOD) == posmod(wx_e * Defs.TILE_PX, PERIOD),
			"shader origin jumps across the border east of chunk %s" % k)
	t.check(bad == 0, "%d apron/tile mismatches at chunk borders" % bad)
	cr.free()

func test_every_building_kind_has_a_sprite(t) -> void:
	var art = Art.get_set()
	var cv = ColonyView.new()
	for kind: String in Defs.BUILDINGS:
		t.check(art.has(Art.building_sprite(kind)), "building %s has no sprite" % kind)
		t.check(art.has(cv.building_sprite_name(kind, false)) and cv.building_sprite_name(kind, false) == "site/%dx%d" % [Defs.BUILDINGS[kind].size.x, Defs.BUILDINGS[kind].size.y],
			"building %s has no construction site of its size" % kind)
	for r in Defs.RES_COUNT:
		t.check(art.has("icon/" + Defs.RES_NAMES[r]), "resource %s has no icon" % Defs.RES_NAMES[r])
	cv.free()

func test_nothing_pending(t) -> void:
	t.check(Art.PENDING_BUILDINGS.is_empty() and Art.PENDING_ICONS.is_empty(),
		"art still pending: %s %s" % [Art.PENDING_BUILDINGS, Art.PENDING_ICONS])

## Colonists are anonymous (DESIGN): run a colony through growth, night, cold and deaths and check every
## event line, the agents' fields, and the UI/tool sources.
func test_no_colonist_names(t) -> void:
	var s = Sim.new()
	s.new_game(31337)
	s.enqueue({"type": "difficulty", "tick": 0, "value": 2})
	s.colony.add_colonists(6)
	s.colony.add_food(400)
	var events: Array = []
	var re := RegEx.create_from_string("\\b(?!A\\b|An\\b|The\\b)[A-Z][a-z]+ (joined|arrived|died|is down|was|has)")
	for i in 30 * 200:
		s.step()
		events.append_array(s.events)
		s.events.clear()
		events.append_array(s.colony.events)
		s.colony.events.clear()
	# make sure the hurt/death and growth paths speak too
	var c = s.colony
	c.hurt(c.agents[0], 5, "a test bruise")
	c.hurt(c.agents[1], 9999, "a test")
	for i in 3:
		c.growth = 1 << 20
		c._tick_growth()
	events.append_array(s.events)
	events.append_array(c.events)
	for e: String in events:
		t.check(re.search(e) == null, "event names someone: " + e)
	for a in s.colony.agents:
		t.check(not a.has("name"), "colonists carry a name field")
		break
	for p in ["res://tools/art_sample_hud.gd", "res://ui/survival_hud.gd", "res://ui/hud.gd"]:
		var src := FileAccess.get_file_as_string(p)
		t.check(not src.contains("Ada ") and not src.contains("Ada\""), "%s names a colonist" % p)
	t.check(events.size() > 0, "no events to check")

## The object layer: rows of a forest chunk are y-sorted siblings at their foot lines, every object's foot
## sits on its row line (jitter only), and shadows/flowers stay in the flat decor layer underneath.
func scene_test_object_layer_ysorts(t) -> void:
	var ysort := Node2D.new()
	ysort.y_sort_enabled = true
	t.root.add_child(ysort)
	var ol = ObjectLayer.new()
	ol.ysort = ysort
	t.root.add_child(ol)
	var w = World.new(4242)
	ol.setup(w)
	# a chunk with plenty of trees
	var k := Vector2i(0, 0)
	for cx in range(0, 400):
		var d: PackedByteArray = w.get_chunk(cx, 60)
		if d.count(Defs.Terrain.FOREST) > 300:
			k = Vector2i(cx, 60)
			break
	ol.build(k)
	ol.flush()
	var e: Dictionary = ol._live[k]
	var rows: Node2D = e.rows
	t.check(rows.y_sort_enabled and rows.get_parent() == ysort, "object rows are not in the shared y-sort")
	var last_y := -INF
	var off_line := 0
	var trees := 0
	for c in rows.get_children():
		t.check(c.position.y > last_y, "object rows are not in foot-line order")
		last_y = c.position.y
		for it in c.items:
			var dst: Rect2 = it[1]
			var foot_y: float = dst.position.y + dst.size.y          # sprite bottom ~ its foot (+1 px)
			if absf(foot_y) > 10.0 and dst.size.y > 20.0:
				off_line += 1
			if dst.size.y >= 60.0:
				trees += 1
	t.check(trees > 100, "forest chunk drew only %d trees" % trees)
	t.check(off_line == 0, "%d tall objects stand off their row line" % off_line)
	t.check((e.decor as Node).get_parent() == ol and not ol.y_sort_enabled, "decor is not the flat layer under the y-sort")
	ol.queue_free()
	ysort.queue_free()

## The placement tip ("Shelter: 12 logs" + any error line) stays fully on screen and off the hotbar at
## 720p, 768p and 1080p, wherever the cursor is (it used to hang off the bottom edge, cut in half).
func test_placement_tip_on_screen_above_hotbar(t) -> void:
	var keep: int = GameThemeT.ui_scale
	for view: Vector2 in [Vector2(1280, 720), Vector2(1366, 768), Vector2(1920, 1080)]:
		var k := int(view.y) / 360
		GameThemeT.ui_scale = k
		var bar := Rect2(view.x / 2 - 117 * k, view.y - 28 * k, 234 * k, 24 * k)   # SlotBar, 4 art px up
		var sz := Vector2(130 * k, 22 * k)                                        # two-line tip
		for at: Vector2 in [Vector2(view.x / 2, view.y - 6), Vector2(view.x / 2, bar.position.y - 4),
				Vector2(view.x - 2, view.y - 2), Vector2(2, 2), Vector2(view.x / 2 - 200, view.y / 2)]:
			var p: Vector2 = ColonyHud.tip_position(at, sz, view, bar)
			var r := Rect2(p, sz)
			t.check(Rect2(Vector2.ZERO, view).encloses(r), "tip %s off screen at %s, cursor %s" % [r, view, at])
			t.check(not r.intersects(bar), "tip %s covers the hotbar at %s, cursor %s" % [r, view, at])
	GameThemeT.ui_scale = keep

## The top-right badge names the zoom preset (it read "1x" at every zoom: that was the game speed alone).
func test_status_badge_shows_zoom(t) -> void:
	t.check(Main.status_text(false, 1, 2.0) == "Speed 1x   Zoom 2x", Main.status_text(false, 1, 2.0))
	t.check(Main.status_text(false, 3, 0.5) == "Speed 3x   Zoom 0.5x", Main.status_text(false, 3, 0.5))
	t.check(Main.status_text(true, 1, 0.25) == "PAUSED   Zoom 0.25x", Main.status_text(true, 1, 0.25))
