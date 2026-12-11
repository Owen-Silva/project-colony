extends RefCounted
## v0.2.1 lane arms2: the family pennant colony_view flies on a private building with citizens off
## (OwnershipView.pennant_n picks which; colony_view builds it once per building entry, never per frame).
## Public buildings fly none. Citizens on: citizen_view's crest banners do this job, so no pennant here.

const CitArt = preload("res://game/art/citizens_art.gd")
const OwnView = preload("res://game/ownership_view.gd")
const O = preload("res://tests/test_arms2_ownership.gd")
const CV = preload("res://tests/test_citizen_view.gd")

static func _world() -> Array:
	return O._world()

func test_arms2_pennant_which_buildings(t) -> void:
	var w := _world()
	var s = w[0]
	var fam: Array = w[1]
	var pid: int = w[2]
	if fam.size() < 3 or pid <= 0:
		t.check(false, "test setup")
		return
	for k in 3:
		t.check(OwnView.pennant_n(s, s.colony.building(int(fam[k]))) == [2, 3, 5][k], "family smithy %d: its pennant" % k)
	t.check(OwnView.pennant_n(s, s.colony.building(pid)) == 0, "a public smithy: none")
	t.check(OwnView.pennant_n(s, s.colony.buildings[0]) == 0, "the start crate: none")
	t.check(OwnView.pennant_n(s, null) == 0, "no building: none")
	var cs = CV._cit_sim(4242, 3)
	var any := 0
	for b in cs.colony.buildings:
		any += OwnView.pennant_n(cs, b)
	t.check(any == 0, "citizens on: none here (citizen_view draws those marks)")

func scene_test_arms2_pennant_on_the_map(t) -> void:
	var w := _world()
	var s = w[0]
	var fam: Array = w[1]
	var pid: int = w[2]
	if fam.size() < 3 or pid <= 0:
		t.check(false, "test setup")
		return
	var m = CV.new()._main(t, s)
	var cv = m.colony_view
	var e5 = cv._bld.get(int(fam[2]))
	var ep = cv._bld.get(pid)
	t.check(e5 != null and e5.pen != null and e5.pen.get_parent() == e5.s and e5.pen.texture == CitArt.banner(5),
		"Family 5's smithy flies its pennant")
	t.check(ep != null and ep.pen == null and CV._child(ep.s, "FamilyPennant") == null, "the public smithy flies none")
	t.check(int(cv.pennants) == 3, "3 pennants made (%d)" % int(cv.pennants))
	if e5 == null or e5.pen == null:
		m.queue_free()
		return
	var made: int = cv.pennants
	for i in 10:
		m._process(0.016)
	t.check(int(cv.pennants) == made and cv._bld[int(fam[2])].pen == e5.pen, "no new sprites frame to frame")
	m._set_zoom(2.0)
	m._process(0.016)
	t.check(e5.pen.scale == Vector2.ONE, "1x at the default zoom")
	m._set_zoom(0.5)
	var want := OwnView.mark_k(0.5, 2)
	t.check(is_equal_approx(e5.pen.scale.x, want) and want > 1.0, "zoomed out: grown to %s (%s)" % [e5.pen.scale, want])
	# a new owner: rebuilt within the half-second check
	s.colony.building(pid).own = 7
	for i in 40:
		m._process(0.016)
	var ep2 = cv._bld.get(pid)
	t.check(ep2 != null and ep2.pen != null and ep2.pen.texture == CitArt.banner(7), "a building that turns private gets its pennant")
	m.queue_free()
