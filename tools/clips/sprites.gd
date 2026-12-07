extends SceneTree
## The game's own code-drawn art (game/art/art.gd ArtSet, built from code at ART_SEED) as transparent 1x PNGs,
## for the landing page. Headless (the art is drawn into Images on the CPU).
##   <godot> --headless --path . -s tools/clips/sprites.gd -- --out=DIR [--groups=building,icon,colonist,hero]
## Writes DIR/<name with / -> __>.png for every image whose group (first path part) is listed, plus
## DIR/_names.txt (every image name in the set, with its size and animation membership).

const Art = preload("res://game/art/art.gd")

func _init() -> void:
	var out := "user://clip_sprites"
	var groups := PackedStringArray(["building", "icon", "colonist", "hero"])
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--groups="): groups = a.substr(9).split(",", false)
	DirAccess.make_dir_recursive_absolute(out)
	var s = Art.build(Art.ART_SEED, false)
	var anim_of := {}
	for an: String in s.anims:
		for f in s.anims[an]["frames"]:
			anim_of[f] = an
	var keys: Array = s.images.keys()
	keys.sort()
	var lines := PackedStringArray()
	var n := 0
	for name: String in keys:
		var img: Image = s.images[name]
		lines.append("%s %dx%d %s" % [name, img.get_width(), img.get_height(), anim_of.get(name, "")])
		if groups.has(name.split("/")[0]):
			img.save_png(out.path_join(name.replace("/", "__").replace("#", "_") + ".png"))
			n += 1
	var f := FileAccess.open(out.path_join("_names.txt"), FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n")
	f.close()
	print("CLIP sprites: %d of %d images written to %s" % [n, keys.size(), out])
	quit()
