extends SceneTree
## fs-draw: pixel diff of two shot folders (same file names). Prints "SHOTDIFF <name> px=<n differing> max=<max channel
## delta 0-255> box=<bounding box>" per pair and writes <out>/<name> (differing pixels red over a dimmed copy).
##   godot --headless -s tools/fs_draw_diff.gd -- <dirA> <dirB> <out>
func _initialize() -> void:
	var a: PackedStringArray = OS.get_cmdline_user_args()
	var da: String = a[0]
	var db: String = a[1]
	var out: String = a[2]
	DirAccess.make_dir_recursive_absolute(out)
	var total := 0
	for f in DirAccess.get_files_at(da):
		if not f.ends_with(".png"):
			continue
		var ia := Image.load_from_file(da + "/" + f)
		if not FileAccess.file_exists(db + "/" + f):
			print("SHOTDIFF %s missing in B" % f)
			total += 1
			continue
		var ib := Image.load_from_file(db + "/" + f)
		ia.convert(Image.FORMAT_RGB8)
		ib.convert(Image.FORMAT_RGB8)
		if ia.get_size() != ib.get_size():
			print("SHOTDIFF %s size %s vs %s" % [f, ia.get_size(), ib.get_size()])
			total += 1
			continue
		var pa := ia.get_data()
		var pb := ib.get_data()
		var w := ia.get_width()
		var n := 0
		var mx := 0
		var box := Rect2i()
		var o := ia.duplicate() as Image
		for i in range(0, pa.size(), 3):
			var dd := maxi(absi(pa[i] - pb[i]), maxi(absi(pa[i + 1] - pb[i + 1]), absi(pa[i + 2] - pb[i + 2])))
			var px := i / 3
			var p := Vector2i(px % w, px / w)
			if dd > 0:
				n += 1
				mx = maxi(mx, dd)
				box = Rect2i(p, Vector2i.ONE) if n == 1 else box.expand(p)
				o.set_pixelv(p, Color(1, 0, 0))
			else:
				o.set_pixelv(p, o.get_pixelv(p) * 0.4)
		if n > 0:
			o.save_png(out + "/" + f)
		total += int(n > 0)
		print("SHOTDIFF %s px=%d max=%d box=%s" % [f, n, mx, box])
	print("SHOTDIFF files_differing=%d" % total)
	quit(0)
