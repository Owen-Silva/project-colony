extends RefCounted
## Lane cit-view (plan phase 2 CIT-VIEW): citizens made readable in the world. game/citizen_view.gd (crests, crew
## sash, intent ghosts with their reasons, market-day bubbles, petition scrolls, the citizen tooltip),
## game/art/citizens_art.gd (crest ramps, tunic swap, sash overlay, banner) and the crew-only selection in
## game/selection_layer.gd. Scene tests build a real main (as tests/test_command_view.gd) on a citizens world.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")
const CitArt = preload("res://game/art/citizens_art.gd")
const CitUi = preload("res://ui/cit_ui.gd")
const CitWhy = preload("res://ui/cit_why.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")
const OwnView = preload("res://game/ownership_view.gd")
const SCENE_SEED := 4242

static func _tmp(t) -> String:
	var d = t.get("tmp_dir")
	return String(d) if d != null else "user://test_tmp/%d/" % OS.get_process_id()

## A citizens world (flag on for this new game only), stepped `ticks` ticks (the party lands on the first step).
static func _cit_sim(seed: int, ticks: int):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(seed)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	for i in ticks:
		s.step()
	return s

func _main(t, s):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir := _tmp(t) + "citizen_view_main/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m._attach(s)
	m._process(0.016)
	m.selection._process(0.016)
	m.selection.cit_view._process(0.3)    # one sync (SYNC_HZ)
	return m

static func _child(n: Node, nm: String) -> Node:
	for ch in n.get_children():
		if String(ch.name).begins_with(nm):
			return ch
	return null

static func _count_named(n: Node, nm: String) -> int:
	var k := 0
	for ch in n.get_children():
		if String(ch.name).begins_with(nm) and not ch.is_queued_for_deletion():
			k += 1
		k += _count_named(ch, nm)
	return k

# --- Art (pure) ---------------------------------------------------------------------------------------------------

func test_citizen_view_art(t) -> void:
	# tunic swap: the four cloth tones land on the crest's four tones; ink, skin and brass stay
	for n in range(1, CitUi.CRESTS.size() + 1):
		var r: Array = CitArt.ramp(n)
		for k in 4:
			var o: Color = CitArt.tunic_rgb(n, P.CLOTH_TEAL[k])
			var want: Color = r[k]
			t.check(absf(o.r - want.r) + absf(o.g - want.g) + absf(o.b - want.b) < 0.03,
				"crest %d tone %d: %s -> %s, want %s" % [n, k, P.CLOTH_TEAL[k], o, want])
	for c: Color in [P.INK, P.INK_SOFT, P.SKIN[2], P.HAIR[1], P.BRASS[2], P.LEATHER[1], P.WHITE]:
		t.check(CitArt.tunic_rgb(3, c) == c, "%s must not be recoloured" % c)
	var nc: int = CitUi.CRESTS.size()
	t.check(CitArt.ramp(nc + 1) == CitArt.ramp(1) and CitArt.ramp(2) != CitArt.ramp(1), "crest colours cycle by number")
	t.check(CitArt.tunic_material(2) == CitArt.tunic_material(nc + 2) and CitArt.tunic_material(2) != null, "one shared material per crest colour")
	t.check(CitArt.tunic_material(1) != null, "crest 1 is a crest, not the cloth's own teal: it has a material")
	# tone 2 = ui/cit_ui.gd's crest colour (the one list), so the world matches the Government / People screens
	for n in range(1, nc + 1):
		t.check(CitArt.color(n) == CitUi.crest_color(n), "crest %d mid tone = the screens' crest colour" % n)
		t.check(CitArt.ramp(n).size() == 4, "crest %d ramp has the cloth's 4 tones" % n)
	# banner: size, the crest tone on the pennant, a digit pixel, ink outline
	var bt := CitArt.banner(3)
	var bi: Image = bt.get_image()
	t.check(bi.get_size() == CitArt.BANNER_SIZE, "banner size %s" % bi.get_size())
	t.check(bi.get_pixel(5, 4) == CitArt.ramp(3)[2] or bi.get_pixel(5, 4) == CitArt.ramp(3)[3], "pennant in the crest colour")
	t.check(CitArt.banner(3) == bt, "banner cached per crest")
	t.check(CitArt.banner(nc + 2).get_image().get_data() != CitArt.banner(2).get_image().get_data(), "%d and 2 differ (the number)" % (nc + 2))
	# sash: brass only on tunic pixels, through the tunic's centre
	var fr := Px.img(20, 20)
	Px.rect(fr, 5, 5, 10, 10, P.CLOTH_TEAL[2])
	Px.rect(fr, 0, 0, 4, 4, P.SKIN[2])
	var sh := CitArt.sash_image(fr)
	var brass := 0
	var off := 0
	for y in 20:
		for x in 20:
			if sh.get_pixel(x, y).a > 0.0:
				brass += 1
				if fr.get_pixel(x, y) != P.CLOTH_TEAL[2]:
					off += 1
	t.check(brass >= 20 and off == 0, "sash: %d px, %d off the tunic" % [brass, off])
	t.check(sh.get_pixel(10, 10).a > 0.0, "sash crosses the centre")

## Lane cit-view2: crest 1 looked like the colonists' default teal (a family with no family). The one crest list
## (ui/cit_ui.gd CRESTS) holds no colour a player would read as that teal, and its first 8 are clearly apart.
static func _lab(c: Color) -> Vector3:
	var lin := func(u: float) -> float: return u / 12.92 if u <= 0.04045 else pow((u + 0.055) / 1.055, 2.4)
	var r: float = lin.call(c.r)
	var g: float = lin.call(c.g)
	var b: float = lin.call(c.b)
	var xyz := Vector3((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047, 0.2126 * r + 0.7152 * g + 0.0722 * b,
		(0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883)
	var f := func(v: float) -> float: return pow(v, 1.0 / 3.0) if v > 0.008856 else 7.787 * v + 16.0 / 116.0
	var fx: float = f.call(xyz.x)
	var fy: float = f.call(xyz.y)
	var fz: float = f.call(xyz.z)
	return Vector3(116.0 * fy - 16.0, 500.0 * (fx - fy), 200.0 * (fy - fz))

## CIE76 colour difference (about 2.3 = just noticeable; 30+ = plainly different colours).
static func _de(a: Color, b: Color) -> float:
	return _lab(a).distance_to(_lab(b))

func test_citizen_view_crest_list(t) -> void:
	var nc: int = CitUi.CRESTS.size()
	t.check(nc >= 8, "at least 8 crests (%d)" % nc)
	for n in range(1, nc + 1):
		var c: Color = CitUi.crest_color(n)
		var near := 1000.0
		for tl: Color in P.CLOTH_TEAL:
			near = minf(near, _de(c, tl))
			for k: Color in CitArt.ramp(n):
				t.check(not k.is_equal_approx(tl), "crest %d's ramp holds no default-teal tone (%s)" % [n, k.to_html(false)])
		t.check(near >= 30.0, "crest %d (#%s) is far from every default teal tone (closest dE %.1f)" % [n, c.to_html(false), near])
		var h := c.h * 360.0
		t.check(c.s < 0.2 or h < 150.0 or h > 250.0, "crest %d (#%s) is not teal or blue (hue %.0f)" % [n, c.to_html(false), h])
	# the first 8 are clearly distinct from each other; neighbours (and the wrap) far apart
	for i in range(1, 9):
		for j in range(i + 1, 9):
			var d := _de(CitUi.crest_color(i), CitUi.crest_color(j))
			t.check(d >= 25.0, "crests %d and %d are distinct (dE %.1f)" % [i, j, d])
	for i in range(1, nc + 1):
		var d := _de(CitUi.crest_color(i), CitUi.crest_color(i % nc + 1))
		t.check(d >= 40.0, "neighbour crests %d and %d far apart (dE %.1f)" % [i, i % nc + 1, d])
	# the People / Government shield texture uses the same colour
	var im: Image = CitUi.crest_texture(1).get_image()
	t.check(im.get_pixel(4, 4).is_equal_approx(CitUi.crest_color(1)), "crest 1's shield is crest 1's colour")

func test_citizen_view_api_off(t) -> void:
	var s = Sim.new()
	s.new_game(SCENE_SEED)
	t.check(not ViewApi.on(s) and ViewApi.plans(s).is_empty() and ViewApi.petitions(s).is_empty()
		and int(ViewApi.market(s).day) == 0 and ViewApi.crew_count(s) == 0 and not ViewApi.has_bounties(s),
		"flag off: every read is empty")

# --- Scenes -------------------------------------------------------------------------------------------------------

## Flag off = today's game: no tint, sash, banner, ghost, tag, bubble or tooltip; the view draws nothing.
func scene_test_citizen_view_flag_off_draws_nothing(t) -> void:
	var s = Sim.new()
	s.new_game(SCENE_SEED)
	var m = _main(t, s)
	var cv = m.selection.cit_view
	for i in 5:
		m._process(0.05)
		cv._process(0.3)
	t.check(cv != null and not cv.is_on(), "view off")
	var tinted := 0
	for id in m.colony_view._ags:
		if m.colony_view._ags[id].n.material != null:
			tinted += 1
	t.check(tinted == 0, "no person has a crest material (%d)" % tinted)
	var marks: int = _count_named(m.ysort, "CrewSash") + _count_named(m.ysort, "CrestBanner") \
		+ _count_named(m.ysort, "CrestPin") + _count_named(cv, "CrestBanner") \
		+ _count_named(m.ysort, "PlanGhost") + _count_named(m.ysort, "Petition") \
		+ _count_named(m.ysort, "StandardPin") + _count_named(m.ysort, "VacantPin") \
		+ _count_named(cv, "PublicStandard") + _count_named(cv, "VacantBanner") + _count_named(cv, "OwnershipOverlay")
	t.check(marks == 0, "no citizen marks in the world (%d)" % marks)
	t.check(cv.overlay == null and cv.mark_scales == 0, "no ownership overlay made, no mark passes")
	m.hud_colony.show_building(s, int(s.colony.buildings[0].id))
	t.check(not String(m.hud_colony._info.text).contains("Public -"), "colony HUD: no ownership line (%s)" % m.hud_colony._info.text)
	t.check(cv.plans.is_empty() and cv.bubbles.is_empty() and cv._tags.is_empty(), "no plans, tags or bubbles")
	t.check(not cv.tip_layer.visible and cv.hover_at(Vector2(32, 32)).is_empty(), "no tooltip")
	t.check(cv.redraws == 0 and cv.draws <= 1, "draws nothing (%d redraw requests, %d _draw calls)" % [cv.redraws, cv.draws])
	t.check(m.selection.selectable(int(s.colony.agents[0].id)), "anyone selectable, as before")
	m.queue_free()

## Lane cit-view2: the citizen tooltip's "Why" line is in words (ui/cit_why.gd, as the People card), so a family whose
## newest reason carries big raw scores shows none of them; and the labels (tags, bubbles, crest banners) draw on a
## layer above the night grade while the people (tunic, sash) stay in the world under it.
func scene_test_citizen_view_tooltip_words_and_night_layer(t) -> void:
	var s = _cit_sim(SCENE_SEED, 3)
	var c = s.colony
	var aid := 0
	for a in c.agents:
		if int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == 0:
			aid = int(a.id)
			break
	t.check(aid != 0, "an adult in a family (test setup)")
	if aid == 0:
		return
	var hid := ViewApi.hid_of(c.agent(aid))
	c.cit.note(hid, "adult #1: work their forager, worth 64260 a day (next best: gather logs by hand, 41840). Food 40% covered without them.")
	t.check(ViewApi.last_reason(s, hid).contains("64260"), "the sim's newest reason carries the raw score (test setup)")
	var m = _main(t, s)
	var cv = m.selection.cit_view
	var txt: String = cv.citizen_text(c.agent(aid))
	var big := RegEx.new()
	big.compile("\\d{4,}")
	t.check(big.search(txt) == null and not txt.contains("64260") and not txt.contains("41840"),
		"no raw score digits in the tooltip:\n%s" % txt)
	t.check(txt.contains("Why: Adult #1 works their ") and txt.contains("orth much more than gathering logs"),
		"the Why line reads in words:\n%s" % txt)
	t.check(cv.pin_citizen(aid, Vector2(200, 200)) and cv.tip_layer.visible, "a click pins the tooltip")
	t.check(big.search(String(cv.tip_label.text)) == null and String(cv.tip_label.text).contains("Why:"),
		"the shown tooltip has its Why line and no raw score either")
	# night: labels above the grade, people under it
	var lay = cv.get_parent()
	t.check(lay is CanvasLayer and lay == cv.labels and lay.layer > m.night.layer and lay.follow_viewport_enabled,
		"tags / bubbles / banners on a world-following layer above the night grade (layer %s, night %d)" % [lay.get("layer"), m.night.layer])
	t.check(lay.layer < 5, "and under the HUD (5+)")
	var pn: AnimatedSprite2D = m.colony_view._ags[aid].n
	t.check(pn.get_canvas_layer_node() == null and pn.material != null, "the person (crest tunic) stays in the world, under the night tint")
	t.check(cv.texture_filter == m.world_root.texture_filter, "labels filter like the world")
	m.world_root.visible = false
	cv._process(0.016)
	t.check(not lay.visible, "world hidden: its labels too")
	m.world_root.visible = true
	cv._process(0.016)
	t.check(lay.visible, "world shown: labels back")
	m.queue_free()

## Citizens on: tunics take the family crest, crew wear a sash, and only the crew can be selected (click or box);
## a click on a private citizen shows who they are instead.
func scene_test_citizen_view_crew_only_selection(t) -> void:
	var s = _cit_sim(SCENE_SEED, 3)
	var c = s.colony
	t.check(ViewApi.on(s) and c.cit.household_ids().size() >= 2, "citizens world with families (test setup)")
	var crew_id := 0
	var priv_id := 0
	for a in c.agents:
		if int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == 0:
			if crew_id == 0:
				crew_id = int(a.id)
			elif priv_id == 0 and not ViewApi.is_crew(a):
				priv_id = int(a.id)
	t.check(crew_id != 0 and priv_id != 0, "an adult for the crew and a private adult (test setup)")
	if crew_id == 0 or priv_id == 0:
		return
	c.cit.set_job(crew_id, DC.Job.CREW, 0)
	var m = _main(t, s)
	var sel = m.selection
	var cv = sel.cit_view
	t.check(cv.is_on(), "view on")
	var ca: Dictionary = c.agent(crew_id)
	var pa: Dictionary = c.agent(priv_id)
	t.check(ViewApi.is_crew(ca) and not ViewApi.is_crew(pa), "crew flag (test setup)")
	# crests and the sash
	var pn: AnimatedSprite2D = m.colony_view._ags[priv_id].n
	var cn: AnimatedSprite2D = m.colony_view._ags[crew_id].n
	t.check(pn.material == CitArt.tunic_material(ViewApi.crest_of(s, pa)), "private citizen wears the family crest")
	t.check(cn.material == CitArt.tunic_material(ViewApi.crest_of(s, ca)), "crew wear their family crest too")
	var sash = _child(cn, "CrewSash")
	t.check(sash != null and _child(pn, "CrewSash") == null, "the sash on the crew only")
	if sash != null:
		cn.play("walk")
		cn.frame = 3
		t.check(sash.animation == cn.animation and sash.frame == cn.frame and sash.offset == cn.offset,
			"the sash follows its person's frame (%s %d vs %s %d)" % [sash.animation, sash.frame, cn.animation, cn.frame])
	# click selection: crew yes, private no (tooltip instead)
	t.check(sel.selectable(crew_id) and not sel.selectable(priv_id), "selectable = crew only")
	sel._toggle(priv_id, false)
	t.check(not sel.selected.has(priv_id), "a private citizen can't be selected")
	t.check(cv.tip_layer.visible and cv.tip_what == "agent:%d" % priv_id, "a click on them shows their tooltip")
	var txt: String = cv.tip_label.text.replace("\n  ", " ")   # undo the tooltip's word wrap
	t.check(txt.contains("Family %d" % ViewApi.crest_of(s, pa)) and txt.contains("private citizen") and txt.contains("Doing:")
		and txt.contains(cv.PRIVATE_HINT), "tooltip: who, which family, doing what:\n%s" % txt)
	var tsz: Vector2 = cv.tip.get_combined_minimum_size()
	var vps: Vector2 = m.get_viewport().get_visible_rect().size
	var wrapped: String = cv.wrap_text("Why: " + "word ".repeat(80), 100)
	var widest := 0
	for ln in wrapped.split("\n"):
		widest = maxi(widest, preload("res://ui/theme/pixel_font.gd").text_width(ln))
	t.check(wrapped.split("\n").size() > 3 and widest <= 100, "long tooltip lines wrap (%d lines, widest %d)" % [wrapped.split("\n").size(), widest])
	t.check(cv.tip_label.text.split("\n").size() <= 20 and tsz.x > 0.0, "tooltip wraps to a sane height (%d lines, %s; viewport %s)" % [cv.tip_label.text.split("\n").size(), tsz, vps])
	sel._toggle(crew_id, false)
	t.check(sel.selected.has(crew_id) and sel.ids() == [crew_id], "the crew member is selected and orderable")
	# box over the whole screen: only the crew
	sel.selected.clear()
	var vp: Vector2 = m.get_viewport().get_visible_rect().size
	sel._select_box(Vector2(-5000, -5000), vp + Vector2(5000, 5000), false)
	var non_crew := 0
	for id in sel.selected:
		if not ViewApi.is_crew(c.agent(id)):
			non_crew += 1
	t.check(sel.selected.size() >= 1 and non_crew == 0, "box picks crew only: %d picked, %d not crew" % [sel.selected.size(), non_crew])
	# command mode: the card shows the crew count
	m.command.enter()
	m.command.camera_px(Vector2.ZERO, 0.016)
	var want_chip := "CREW %d" % ViewApi.crew_count(s)
	t.check(ViewApi.crew_count(s) >= 1 and m.command.crew_chip.visible and m.command.crew_chip.text == want_chip,
		"command card: '%s' want '%s'" % [m.command.crew_chip.text, want_chip])
	m.command.leave(true)
	# leaving the crew takes the sash off at the next sync
	c.cit.set_job(crew_id, DC.Job.NONE, 0)
	cv.sync_now()
	t.check(_count_named(cn, "CrewSash") == 0, "sash gone with the crew job")
	m.queue_free()

## A family's placed project shows as a crest-tinted ghost over its site with a tag giving the reason; hovering the
## site gives the whole reason. The site carries the family banner.
func scene_test_citizen_view_ghost_shows_reason(t) -> void:
	var s = _cit_sim(SCENE_SEED, 3)
	var cap := 4 * 60 * Defs.TICK_RATE
	while ViewApi.plans(s).is_empty() and s.tick < cap:
		s.step()
	var ps: Array = ViewApi.plans(s)
	t.check(not ps.is_empty(), "a family placed a project within 4 game minutes (tick %d)" % s.tick)
	if ps.is_empty():
		return
	var m = _main(t, s)
	var cv = m.selection.cit_view
	var p: Dictionary = ps[0]
	var site: int = p.site
	var e = m.colony_view._bld.get(site)
	t.check(e != null and e.s != null, "the site is drawn (test setup)")
	if e == null or e.s == null:
		m.queue_free()
		return
	var b: Dictionary = s.colony.building(site)
	var ghost = _child(e.s, "PlanGhost") if not b.done else null
	t.check(b.done or (ghost != null and ghost.modulate.a < 0.6), "a faint ghost over the unbuilt site")
	# v021-ownerflags: no banner in the normal view; selecting the site raises it
	t.check(_child(e.s, "CrestPin") == null and (not cv._builds.has(site) or cv._builds[site].flag == null),
		"normal view: the site flies no banner")
	m.select_building(site)
	cv._process(0.016)
	var pin = _child(e.s, "CrestPin")
	var flag = cv._builds[site].flag if cv._builds.has(site) else null
	t.check(pin != null and flag != null and flag.get_parent() == cv._banners, "selected: the site carries the family banner (pinned, on the label layer)")
	if pin != null and flag != null:
		t.check(flag.global_position.distance_to(pin.global_position) < 0.01, "the banner stands at its pin (%s vs %s)" % [flag.global_position, pin.global_position])
	var tag: Dictionary = {}
	for tg in cv._tags:
		if int(tg.site) == site:
			tag = tg
	t.check(not tag.is_empty() and String(tag.l1).contains("Family %d" % int(p.crest)) and String(tag.l1).contains(String(p.kind)),
		"tag line 1: %s" % [tag.get("l1")])
	var why: String = CitWhy.plain_reason(String(p.why))   # lane cit-view2: the reason in words, as the People card
	t.check(String(p.why) != "", "the plan has a reason (test setup)")
	t.check(why != "" and (String(tag.get("l2", "")) == why or String(tag.get("l2", "")).ends_with("...")), "tag shows the reason '%s': %s" % [why, tag.get("l2")])
	var tile := Vector2i(int(b.x), int(b.y))
	var hit: Dictionary = {}
	for dy in int(b.h):
		for dx in int(b.w):
			if hit.is_empty() or String(hit.get("what", "")) != "site:%d" % site:
				var sp: Vector2 = m.tile_to_screen(Vector2i(posmod(tile.x + dx, Defs.WORLD_W), tile.y + dy))
				var h: Dictionary = cv.hover_at(sp)
				if String(h.get("what", "")) == "site:%d" % site:
					hit = h
	t.check(String(hit.get("text", "")).contains("Why: " + why), "hovering the site reads the reason:\n%s" % hit.get("text", ""))
	# simp-b (item 13): the map carries only the crest chip at rest; the words are the hover tooltip's
	t.check(preload("res://game/citizen_view.gd").TAG_WORDS_MAX == 0 and String(hit.get("text", "")).contains("Family %d" % int(p.crest)),
		"plan words show on hover only (chip at rest): %s" % hit.get("text", ""))
	# map-1222: the text leads with who is building; hovering the floating chip says the same as the site under it
	if not b.done:
		t.check(String(hit.get("text", "")).begins_with("Family %d is building this" % int(p.crest)), "site hover leads with the builder:\n%s" % hit.get("text", ""))
		cv._chip_spots = [[Rect2(-500, -500, 40, 20), site]]     # as _draw_tags leaves it (nothing else is there)
		var ch: Dictionary = cv.hover_at(Vector2(-480, -490))
		t.check(String(ch.get("what", "")) == "site:%d" % site and String(ch.get("text", "")) == String(hit.get("text", "")),
			"hovering the chip answers for its site: %s" % ch)
		t.check(String(cv.hover_at(Vector2(-440, -490)).get("what", "")) != "site:%d" % site, "beside the chip: not the site")
		cv._chip_spots = []
	else:
		t.check(false, "the site was still being built (test setup)")
	# tags redraw only on change: a still frame does not redraw (deselected first: the building panel closing moves
	# the tag keep-outs, one redraw at the next sync)
	m.deselect()
	cv._process(0.016)
	t.check(cv._builds[site].flag == null if cv._builds.has(site) else true, "deselected: the banner comes down")
	cv._process(0.3)
	cv._process(0.016)
	var r0: int = cv.redraws
	cv._process(0.016)
	cv._process(0.3)
	t.check(cv.redraws == r0, "no redraw request while nothing moved (%d -> %d)" % [r0, cv.redraws])
	m.queue_free()

## Lane pub-priv (pure): mark scale per zoom and size; the words; the gone-family pennant.
func test_citizen_view_ownership_words_and_scale(t) -> void:
	t.check(OwnView.mark_k(2.0, 2) == 1.0 and OwnView.mark_k(1.0, 3) == 1.0, "1x at zoom >= 1")
	t.check(OwnView.mark_k(0.5, 1) == 2.0 and OwnView.mark_k(0.5, 2) == 2.0, "2x at 0.5")
	t.check(OwnView.mark_k(0.25, 1) == 2.0 and OwnView.mark_k(0.25, 2) == 3.0 and OwnView.mark_k(0.25, 3) == 4.0,
		"capped by size at 0.25 (%s %s %s)" % [OwnView.mark_k(0.25, 1), OwnView.mark_k(0.25, 2), OwnView.mark_k(0.25, 3)])
	var s = Sim.new()
	s.new_game(SCENE_SEED)
	var b: Dictionary = s.colony.buildings[0]
	t.check(OwnView.own_line(s, b) == "" and OwnView.with_own_line(s, b, "x") == "x", "citizens off: no words")
	var cs = _cit_sim(SCENE_SEED, 3)
	var pb: Dictionary = cs.colony.buildings[0]
	t.check(int(pb.get("own", 0)) == 0 and OwnView.code(cs, pb) == -1, "the start crate is public (test setup)")
	# lane simp-b: the start crate has no jobs (cap 0), so its public line drops "Your works crew work here"
	t.check(OwnView.own_line(cs, pb) == OwnMarks.PUBLIC_LINE_NO_JOBS and OwnView.crew_line(cs, pb) == "", "public words")
	t.check(OwnView.with_own_line(cs, pb, "Stores 3") == OwnMarks.PUBLIC_LINE_NO_JOBS + "\nStores 3", "HUD line on top")
	var farm := pb.duplicate()
	farm.kind = "farm"
	t.check(OwnView.own_line(cs, farm) == OwnMarks.PUBLIC_LINE, "a public building with jobs names the crew")
	var gone := pb.duplicate()
	gone["own"] = 987654                                      # no such household: its family is gone
	t.check(OwnView.code(cs, gone) == 0 and OwnView.own_line(cs, gone) == OwnMarks.PRIVATE_GONE_LINE
		and OwnView.crew_line(cs, gone) == OwnMarks.CREW_NO_GONE_LINE, "a gone family: sane words")
	var hid: int = int(ViewApi.cit(cs).household_ids()[0])
	var fam := pb.duplicate()
	fam["own"] = hid
	var cr := ViewApi.crest(cs, hid)
	t.check(cr > 0 and OwnView.own_line(cs, fam) == OwnMarks.PRIVATE_LINE % cr
		and OwnView.crew_line(cs, fam) == OwnMarks.CREW_NO_LINE % cr, "a family's words: %s" % OwnView.own_line(cs, fam))
	var vb: ImageTexture = OwnMarks.vacant_flag()
	t.check(vb.get_size() == Vector2(OwnMarks.FLAG_SIZE) and vb.get_size() == OwnMarks.family_flag(cr).get_size(),
		"the gone-family flag is the family flag's size")

## Lane pub-priv (Owen 12-09: "an abvious thing so you can tell public stuff from private stuff the government cant
## use"): the public standard on public things, the family pennant on family things; marks grow only on a zoom
## change; command mode frames every footprint and redraws only on a change; tooltips and the colony HUD lead with
## who owns it, and with crew selected a family's thing says why they can't work it.
func scene_test_citizen_view_public_private_marks(t) -> void:
	var s = _cit_sim(SCENE_SEED, 3)
	var cap := 4 * 60 * Defs.TICK_RATE
	while ViewApi.plans(s).is_empty() and s.tick < cap:
		s.step()
	var m = _main(t, s)
	var cv = m.selection.cit_view
	var pub := 0
	var priv := 0
	for b in s.colony.buildings:
		var own := int(b.get("own", 0))
		if not m.colony_view._bld.has(b.id) or (own == 0 and OwnView.NO_MARK.has(String(b.kind))):
			continue
		if own == 0 and pub == 0:
			pub = int(b.id)
		elif own != 0 and priv == 0 and ViewApi.crest(s, own) > 0:
			priv = int(b.id)
	t.check(pub != 0 and priv != 0, "a public and a family thing on the map (test setup: %d, %d)" % [pub, priv])
	if pub == 0 or priv == 0:
		m.queue_free()
		return
	var pb: Dictionary = s.colony.building(pub)
	var fb: Dictionary = s.colony.building(priv)
	var cr := ViewApi.crest(s, int(fb.own))
	var rp = cv._builds.get(pub)
	var rf = cv._builds.get(priv)
	# v021-ownerflags (Owen 12-11): the normal view flies no owner marks; a selected building shows its own; the
	# Owners view (O) shows every one (the public standard included); off again, all down
	var cvw = m.colony_view
	t.check(rp != null and rf != null and rp.flag == null and rf.flag == null and not cvw.owners_on
		and _count_named(cv, "CrestBanner") + _count_named(cv, "PublicStandard") + _count_named(cv, "VacantBanner") == 0,
		"normal view: no owner marks anywhere")
	var rev0: int = cvw.owner_rev
	m.select_building(priv)
	cv._process(0.016)
	t.check(rf != null and rf.flag != null and rp != null and rp.flag == null and cvw.owner_rev == rev0 + 1,
		"selected: only that building flies its flag, the same frame")
	m.select_building(pub)
	cv._process(0.016)
	t.check(rp.flag != null and rf.flag == null, "another selected: its mark up, the first one down")
	m.deselect()
	cv._process(0.016)
	t.check(rp.flag == null and rf.flag == null, "deselected: none")
	m.toggle_owners()
	cv._process(0.016)
	t.check(cvw.owners_on and rp.flag != null and rf.flag != null, "Owners view: every mark up")
	t.check(rp != null and rp.flag != null and String(rp.flag.name).begins_with("PublicStandard")
		and rp.flag.texture == OwnMarks.standard(), "public: the brass standard")
	t.check(rf != null and rf.flag != null and String(rf.flag.name).begins_with("CrestBanner")
		and rf.flag.texture == OwnMarks.family_flag(cr), "family: its numbered flag (the citizens-off pennant's image)")
	if rp == null or rf == null or rp.flag == null:
		m.queue_free()
		return
	var pin = _child(m.colony_view._bld[pub].s, "StandardPin")
	t.check(pin != null and rp.flag.get_parent() == cv._banners
		and rp.flag.global_position.distance_to(pin.global_position) < 0.01, "the standard stands at its pin, on the label layer")
	# v0.2.1 pennant: the family flag flies from the top of the building's pole, the same spot as with citizens off
	var fpin = _child(m.colony_view._bld[priv].s, "CrestPin")
	var spot: Array = m.colony_view.flag_spot(fb)
	t.check(fpin != null and fpin.position == spot[0] - Vector2(OwnMarks.FLAG_HOIST) + Vector2(OwnMarks.FLAG_ANCHOR)
		and rf.flag.offset == -Vector2(OwnMarks.FLAG_ANCHOR) and spot[0].y < -20.0,
		"the family flag flies high from its pole top (%s, spot %s)" % [fpin.position if fpin != null else null, spot])
	t.check(pin.position == spot[0] - Vector2(OwnMarks.STANDARD_TOP) + Vector2(OwnMarks.STANDARD_ORIGIN) or pb.kind != fb.kind
		or pb.done != fb.done, "the standard flies from the same pole top")
	# marks: 1x at the default zoom; bigger zoomed out; rescaled on a zoom change only
	m._set_zoom(2.0)
	cv._process(0.016)
	var n0: int = cv.mark_scales
	cv._process(0.016)
	cv._process(0.3)
	t.check(cv.mark_scales == n0 and rp.flag.scale == Vector2.ONE, "1x at 2x zoom, no rescale while it holds (%d -> %d)" % [n0, cv.mark_scales])
	m._set_zoom(0.5)
	cv._process(0.016)
	var want := OwnView.mark_k(0.5, int(rp.side))
	t.check(cv.mark_scales == n0 + 1 and want > 1.0 and is_equal_approx(rp.flag.scale.x, want),
		"zoomed out: grown to %s (%s), one pass" % [rp.flag.scale, want])
	t.check(rp.flag.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST, "crisp at a whole screen scale")
	m._set_zoom(2.0)
	cv._process(0.016)
	var revs: int = cvw.owner_rev
	for i in 5:
		cv._process(0.3)
	t.check(cvw.owner_rev == revs and rp.flag != null, "no mark churn while nothing changes")
	m.toggle_owners()
	cv._process(0.016)
	t.check(not cvw.owners_on and rp.flag == null and rf.flag == null, "Owners view off: all down again")
	m.toggle_owners()
	m.colony_view.reset()
	t.check(not cvw.owners_on, "a new game / load starts with the Owners view off")
	m.colony_view.update_sprites(0.016)   # the pooled sprites back (reset drops them)
	# command mode: footprint frames, redrawn only on a change
	var ov = cv.overlay
	t.check(ov != null and not ov.visible and ov.redraws == 0, "no frames outside command mode")
	var codes := {}
	for i in range(0, ov.items.size(), OwnView.STRIDE):
		codes[ov.items[i]] = ov.items[i + 1]
	t.check(codes.get(pub) == -1 and codes.get(priv) == cr, "listed: public -1, family %d (%s, %s)" % [cr, codes.get(pub), codes.get(priv)])
	m.command.enter()
	for i in 30:                                  # the enter zoom glide ends
		m._process(0.016)
		cv._process(0.016)
	t.check(ov.visible and ov.redraws > 0, "command mode: frames shown (%d redraws)" % ov.redraws)
	var r0: int = ov.redraws
	cv._process(0.016)
	cv._process(0.3)
	cv._process(0.016)
	t.check(ov.redraws == r0, "no redraw while nothing changed (%d -> %d)" % [r0, ov.redraws])
	# words: tooltip and the colony HUD lead with who owns it
	var hp := _hover_bld(m, cv, pb)
	var hf := _hover_bld(m, cv, fb)
	var fam_line: String = (OwnMarks.PRIVATE_LINE if bool(fb.done) else OwnMarks.SITE_LINE) % cr   # map-1222: a site says who builds it
	t.check(String(hp.get("text", "")).begins_with(OwnMarks.PUBLIC_LINE_NO_JOBS) and int(hp.get("own", 0)) == -1,
		"public hover leads with the public line:\n%s" % hp.get("text", ""))
	t.check(String(hf.get("text", "")).begins_with(fam_line) and int(hf.get("own", 0)) == cr,
		"family hover leads with the private line:\n%s" % hf.get("text", ""))
	t.check(not String(hf.get("text", "")).contains("can't work here"), "no crew line with nobody selected")
	cv._show_tip(String(hp.text), Vector2(200, 200), String(hp.what), int(hp.own))
	t.check(cv.tip_head != null and cv.tip_head.visible and cv.tip_head_label.text.begins_with("Public")
		and cv.tip_chip.texture == OwnMarks.public_chip(), "tooltip head: the public chip + line")
	t.check(not cv.tip_label.text.contains("Public -"), "the line is not repeated in the body")
	if m.get_viewport().get_visible_rect().size.x >= 1280.0 and preload("res://ui/game_theme.gd").ui_scale <= 2:
		t.check(not cv.tip_head_label.text.contains("\n"), "public head line is one line at 1280:\n%s" % cv.tip_head_label.text)
	cv._show_tip("Adult of Family 1", Vector2(200, 200), "agent:1")
	t.check(not cv.tip_head.visible, "a citizen tooltip has no ownership head")
	m.selection.selected[int(s.colony.agents[0].id)] = true   # citizens on: a selection is the works crew only
	var hc := _hover_bld(m, cv, fb)
	var hpc := _hover_bld(m, cv, pb)
	t.check(String(hc.get("text", "")).contains(OwnMarks.CREW_NO_LINE % cr), "crew selected: why not here:\n%s" % hc.get("text", ""))
	t.check(not String(hpc.get("text", "")).contains("can't work here"), "crew selected: a public thing has no such line")
	m.selection.selected.clear()
	m.hud_colony.show_building(s, pub)
	t.check(String(m.hud_colony._info.text).begins_with(OwnMarks.PUBLIC_LINE_NO_JOBS), "colony HUD leads with the public line:\n%s" % m.hud_colony._info.text)
	m.hud_colony.show_building(s, priv)
	t.check(String(m.hud_colony._info.text).begins_with(fam_line), "colony HUD leads with the family line:\n%s" % m.hud_colony._info.text)
	m.command.leave(true)
	cv._process(0.016)
	t.check(not ov.visible, "frames go with command mode")
	m.queue_free()

## The hover hit on any tile of b's footprint that names b (a person standing there is skipped).
static func _hover_bld(m, cv, b: Dictionary) -> Dictionary:
	for dy in int(b.h):
		for dx in int(b.w):
			var sp: Vector2 = m.tile_to_screen(Vector2i(posmod(int(b.x) + dx, Defs.WORLD_W), int(b.y) + dy))
			var h: Dictionary = cv.hover_at(sp)
			var w := String(h.get("what", ""))
			if w == "bld:%d" % int(b.id) or w == "site:%d" % int(b.id):
				return h
	return {}

## Market day: when the noon market clears, a bubble over a member of each family that swapped (gave -> got);
## an open petition puts a scroll on the family's home or, while homeless, its first member.
func scene_test_citizen_view_market_bubbles_and_petitions(t) -> void:
	var s = _cit_sim(SCENE_SEED, 3)
	var c = s.colony
	var m = _main(t, s)
	var cv = m.selection.cit_view
	var ids: PackedInt32Array = c.cit.household_ids()
	t.check(ids.size() >= 2, "two families (test setup)")
	if ids.size() < 2:
		m.queue_free()
		return
	# a cleared market day (as citizens._mk_finish leaves it): family A gave 5 logs for 3 food, B the other way
	var res: int = DC.RES
	var d := PackedInt64Array()
	d.resize(2 * res)
	d[0 * res + Defs.Res.LOGS] = -5
	d[0 * res + Defs.Res.FOOD] = 3
	d[1 * res + Defs.Res.LOGS] = 5
	d[1 * res + Defs.Res.FOOD] = -3
	var cit = c.cit
	cit._mk_day = 2
	cit._mk_state = 0
	cit.barter._day = 2
	cit.barter._ids = PackedInt32Array([ids[0], ids[1]])
	cit.barter._d = d
	var mk: Dictionary = ViewApi.market(s)
	t.check(int(mk.day) == 2 and mk.swaps.size() == 2, "market read: %s" % [mk])
	cv.sync_now()
	t.check(cv.bubbles.size() == 2, "one bubble per family that swapped (%d)" % cv.bubbles.size())
	if cv.bubbles.size() == 2:
		var b0: Dictionary = cv.bubbles[0]
		t.check(int(b0.gave[0][0]) == Defs.Res.LOGS and int(b0.got[0][0]) == Defs.Res.FOOD, "bubble: gave logs, got food %s" % [b0])
	cv.sync_now()
	t.check(cv.bubbles.size() == 2, "the same market day shows once")
	var r0: int = cv.redraws
	cv._process(cv.BUBBLE_S * 0.5)
	t.check(cv.redraws > r0, "bubbles redraw while up")
	t.check(cv.bubbles.size() == 2 and cv.is_on(), "bubbles live for a while")
	cv._process(cv.BUBBLE_S)
	t.check(cv.bubbles.is_empty(), "then fade out")
	# petition: a homeless family's first member carries the scroll; hovering them reads it
	var hid: int = ids[0]
	cit.hh.home[hid] = 0
	cit.hh.petition[hid] = "a depot for their goods"
	cv.sync_now()
	var first: int = c.cit.hh.members[hid][0]
	var n: AnimatedSprite2D = m.colony_view._ags[first].n
	t.check(_child(n, "Petition") != null, "the scroll rides on the homeless family's first member")
	t.check(cv.citizen_text(c.agent(first)).contains("Asks the government for a depot for their goods"), "tooltip reads the petition")
	cit.hh.petition[hid] = ""
	cv.sync_now()
	t.check(_count_named(n, "Petition") == 0, "scroll gone once met")
	m.queue_free()
