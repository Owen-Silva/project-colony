extends SceneTree
## Lane planet-rules: the real game on a toxic planet (Breath bar, the 30 second warning, no air left) and the planet
## card of the space map with the longest words.
##   <godot> --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/planet_rules_shots.gd -- --no-title --out=shots --tag=720
## Files: <tag>_breath.png, <tag>_warning.png, <tag>_noair.png, <tag>_swim.png (all with the goal cards open),
## <tag>_nocards.png (a goal turned away), <tag>_card_<n>.png. Prints PLANETRULESSHOT lines with the bar's rectangle.

const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Galaxy = preload("res://sim/space/galaxy.gd")
const PlanetRules = preload("res://sim/space/planet_rules.gd")
const Case = preload("res://tests/test_planet_rules.gd")
const SpaceMap = preload("res://ui/space_map.gd")
const FULL := Defs.HERO_BREATH_TICKS * Defs.BREATH_REFILL_TICKS

var main
var out := "shots"
var tag := "720"

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _run() -> void:
	main.mouse_override = Vector2(-4000, -4000)
	await create_timer(1.5).timeout
	var s = Case._field(Case._mods(PlanetRules.LOW, PlanetRules.TOXIC))[0]
	main._attach(s)
	await create_timer(4.0).timeout
	s.hero_air = FULL * 6 / 10
	await create_timer(1.0).timeout
	await _shot("breath")
	s.hero_air = FULL - PlanetRules.TOXIC_WARN * PlanetRules.TOXIC_AIR / PlanetRules.TOXIC_EVERY - 20
	await create_timer(2.0).timeout
	await _shot("warning")
	s.hero_air = FULL
	await create_timer(1.2).timeout
	await _shot("noair")
	var at := Vector2i(s.hero_x >> 8, s.hero_y >> 8)
	for y in range(-3, 4):
		for x in range(-3, 4):
			s.world.set_tile(at.x + x, at.y + y, Defs.Terrain.WATER)
	s.hero_air = FULL / 10
	await create_timer(1.2).timeout
	await _shot("swim")
	s.players[0].goals.dismissed = true
	s.hero_air = FULL / 10
	await create_timer(1.2).timeout
	await _shot("nocards")
	main.queue_free()
	await process_frame
	await _cards()
	print("PLANETRULESSHOT DONE %s" % tag)
	quit()

## The first toxic world to land on, the first heavy one with thin air, and the first barren one.
func _cards() -> void:
	var g := Galaxy.new(777, Galaxy.NORMAL)
	var known := {"systems": {}, "bodies": {}}
	var pick := {}
	for sys in g.size:
		known.systems[sys] = true
		for id in g.body_ids(sys):
			known.bodies[id] = true
			var r = PlanetRules.of_mods(g.body(id).params.mods)
			var kind: int = g.body(id).kind
			if g.body(id).landable:
				if r.air == PlanetRules.TOXIC and not pick.has("toxic"):
					pick["toxic"] = id
				elif r.air == PlanetRules.THIN and r.gravity == PlanetRules.HIGH and not pick.has("thin"):
					pick["thin"] = id
				if kind == Galaxy.Kind.BARREN and not pick.has("barren"):
					pick["barren"] = id
	var m := SpaceMap.new()
	root.add_child(m)
	await create_timer(0.3).timeout
	for what: String in pick:
		m.open(g, known, "Home")
		await create_timer(0.3).timeout
		m.open_system(Galaxy.system_of(pick[what]))
		await create_timer(0.3).timeout
		m.select(pick[what])
		await create_timer(0.3).timeout
		await _shot("card_" + what)
		m.close()

func _shot(what: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out.path_join("%s_%s.png" % [tag, what]))
	var where := ""
	if is_instance_valid(main) and not main.is_queued_for_deletion():
		var bar: Rect2 = main.hud_survival.breath_bar.get_global_rect()
		var goals = main.get_node("GoalCards")
		where = "bar %s goals %s %s crossing %s" % [bar, goals.shown, goals.placed, bar.intersects(goals.placed)]
	print("PLANETRULESSHOT %s %s %s" % [tag, what, where])
