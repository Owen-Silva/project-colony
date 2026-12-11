extends RefCounted
## v0.2.1 lane arms2: the family pennant colony_view flies on a private building with citizens off
## (OwnershipView.pennant_n picks which; colony_view builds it once per building entry, never per frame).
## v021-ownerflags: only while that building is selected or the Owners view (O) is on; the normal view flies none.
## Public buildings fly none. Citizens on: citizen_view's crest banners do this job, so no pennant here.
## Lane v021-pennant: the flag (OwnMarks.family_flag, 20x17) flies from the top of the workshop art's own pole
## (industry.gd FLAG_POLE), else from a short planted pole (OwnershipView.make_pole) above the roofline.

const CitArt = preload("res://game/art/citizens_art.gd")
const P = preload("res://game/art/palette.gd")
const OwnView = preload("res://game/ownership_view.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")
const IndArt = preload("res://game/art/recipes/industry.gd")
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
	# v0.2.1 pennant: the flag is ~1.7x the old pennant (cloth 18 x 15 vs 10 x 10) with an INK rim; column 0 clear
	var im: Image = OwnMarks.family_flag(5).get_image()
	t.check(im.get_size() == OwnMarks.FLAG_SIZE and OwnMarks.FLAG_SIZE.x - 2 >= 15 and OwnMarks.FLAG_SIZE.y - 2 >= 15,
		"big flag: %s" % im.get_size())
	t.check(im.get_pixel(19, 2).is_equal_approx(P.INK) and im.get_pixel(5, 0).is_equal_approx(P.INK)
		and im.get_pixel(0, 5).a < 0.5, "INK rim, hoist column clear")
	t.check(im.get_data() != OwnMarks.family_flag(3).get_image().get_data(), "each family's flag differs")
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
	# v021-ownerflags (Owen 12-11: "i should just see it if i press the building"): the normal view flies none
	t.check(e5 != null and e5.pen == null and int(cv.pennants) == 0 and CV._child(e5.s, "FamilyPennant") == null,
		"normal view: no pennants (%d made)" % int(cv.pennants))
	m.select_building(int(fam[2]))
	m._process(0.016)
	t.check(e5 != null and e5.pen != null and int(cv.pennants) == 1 and cv._bld.get(int(fam[2])) == e5,
		"selected: its pennant flies the next frame (the building sprite kept)")
	m.select_building(int(fam[0]))
	m._process(0.016)
	t.check(e5.pen == null and cv._bld[int(fam[0])].pen != null, "another selected: its flag up, the first one down")
	m.deselect()
	m._process(0.016)
	t.check(cv._bld[int(fam[0])].pen == null, "deselected: none")
	m.toggle_owners()   # the Owners view (O): every family's flag
	m._process(0.016)
	t.check(e5 != null and e5.pen != null and e5.pen.get_parent() == e5.s and e5.pen.texture == OwnMarks.family_flag(5),
		"Family 5's smithy flies its flag")
	if e5 != null and e5.pen != null:
		# v0.2.1 pennant (review: "you have to hunt for it"): high on the smithy art's own pole, above the roofline
		var tl: Vector2 = e5.pen.position + e5.pen.offset
		t.check(tl == Vector2(IndArt.FLAG_POLE["smithy"] - OwnMarks.FLAG_HOIST) and e5.pole == null,
			"on the top of the smithy's own pole (image top-left %s)" % tl)
		t.check(tl.y <= -80.0, "above the roofline, not at the door (%s)" % tl)
	t.check(ep != null and ep.pen == null and CV._child(ep.s, "FamilyPennant") == null, "the public smithy flies none")
	var up := 0
	for id in cv._bld:
		up += int(cv._bld[id].pen != null)
	t.check(up == 3, "Owners view: 3 pennants up (%d)" % up)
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
	t.check(ep2 != null and ep2.pen != null and ep2.pen.texture == OwnMarks.family_flag(7), "a building that turns private gets its flag")
	# art without its own pole (the start crate) gets one planted at its front-left corner, the flag on its top
	var crate: Dictionary = s.colony.buildings[0]
	crate.own = int(s.colony.building(int(fam[0])).own)
	for i in 40:
		m._process(0.016)
	var ec = cv._bld.get(int(crate.id))
	var ok: bool = ec != null and ec.pen != null and ec.pole != null and ec.pole.get_parent() == ec.s
	t.check(ok, "a private building without a pole in its art: a pole is planted")
	if ok:
		var top: Vector2 = ec.pole.position + ec.pole.offset + Vector2(2, 3)    # flag_pole's top pixel
		t.check(top == ec.pen.position + ec.pen.offset + Vector2(OwnMarks.FLAG_HOIST), "its flag flies from that pole's top")
		t.check(top.y < -20.0, "the pole reaches up (%s)" % top)
	m.toggle_owners()   # Owners view off: every flag and planted pole down, the buildings kept
	m._process(0.016)
	var left := 0
	for id in cv._bld:
		left += int(cv._bld[id].pen != null or cv._bld[id].pole != null)
	t.check(not cv.owners_on and left == 0 and cv._bld.get(int(crate.id)) == ec, "Owners view off: none left (%d)" % left)
	m.queue_free()
