extends RefCounted
## Lane s3b-view: stage 3 in the world view (game/industry_view.gd made by colony_view, night_overlay's
## stage 3 lights and glows). A powered block is built straight into the colony (done = true, like the
## s3view tools) next to the hero, then the sim is stepped and colony_view.update_sprites called.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const SimIndustry = preload("res://sim/industry.gd")
const NightOverlay = preload("res://game/night_overlay.gd")
const Industry = preload("res://game/art/recipes/industry.gd")
const IndustryView = preload("res://game/industry_view.gd")

func test_s3b_night_lit_merges_industry_lights(t) -> void:
	for k in Industry.LIGHTS:
		t.check(NightOverlay.LIT.has(k) and NightOverlay.LIT[k] == Industry.LIGHTS[k], "LIT has Industry.LIGHTS[%s]" % k)

func test_s3b_wire_ends_and_seam(t) -> void:
	var iv = IndustryView.new()
	var pole := {"kind": "power_pole", "x": 10, "y": 5, "w": 1, "h": 1}
	t.check(iv._wire_off(pole, 50.0) == Vector2(Industry.POLE_TOPS[1]), "pole: wire to the right hangs on the right insulator")
	t.check(iv._wire_off(pole, -50.0) == Vector2(Industry.POLE_TOPS[0]), "pole: wire to the left hangs on the left insulator")
	var shop := {"kind": "machine_shop", "x": 0, "y": 0, "w": 3, "h": 3}
	t.check(iv._wire_off(shop, 1.0) == Vector2(Industry.WIRE_ANCHOR["machine_shop"]), "machine shop: its WIRE_ANCHOR")
	# anchor just east of the seam, a pole just west of it: the pole sits a few px LEFT of the anchor, not a world away
	iv._anchor_wx = 2.0 * Defs.TILE_PX
	var west := {"kind": "power_pole", "x": Defs.WORLD_W - 2, "y": 5, "w": 1, "h": 1}
	var fx: float = iv._foot(west).x
	t.check(fx < 0.0 and fx > -5.0 * Defs.TILE_PX, "seam: wire x relative to the anchor wraps the short way (%.1f)" % fx)
	iv.free()

func _put(s, kind: String, at: Vector2i) -> Dictionary:
	var b: Dictionary = s.colony._new_building(kind, at.x, at.y)
	b.done = true
	s.colony._add_building(b)
	return b

func _step(m, n: int = 1) -> void:
	for i in n:
		m.sim.step()
	m.colony_view.update_sprites(0.016)

func _cheat(m, name: String, args: Array = []) -> void:
	m.sim.enqueue(Commands.cheat(m.sim.tick, name, args))
	_step(m)

## Generator + 3 poles + smelter + machine shop + turbine near the hero, a mine on the nearest deposit.
func _area(m) -> Dictionary:
	var s = m.sim
	var c = s.colony
	_cheat(m, "unlock_tech", ["all"])
	var h: Vector2i = s.hero_tile()
	var base := h + Vector2i(2, -2)
	var o := {}
	o.gen = _put(s, "coal_generator", base)
	o.gen["fuel"] = 120
	o.p1 = _put(s, "power_pole", base + Vector2i(3, 2))
	o.p2 = _put(s, "power_pole", base + Vector2i(9, 2))
	o.p3 = _put(s, "power_pole", base + Vector2i(3, -5))
	o.smelter = _put(s, "smelter", base + Vector2i(-3, -1))
	o.shop = _put(s, "machine_shop", base + Vector2i(10, -2))
	o.turbine = _put(s, "wind_turbine", base + Vector2i(5, -3))
	var deps: Array = _mine_deps(s.world.deposits_in_rect(h.x - 60, h.y - 60, 120, 120))
	o.mine = {}
	if not deps.is_empty():
		var tile: Vector2i = deps[0].tiles[0]
		o.mine = s.colony._new_building("mine", tile.x, tile.y)
		o.mine.done = true
		c._add_building(o.mine)
		SimIndustry.on_place(c, o.mine)
	c.power.refresh(c)
	_step(m, 31)                         # one sim second: power writes pw
	return o

## A fixed world for the industry fx check: the first seed from 1 up whose landing has a deposit within _area's
## 60-tile look (the mine needs one). The same seed every run; a random boot seed sometimes had none (the old
## "no deposit near the hero" flake). Most seeds qualify, so this is usually one world generation.
static func _deposit_seed() -> int:
	for sd in range(1, 41):
		var p = Sim.new()
		p.new_game(sd)
		var h: Vector2i = p.hero_tile()
		if not _mine_deps(p.world.deposits_in_rect(h.x - 60, h.y - 60, 120, 120)).is_empty():
			return sd
	return 1

## v0.2.1: a mine digs only iron and coal deposits (saltpeter works / oil pumps take the new SALTPETER / OIL ones).
static func _mine_deps(deps: Array) -> Array:
	var out: Array = []
	for d: Dictionary in deps:
		if int(d.get("kind", 0)) in [Defs.Deposit.IRON, Defs.Deposit.COAL]:
			out.append(d)
	return out

func scene_test_s3b_industry_fx(t) -> void:
	var m = t._new_main()
	var sd := _deposit_seed()
	m.start_new_game(sd, Defs.Difficulty.CHILL)   # fixed world (was the random boot seed)
	t.check(m.sim.seed == sd, "industry fx runs on the fixed seed %d" % sd)
	m._process(0.016)   # repoints colony_view at the new sim (only main._process does); else it draws the boot world
	t.check(m.colony_view.sim == m.sim, "colony_view draws the new world")
	var s = m.sim
	var c = s.colony
	var cv = m.colony_view
	var iv = cv.industry
	t.check(iv != null, "colony_view made its industry view")
	var house := _put(s, "house", s.hero_tile() + Vector2i(-6, 3))
	var o := _area(m)
	var art = cv.art
	# rotor
	var e = iv._fx.get(o.turbine.id)
	t.check(e != null and e.rotor != null, "turbine has a rotor")
	if e != null and e.rotor != null:
		var wind: int = c.power.wind_pct(c)
		t.check(e.rotor.is_playing() and is_equal_approx(e.rotor.speed_scale, wind / 100.0) and e.rotor.speed_scale > 0.0,
				"rotor spins at wind %d%% (speed %.2f)" % [wind, e.rotor.speed_scale])
		t.check(e.rotor.position == Vector2(Industry.TURBINE_HUB), "rotor at TURBINE_HUB")
	# wires: one per link
	t.check(c.power.links.size() >= 4, "links: %s" % str(c.power.links))
	t.check(iv.wire_count == _span(c.power.links), "a spanning wire set: nodes - networks (%d wires, %d links, want %d)" % [iv.wire_count, c.power.links.size(), _span(c.power.links)])
	t.check(iv.wire_count < c.power.links.size(), "not the whole web of links (%d < %d)" % [iv.wire_count, c.power.links.size()])
	# ore pile
	if not o.mine.is_empty():
		var me = iv._fx.get(o.mine.id)
		var res := int(o.mine.get("ore", -1))
		t.check(res >= 0, "mine on a deposit digs something (ore %d)" % res)
		var want := "fx/ore_pile/" + ("coal" if res == Defs.Res.COAL else "iron")
		t.check(me != null and me.pile != null and me.pile.visible and me.pile.texture == art.tex(want), "mine shows %s" % want)
	else:
		t.check(false, "no deposit near the hero to test the mine")
	# generator smoke: fuelled + running (connected, pw > 0)
	var ge = iv._fx.get(o.gen.id)
	t.check(int(o.gen.get("pw", 0)) > 0, "generator runs (pw %d)" % int(o.gen.get("pw", 0)))
	t.check(ge != null and ge.stack != null and ge.stack.visible, "fuelled running generator smokes")
	t.check(iv.lit(o.gen.id), "fuelled generator is lit")
	# smelter sparks: a colonist crafting there (faked task, then a forced refresh without stepping)
	var se = iv._fx.get(o.smelter.id)
	t.check(se != null and (se.stack == null or not se.stack.visible), "idle smelter: no sparks")
	var ag: Dictionary = c.agents[0]
	var saved = ag.task
	ag.task = {"k": "craft", "w": true, "b": o.smelter.id}
	iv._force = true
	cv.update_sprites(0.016)
	t.check(se != null and se.stack != null and se.stack.visible and iv.lit(o.smelter.id), "working smelter sparks + is lit")
	t.check(iv.glow_n >= 2, "glows: smelter + generator (%d)" % iv.glow_n)
	ag.task = saved
	# stage 1-2 building: nothing; site: nothing
	t.check(not iv._fx.has(house.id), "no FX entry for a stage 1-2 house")
	var site: Dictionary = c._new_building("smelter", o.shop.x + 6, o.shop.y)
	c._add_building(site)
	_step(m)
	t.check(not iv._fx.has(site.id), "no FX for a site")
	# fire: start_fire on the (wooden) mine, grows, goes when out
	var fb: Dictionary = o.mine if not o.mine.is_empty() else o.p1
	_cheat(m, "start_fire", [fb.id])
	var fe = iv._fx.get(fb.id)
	t.check(int(fb.get("fire", 0)) > 0, "start_fire lit it")
	t.check(fe != null and fe.flames.size() >= 1 and fe.flames[0].visible, "fire shows flames")
	fb.fire = 30
	_step(m)
	var shown := 0
	for f in fe.flames:
		shown += int(f.visible)
	t.check(shown == fe.flames.size() and shown >= 3, "a 2x2 fire at 30 s shows all its flames (%d)" % shown)
	t.check(fe.host.self_modulate != Color.WHITE, "burning building darkens")
	o.shop.fire = 30
	_step(m)
	var she = iv._fx.get(o.shop.id)
	t.check(she.flames.size() > fe.flames.size(), "3x3 fire has more flames (%d vs %d)" % [she.flames.size(), fe.flames.size()])
	fb.erase("fire")
	o.shop.erase("fire")
	_step(m)
	shown = 0
	for f in fe.flames + fe.smokes + she.flames + she.smokes:
		shown += int(f.visible)
	t.check(shown == 0 and fe.host.self_modulate == Color.WHITE, "fire FX gone when out (%d left)" % shown)
	# wear badge
	_cheat(m, "wear", [o.shop.id, 50])
	t.check(she.wear != null and she.wear.visible, "wear 50: badge")
	_cheat(m, "wear", [o.shop.id, 10])
	t.check(she.wear != null and not she.wear.visible, "wear 10: no badge")
	# pools don't grow; the wire layer doesn't redraw when nothing changes
	var n0: int = _nodes(iv)
	var r0: int = iv.wire_rebuilds
	for i in 6:
		_step(m, 15)
	t.check(_nodes(iv) == n0, "pools steady over repeated updates (%d -> %d nodes)" % [n0, _nodes(iv)])
	t.check(iv.wire_rebuilds == r0, "wires not redrawn without a change (%d -> %d)" % [r0, iv.wire_rebuilds])
	var p4 := _put(s, "power_pole", Vector2i(o.p2.x + 6, o.p2.y))
	_step(m, 31)
	t.check(iv.wire_rebuilds > r0 and iv.wire_count == _span(c.power.links), "a new pole: wires rebuilt (%d, want %d)" % [iv.wire_count, _span(c.power.links)])
	var _u = p4
	# zoom change redraws with the new width
	r0 = iv.wire_rebuilds
	m._set_zoom(0.5)
	cv.update_sprites(0.016)
	t.check(iv.wire_rebuilds > r0, "zoom change redraws the wires")
	m._set_zoom(2.0)
	cv.update_sprites(0.016)
	# sim.fx drained: lightning flash + bolt, puffs
	s.fx.append({"k": "lightning", "id": o.gen.id, "x": o.gen.x, "y": o.gen.y})
	s.fx.append({"k": "fire_out", "id": o.gen.id, "x": o.gen.x, "y": o.gen.y})
	s.fx.append({"k": "repaired", "id": o.shop.id, "x": o.shop.x, "y": o.shop.y})
	cv.update_sprites(0.016)
	t.check(s.fx.is_empty(), "sim.fx drained")
	t.check(iv.flash > 0.0 and iv._bolt.visible, "lightning: flash + bolt")
	var puffs := 0
	for p in iv._puffs:
		puffs += int(p.visible)
	t.check(puffs >= 2, "fire_out / repaired puffs (%d)" % puffs)
	for i in 40:
		cv.update_sprites(0.05)
	t.check(iv.flash == 0.0 and not iv._bolt.visible, "flash and bolt fade")
	# night: glows over the grade, lights only while working
	_cheat(m, "time_set", ["midnight"])
	m.night.update_frame(s, m, 0.016, true)
	t.check(m.night.glow_count >= 1, "night: generator glow drawn (%d)" % m.night.glow_count)
	o.gen.fuel = 0
	_step(m)
	m.night.update_frame(s, m, 0.016, true)
	t.check(not iv.lit(o.gen.id) and m.night.glow_count == 0, "no fuel: no glow (%d)" % m.night.glow_count)
	# reset: everything dropped
	cv.reset()
	t.check(iv._fx.is_empty() and iv.wire_count == 0, "reset clears the industry view")
	m.queue_free()

## Wires a spanning forest of `links` has: distinct nodes - connected groups.
func _span(links: Array) -> int:
	var parent := {}
	for l in links:
		for id in l:
			if not parent.has(id):
				parent[id] = id
		var a: int = _find(parent, l[0])
		var b: int = _find(parent, l[1])
		if a != b:
			parent[maxi(a, b)] = mini(a, b)
	var roots := {}
	for id in parent:
		roots[_find(parent, id)] = true
	return parent.size() - roots.size()

func _find(parent: Dictionary, i: int) -> int:
	while parent[i] != i:
		i = parent[i]
	return i

## FX nodes held by the industry view (entries + their children + wire buckets + puffs).
func _nodes(iv) -> int:
	var n: int = iv._buckets.size() + iv._puffs.size()
	for id in iv._fx:
		n += 1 + iv._fx[id].root.get_child_count()
	return n

## Every stage 3 kind, finished, burning and worn at once: no script errors, an entry each.
func scene_test_s3b_every_s3_kind(t) -> void:
	var m = t._new_main()
	var s = m.sim
	var cv = m.colony_view
	_cheat(m, "unlock_tech", ["all"])
	var h: Vector2i = s.hero_tile()
	var ids := []
	var i := 0
	for kind in Defs.BUILD_ORDER_S3:
		if not Defs.has_kind(kind) or not Defs.is_s3_kind(kind):
			continue
		var b := _put(s, kind, h + Vector2i(-12 + i * 4, 6))
		b.fire = 12
		b.wear = 60
		ids.append(b.id)
		i += 1
	s.colony.power.refresh(s.colony)
	_step(m, 2)
	for id in ids:
		t.check(cv.industry._fx.has(id), "entry for %s" % s.colony.building(id).kind)
	t.check(i >= 8, "all 8 stage 3 kinds placed (%d)" % i)
	m.queue_free()
