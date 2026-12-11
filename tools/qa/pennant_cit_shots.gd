extends SceneTree
## v0.2.1 lane pennant: the family flag with citizens ON (game/citizen_view.gd _sync_buildings), in the real game
## (main.tscn) at 1920x1080. Lands the dev-only Developed city (like tools/dev_city_shots.gd) and shoots the town at the
## default zoom (2x): once on the town hall, once on the nearest private building. Prints the citizen-view mark counts.
## Judge by the "PENCIT" lines, "PENCIT DONE" and no SCRIPT ERROR. Run: tools/qa/cloud_pennant_shots.sh.

const Defs = preload("res://sim/defs.gd")
const DevBuild = preload("res://game/dev_build.gd")

const SEED := 4242

var main
var out := "shots"
var _q: Array = []
var _t := 0.0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	DevBuild.force_dev_starts = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([0.2, func(): root.get_window().size = Vector2i(1920, 1080)])
	_q.append([3.0, func(): _land()])
	_q.append([3.0, func(): _look_at(_hall(main.sim.colony), 2.0)])
	_q.append([1.5, func(): _count(); _shot("cit_town_2_0")])
	_q.append([0.1, func(): _look_at(_private(main.sim.colony), 2.0)])
	_q.append([1.5, func(): _shot("cit_private_2_0")])
	_q.append([0.3, func(): print("PENCIT DONE")])

func _process(d: float) -> bool:
	_t += d
	if _q.is_empty():
		return true
	if _t >= float(_q[0][0]):
		var step: Callable = _q.pop_front()[1]
		_t = 0.0
		step.call()
	return _q.is_empty()

func _land() -> void:
	var meta: Dictionary = main.world_store.create_world("Developed city", SEED, Defs.Difficulty.CHILL, "")
	meta["dev_start"] = "city"
	main.world_store.save_meta(meta)
	var err: String = main._land_new_world(String(meta.id))
	if main.title != null:
		main.title.visible = false
	main.mouse_override = Vector2(-4000, -4000)
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()   # the Controls card would cover the left of the town
	var c = main.sim.colony
	var priv := 0
	for b in c.buildings:
		if int(b.get("own", 0)) > 0:
			priv += 1
	print("PENCIT land err='%s' buildings %d private %d citizens %s" % [err, c.buildings.size(), priv,
		preload("res://sim/citizens/view_api.gd").cit(main.sim) != null])

func _count() -> void:
	var cv = main.get_node_or_null("CitizenLabels/CitizenView")
	if cv == null:
		print("PENCIT no CitizenView")
		return
	var n := {"crest": 0, "vacant": 0, "public": 0, "pole": 0}
	for id in cv._builds:
		var rec: Dictionary = cv._builds[id]
		var cr := int(rec.crest)
		n["crest" if cr > 0 else ("vacant" if cr == 0 else "public")] += 1
		if rec.get("pole") != null:
			n.pole += 1
	print("PENCIT marks %s" % str(n))

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("pennant_%s.png" % name)
	img.save_png(p)
	print("PENCIT SHOT %s %s" % [p, img.get_size()])

func _look_at(t: Vector2i, zoom: float) -> void:
	var s = main.sim
	s.hero_x = posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._set_zoom(zoom)
	main._reset_view()

func _hall(c) -> Vector2i:
	for b in c.buildings:
		if String(b.kind) == "town_hall":
			return Vector2i(int(b.x) + 1, int(b.y) + 1)
	return c.home

## The private workshop (else any private building) nearest the hall, so one shot surely has family flags in it.
func _private(c) -> Vector2i:
	var h := _hall(c)
	var best := h
	var bd := 1 << 30
	for pass_n in 2:
		for b in c.buildings:
			if int(b.get("own", 0)) <= 0:
				continue
			if pass_n == 0 and not ["smithy", "arsenal", "powder_mill", "steel_mill"].has(String(b.kind)):
				continue
			var p := Vector2i(int(b.x) + int(b.w) / 2, int(b.y) + int(b.h) / 2)
			var d: int = (p - h).length_squared()
			if d < bd:
				bd = d
				best = p
		if bd < (1 << 30):
			print("PENCIT private look at %s (%s)" % [best, "workshop" if pass_n == 0 else "any"])
			break
	return best
