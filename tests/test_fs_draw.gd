extends RefCounted
## fs-draw: object_layer's row / decor lists draw through child pieces (consecutive runs, one span px strip each)
## so the renderer culls the off-screen ones. The pieces must replay the whole list in its order, nothing more.

const ObjectLayer = preload("res://game/object_layer.gd")

static func _list(n: int, axis: int) -> Array:
	var out: Array = []
	for i in n:
		var p := float(i * 24 - 40)                 # crosses strip edges, starts below 0
		var dst := Rect2(p, 3.0, 20.0, 30.0) if axis == 0 else Rect2(5.0, p, 20.0, 30.0)
		if i % 5 == 0:
			dst = Rect2(dst.position.x + 20.0, dst.position.y, -20.0, 30.0) if axis == 0 else dst   # a mirrored draw
		out.append([Rect2(i, 0, 20, 30), dst, Color(i / 64.0, 0, 0, 0.5)])
	return out

static func _replay(it) -> Array:
	var out: Array = []
	for c in it.get_children():
		out.append_array(c.items)
	return out

func test_fs_draw_pieces_replay_the_list(t) -> void:
	for axis in [0, 1]:
		var it = ObjectLayer.Items.new()
		it.axis = axis
		var l := _list(48, axis)
		it.items = l
		t.check(_replay(it) == l, "axis %d: pieces do not replay the list in order" % axis)
		t.check(it.get_child_count() >= 4, "axis %d: %d pieces for 48 draws over ~1150 px" % [axis, it.get_child_count()])
		var ok := true
		for c in it.get_children():
			t.check(c.use_parent_material and c.position == Vector2.ZERO, "a piece has its own material or offset")
			var lo := INF
			var hi := -INF
			for d in c.items:
				var r: Rect2 = d[1]
				var m: float = r.position.x + r.size.x * 0.5 if axis == 0 else r.position.y + r.size.y * 0.5
				lo = minf(lo, m)
				hi = maxf(hi, m)
			if c.items.size() > 0 and floori(lo / it.span) != floori(hi / it.span):
				ok = false
		t.check(ok, "axis %d: a piece spans two strips" % axis)
		# reused from the pool with a shorter list: leftover pieces draw nothing
		var short := l.slice(0, 3)
		it.items = short
		t.check(_replay(it) == short, "axis %d: a reused Items still draws its old pieces" % axis)
		it.items = []
		t.check(_replay(it).is_empty(), "axis %d: an emptied Items still draws" % axis)
		# whole (span INF): one piece, the old single-item draw
		it.span = INF
		it.items = l
		var full := 0
		for c in it.get_children():
			full += 1 if not c.items.is_empty() else 0
		t.check(full == 1 and _replay(it) == l, "span INF is not one piece (%d)" % full)
		it.free()
