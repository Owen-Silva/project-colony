extends RefCounted
## Lane letters (view): game/courier_layer.gd draws the letter couriers ("Courier · Sam's colony" label, outfit in
## the sender's colour, hover card) and game/map_view.gd's courier_icons puts them on the map / minimap.
## The sim side (sim.letters, sending, walking) is the sim lane's; here a real Letters object
## (sim/letters.gd) gets hand-made courier dicts, read through CourierLayer.letters_override, on a small fake
## sim (players + tick), so these tests need no world generation.
## Covered: the label text, the hover privacy rule (only sender / recipient read where it goes; never the letter
## text), zero work while there is no courier, fog (another sender's courier only on my live vision, my own
## always), facing, the gift parcel, the pool staying bounded, labels kept off world labels (lane letters-art).

const Defs = preload("res://sim/defs.gd")
const Letters = preload("res://sim/letters.gd")
const MeView = preload("res://game/me_view.gd")
const MapView = preload("res://game/map_view.gd")
const CourierLayer = preload("res://game/courier_layer.gd")

const VP := Vector2(960, 540)            # view in world px (1920x1080 at 2x)
const SECRET := "meet me at the old mill at dawn"

## Vision stubs: every cell live / none live (MeView.sees_live reads is_live).
class AllVision extends RefCounted:
	func is_live(_tx: int, _ty: int) -> bool:
		return true

class NoVision extends RefCounted:
	func is_live(_tx: int, _ty: int) -> bool:
		return false

class FakePlayer extends RefCounted:
	var name := ""
	var color := 0
	var explore = null

## Just what the view reads: players (name, color, explore) and the tick. No `letters` field (like sim.gd before
## the sim lane): the layer reads CourierLayer.letters_override.
class FakeSim extends RefCounted:
	var players: Array = []
	var tick := 1000

static func _sim(vision = null) -> FakeSim:
	var s := FakeSim.new()
	for i in 3:
		var p := FakePlayer.new()
		p.name = ["Sam", "Jake", ""][i]
		p.color = i
		p.explore = vision if vision != null else AllVision.new()
		s.players.append(p)
	return s

## A courier `pid` -> `to` walking a straight row from (x0, y) for `steps` tiles (dir +1 east / -1 west), started
## `walked` ticks ago, carrying n gift units.
static func _courier(s, id: int, pid: int, to: int, x0: int, y: int, dir: int = 1, walked: int = 40, n: int = 0, leg: int = 0, lost := false) -> Dictionary:
	var keys := PackedInt32Array()
	for i in 12:
		keys.append(Defs.tkey(x0 + dir * i, y))
	return {"id": id, "pid": pid, "to": to, "letter": id, "leg": leg, "path": keys, "t0": int(s.tick) - walked,
		"res": 0, "n": n, "lost": lost}

static func _letters(s, couriers: Array) -> Object:
	var lt = Letters.new()
	for c in couriers:
		lt.couriers.append(c)
		lt.letters.append({"id": int(c.letter), "from": int(c.pid), "to": int(c.to), "text": SECRET, "tick": int(s.tick) - 50, "read": false})
	return lt

## [layer, ysort, holder] under t.root; the caller frees the holder (and clears the override).
func _make(t, s, me: int) -> Array:
	var holder := Node2D.new()
	t.root.add_child(holder)
	var layer = CourierLayer.new()
	holder.add_child(layer)
	var ys := Node2D.new()
	ys.y_sort_enabled = true
	holder.add_child(ys)
	layer.sim = s
	layer.ysort = ys
	layer.me = me
	return [layer, ys, holder]

## Camera (unwrapped world px) on a tile position; floating origin snapped like main does.
func _go(layer, tile: Vector2) -> Vector2:
	var cam := tile * float(Defs.TILE_PX)
	var cpx := float(Defs.CHUNK_SIZE * Defs.TILE_PX)
	layer.origin_x = snappedf(cam.x, cpx)
	layer.origin_y = snappedf(cam.y, cpx)
	layer.update_view(cam.x, cam.y, VP, 1.0)
	return cam

func _visible(ys: Node2D) -> int:
	var n := 0
	for c in ys.get_children():
		if c.visible:
			n += 1
	return n

func _done(m: Array) -> void:
	CourierLayer.letters_override = null
	(m[2] as Node).queue_free()

# --- pure ---------------------------------------------------------------------------------------------

func test_courier_label_text(t) -> void:
	var s := _sim()
	t.check(CourierLayer.label_text(s, 0) == "Courier · Sam's colony", "label: %s" % CourierLayer.label_text(s, 0))
	t.check(CourierLayer.label_text(s, 1) == "Courier · Jake's colony", "label: %s" % CourierLayer.label_text(s, 1))
	t.check(CourierLayer.label_text(s, 2) == "Courier · Player 3's colony", "unnamed sender: %s" % CourierLayer.label_text(s, 2))
	t.check(CourierLayer.colony_name(s, 0) == "Sam's colony", "colony name")

func test_courier_hover_privacy(t) -> void:
	var s := _sim()
	var c := _courier(s, 1, 0, 1, 20, 20, 1, 40, 0)
	var third := "\n".join(CourierLayer.hover_lines(s, c, 2))
	var sender := "\n".join(CourierLayer.hover_lines(s, c, 0))
	var recip := "\n".join(CourierLayer.hover_lines(s, c, 1))
	t.check(third == "Courier from Sam's colony\ncarrying a letter", "third player card: %s" % third.c_escape())
	t.check(not third.contains("Jake") and not third.contains("to "), "a third player never reads the destination")
	t.check(sender == "Courier from Sam's colony\ncarrying a letter\nto Jake's colony", "sender card: %s" % sender.c_escape())
	t.check(recip == sender, "the recipient reads the same card as the sender: %s" % recip.c_escape())
	c.n = 5
	var gift := "\n".join(CourierLayer.hover_lines(s, c, 2))
	t.check(gift == "Courier from Sam's colony\ncarrying a letter + a gift", "gift card: %s" % gift.c_escape())
	c.n = 0
	c.leg = 1
	var home3 := "\n".join(CourierLayer.hover_lines(s, c, 2))
	var home1 := "\n".join(CourierLayer.hover_lines(s, c, 1))
	t.check(home3 == "Courier from Sam's colony\nCourier walking home", "leg 1, third: %s" % home3.c_escape())
	t.check(home1.ends_with("delivered to Jake's colony"), "leg 1, recipient: %s" % home1.c_escape())
	c.lost = true
	var lost3 := "\n".join(CourierLayer.hover_lines(s, c, 2))
	var lost0 := "\n".join(CourierLayer.hover_lines(s, c, 0))
	t.check(lost3 == "Courier from Sam's colony\nCourier walking home\nletter lost", "lost, third: %s" % lost3.c_escape())
	t.check(lost0.ends_with("letter lost\nto Jake's colony"), "lost, sender: %s" % lost0.c_escape())
	for txt in [third, sender, recip, gift, home3, home1, lost3, lost0]:
		t.check(not String(txt).contains(SECRET) and not String(txt).contains("mill"), "the card never shows the letter text")

func test_courier_map_icons_fog(t) -> void:
	var s := _sim(NoVision.new())
	var mine := _courier(s, 1, 1, 0, 30, 30)
	var theirs := _courier(s, 2, 0, 2, 40, 40)
	CourierLayer.letters_override = _letters(s, [mine, theirs])
	var out: Array = []
	var n := MapView.courier_icons(s, 1, NoVision.new(), out)
	t.check(n == 1 and out.size() == 1, "map: only my own courier off live vision (%d)" % n)
	if n == 1:
		t.check((out[0][1] as Color) == MeView.color(s, 1), "map icon in the sender's colour")
	n = MapView.courier_icons(s, 1, AllVision.new(), out)
	t.check(n == 2, "map: both on live vision (%d)" % n)
	CourierLayer.letters_override = null
	n = MapView.courier_icons(s, 1, AllVision.new(), out)
	t.check(n == 0 and out.is_empty(), "map: no letters object = no icons")

## Lane letters-art (labels): the de-clutter rule, pure geometry (screen px). A label overlapping a world label
## ("Home" at 2560x1440) is lifted just over it; stacked blockers lift it over all; too far = NAN (left out).
func test_courier_label_shift(t) -> void:
	var k := 4.0
	var box := CourierLayer.label_box_at(Vector2(200, 120), 160.0, k)
	t.check(box.size.x == 160.0 + 2.0 * k and box.end.y > 120.0 and box.position.y < 120.0 - 7.0 * k,
		"label box covers the text and its outline: %s" % box)
	var far := [Rect2(600, 100, 40, 36)]
	t.check(CourierLayer.label_shift(box, far, 200.0) == 0.0, "clear of every world label: not moved")
	var home := Rect2(180, 110, 60, 36)                  # "Home" under the label's middle
	var dy := CourierLayer.label_shift(box, [home], 200.0)
	var moved := Rect2(box.position + Vector2(0, dy), box.size)
	t.check(not is_nan(dy) and dy < 0.0, "overlapping Home: lifted (dy %s)" % dy)
	t.check(not moved.intersects(home.grow(CourierLayer.LABEL_GAP)), "lifted clear of Home (+gap): %s vs %s" % [moved, home])
	t.check(moved.end.y >= home.position.y - CourierLayer.LABEL_GAP - 1.0, "lifted just clear, no further (%s)" % moved)
	var stack := [home, Rect2(150, home.position.y - 40.0, 100, 36)]    # a second label right above Home
	var dy2 := CourierLayer.label_shift(box, stack, 400.0)
	var moved2 := Rect2(box.position + Vector2(0, dy2), box.size)
	var clear2 := not is_nan(dy2)
	for r: Rect2 in stack:
		if clear2 and moved2.intersects(r.grow(CourierLayer.LABEL_GAP)):
			clear2 = false
	t.check(clear2 and dy2 < dy, "stacked labels: lifted over both (dy %s)" % dy2)
	t.check(is_nan(CourierLayer.label_shift(box, stack, 20.0)), "no clear spot within the limit: left out (NAN)")
	t.check(CourierLayer.label_shift(box, [], 0.0) == 0.0, "nothing to avoid: not moved")

# --- scene --------------------------------------------------------------------------------------------

## The layer applies the rule: a world label on the courier label's spot lifts it, a tall stack drops it, and two
## couriers side by side never print their labels over each other.
func scene_test_courier_label_declutter(t) -> void:
	var s := _sim()
	var c := _courier(s, 1, 0, 1, 14, 20)
	var lt = _letters(s, [c])
	CourierLayer.letters_override = lt
	var m := _make(t, s, 2)
	var layer = m[0]
	layer.avoid_override = []
	_go(layer, Vector2(20, 20))
	t.check(layer.label_count() == 1 and layer.labels_nudged == 0, "nothing in the way: label at its spot")
	var natural: Rect2 = layer.label_rect(0)
	t.check(natural.size.x > 0.0, "label box known (%s)" % natural)
	var home := Rect2(natural.get_center() - Vector2(30, 10), Vector2(60, natural.size.y))
	layer.avoid_override = [home]
	_go(layer, Vector2(20, 20))
	var r: Rect2 = layer.label_rect(0)
	t.check(layer.label_count() == 1 and layer.labels_nudged == 1, "over a world label: lifted (%d nudged)" % layer.labels_nudged)
	t.check(not r.intersects(home.grow(CourierLayer.LABEL_GAP)) and r.position.y < natural.position.y, "clear of it: %s vs %s" % [r, home])
	var wall := Rect2(natural.position.x - 50.0, natural.position.y - natural.size.y * 6.0, natural.size.x + 100.0, natural.size.y * 1.2)
	layer.avoid_override = [home, Rect2(home.position - Vector2(0, natural.size.y), home.size), wall]
	var blocks: Array = layer.avoid_override
	for i in 6:   # a stack taller than MAX_NUDGE_LINES lines over the label
		blocks.append(Rect2(natural.position + Vector2(0, -natural.size.y * float(i)), natural.size))
	_go(layer, Vector2(20, 20))
	t.check(layer.label_count() == 0 and layer.labels_skipped == 1, "no clear spot: left out (%d labels)" % layer.label_count())
	t.check(layer.shown(1), "the courier itself still drawn")
	# two couriers side by side: the second label lifts over the first
	layer.avoid_override = []
	lt.couriers.append(_courier(s, 2, 1, 0, 14, 20))
	_go(layer, Vector2(20, 20))
	t.check(layer.label_count() == 2, "both labelled (%d)" % layer.label_count())
	if layer.label_count() == 2:
		var a: Rect2 = layer.label_rect(0)
		var b: Rect2 = layer.label_rect(1)
		t.check(not a.intersects(b), "courier labels never overlap: %s / %s" % [a, b])
	layer.avoid_override = null
	_done(m)

func scene_test_courier_zero_work_without_couriers(t) -> void:
	var s := _sim()
	var m := _make(t, s, 0)
	var layer = m[0]
	var ys: Node2D = m[1]
	CourierLayer.letters_override = null
	for i in 3:
		_go(layer, Vector2(20, 20))
	t.check(layer.work_frames == 0 and layer.get_child_count() == 0 and ys.get_child_count() == 0,
		"no letters object: no work, no nodes (%d frames, %d children)" % [layer.work_frames, layer.get_child_count()])
	var lt = _letters(s, [])
	CourierLayer.letters_override = lt
	for i in 3:
		_go(layer, Vector2(20, 20))
	t.check(layer.work_frames == 0 and layer.get_child_count() == 0 and ys.get_child_count() == 0,
		"letters but no courier: no work, no nodes (%d)" % layer.work_frames)
	lt.couriers.append(_courier(s, 7, 0, 1, 18, 20))
	_go(layer, Vector2(20, 20))
	t.check(layer.work_frames == 1 and layer.couriers_shown == 1 and _visible(ys) == 1, "a courier: drawn (%d shown)" % layer.couriers_shown)
	lt.couriers.clear()
	for i in 4:
		_go(layer, Vector2(20, 20))
	t.check(layer.work_frames == 2, "courier gone: one frame to hide it, then no work again (%d)" % layer.work_frames)
	t.check(_visible(ys) == 0 and layer.label_count() == 0 and not layer.hover_shown(), "nothing left on screen")
	_done(m)

func scene_test_courier_drawn_labelled_and_faced(t) -> void:
	var s := _sim()
	var east := _courier(s, 1, 0, 1, 14, 20, 1, 40, 0)
	var west := _courier(s, 2, 1, 0, 30, 22, -1, 40, 4)
	var lt = _letters(s, [east, west])
	CourierLayer.letters_override = lt
	var m := _make(t, s, 2)
	var layer = m[0]
	var ys: Node2D = m[1]
	_go(layer, Vector2(20, 21))
	t.check(layer.couriers_shown == 2 and _visible(ys) == 2, "both couriers drawn (%d)" % layer.couriers_shown)
	var p: Vector2 = lt.courier_pos(east, float(s.tick))[0]
	var want := Vector2(p.x * Defs.TILE_PX - layer.origin_x, p.y * Defs.TILE_PX - layer.origin_y).round()
	var ne: Node2D = layer.node_of(1)
	var nw: Node2D = layer.node_of(2)
	t.check(ne != null and ne.position.distance_to(want) < 1.0, "the courier stands at courier_pos %s" % want)
	t.check(ne != null and ne.scale.x == 1.0 and nw != null and nw.scale.x == -1.0, "facing from courier_pos (east +1, west -1)")
	var labels := {}
	for i in layer.label_count():
		labels[layer.label_at(i)] = layer.label_color(i)
	t.check(labels.get("Courier · Sam's colony") == MeView.color(s, 0), "label 'Courier · Sam's colony' in Sam's colour")
	t.check(labels.get("Courier · Jake's colony") == MeView.color(s, 1), "label 'Courier · Jake's colony' in Jake's colour")
	var w0 = layer._live[1]
	var w1 = layer._live[2]
	t.check(w0.sp[3].modulate == MeView.color(s, 0) and w1.sp[3].modulate == MeView.color(s, 1), "tabard in the sender's colour")
	t.check(not w0.sp[1].visible and w1.sp[1].visible and w1.sp[1].texture != null, "gift parcel only with goods (n > 0)")
	t.check(w0.sp[0].texture != null and w0.sp[2].texture != null, "banner and body textured")
	t.check(w0.ghost.visible and w0.ghost.get_parent().z_index > 0, "the x-ray copy is above the y-sorted world")
	# walking on: the walk frame advances, the pool does not grow
	var frames := {}
	for k in 24:
		s.tick += 2
		_go(layer, Vector2(20, 21))
		frames[layer._live[1].look] = true
	t.check(frames.size() >= 3, "walk cycle advances (%d looks)" % frames.size())
	t.check(layer.pool_size() == 2, "pool bounded (%d)" % layer.pool_size())
	_done(m)

func scene_test_courier_fog(t) -> void:
	var s := _sim(NoVision.new())
	var mine := _courier(s, 1, 1, 0, 14, 20)
	var theirs := _courier(s, 2, 0, 2, 16, 21)
	CourierLayer.letters_override = _letters(s, [mine, theirs])
	var m := _make(t, s, 1)
	var layer = m[0]
	var ys: Node2D = m[1]
	_go(layer, Vector2(20, 21))
	t.check(layer.shown(1) and not layer.shown(2) and _visible(ys) == 1, "off live vision: only my own courier (%d)" % layer.couriers_shown)
	t.check(layer.label_count() == 1 and layer.label_at(0) == "Courier · Jake's colony", "and only its label")
	s.players[1].explore = AllVision.new()
	_go(layer, Vector2(20, 21))
	t.check(layer.shown(1) and layer.shown(2) and _visible(ys) == 2, "on live vision: both (%d)" % layer.couriers_shown)
	s.players[1].explore = NoVision.new()
	_go(layer, Vector2(20, 21))
	t.check(not layer.shown(2) and _visible(ys) == 1, "fog back: theirs hidden again")
	# off screen is not drawn either
	_go(layer, Vector2(200, 200))
	t.check(layer.couriers_shown == 0 and _visible(ys) == 0, "off screen: nothing drawn")
	_done(m)

func scene_test_courier_hover_card(t) -> void:
	var s := _sim()
	var c := _courier(s, 3, 0, 1, 14, 20, 1, 40, 6)
	CourierLayer.letters_override = _letters(s, [c])
	for me in [2, 1, 0]:
		var m := _make(t, s, me)
		var layer = m[0]
		_go(layer, Vector2(20, 20))
		var n: Node2D = layer.node_of(3)
		t.check(n != null, "courier drawn for player %d" % me)
		if n == null:
			_done(m)
			return
		layer.mouse_local = n.position + Vector2(0, -12)
		_go(layer, Vector2(20, 20))
		var txt: String = layer.hover_text()
		t.check(layer.hover_shown() and txt.begins_with("Courier from Sam's colony\ncarrying a letter + a gift"), "card for %d: %s" % [me, txt.c_escape()])
		t.check(txt.contains("to Jake's colony") == (me != 2), "destination only for sender/recipient (me %d)" % me)
		t.check(not txt.contains(SECRET), "never the letter text")
		layer.mouse_local = n.position + Vector2(200, 200)
		_go(layer, Vector2(20, 20))
		t.check(not layer.hover_shown() and layer.hover_text() == "", "card gone off the courier")
		_done(m)
		CourierLayer.letters_override = _letters(s, [c])
	CourierLayer.letters_override = null
