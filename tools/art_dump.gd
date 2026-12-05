extends SceneTree
## Headless art preview: builds the art (no GPU) and writes zoomed PNG sheets to look at.
##   <console exe> --headless --path . -s tools/art_dump.gd -- [--out=DIR] [--only=tree,colonist] [--scale=4] [--bg=6fae4c]
## One PNG per group (first path part of the name: tree, building, colonist, ...); animations are
## one row each (all frames, left to right). Default out = user://art_dump/. Prints build ms.

const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")

func _init() -> void:
	var out := "user://art_dump"
	var only: PackedStringArray = []
	var k := 4
	var bg := Color("#6fae4c")
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--only="): only = a.substr(7).split(",", false)
		elif a.begins_with("--scale="): k = int(a.substr(8))
		elif a.begins_with("--bg="): bg = Color(a.substr(5))
	DirAccess.make_dir_recursive_absolute(out if out.is_absolute_path() and not out.begins_with("user://") else ProjectSettings.globalize_path(out))
	var s = Art.build(Art.ART_SEED, false)
	print("ART build ms: ", s.ms)
	var groups := {}   # group -> Array of rows (each row = Array[Image])
	var in_anim := {}
	for an: String in s.anims:
		var row: Array = []
		for f in s.anims[an]["frames"]:
			row.append(s.images[f]); in_anim[f] = true
		_group(groups, an).append(row)
	var singles := {}
	var keys: Array = s.images.keys()
	keys.sort()
	for n: String in keys:
		if in_anim.has(n):
			continue
		var g := n.split("/")[0]
		if not singles.has(g): singles[g] = []
		singles[g].append(s.images[n])
	for g in singles:
		_group(groups, g + "/").append_array(_chunks(singles[g], 8))
	for g: String in groups:
		if not only.is_empty() and not only.has(g):
			continue
		var rows: Array = groups[g]
		var imgs: Array = []
		var cols := 1
		for r in rows:
			cols = maxi(cols, r.size())
		for r in rows:
			for i in cols:
				imgs.append(r[i] if i < r.size() else Px.img(1, 1))
		var sheet := Px.sheet(imgs, cols, 4, bg)
		var path := out.path_join(g.replace("/", "_") + ".png")
		Px.scaled(sheet, k).save_png(path)
		print("wrote ", path, "  (", rows.size(), " rows)")
	quit(0)

func _group(groups: Dictionary, name: String) -> Array:
	var g := name.split("/")[0]
	if not groups.has(g): groups[g] = []
	return groups[g]

func _chunks(arr: Array, n: int) -> Array:
	var out: Array = []
	for i in range(0, arr.size(), n):
		out.append(arr.slice(i, i + n))
	return out
