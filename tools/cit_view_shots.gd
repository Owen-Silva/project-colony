extends SceneTree
## Lane cit-view: screenshots of citizens made readable in the running game (cloud: tools/cloud_cit_view.sh).
##   godot --path . --resolution 1280x720 -s tools/cit_view_shots.gd --no-title -- --out=shots --tag=1280x720
## Builds a citizens world (flag on, 3 works crew), steps it headless until a family has placed a project (an intent
## ghost), attaches it to main and shoots, by DAY and NIGHT:
##   phase 1 (first plan): c_ghost (ghost + reason tag, 2x), b_sash (a crew member among private citizens, 2x),
##     d_tooltip (a private citizen pinned with pin_citizen, 2x);
##   phase 2 (the sim stepped on to day 2's real noon market): e_bubble (market-day swap bubbles, 2x),
##     a_crests (crest tunics + a banner on a family building, 2x), f_zoomout (command mode, 0.5x);
##   phase 3 (lane pub-priv: a public storage, campfire and an unbuilt public site placed beside the family cluster):
##     g_own (public standards beside family pennants, 2x), h_owncmd (command mode's public / private frames, 0.5x),
##     i_ownfar / i_ownfarcmd (0.25x, day), j_tip_pub / k_tip_priv (a building's tooltip led by who owns it, day),
##     l_tip_crew (crew selected in command mode, a family building: "can't work here", day).
## Holds for a shot: the hour (sim.day_time), clear weather, and the bubbles' age (so a slow software-rendered frame
## never fades them out before the shot). Prints "CITVIEW SHOT <png> <size>" per shot and "CITVIEW SHOTS errors: N".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")

const SETTLE_S := 3.0
const DAY_T := 5000                      # mid-morning (before the noon market)
const NIGHT_T := Defs.NIGHT_START + 30 * 45

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("CITVIEW SHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var out := "shots"
var tag := "x"
var wseed := 4242
var _errs := Errs.new()
var _t := 0.0
var _boot := true
var _jobs: Array = []        # [{"name": String ("" = no shot), "setup": Callable, "until": Callable|null, "cap": float}]
var _j := -1
var _hold_time := -1         # day_time held while a shot settles (-1 = none)
var _hold_bubbles := false
var _pin_aid := 0
var _fail := 0
var _own_at := Vector2i.ZERO     # lane pub-priv: the spot the ownership shots look at
var _pub_ids: Array = []         # lane pub-priv: the public things placed there (finished first, the site last)
var _tip_bid := 0                # lane pub-priv: a building whose tooltip is shown just before the shot
var _tip_crew := false           # lane pub-priv: that tooltip with the works crew selected
var _tip_chip := false           # map-1222: the pointer on a site's family chip just before the shot

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a.begins_with("--wseed="):
			wseed = a.substr(8).to_int()
		elif a == "--fix-tunic":
			_fix_tunic()
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

## Diagnostic (--fix-tunic): game/art/citizens_art.gd's tunic shader ends `COLOR = vec4(o, t.a) * COLOR;`, but in a
## canvas_item fragment() COLOR already holds texture * modulate, so the texel is applied twice (every pixel of the
## person squared: darker skin and hair, crest tones multiplied by the old teal). This run patches the shared shader
## at runtime to multiply by the vertex colour instead, to show what the crests look like once that line is fixed.
func _fix_tunic() -> void:
	const CitArt = preload("res://game/art/citizens_art.gd")
	CitArt.tunic_material(1)
	var sh: Shader = CitArt._shader
	var code: String = sh.code
	code = code.replace("void fragment() {", "varying vec4 vmod;\nvoid vertex() { vmod = COLOR; }\nvoid fragment() {")
	code = code.replace("COLOR = vec4(o, t.a) * COLOR;", "COLOR = vec4(o, t.a) * vmod;")
	sh.code = code
	print("CITVIEW --fix-tunic: tunic shader patched at runtime (diagnostic, not the lane's code): %s" % code.contains("* vmod"))

func _cv():
	return main.selection.cit_view

func _process(d: float) -> bool:
	_t += d
	if _boot:
		if _t < 3.0:
			return false
		_boot = false
		if not _build_world():
			print("CITVIEW SHOTS errors: %d (setup failed)" % (_errs.count + 1))
			return true
		_plan_jobs()
		_next()
		return false
	if _j >= _jobs.size():
		return _finish()
	var job: Dictionary = _jobs[_j]
	_hold()
	if job.until != null:
		if bool(job.until.call()) or _t > float(job.cap):
			if _t > float(job.cap):
				print("CITVIEW wait '%s' hit its cap (%.1f s)" % [job.name, _t])
			_next()
		return false
	if _pin_aid != 0 and _t > SETTLE_S - 0.4 and _t - d <= SETTLE_S - 0.4:
		_pin(_pin_aid)                                  # re-pin at the citizen's current spot just before the shot
	if _tip_bid != 0 and _t > SETTLE_S - 0.4 and _t - d <= SETTLE_S - 0.4:
		_tip_at(_tip_bid)
	if _tip_chip and _t > SETTLE_S - 0.4:
		_tip_on_chip()
	if _t > float(job.get("settle", SETTLE_S)):
		_shot(String(job.name))
		_next()
	return false

func _finish() -> bool:
	print("CITVIEW SHOTS errors: %d%s" % [_errs.count + _fail, (" (%d shot items missing)" % _fail) if _fail > 0 else ""])
	return true

func _next() -> void:
	_j += 1
	_t = 0.0
	if _j < _jobs.size():
		var job: Dictionary = _jobs[_j]
		if job.setup != null:
			job.setup.call()

func _hold() -> void:
	if s == null:
		return
	if _hold_time >= 0:
		s.day_time = _hold_time
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	if _hold_bubbles:
		for b in _cv().bubbles:
			b.t = minf(float(b.t), 0.8)

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("citview_%s_%s.png" % [name, tag])
	img.save_png(p)
	var cv = _cv()
	print("CITVIEW SHOT %s %s zoom %.2f night %.2f people %d tags %d bubbles %d tip '%s' cmd %s" % [p, img.get_size(),
		main.zoom, main.night.darkness, cv._people.size(), cv._tags.size(), cv.bubbles.size(),
		cv.tip_what if cv.tip != null and cv.tip.visible else "", main.command.active])
	# who is on screen: crest -> count, and how many carry the tunic material / a sash
	var vr: Rect2 = root.get_visible_rect()
	var hist := {}
	var mats := 0
	var sashes := 0
	var n := 0
	var census := []
	for aid in cv._people:
		var rec: Dictionary = cv._people[aid]
		var spr = rec.n
		if spr == null or not is_instance_valid(spr) or not spr.is_visible_in_tree():
			continue
		var sp: Vector2 = spr.get_global_transform_with_canvas().origin
		if not vr.has_point(sp):
			continue
		n += 1
		hist[int(rec.crest)] = int(hist.get(int(rec.crest), 0)) + 1
		if spr.material != null:
			mats += 1
		if rec.sash != null:
			sashes += 1
		if census.size() < 8:
			census.append(_census(img, sp, int(rec.crest)))
	print("CITVIEW   on screen: %d people, crest histogram %s, tunic material on %d, sashes %d" % [n, hist, mats, sashes])
	print("CITVIEW   tunic census (crest: teal px / crest-ramp px / top saturated colour): %s" % [" ".join(census)])
	print("CITVIEW   tunic probe (crest: rendered colour of the sprite's own #2f8c8e tunic pixels, want ~crest tone 2): %s" % _probe(img))
	# lane pub-priv: ownership marks on screen (public standard / family pennant / gone-family pennant) and the frames
	var own := {"public": 0, "family": 0, "gone": 0}
	var mk := 0.0
	for bid in cv._builds:
		var r: Dictionary = cv._builds[bid]
		if r.flag == null or not vr.has_point(r.flag.get_global_transform_with_canvas().origin):
			continue
		var w := "public" if int(r.crest) < 0 else ("gone" if int(r.crest) == 0 else "family")
		own[w] = int(own[w]) + 1
		mk = r.flag.scale.x
	var ov = cv.overlay
	print("CITVIEW   ownership marks on screen %s at %.2fx (%d rescales); frames %s: %d things, %d redraws, %d draws" % [own, mk,
		cv.mark_scales, ov != null and ov.visible, (ov.items.size() >> 2) if ov != null else 0,
		ov.redraws if ov != null else 0, ov.draws if ov != null else 0])

## Exact: for a few people of distinct crests, the sprite frame's cloth-teal pixels mapped to the screen, and the
## colour the shot shows there (the grade and night tint apply on top, so compare hues, not exact values).
func _probe(img: Image) -> String:
	const CitArt = preload("res://game/art/citizens_art.gd")
	var cv = _cv()
	var vr: Rect2 = root.get_visible_rect()
	var done := {}
	var outs := []
	var teal := Color("#2f8c8e")
	for aid in cv._people:
		var rec: Dictionary = cv._people[aid]
		var spr = rec.n
		var cr := int(rec.crest)
		if done.has(cr) or spr == null or not is_instance_valid(spr) or not spr.is_visible_in_tree():
			continue
		var xf: Transform2D = spr.get_global_transform_with_canvas()
		if not vr.has_point(xf.origin):
			continue
		var tex: Texture2D = spr.sprite_frames.get_frame_texture(spr.animation, spr.frame)
		if tex == null:
			continue
		var fi: Image = tex.get_image()
		if fi == null:
			continue
		if fi.is_compressed():
			fi.decompress()
		var sz := Vector2(fi.get_size())
		var got := {}
		for y in fi.get_height():
			for x in fi.get_width():
				if fi.get_pixel(x, y).is_equal_approx(teal):
					var lx := float(x) + 0.5 - (sz.x * 0.5 if spr.centered else 0.0)
					if spr.flip_h:
						lx = -lx
					var l: Vector2 = Vector2(lx, float(y) + 0.5 - (sz.y * 0.5 if spr.centered else 0.0)) + spr.offset
					var q: Vector2 = xf * l
					if vr.has_point(q):
						var k := img.get_pixelv(Vector2i(q)).to_html(false)
						got[k] = int(got.get(k, 0)) + 1
		if got.is_empty():
			continue
		done[cr] = true
		var best := ""
		var bn := 0
		for k in got:
			if int(got[k]) > bn:
				bn = int(got[k])
				best = k
		var want: Color = CitArt.ramp(cr)[2] if cr > 0 else teal
		outs.append("%d:#%s(want #%s, mat %s)" % [cr, best, want.to_html(false), spr.material != null])
	return " ".join(outs)

## Pixels round a person's foot point in the shot: how many are still colonist teal (the shader's hue window) and how
## many sit near the person's crest ramp (the swap worked), plus the commonest saturated colour.
func _census(img: Image, sp: Vector2, crest: int) -> String:
	const CitArt = preload("res://game/art/citizens_art.gd")
	var r: Array = CitArt.ramp(crest) if crest > 0 else []
	var z: float = main.zoom
	var teal := 0
	var near := 0
	var tally := {}
	for y in range(int(sp.y - 28 * z), int(sp.y)):
		for x in range(int(sp.x - 10 * z), int(sp.x + 10 * z)):
			if x < 0 or y < 0 or x >= img.get_width() or y >= img.get_height():
				continue
			var c := img.get_pixel(x, y)
			var mx := maxf(c.r, maxf(c.g, c.b))
			var ch := mx - minf(c.r, minf(c.g, c.b))
			if mx <= 0.0 or ch / mx <= 0.28:
				continue
			var k := c.to_html(false)
			tally[k] = int(tally.get(k, 0)) + 1
			if c.r < mx - 0.5 * ch and c.h * 360.0 > 150.0 and c.h * 360.0 < 218.0:
				teal += 1
			for rc: Color in r:
				if absf(rc.r - c.r) + absf(rc.g - c.g) + absf(rc.b - c.b) < 0.12:
					near += 1
					break
	var top := ""
	var tn := 0
	for k in tally:
		if int(tally[k]) > tn:
			tn = int(tally[k])
			top = k
	return "%d:%d/%d/#%s" % [crest, teal, near, top]

# --- World -------------------------------------------------------------------------------------------------------

func _build_world() -> bool:
	var t0 := Time.get_ticks_msec()
	Sim.citizens_new_worlds = true
	s = Sim.new()
	s.new_game(wseed)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	for i in 3:
		s.step()
	var c = s.colony
	var seen := {}
	var crew := []
	for a in c.agents:
		var h := ViewApi.hid_of(a)
		if h != 0 and not seen.has(h) and crew.size() < 3:
			seen[h] = true
			crew.append(int(a.id))
	for id in crew:
		c.cit.set_job(id, DC.Job.CREW, 0)
	var cap := 15 * 60 * Defs.TICK_RATE
	while ViewApi.plans(s).is_empty() and s.tick < cap:
		s.step()
	var people := 0
	for a in c.agents:
		if ViewApi.hid_of(a) != 0:
			people += 1
	print("CITVIEW world seed %d: tick %d day %d, %d citizens, crew %s (count %d), plans %d, %d ms" % [wseed, s.tick, s.day,
		people, crew, ViewApi.crew_count(s), ViewApi.plans(s).size(), Time.get_ticks_msec() - t0])
	if ViewApi.plans(s).is_empty():
		return false
	for p in ViewApi.plans(s):
		print("CITVIEW plan family %d (hid %d): %s %s site %d why '%s' where '%s'" % [p.crest, p.hid, p.kind, p.state, p.site, p.why, p.where])
	main._attach(s)
	main.set_hand("")
	main.mouse_override = Vector2(-4000, -4000)
	return true

func _job(name: String, setup, until = null, cap := 0.0) -> void:
	_jobs.append({"name": name, "setup": setup, "until": until, "cap": cap})

func _plan_jobs() -> void:
	var site := int(ViewApi.plans(s)[0].site)
	for night in [false, true]:
		var sfx := "night" if night else "day"
		_job("c_ghost_" + sfx, func(): _look_site(site, night))
		if not night:
			_job("n_chip_day", func(): _tip_chip = true)
			_job("", func(): _chip_off(), func(): return true, 1.0)
		_job("b_sash_" + sfx, func(): _look_crew(night))
		if not night:   # diagnostic: the same view a moment later with every tunic material off (does the swap show?)
			_job("z_nomat_day", func(): _tunics(false))
			_jobs[_jobs.size() - 1]["settle"] = 0.25
			_job("", func(): _tunics(true), func(): return true, 1.0)
		_job("d_tooltip_" + sfx, func(): _look_tooltip(night))
	# phase 2: on to day 2's noon market (stepped headless in one frame, then 30 ticks a frame until it clears)
	_job("", func(): _to_market(), func(): return _market_done(), 60.0)
	_job("", null, func(): return not _cv().bubbles.is_empty(), 5.0)
	for night in [false, true]:
		var sfx := "night" if night else "day"
		_job("e_bubble_" + sfx, func(): _look_bubble(night))
	_job("", func(): _release_bubbles(), func(): return true, 1.0)
	for night in [false, true]:
		var sfx := "night" if night else "day"
		_job("a_crests_" + sfx, func(): _look_crests(night))
	for night in [false, true]:
		var sfx := "night" if night else "day"
		_job("f_zoomout_" + sfx, func(): _look_zoomout(night))
	# phase 3 (lane pub-priv): public things beside the family cluster, then public vs private at a glance
	_job("", func(): _add_public(), func(): return true, 1.0)
	for night in [false, true]:
		var sfx := "night" if night else "day"
		_job("g_own_" + sfx, func(): _look_own(night, 2.0, false))
		_job("h_owncmd_" + sfx, func(): _look_own(night, 2.0, true))
	_job("i_ownfar_day", func(): _look_own(false, 0.25, false))
	_job("i_ownfarcmd_day", func(): _look_own(false, 0.25, true))
	_job("j_tip_pub_day", func(): _look_own_tip(false, false))
	_job("k_tip_priv_day", func(): _look_own_tip(true, false))
	_job("l_tip_crew_day", func(): _look_own_tip(true, true))
	# phase 4 (lane cit-herd): later on, the business plans in town at one moment (spread across kinds, not a stack)
	_job("", func(): _to_business_plans(), func(): return true, 1.0)
	_job("m_plans_day", func(): _look_plans(false))
	_job("m_plans_cmd_day", func(): _look_plans(true))

# --- Camera ------------------------------------------------------------------------------------------------------

func _goto(tile: Vector2i, z := 2.0) -> void:
	if main.command.active:
		main.command.leave(true)
	s.hero_x = posmod(tile.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = tile.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._set_zoom(z)
	main._reset_view()

func _tile_of(a: Dictionary) -> Vector2i:
	return Vector2i(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB)

func _set_night(night: bool, day_t := DAY_T) -> void:
	_hold_time = NIGHT_T if night else day_t
	_hold()
	_pin_aid = 0
	_tip_bid = 0
	_tip_crew = false
	_cv()._hide_tip()
	main.mouse_override = Vector2(-4000, -4000)

func _private_near(at: Vector2i, r: int) -> int:
	var n := 0
	for a in s.colony.agents:
		if ViewApi.hid_of(a) != 0 and not ViewApi.is_crew(a) and not a.get("inside", false):
			var tt := _tile_of(a)
			if absi(Defs.wrap_dx(tt.x, at.x)) <= r and absi(tt.y - at.y) <= r:
				n += 1
	return n

## Distinct family crests among the citizens outdoors within r tiles.
func _crests_near(at: Vector2i, r: int) -> int:
	var seen := {}
	for a in s.colony.agents:
		if ViewApi.hid_of(a) != 0 and not a.get("inside", false):
			var tt := _tile_of(a)
			if absi(Defs.wrap_dx(tt.x, at.x)) <= r and absi(tt.y - at.y) <= r:
				seen[ViewApi.crest_of(s, a)] = true
	return seen.size()

## Diagnostic only: tunic materials off (the view keeps its crest cache, so it does not re-apply) / back on.
func _tunics(on: bool) -> void:
	for aid in _cv()._people:
		var rec: Dictionary = _cv()._people[aid]
		if on:
			rec.crest = -1          # the next sync re-applies the crest material
		elif rec.n != null and is_instance_valid(rec.n):
			rec.n.material = null

func _look_site(site: int, night: bool) -> void:
	_set_night(night)
	var b = s.colony.building(site)
	if b == null:
		print("CITVIEW ghost: site %d is gone" % site)
		_fail += 1
		return
	print("CITVIEW ghost: site %d %s at %d,%d %dx%d done %s" % [site, b.kind, b.x, b.y, b.w, b.h, b.done])
	_goto(Vector2i(int(b.x) + int(b.w) / 2 + 4, int(b.y) + int(b.h) / 2))

## The crew member with the most private citizens within 4 tiles (sash next to crest tunics).
func _look_crew(night: bool) -> void:
	_set_night(night)
	var best = null
	var bn := -1
	for a in s.colony.agents:
		if ViewApi.is_crew(a) and not a.get("inside", false):
			var n := _private_near(_tile_of(a), 4)
			if n > bn:
				bn = n
				best = a
	if best == null:
		print("CITVIEW sash: no crew member outdoors")
		_fail += 1
		return
	print("CITVIEW sash: crew %d (%s) at %s, %d private citizens within 4 tiles" % [best.id, ViewApi.job_name(best), _tile_of(best), bn])
	_goto(_tile_of(best) + Vector2i(3, 0))

func _pick_private():
	var best = null
	var bn := -1
	for a in s.colony.agents:
		if ViewApi.hid_of(a) != 0 and not ViewApi.is_crew(a) and not a.get("inside", false):
			var n := _private_near(_tile_of(a), 3)
			if n > bn:
				bn = n
				best = a
	return best

func _look_tooltip(night: bool) -> void:
	_set_night(night)
	var a = _pick_private()
	if a == null:
		print("CITVIEW tooltip: no private citizen outdoors")
		_fail += 1
		return
	_goto(_tile_of(a) + Vector2i(3, -2))
	_pin_aid = int(a.id)
	print("CITVIEW tooltip: citizen %d family hid %d at %s" % [a.id, ViewApi.hid_of(a), _tile_of(a)])

func _pin(aid: int) -> void:
	var e = main.colony_view._ags.get(aid)
	if e == null or e.n == null:
		print("CITVIEW tooltip: citizen %d has no sprite" % aid)
		_fail += 1
		return
	var sp: Vector2 = e.n.get_global_transform_with_canvas().origin
	main.mouse_override = sp
	var ok: bool = _cv().pin_citizen(aid, sp)
	print("CITVIEW tooltip pinned %s at %s: %s" % [ok, sp, _cv().tip_label.text.replace("\n", " | ")])

func _to_market() -> void:
	_hold_time = -1
	_pin_aid = 0
	var t0 := Time.get_ticks_msec()
	var c = s.colony
	var cap: int = s.tick + 3 * Defs.DAY_TICKS
	while (s.day < DC.MARKET_FROM_DAY or s.day_time < DC.MARKET_TIME - 30 * 15) and s.tick < cap:
		s.step()
	print("CITVIEW to market: tick %d day %d time %d (market at %d), %d ms" % [s.tick, s.day, s.day_time, DC.MARKET_TIME,
		Time.get_ticks_msec() - t0])
	# the camera on the crowd's middle while the market clears
	var sx := 0
	var sy := 0
	var n := 0
	var ref := Vector2i(-1, -1)
	for a in c.agents:
		if ViewApi.hid_of(a) != 0 and not a.get("inside", false):
			var tt := _tile_of(a)
			if ref.x < 0:
				ref = tt
			sx += Defs.wrap_dx(tt.x, ref.x)
			sy += tt.y
			n += 1
	if n > 0:
		_goto(Vector2i(ref.x + sx / n, sy / n))

## Lane cit-herd: steps on (headless, one frame) until two or more different business kinds are planned at once, or
## BIZ_DAYS days pass. Prints each day's business plans and owned businesses per kind, so the log shows whether
## families stack the same kind.
const BIZ_DAYS := 20

func _biz_plans() -> Array:
	var out: Array = []
	for p in ViewApi.plans(s):
		if DC.BUSINESS_KINDS.has(String(p.kind)):
			out.append(p)
	return out

func _biz_line() -> String:
	var planned := {}
	for p in _biz_plans():
		planned[p.kind] = int(planned.get(p.kind, 0)) + 1
	var built := {}
	for b in s.colony.buildings:
		if int(b.get("own", 0)) != 0 and DC.BUSINESS_KINDS.has(String(b.kind)):
			var k := String(b.kind) + ("" if b.done else "(unbuilt)")
			built[k] = int(built.get(k, 0)) + 1
	return "planned %s built %s" % [planned, built]

func _to_business_plans() -> void:
	_hold_time = -1
	_pin_aid = 0
	var t0 := Time.get_ticks_msec()
	var cap: int = s.tick + BIZ_DAYS * Defs.DAY_TICKS
	var last_day := -1
	while s.tick < cap:
		for i in 600:
			s.step()
		if s.day != last_day:
			last_day = s.day
			print("CITVIEW biz day %d: %s" % [s.day, _biz_line()])
		var kinds := {}
		for p in _biz_plans():
			kinds[p.kind] = true
		if kinds.size() >= 2:
			break
	print("CITVIEW biz stop: tick %d day %d time %d, %d ms: %s" % [s.tick, s.day, s.day_time, Time.get_ticks_msec() - t0,
		_biz_line()])
	for p in ViewApi.plans(s):
		print("CITVIEW plan family %d (hid %d): %s %s site %d why '%s' where '%s'" % [p.crest, p.hid, p.kind, p.state, p.site, p.why, p.where])

## The camera on the middle of the business plan sites (wrapped), close (labels) or in the command view.
func _look_plans(cmd: bool) -> void:
	_set_night(false)
	var ps := _biz_plans()
	if ps.is_empty():
		ps = ViewApi.plans(s)
	if ps.is_empty():
		print("CITVIEW plans: none up")
		_fail += 1
		return
	var sx := 0
	var sy := 0
	var n := 0
	var ref := Vector2i(-1, -1)
	for p in ps:
		var b = s.colony.building(int(p.site))
		if b == null:
			continue
		var tt := Vector2i(int(b.x) + int(b.w) / 2, int(b.y) + int(b.h) / 2)
		if ref.x < 0:
			ref = tt
		sx += Defs.wrap_dx(tt.x, ref.x)
		sy += tt.y
		n += 1
	if n == 0:
		print("CITVIEW plans: no site found")
		_fail += 1
		return
	print("CITVIEW plans view (%s): %d sites around %d,%d" % ["command" if cmd else "close", n, ref.x + sx / n, sy / n])
	_goto(Vector2i(ref.x + sx / n, sy / n), 0.5)
	if cmd:
		main.command.enter()

func _market_done() -> bool:
	if int(ViewApi.market(s).day) >= DC.MARKET_FROM_DAY:
		var m: Dictionary = ViewApi.market(s)
		print("CITVIEW market day %d cleared at tick %d time %d: %d families swapped" % [m.day, s.tick, s.day_time, m.swaps.size()])
		for sw in m.swaps:
			print("CITVIEW   family %d gave %s got %s" % [sw.crest, sw.gave, sw.got])
		_hold_bubbles = true
		return true
	for i in 30:
		s.step()
	return false

func _look_bubble(night: bool) -> void:
	_set_night(night, s.day_time if _hold_time < 0 else DC.MARKET_TIME + 60)
	_hold_bubbles = true
	var bs: Array = _cv().bubbles
	if bs.is_empty():
		print("CITVIEW bubble: none up")
		_fail += 1
		return
	var best = null
	var bn := -1
	for b in bs:
		var a = s.colony.agent(int(b.aid))
		if a == null:
			continue
		var n := 0
		for o in bs:
			var oa = s.colony.agent(int(o.aid))
			if oa != null and absi(Defs.wrap_dx(_tile_of(oa).x, _tile_of(a).x)) <= 6 and absi(_tile_of(oa).y - _tile_of(a).y) <= 4:
				n += 1
		if n > bn:
			bn = n
			best = a
	print("CITVIEW bubble: %d up, camera on citizen %d (%d bubbles within 6x4 tiles)" % [bs.size(), best.id, bn])
	_goto(_tile_of(best) + Vector2i(0, 1))

## A finished family building (own != 0) with the most family members near it (the banner + crest tunics).
func _release_bubbles() -> void:
	_hold_bubbles = false

func _look_crests(night: bool) -> void:
	_set_night(night, DC.MARKET_TIME + 60)
	var best = _best_family()
	if best == null:
		print("CITVIEW crests: no family building")
		_fail += 1
		return
	print("CITVIEW crests: building %d %s own %d done %s at %d,%d" % [best.id, best.kind, best.own, best.done, best.x, best.y])
	_goto(Vector2i(int(best.x) + int(best.w) / 2, int(best.y) + int(best.h) + 1))

## The family building with the most crests about (x100) + private citizens within 6 tiles (finished first).
func _best_family():
	var best = null
	var bn := -1
	for b in s.colony.buildings:
		if int(b.get("own", 0)) != 0 and b.done:
			var n := _crests_near(Vector2i(int(b.x), int(b.y)), 6) * 100 + _private_near(Vector2i(int(b.x), int(b.y)), 6)
			if n > bn:
				bn = n
				best = b
	if best == null:
		for b in s.colony.buildings:
			if int(b.get("own", 0)) != 0:
				best = b
				break
	return best

func _look_zoomout(night: bool) -> void:
	_set_night(night, DC.MARKET_TIME + 60)
	var a = _pick_private()
	if a != null:
		_goto(_tile_of(a))
	main.command.enter()

# --- Lane pub-priv: public vs private ----------------------------------------------------------------------------

## Public things beside the family cluster (the start camp may be well off): a finished storage and campfire and an
## unbuilt public site, all the government's (place_for owner 0), so one view holds both kinds.
func _add_public() -> void:
	var fb = _best_family()
	if fb == null:
		print("CITVIEW own: no family building")
		_fail += 1
		return
	_own_at = Vector2i(int(fb.x) + int(fb.w) / 2, int(fb.y) + int(fb.h) / 2)
	var c = s.colony
	for kind in ["storage", "campfire"]:
		var id := _place_near(kind, _own_at)
		if id > 0:
			c.debug_complete(id)
			_pub_ids.append(id)
	for kind in ["woodcutter", "quarry", "storage", "campfire"]:   # the unbuilt site: the first that fits
		var id := _place_near(kind, _own_at)
		if id > 0:
			_pub_ids.append(id)
			break
	for id in _pub_ids:
		var b = c.building(id)
		print("CITVIEW own: public %s %d at %d,%d done %s (family building %d at %s)" % [b.kind, id, b.x, b.y, b.done, fb.id, _own_at])
	if _pub_ids.is_empty():
		print("CITVIEW own: no room for a public thing near %s" % _own_at)
		_fail += 1
	_cv().sync_now()

func _place_near(kind: String, at: Vector2i) -> int:
	for r in range(2, 10):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var x := posmod(at.x + dx, Defs.WORLD_W)
				if s.colony.placement_error(kind, x, at.y + dy) == "":
					return s.colony.place_for(kind, x, at.y + dy, 0)
	return 0

func _look_own(night: bool, z: float, cmd: bool) -> void:
	_set_night(night, DC.MARKET_TIME + 60)
	main.selection.selected.clear()
	_goto(_own_at + Vector2i(0, 1), z)
	if cmd:
		main.command.enter()     # from 2x it glides to 0.5x; at 0.25x it stays there

## A building's tooltip as the hover shows it (forced just before the shot: _tip_at). priv: the family building,
## else the finished public storage; crew: the works crew selected in command mode.
func _look_own_tip(priv: bool, crew: bool) -> void:
	_set_night(false, DC.MARKET_TIME + 60)
	main.selection.selected.clear()
	var b = _best_family() if priv else (s.colony.building(_pub_ids[0]) if not _pub_ids.is_empty() else s.colony.buildings[0])
	if b == null:
		print("CITVIEW own tip: nothing to hover")
		_fail += 1
		return
	_goto(Vector2i(int(b.x) + int(b.w) / 2 + 3, int(b.y) + 1))
	if crew:
		_rehire_crew()
		for id in s.colony.cit.crew_ids():
			main.selection.selected[int(id)] = true
		main.command.enter()
	_tip_bid = int(b.id)
	_tip_crew = crew

## Runs 1-2 (12-09): the three set at setup had left by phase 3 (crew_slots 0, so the household review trims them).
## This shot is the last job, so give the crew three places and hire one person from each of three families again.
func _rehire_crew() -> void:
	var c = s.colony
	if not c.cit.crew_ids().is_empty():
		return
	c.cit.gov.crew_slots = maxi(int(c.cit.gov.crew_slots), 3)
	var seen := {}
	for a in c.agents:
		var h := ViewApi.hid_of(a)
		if h != 0 and not seen.has(h) and seen.size() < 3:
			seen[h] = true
			c.cit.set_job(int(a.id), DC.Job.CREW, 0)
	print("CITVIEW own tip: crew hired again %s" % [c.cit.crew_ids()])

## map-1222 row 17: hover the white chip above a family's site.
func _tip_on_chip() -> void:
	_tip_chip = false
	var cv = _cv()
	if cv._chip_spots.is_empty():
		print("CITVIEW chip: none on the screen")
		_fail += 1
		return
	var sp: Vector2 = (cv._chip_spots[0][0] as Rect2).get_center()
	var h: Dictionary = cv.hover_at(sp)
	main.mouse_override = sp
	if not h.is_empty():
		cv._show_tip(String(h.text), sp, String(h.what), int(h.get("own", -2)))
	print("CITVIEW chip at %s: %s | %s" % [sp, h, cv.tip_head_label.text if cv.tip_head_label != null else ""])
	if not (cv.tip_head_label != null and String(cv.tip_head_label.text).contains("is building this")):
		_fail += 1

func _chip_off() -> void:
	_tip_chip = false
	main.mouse_override = Vector2(-4000, -4000)

func _tip_at(bid: int) -> void:
	var b = s.colony.building(bid)
	var cv = _cv()
	if _tip_crew:   # run 1 (12-09) showed no crew line: log what the selection held, then select the crew again
		print("CITVIEW own tip: selection held %d before the tip (crew %s)" % [main.selection.selected.size(), s.colony.cit.crew_ids()])
		for id in s.colony.cit.crew_ids():
			main.selection.selected[int(id)] = true
	for dy in int(b.h):
		for dx in int(b.w):
			var sp: Vector2 = main.tile_to_screen(Vector2i(posmod(int(b.x) + dx, Defs.WORLD_W), int(b.y) + dy))
			var h: Dictionary = cv.hover_at(sp)
			if String(h.get("what", "")).ends_with(":%d" % bid):
				main.mouse_override = sp
				cv._show_tip(String(h.text), sp, String(h.what), int(h.get("own", -2)))
				print("CITVIEW own tip %s own %d at %s: %s" % [h.what, int(h.get("own", -2)), sp, String(h.text).replace("\n", " | ")])
				return
	print("CITVIEW own tip: no hover hit on building %d" % bid)
	_fail += 1
