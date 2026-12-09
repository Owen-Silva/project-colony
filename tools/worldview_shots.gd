extends SceneTree
## Lane worldview screenshots: the real game (--no-title) with a discovered civilization and trade news.
##   map_civ_<res>.png       M map: colony and the nearest settlement (seen on a trip, now out of sight = last-seen
##                           state), hover note on it
##   map_civ_zoom_<res>.png  M map zoomed in on the settlement, hover note
##   minimap_<res>.png       world view, hero ~27 tiles from the settlement: its icon on the minimap
##   trade_news_<res>.png    Trade screen, News tab (met, caravan on the way, a swap)
## <res> = 1080 then 720 (the window is resized between the sets).
## The hero is teleported along a line to the settlement (one sim step per 24 tiles: the explore disc stamps each
## stop), then back home; the nearest civ is met, primed and its caravan hurried through a real swap (as
## tools/trade_shots.gd). Toasts cleared before each shot.
## Usage: <godot> --path . --resolution 1920x1080 -s tools/worldview_shots.gd -- --no-title --seed=11 --out=DIR
## Cloud: tools/cloud_worldview.sh.

const Defs = preload("res://sim/defs.gd")
const CivMarks = preload("res://game/civ_marks.gd")
const R = Defs.Res

var main
var out := "shots"
var _t := 0.0
var _step := 0
var _sid := -1
var _res := "1080"

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _process(d: float) -> bool:
	_t += d
	var s = main.sim if main != null else null
	match _step:
		0:
			if _t > 3.0:
				_sid = _near_sid(s)
				var st: Dictionary = s.civs.sets[_sid]
				var h: Vector2i = s.colony.home
				print("WV SHOT settlement %d %s at %d,%d (home %s)" % [_sid, st.name, st.x, st.y, h])
				_trip(s, h, Vector2i(int(st.x), int(st.y)))
				_trade(s, int(st.civ))
				_trip(s, Vector2i(int(st.x), int(st.y)), h)
				_hero_to(s, h + Vector2i(2, 2))
				s.step()
				main.set_hand("")
				var m: Dictionary = CivMarks.of(s).marks.get(_sid, {})
				print("WV SHOT mark %s" % m)
				print("WV SHOT news %d lines, met %s" % [s.trade.news.size(), s.trade.met.keys()])
				_next()
		1:
			if _t > 1.0:
				_map_shot(false)
				_next()
		2:
			if _t > 1.0:
				_shot("map_civ_" + _res)
				_map_shot(true)
				_next()
		3:
			if _t > 1.0:
				_shot("map_civ_zoom_" + _res)
				_gallery()                                # lane worldview2: every icon kind on one map view
				_next()
		4:
			if _t > 1.0:
				_shot("map_icons_" + _res)
				var cm = CivMarks.of(main.sim)
				for k in cm.marks.keys():
					if int(k) >= GALLERY_SID:
						cm.marks.erase(k)
				cm.version += 1
				main.map_view.civ_hover_override = null
				main.close_map()
				var st: Dictionary = main.sim.civs.sets[_sid]
				_hero_to(main.sim, _passable_near(main.sim, Vector2i(int(st.x) - 26, int(st.y) + 8)))
				main.sim.step()
				main.sim.events.clear()
				_next()
		5:
			if _t > 2.0:
				_shot("minimap_" + _res)
				main.trade_screen.open(main.sim)
				main.trade_screen.show_news(true)
				_next()
		6:
			if _t > 1.0:
				_shot("trade_news_" + _res)
				main.trade_screen.close()
				_hero_to(main.sim, main.sim.colony.home + Vector2i(2, 2))
				main.sim.step()
				if _res == "720":
					return true
				_res = "720"
				root.get_window().size = Vector2i(1280, 720)
				_step = 1
				_t = 0.0
	return false

func _map_shot(zoom: bool) -> void:
	var s = main.sim
	var st: Dictionary = s.civs.sets[_sid]
	s.events.clear()
	main.open_map()
	var mv = main.map_view
	var h: Vector2i = s.colony.home
	if zoom:
		mv.set_zoom_index(3)                      # 3 px per tile
		mv.center_on(float(st.x) + 0.5, float(st.y) - 10.0)
	else:
		var dx := Defs.wrap_dx(int(st.x), h.x)
		var dy := int(st.y) - h.y
		var vs: Vector2 = mv.get_viewport_rect().size
		var need := maxf(absf(dx) / (vs.x * 0.7), absf(dy) / (vs.y * 0.6))
		var zi := 0
		for i in mv.ZOOMS.size():
			if 1.0 / float(mv.ZOOMS[i]) >= need:
				zi = i
		mv.set_zoom_index(zi)
		mv.center_on(float(h.x) + dx * 0.5, float(h.y) + dy * 0.5)
	var c: Vector2 = mv.tile_pos_to_screen(float(st.x) + 0.5, float(st.y) + 0.5)
	mv.civ_hover_override = c + Vector2(2, 1)
	mv.update_frame(0.0)
	print("WV SHOT map ppt %.2f hover '%s'" % [mv.ppt, mv.civ_tip_text().replace("\n", " | ")])

## lane worldview2: SHOT-ONLY marks (ids from GALLERY_SID, never in the sim) laid out in a grid round the real
## site so one map view shows every icon the map can draw: humans camp / village / town / city (capital pennant),
## aliens camp..city, ruins small / large; names = the size, hover note on the city. Real art and drawing code;
## the places are made up (no seed has all of these on day 1).
const GALLERY_SID := 900000
func _gallery() -> void:
	var s = main.sim
	var cm = CivMarks.of(s)
	var st: Dictionary = s.civs.sets[_sid]
	var base: Dictionary = cm.marks.get(_sid, {})
	var alien_col := -1
	for cid in s.civs.civs:
		if String(s.civs.civs[cid].species) == "alien":
			alien_col = int(s.civs.civs[cid].color)
			break
	print("WV SHOT gallery alien colour %s" % ("from an alien civ" if alien_col >= 0 else "none in this seed: a second human colour"))
	if alien_col < 0:
		for cid in s.civs.civs:
			if int(s.civs.civs[cid].color) != int(base.color):
				alien_col = int(s.civs.civs[cid].color)
				break
	var names := ["Camp", "Village", "Town", "City"]
	var rows := [[false, false], [true, false], [false, true]]     # [alien, ruins]
	var sx := 44
	var sy := 26
	var x0 := int(st.x) - sx * 3 / 2
	var y0 := int(st.y) + 30
	var n := 0
	for ri in rows.size():
		for i in (2 if rows[ri][1] else 4):
			var m: Dictionary = base.duplicate()
			m.sid = GALLERY_SID + n
			m.x = x0 + i * sx
			m.y = y0 + ri * sy
			m.alien = rows[ri][0]
			m.ruins = rows[ri][1]
			m.size = i
			m.capital = i == 3 and not m.alien
			m.color = alien_col if m.alien else int(base.color)
			m.name = ("Ruins" if i == 1 else "Ruin") if m.ruins else String(names[i])
			m.size_name = "ruins" if m.ruins else String(names[i]).to_lower()
			m.pop = 0 if m.ruins else [12, 40, 110, 260][i]
			m.known = true
			m.live = true
			cm.marks[m.sid] = m
			n += 1
	cm.version += 1
	var mv = main.map_view
	var vs: Vector2 = mv.get_viewport_rect().size
	var need := maxf(float(sx * 4) / (vs.x * 0.7), float(sy * 3) / (vs.y * 0.6))
	var zi := 0
	for i in mv.ZOOMS.size():
		if 1.0 / float(mv.ZOOMS[i]) >= need:
			zi = i
	mv.set_zoom_index(zi)
	mv.center_on(float(x0) + sx * 1.5, float(y0) + sy)
	mv.civ_hover_override = mv.tile_pos_to_screen(float(x0 + 3 * sx) + 0.5, float(y0) + 0.5) + Vector2(2, 1)
	mv.update_frame(0.0)
	var kp: Control = mv._keys_panel
	var k := float(preload("res://ui/game_theme.gd").scale_for(vs))
	print("WV SHOT %s key card %s, Pack box right edge %.0f: %s" % [_res, kp.get_rect(), vs.x * 0.5 + 131.0 * k,
		"clear" if kp.position.x >= vs.x * 0.5 + 131.0 * k else "OVERLAPS"])
	print("WV SHOT gallery %d marks, ppt %.2f, hover '%s'" % [n, mv.ppt, mv.civ_tip_text().replace("\n", " | ")])

func _next() -> void:
	_step += 1
	_t = 0.0

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join(name + ".png")
	img.save_png(p)
	print("WV SHOT %s %s" % [p, img.get_size()])

static func _near_sid(s) -> int:
	var h: Vector2i = s.colony.home
	var best := -1
	var bd := 1 << 40
	for sid in s.civs.sets:
		var st: Dictionary = s.civs.sets[sid]
		if not s.civs.life.civ[int(st.civ)].alive:
			continue
		var dx := Defs.wrap_dx(int(st.x), h.x)
		var dy := int(st.y) - h.y
		if dx * dx + dy * dy < bd:
			bd = dx * dx + dy * dy
			best = sid
	return best

## Teleport the hero from a to b in 24-tile hops, one sim step each (vision stamps every stop).
func _trip(s, a: Vector2i, b: Vector2i) -> void:
	var dx := Defs.wrap_dx(b.x, a.x)
	var dy := b.y - a.y
	var n := maxi(1, int(ceil(sqrt(float(dx * dx + dy * dy)) / 24.0)))
	for i in range(1, n + 1):
		_hero_to(s, Vector2i(a.x + dx * i / n, a.y + dy * i / n))
		s.step()
		CivMarks.of(s).update(s)                   # the minimap does this every frame in play

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

func _passable_near(s, t: Vector2i) -> Vector2i:
	for r in 8:
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) == r and s.world.passable(t.x + ox, t.y + oy):
					return t + Vector2i(ox, oy)
	return t

## Meet the civ, prime it and hurry its caravan through a real swap (news: met, caravan left, traded).
func _trade(s, cid: int) -> void:
	var c = s.civs.life.civ[cid]
	c.food = maxi(int(c.need), 1000) * 20
	c.goods = 0
	c.wealth = 1000000
	s.colony.stock[R.LOGS] = maxi(int(s.colony.stock[R.LOGS]), 150)
	s.colony.stock[R.FOOD] = 20
	s.trade.meet(s, cid, "explored")
	s.trade.far_ticks = 1
	var p: Dictionary = s.trade.plan(s, cid, s.tick)
	if (p.get("load", {}) as Dictionary).is_empty():
		print("WV SHOT civ %d: nothing to trade" % cid)
		return
	s.trade._dispatch(s, cid, p, s.tick)
	var cv: Dictionary = s.trade.caravans[s.trade.caravans.size() - 1]
	for i in 2:                                    # out -> in -> trade (the swap)
		cv.t1 = s.tick
		s.trade.step(s)
	s.events.clear()
