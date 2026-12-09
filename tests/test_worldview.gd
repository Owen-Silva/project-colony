extends RefCounted
## Lane worldview: other civilizations on the M map / minimap (game/civ_marks.gd, map_view.gd) and trade news
## on the Trade screen (ui/trade_screen.gd News tab).
## - a settlement has no mark (drawn or hoverable) while its site is unexplored;
## - in sight its mark copies the settlement's state; out of sight the mark keeps that LAST-SEEN state while the
##   civ changes (here: grows and then falls), and only a new look updates it;
## - a site explored before the memory existed (a loaded save) shows static facts only (no people, no ruins);
## - the map's hover note names the settlement under the cursor;
## - trade news never shows a civ the player has not met (screen rows and visible_news), and the screen stays
##   locked before any contact.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const CivMarks = preload("res://game/civ_marks.gd")
const MapView = preload("res://game/map_view.gd")
const SEED := 4242

static func _game():
	var s = Sim.new()
	s.new_game(SEED)
	return s

## Put the hero on tile (x, y) and run `ticks` ticks (vision follows).
static func _hero_to(s, x: int, y: int, ticks: int = 2) -> void:
	s.hero_x = posmod(x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	for i in ticks:
		s.step()

## The settlement nearest the landing (alive at the start).
static func _near_sid(s) -> int:
	var h: Vector2i = s.colony.home
	var best := -1
	var bd := 1 << 40
	for sid in s.civs.sets:
		var st: Dictionary = s.civs.sets[sid]
		var dx := Defs.wrap_dx(int(st.x), h.x)
		var dy := int(st.y) - h.y
		var d := dx * dx + dy * dy
		if d < bd:
			bd = d
			best = sid
	return best

static func _fresh_marks(s):
	if s.has_meta(CivMarks.META):
		s.remove_meta(CivMarks.META)
	return CivMarks.of(s)

class Recorder extends RefCounted:
	var rects: Array = []        # Rect2 of every textured draw
	func draw_circle(_p: Vector2, _r: float, _c: Color, _f := true, _w := -1.0, _aa := false) -> void:
		pass
	func draw_rect(_rect: Rect2, _c: Color, _f := true, _w := -1.0, _aa := false) -> void:
		pass
	func draw_colored_polygon(_pts, _c: Color, _uvs = null, _tex = null) -> void:
		pass
	func draw_polyline(_pts, _c: Color, _w := -1.0, _aa := false) -> void:
		pass
	func draw_set_transform(_p: Vector2, _rot := 0.0, _s := Vector2.ONE) -> void:
		pass
	func draw_texture_rect_region(_tex, rect: Rect2, _src: Rect2, _m := Color.WHITE, _tr := false, _clip := true) -> void:
		rects.append(rect)
	func draw_string(_font, _pos: Vector2, _text: String, _a = 0, _w := -1.0, _fs := 16, _m := Color.WHITE, _j = 3, _d = 0, _o = 0) -> void:
		pass

class FakeView extends RefCounted:
	var ppt := 2.0
	var mcx := 0.0
	var mcy := 0.0
	var regions = null
	func tile_pos_to_screen(tx: float, ty: float) -> Vector2:
		var w := float(Defs.WORLD_W)
		var d := fposmod(tx - mcx + w * 0.5, w) - w * 0.5
		return Vector2(100.0 + d * ppt, 100.0 + (ty - mcy) * ppt)

static func _drawn_at(s, sid: int) -> bool:
	var st: Dictionary = s.civs.sets[sid]
	var v := FakeView.new()
	v.mcx = float(st.x)
	v.mcy = float(st.y)
	var rec := Recorder.new()
	CivMarks.draw(rec, v, s, 1, false)
	for r: Rect2 in rec.rects:
		if r.grow(1.0).has_point(Vector2(100.5, 100.5)):
			return true
	return false

func test_worldview_mark_hidden_until_explored(t) -> void:
	var s = _game()
	var sid := _near_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	var cm = _fresh_marks(s)
	cm.update(s)
	t.check(not cm.marks.has(sid), "unexplored settlement %d has no mark" % sid)
	t.check(not _drawn_at(s, sid), "nothing drawn on the unexplored site")
	var v := FakeView.new()
	v.mcx = float(st.x)
	v.mcy = float(st.y)
	t.check(CivMarks.mark_at(v, s, Vector2(100, 100)).is_empty(), "no hover on an unexplored site")
	var w0: int = s.civs.work_count
	for i in 300:
		s.step()
		cm.update(s)
	t.check(s.civs.work_count == w0, "far unexplored civs cost no settlement() calls (%d)" % (s.civs.work_count - w0))
	_hero_to(s, int(st.x), int(st.y))
	cm.update(s)
	t.check(cm.marks.has(sid), "explored settlement %d has a mark" % sid)
	t.check(_drawn_at(s, sid), "its icon is drawn on the site")
	t.check(int(CivMarks.mark_at(v, s, Vector2(100, 100)).get("sid", -1)) == sid, "hover finds it")

func test_worldview_mark_keeps_last_seen_state(t) -> void:
	var s = _game()
	var sid := _near_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	var cid := int(st.civ)
	var cm = _fresh_marks(s)
	_hero_to(s, int(st.x), int(st.y))
	cm.update(s)
	var live: Dictionary = s.civs.settlement(sid)
	var m: Dictionary = cm.marks.get(sid, {})
	t.check(not m.is_empty() and m.known and m.live, "in sight: known + live")
	t.check(int(m.get("pop", -9)) == int(live.pop) and int(m.get("size", -9)) == int(live.size) and not m.get("ruins", true), "copied state = settlement() (%s vs %s)" % [m, live])
	var seen_t: int = int(m.get("seen", -1))
	var pop0: int = int(m.get("pop", -1))
	var v0: int = cm.version
	# walk away: out of sight
	var h: Vector2i = s.colony.home
	_hero_to(s, h.x, h.y, 3)
	cm.update(s)
	t.check(not s.explore.is_live(int(st.x), int(st.y)), "site out of sight after going home")
	t.check(not m.live, "mark no longer live")
	t.check(cm.version != v0, "leaving sight bumps version (minimap redraw)")
	# the civ changes while nobody looks: it falls
	var lc = s.civs.life.civ[cid]
	var alive0: bool = lc.alive
	lc.alive = false
	t.check(bool(s.civs.settlement(sid).ruins), "setup: settlement() now says ruins")
	for i in CivMarks.REFRESH_TICKS * 3:
		s.step()
	cm.update(s)
	t.check(not m.ruins and int(m.pop) == pop0 and int(m.seen) == seen_t, "out of sight: last-seen state kept (ruins %s pop %d seen %d)" % [m.ruins, m.pop, m.seen])
	var nt := CivMarks.note(s, m)
	t.check(nt.contains("Last seen") and nt.contains(str(pop0)) and not nt.contains("Ruins"), "note = last-seen state: %s" % nt)
	# look again: the mark updates
	_hero_to(s, int(st.x), int(st.y))
	cm.update(s)
	t.check(m.live and m.ruins and int(m.seen) > seen_t, "seen again: ruins now shown")
	t.check(CivMarks.note(s, m).contains("Ruins") and CivMarks.note(s, m).contains("In sight now"), "note after the new look: %s" % CivMarks.note(s, m))
	lc.alive = alive0

func test_worldview_loaded_site_static_only(t) -> void:
	var s = _game()
	var sid := _near_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	_hero_to(s, int(st.x), int(st.y))
	var h: Vector2i = s.colony.home
	_hero_to(s, h.x, h.y, 3)
	s.explore.civ_seen.clear()        # a save from before worldview2: no "civ_seen" key
	var cm = _fresh_marks(s)          # as after loading: explored, out of sight, nothing remembered by the view
	cm.update(s)
	var m: Dictionary = cm.marks.get(sid, {})
	t.check(not m.is_empty() and not m.known and not m.live and int(m.pop) == -1 and not m.ruins, "static mark: %s" % m)
	var nt := CivMarks.note(s, m)
	t.check(nt.contains(String(st.name)) and nt.contains("Not seen since") and not nt.contains("people"), "static note: %s" % nt)

func test_worldview_news_never_shows_unmet(t) -> void:
	var s = _game()
	var tr = s.trade
	var ids: Array = s.civs.civ_ids()
	var a: int = ids[0]
	var b: int = ids[1]
	var TS = load("res://ui/trade_screen.gd")
	t.check(TS.visible_news(tr).is_empty(), "no news before contact")
	tr._news(s.tick, b, "A caravan left %s for your colony" % s.civs.civ_name(b))   # b's scouts: not met
	t.check(TS.visible_news(tr).is_empty(), "unmet civ's caravan is not news")
	tr.meet(s, a, "explored")
	tr._news(s.tick + 1, a, "Traded with %s: test" % s.civs.civ_name(a))
	var vn: Array = TS.visible_news(tr)
	t.check(vn.size() == 2 and int(vn[0].civ) == a and int(vn[1].civ) == a, "only met civ a's lines, newest first (%s)" % [vn])
	for e in vn:
		t.check(not String(e.text).contains(s.civs.civ_name(b)), "no line names unmet civ b: %s" % e.text)

func scene_test_worldview_trade_screen_news_tab(t) -> void:
	var s = _game()
	var tr = s.trade
	var ids: Array = s.civs.civ_ids()
	var a: int = ids[0]
	var b: int = ids[1]
	var scr = load("res://ui/trade_screen.gd").new()
	scr.sim = s
	t.root.add_child(scr)
	t.check(not scr.menu_unlocked(), "Trade locked before contact")
	tr._news(s.tick, b, "A caravan left %s for your colony" % s.civs.civ_name(b))
	tr.meet(s, a, "explored")
	scr.open(s)
	scr.show_news(true)
	scr.refresh(s)
	t.check(scr.menu_unlocked() and scr.news_shown(), "unlocked after contact; News tab shown")
	t.check(scr.news_rows.size() == 1, "one news row (Met a), b hidden: %d" % scr.news_rows.size())
	var bn: String = s.civs.civ_name(b)
	for row in scr.news_rows:
		var txt := ""
		for l in (row as Node).find_children("*", "Label", true, false):
			txt += (l as Label).text + " "
		t.check(not txt.contains(bn), "row never names unmet %s: %s" % [bn, txt])
		t.check(txt.contains(s.civs.civ_name(a)), "row names met civ: %s" % txt)
	t.check(scr.news_box.visible and not scr.deals_box.visible, "News tab swaps the boxes")
	tr._news(s.tick + 2, a, "Traded with %s: x" % s.civs.civ_name(a))
	scr.refresh(s)
	t.check(scr.news_rows.size() == 2, "a new line rebuilds the rows (%d)" % scr.news_rows.size())
	scr.show_news(false)
	t.check(scr.deals_box.visible and not scr.news_box.visible, "back to deals")
	t.root.remove_child(scr)
	scr.queue_free()

func scene_test_worldview_map_hover_note(t) -> void:
	var s = _game()
	var sid := _near_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	_hero_to(s, int(st.x), int(st.y))
	var mv = MapView.new()
	t.root.add_child(mv)
	mv.open(s, float(st.x) + 0.5, float(st.y) + 0.5)
	var c: Vector2 = mv.tile_pos_to_screen(float(st.x) + 0.5, float(st.y) + 0.5)
	mv.civ_hover_override = c
	mv.update_frame(0.016)
	var txt: String = mv.civ_tip_text()
	t.check(txt.contains(String(st.name)) and txt.contains("In sight now"), "hover note on the site: '%s'" % txt)
	mv.civ_hover_override = c + Vector2(5000, 5000)
	mv.update_frame(0.016)
	t.check(mv.civ_tip_text() == "", "no note off the site")
	t.root.remove_child(mv)
	mv.queue_free()

## lane worldview2: the map's key card (bottom right) sits right of the Pack box (colony_hud: centre-bottom, its
## right edge at the centre + 131 art px) at 1280x720 and 1920x1080, and a card left too big by an earlier layout
## (a window resize from 1080 to 720 laid it out before the new font size reached its minimum; a Control never
## shrinks by itself) shrinks back to its minimum on the next frame instead of sliding under the Pack bar.
func scene_test_worldview_map_keys_clear_of_pack(t) -> void:
	var s = _game()
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		var sv := SubViewport.new()
		sv.size = vp
		t.root.add_child(sv)
		var mv = MapView.new()
		sv.add_child(mv)
		mv.open(s, float(s.colony.home.x), float(s.colony.home.y))
		mv.update_frame(0.016)
		var k := float(MapView.GameTheme.scale_for(Vector2(vp)))
		var pack_right := float(vp.x) * 0.5 + 131.0 * k
		var kp: PanelContainer = mv._keys_panel
		var r := kp.get_rect()
		t.check(r.position.x >= pack_right and r.end.x <= float(vp.x) and r.end.y <= float(vp.y), "%s: key card %s clear of the Pack box (right edge %.0f)" % [vp, r, pack_right])
		kp.size = kp.size * 1.4                      # as a stale layout leaves it
		kp.position = Vector2(vp) - kp.size
		mv.update_frame(0.016)
		var r2 := kp.get_rect()
		t.check(r2.size == kp.get_combined_minimum_size() and r2.position.x >= pack_right, "%s: an oversized card is laid out again: %s" % [vp, r2])
		t.root.remove_child(sv)
		sv.queue_free()

## lane worldview2: the map's last-seen copy is saved (sim/explore.gd "civ_seen", optional): after a save + load the
## mark comes back with the size / people / state as last seen (here the civ fell after the player left: the
## loaded mark still shows the living camp, not ruins), and the memory never enters the state hash.
func test_worldview_last_seen_survives_save(t) -> void:
	var s = _game()
	var sid := _near_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	var cm = _fresh_marks(s)
	_hero_to(s, int(st.x), int(st.y))
	cm.update(s)
	var h: Vector2i = s.colony.home
	_hero_to(s, h.x, h.y, 3)
	cm.update(s)
	var m: Dictionary = cm.marks.get(sid, {})
	t.check(not m.is_empty() and m.known and not m.live and int(m.pop) > 0, "setup: remembered, out of sight: %s" % m)
	t.check(s.explore.civ_seen.has(sid), "the copy reached explore.civ_seen")
	var hash0: int = s.state_hash()
	var keep: Dictionary = s.explore.civ_seen.duplicate(true)
	s.explore.civ_seen.clear()
	t.check(s.state_hash() == hash0, "civ_seen is not hashed")
	s.explore.civ_seen = keep
	s.civs.life.civ[int(st.civ)].alive = false        # falls while nobody looks
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	t.check(d.get("explore", {}).has("civ_seen"), "save has the optional civ_seen key")
	var b = Sim.new()
	b.from_dict(d)
	t.check(b.explore.civ_seen.has(sid), "loaded civ_seen has the site")
	var cm2 = CivMarks.of(b)
	cm2.update(b)
	var m2: Dictionary = cm2.marks.get(sid, {})
	t.check(not m2.is_empty() and m2.known and not m2.live, "loaded mark known, not live: %s" % m2)
	t.check(int(m2.get("pop", -9)) == int(m.pop) and int(m2.get("size", -9)) == int(m.size) and not bool(m2.get("ruins", true)) \
			and int(m2.get("seen", -9)) == int(m.seen) and String(m2.get("mood", "")) == String(m.mood), "last-seen state kept across the load: %s vs %s" % [m2, m])
	var nt := CivMarks.note(b, m2)
	t.check(nt.contains("Last seen") and nt.contains(str(int(m.pop))) and not nt.contains("Not seen since"), "note after load: %s" % nt)
	t.check(bool(b.civs.settlement(sid).ruins), "setup: the loaded civ really fell (the mark is memory, not live)")

## lane worldview2: a save without the key (every save before worldview2) loads, and its explored sites show the
## static facts only, as before.
func test_worldview_old_save_without_civ_seen(t) -> void:
	var s = _game()
	var sid := _near_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	_fresh_marks(s)
	_hero_to(s, int(st.x), int(st.y))
	CivMarks.of(s).update(s)
	var h: Vector2i = s.colony.home
	_hero_to(s, h.x, h.y, 3)
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	(d.explore as Dictionary).erase("civ_seen")
	var b = Sim.new()
	b.from_dict(d)
	t.check(b.explore.civ_seen.is_empty(), "nothing remembered")
	t.check(b.state_hash() == _loaded_hash(s), "same hash as the same save with the key")
	var cm = CivMarks.of(b)
	cm.update(b)
	var m: Dictionary = cm.marks.get(sid, {})
	t.check(not m.is_empty() and not m.known and int(m.pop) == -1, "static mark: %s" % m)
	t.check(CivMarks.note(b, m).contains("Not seen since"), "static note")

static func _loaded_hash(s) -> int:
	var b = Sim.new()
	b.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	return b.state_hash()

## lane worldview2: a met civ's caravan coming home to its fallen civ toasts (sim.event, view-only: not hashed,
## not saved) as well as the news line; an unmet civ's stays silent (its news line is hidden too).
func test_worldview_fallen_home_toast(t) -> void:
	var s = _game()
	var tr = s.trade
	var ids: Array = s.civs.civ_ids()
	var a: int = ids[0]
	var b: int = ids[1]
	tr.meet(s, a, "explored")
	for cid in [a, b]:
		s.civs.life.civ[cid].alive = false
	s.events.clear()
	tr._home(s, {"civ": b, "load": {}, "back": {}}, s.tick)
	t.check(s.events.is_empty(), "unmet fallen civ: no toast (%s)" % [s.events])
	tr._home(s, {"civ": a, "load": {}, "back": {}}, s.tick)
	var want := "A caravan came home to fallen %s and scattered." % s.civs.civ_name(a)
	t.check(s.events.size() == 1 and String(s.events[0]) == want, "met fallen civ toasts: %s" % [s.events])
	s.events.clear()
	t.check(String(tr.news[tr.news.size() - 1].text).begins_with("A caravan came home to fallen"), "news line still made")
