extends SceneTree
## Biome style sample, LOCAL headless preview (Image ops only: no GPU, no window, a few seconds).
##   <Godot console exe> --headless --path . -s tools/biomes_sample_dump.gd -- --file=biomes_wet [--out=DIR] [--k=3]
## --file = a biome file in game/art/recipes/ (name without .gd; "temperate" = the hub's own panel).
## Writes per panel: <id>_sprites.png (every bio/<id>/ sprite at k x on the panel's first ground),
## <id>_grounds.png (each new ground layer tiled 2 x 2 at 2x) and <id>_view.png (CPU approximation of the
## 2x panel view: hard tile edges, no shader transitions, no grade; the cloud render is the truth).
## Prints "BIOMES DUMP <id>: sprites N, warnings W" plus every warning, then "BIOMES DUMP errors: E".

const Hub = preload("res://game/art/recipes/biomes_sample.gd")
const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("BIOMES DUMP error: %s:%d: %s" % [file, line, why if why != "" else code])

func _initialize() -> void:
	var errs := Errs.new()
	OS.add_logger(errs)
	var file := "temperate"
	var out := "user://biomes_dump"
	var k := 3
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--file="): file = a.substr(7).trim_suffix(".gd")
		elif a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--k="): k = int(a.substr(4))
	if out.begins_with("user://") or out.begins_with("res://"):
		out = ProjectSettings.globalize_path(out)
	DirAccess.make_dir_recursive_absolute(out)
	var only: Array = [] if file == "temperate" else ["res://game/art/recipes/%s.gd" % file]
	if file == "temperate":
		only = ["none"]
	var t0 := Time.get_ticks_usec()
	var B = Hub.build_set(only, false)
	var main = Art.build(Art.ART_SEED, false)
	print("BIOMES DUMP build ms: sample %s, game %.0f" % [JSON.stringify(B.ms), (Time.get_ticks_usec() - t0) / 1000.0])
	var ps: Array = Hub.panels(only)
	if file == "temperate":
		ps = [Hub.temperate()]
	else:
		ps = ps.filter(func(p): return p["id"] != "temperate")
	for p: Dictionary in ps:
		var id: String = p["id"]
		var warns := Hub.check(p, B, main)
		var first: String = (p["grounds"] as Dictionary).values()[0][0]
		var n := 0
		for nm: String in B.images:
			if nm.begins_with("bio/%s/" % id) and not nm.contains("#"):
				n += 1
		Hub.sprite_sheet(B, id, k, first).save_png(out.path_join(id + "_sprites.png"))
		var tiles: Array = []
		for li in B.ground_names.size():
			if B.ground_names[li].begins_with(id + "_"):
				var t := Px.img(128, 128)
				for y in 128:
					for x in 128:
						t.set_pixel(x, y, B.ground_images[li].get_pixel(x % 64, y % 64))
				tiles.append(Px.scaled(t, 2))
		if not tiles.is_empty():
			Px.sheet(tiles, 4, 8, Color("#1d1728")).save_png(out.path_join(id + "_grounds.png"))
		Hub.cpu_view(p, B, main, 2).save_png(out.path_join(id + "_view.png"))
		print("BIOMES DUMP %s: sprites %d, warnings %d" % [id, n, warns.size()])
		for w in warns:
			print("  warn: ", w)
	print("BIOMES DUMP out: ", out)
	print("BIOMES DUMP errors: %d" % errs.count)
	quit()
