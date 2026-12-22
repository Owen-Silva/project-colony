extends "res://tools/levels_shots.gd"
## towers-t2: the top levels beside each other, drawn by the game's own path (lazy level atlas, night grade).
##   <godot> --path . --rendering-driver opengl3 -s tools/towers_shots.gd -- --out=DIR
## Writes, each at 1x and 0.5x, noon and midnight:
##   climb_*    every family's L5, L6, L7 side by side (works = the smelter)
##   works_*    all works kinds, one row per level (L5, L6, L7)
##   power_*    the generator at L1-L7 (its night light must be its own windows: no glow is laid over L2 and up)
##   contact_*  every L6 in one row, every L7 in the next (all families, the works kinds after them)
## Prints "TOWERS MS <name> <median ms of 5 draws> <w>x<h>" for each L5-L7 sprite, the sum per level and the atlas size.

const Ladder = preload("res://game/art/levels_ladder.gd")
const FAMS := ["homes", "works", "farm", "storage", "ranch", "mine", "research", "power"]
const ONE := "smelter"

func _run() -> void:
	await process_frame
	art = Art.build(Art.ART_SEED, true)
	var la := LevelsAtlas.new(art)
	art.levels = la
	var fams := _families()
	var works: Array = []
	var climb := {"a": [], "b": []}
	var kinds := {}
	var contact := {"L6": [], "L7": []}
	var power := {"power": []}
	for it: Array in fams.get("power", []):
		la.request(String(it[2]))
		power["power"].append(it)
	for lv in [5, 6, 7]:
		kinds["L%d" % lv] = []
	for f: String in FAMS:
		for it: Array in fams.get(f, []):
			if int(it[0]) < 5:
				continue
			la.request(String(it[2]))
			if f == "works":
				kinds["L%d" % int(it[0])].append(it)
				if String(it[1]) != ONE:
					works.append(it)
					continue
			climb["a" if FAMS.find(f) < 4 else "b"].append(it)
			if int(it[0]) >= 6:
				contact["L%d" % int(it[0])].append(it)
	for it: Array in works:
		if int(it[0]) >= 6:
			contact["L%d" % int(it[0])].append(it)
	la.flush()
	var a: Vector2 = art.atlas.get_size() if art.atlas != null else Vector2.ZERO
	print("TOWERS atlas %dx%d = %.1f MB, %d level sprites" % [int(a.x), int(a.y), a.x * a.y * 4.0 / 1048576.0, la.adopted])
	_times(fams)
	for night in [false, true]:
		for z: float in [1.0, 0.5]:
			var tag := "%s_%s" % ["midnight" if night else "noon", "1x" if z == 1.0 else "05x"]
			await _wide(climb, 1460.0, z, night, "climb_" + tag)
			await _wide(kinds, 1620.0, z, night, "works_" + tag)
			await _wide(power, 920.0, z, night, "power_" + tag)
			await _wide(contact, 2460.0, z, night, "contact_" + tag)
	_done()

## _sheet with its own row width (the parent's is SHEET_W wide, more than any picture here needs).
func _wide(rows: Dictionary, w_log: float, zoom: float, night: bool, name: String) -> void:
	var board := Board.new()
	var places: Array = []
	var y := 6.0
	for row: String in rows:
		var up := 0
		for it: Array in rows[row]:
			if art.has(String(it[2])):
				up = maxi(up, art.origin(String(it[2])).y)
		var x := 6.0
		var foot_y := y + 6.0 + float(up)
		for it: Array in rows[row]:
			var n := String(it[2])
			if not art.has(n):
				fails.append("no sprite %s" % n)
				continue
			var o: Vector2i = art.origin(n)
			var foot := Vector2(x + float(o.x), foot_y)
			places.append([foot, n])
			board.pads.append([foot, 3.0 * TPX])
			board.labels.append([Vector2(x, foot_y + 19), "L%d %s" % [int(it[0]), String(it[1]).substr(0, 12)], P.INK])
			x += 104.0 + GAP
		y = foot_y + FRONT
	board.size = Vector2(w_log, y + 4.0)
	var sv := _viewport(Vector2i(int(ceil(w_log * zoom)), int(ceil(board.size.y * zoom))), zoom)
	sv.add_child(board)
	for p: Array in places:
		var s: Sprite2D = art.make_sprite(String(p[1]))
		s.position = p[0]
		sv.add_child(s)
	if night:
		_night(sv)
	await _grab(sv, name)

func _times(fams: Dictionary) -> void:
	var sum := {5: 0.0, 6: 0.0, 7: 0.0}
	var worst := ["", 0.0]
	for f: String in FAMS:
		for it: Array in fams.get(f, []):
			if int(it[0]) < 5:
				continue
			var n := String(it[2])
			var t: Array = []
			var im: Image
			for k in 5:
				var a := Time.get_ticks_usec()
				im = Ladder.image_for(n)
				t.append(float(Time.get_ticks_usec() - a) / 1000.0)
			t.sort()
			sum[int(it[0])] += t[2]
			if t[2] > worst[1]:
				worst = [n, t[2]]
			print("TOWERS MS %s %.1f %dx%d" % [n, t[2], im.get_width(), im.get_height()])
	print("TOWERS MS sum L5 %.0f L6 %.0f L7 %.0f, worst %s %.1f" % [sum[5], sum[6], sum[7], worst[0], worst[1]])
