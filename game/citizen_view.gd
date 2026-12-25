extends Node2D
## Citizens in the world (lane cit-view, plan phase 2 CIT-VIEW, research/self-running-citizens.md 2.5; DESIGN
## "People run themselves; Owen is the government"). Legibility is core: Owen must SEE who a person belongs to,
## what a family plans and why, what changed hands at market day and what the people ask of him.
##   Crests: every family member's tunic in the family's crest colour (game/art/citizens_art.gd, a shared palette-swap
##     material per colour); a numbered crest banner on every building (and site) a family owns.
##   Sash: works crew (government workers, the only people who take orders) wear a brass sash: a child sprite kept in
##     step with its person through the person's own frame_changed / animation_changed signals (no polling).
##   Intent ghosts: a family's placed-but-unbuilt project shows its finished building as a faint crest-tinted ghost
##     over the site, with a tag "Family N: kind" + the reason it chose it (hover: the siting reason too).
##   Market day: when the noon market clears, a bubble over one member of each family that swapped: what it gave
##     -> what it got (the two biggest goods each way), rising and fading over BUBBLE_S.
##   Petitions: a sealed scroll over the family's home (or over a member while homeless); hover reads it.
##   Tooltip (hover any citizen, ghost, owned building or scroll; a click on a private citizen pins it): family, job,
##     what they are doing, the family's plan and reason, its petition. Private citizens can't be ordered.
## Cost: flag off = one null check a frame and nothing else (no per-citizen nodes, materials, textures or draws;
## just this node, its empty banner holder and its layer). Flag on: the
## crest / sash / banner / ghost / scroll sync runs at SYNC_HZ over agents + buildings (O(n), no allocation per agent
## besides new nodes); tags redraw only when a ghost moves, the zoom changes or the plan list changes; bubbles draw
## per frame only while some are up (a few seconds after market day). Hover: one hit test per still cursor.
## Night (lane cit-view2): the night / grade pass (game/night_overlay.gd, a screen-reading ColorRect on CanvasLayer 1)
## darkens everything drawn under it. Tags, bubbles and crest banners are labels, so this node lives on its own
## CanvasLayer 2 ("CitizenLabels", follow_viewport: same world coordinates as world_root, drawn after the grade, under
## the HUD): they keep full brightness, like UI. Banner sprites sit under it too (z -1, below the tags), each placed
## by a RemoteTransform2D on its building sprite (engine-side, follows the sprite with no script per frame). The
## world sprites (tunic material, sash, ghost, petition scroll) stay in the world and take the night tint.
## Wiring: game/selection_layer.gd setup() makes it (main.selection.cit_view); no main.gd lines.
## Public / private (lane pub-priv, Owen 12-09: "an abvious thing so you can tell public stuff from private stuff the
## government cant use"): a thing gets a mark from its flag pole (v021-ownerflags: only while selected, or on every
## thing while the Owners view is on, colony_view.owner_shown; Owen 12-11 "i should just see it if i press the building"): the family's pennant (private), the
## brass-hung public standard (public: OwnMarks.standard), a grey pennant when its family is gone. Marks scale up
## when zoomed out (OwnershipView.mark_k, set on a zoom change only) so they read at 0.5x / 0.25x. Command mode
## frames every footprint (game/ownership_view.gd, made only when citizens are on); every building tooltip leads
## with who owns it (a chip + the line), and with works crew selected, why they can't work a private thing.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")   # v0.2.4 wire: a plan ghost at its level
const ViewApi = preload("res://sim/citizens/view_api.gd")
const CitArt = preload("res://game/art/citizens_art.gd")
const CitWhy = preload("res://ui/cit_why.gd")
const SelectionPanel = preload("res://ui/selection_panel.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const P = preload("res://game/art/palette.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")
const OwnershipView = preload("res://game/ownership_view.gd")
const HousingMarks = preload("res://game/art/recipes/housing_marks.gd")   # lane v022-storage: the "For rent" sign
const Explore = preload("res://sim/explore.gd")
const WaypointMarkers = preload("res://game/waypoint_markers.gd")
const Notables = preload("res://ui/people_notables.gd")
const MeView = preload("res://game/me_view.gd")
const TPX := Defs.TILE_PX

const SYNC_HZ := 4.0
const HOVER_S := 0.3             # cursor still this long -> tooltip
const PIN_S := 6.0               # a clicked private citizen's tooltip stays this long (or until the cursor moves away)
const MOVE_PX := 8.0             # cursor moves this far: the hover tooltip goes
const BUBBLE_S := 7.0
const BUBBLE_RISE := 14.0        # art px a bubble rises over its life
const GHOST_ALPHA := 0.42
const TAG_WHY_MAX := 46          # chars of the reason on the tag (the tooltip has all of it)
# QA 12-10 (tags piled up, ran off the right edge, covered the badge, hotbar and panels): tags are laid out in screen
# space each time they redraw. Nearest the screen centre first; each sits centred over its site, else stacked or
# nudged aside (a thin leader back to the site), never on the HUD or another tag. The first TAG_WORDS_MAX keep their
# words; the rest (or any with no room for words) shrink to a crest chip "[crest] n"; no room at all = not drawn
# this frame (hovering the site still reads the plan). Sites off screen or under the HUD carry no tag.
# simp-b (simplicity review item 13, "plan tooltips pile over the map"): no words on the map at rest, every plan
# site carries only its crest chip; the words ("Family 6 plans a shelter", why, where) show when the cursor rests
# on the site for HOVER_S (hover_at's site tooltip).
const TAG_WORDS_MAX := 0
const TAG_SHOWN_MAX := 16        # tags considered per layout (nearest the centre): bounds the per-redraw cost
const TAG_EDGE := 4.0            # art px kept clear of the screen edge
const TIP_MAX_W := 0.42          # tooltip text width cap, share of the viewport width
const TIP_HEAD_MAX_W := 0.5      # ownership head row cap (chip + line), so the public line stays one line at 1280
const CREW_HINT := "Move them to another job: Government (G) > Works crew > Move."
const PRIVATE_HINT := "Private citizen: families run themselves. Hire crew to give orders."

var main
var me := 0             # MP-VIEW: MY pid (main._push_me sets it; never derived here; 0 in single player)
var _mine = null        # MP-VIEW: MyColony stand-in for ViewApi (made on the first shared-world frame)
var _sim_id := 0
var _on := false
var _acc := 0.0
var _people := {}       # agent id -> {"n": AnimatedSprite2D, "crest": int, "sash": AnimatedSprite2D|null, "kind": String, "scroll": Sprite2D|null}
var _builds := {}       # building id -> {"s": Sprite2D, "crest": int (-1 public), "side": int, "flag": Sprite2D, "pin", "ghost": Sprite2D|null, "scroll": Sprite2D|null, "rsign": Sprite2D|null}
var _rent_tex := {}     # lane v022-storage: crest (0 = the town's slate) -> the "For rent" sign texture
var plans: Array = []   # ViewApi.plans() at the last sync (tests read it)
var _plan_by_site := {} # site building id -> plan dict
var _pet_by_hid := {}   # hid -> petition text
var _tags: Array = []   # [{"site": bid, "crest": n, "l1": String, "l2": String}] drawn by _draw
var _chip_spots: Array = []  # map-1222: [screen Rect2, site id] of every tag as drawn, so hovering the chip answers too
var _tag_sum: Array = [INF]   # anchors + zoom + camera + HUD keep-outs of the last tag draw
var _keep_sig = null          # the HUD keep-outs at the last SYNC_HZ tick (panels opening re-lay the tags); null = not read yet
var bubbles: Array = [] # [{"hid", "crest", "aid", "gave", "got", "t"}]
var _mk_key := 0
var _mk_seen := 0       # last market day whose bubbles were shown (or skipped as old)
var draws := 0          # _draw calls
var redraws := 0        # redraw requests (tests: none while nothing changes)

var overlay             # lane pub-priv: game/ownership_view.gd (command-mode frames), made when citizens are on
var mark_scales := 0     # mark rescale passes (tests: one per zoom change, none while the zoom holds)
var _mark_zoom := -1.0
var _owner_rev := -1      # v021-ownerflags: colony_view.owner_rev at the last marks sync

var labels: CanvasLayer  # lane cit-view2: parent of this node, above the night grade (see the header)
var _banners: Node2D     # crest banner sprites (z -1: under the tags drawn by _draw)
var tip_layer: CanvasLayer
var tip: PanelContainer
var tip_label: Label
var tip_head: HBoxContainer   # lane pub-priv: building tooltips lead with an ownership chip + line (made on first use)
var tip_chip: TextureRect
var tip_head_label: Label
var _tip_box: VBoxContainer
var tip_what := ""      # "" | "agent:<id>" | "site:<id>" | "bld:<id>" | "pet:<hid>" (tests)
var _hover_sp := Vector2.INF
var _hover_t := 0.0
var _tip_sp := Vector2.INF
var _pin_t := 0.0
var _tip_dock := Rect2()           # where the Build dock stood when the tooltip was placed (_dock_rect)

func setup(m) -> void:
	main = m
	name = "CitizenView"
	labels = CanvasLayer.new()
	labels.name = "CitizenLabels"
	labels.layer = 2                     # night overlay = 1 (the grade), HUD 5+
	labels.follow_viewport_enabled = true
	m.add_child(labels)
	labels.add_child(self)
	_banners = Node2D.new()
	_banners.name = "Banners"
	_banners.z_index = -1
	add_child(_banners)
	tip_layer = CanvasLayer.new()
	tip_layer.name = "CitizenTip"
	tip_layer.layer = 7
	tip_layer.visible = false
	m.add_child(tip_layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.apply(root)
	tip_layer.add_child(root)
	tip = PanelContainer.new()
	tip.theme_type_variation = &"GameTooltip"
	tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(tip)
	_tip_box = VBoxContainer.new()
	_tip_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tip.add_child(_tip_box)
	tip_label = Label.new()
	tip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_font(tip_label, 1)
	_tip_box.add_child(tip_label)

func _redraw() -> void:
	redraws += 1
	queue_redraw()

func is_on() -> bool:
	return _on

# --- Frame ---------------------------------------------------------------------------------------------------

## MP-VIEW (lane mp-view-a): in a shared world the citizen overlay (crests, sashes, petitions, plans, market, tooltips)
## is MY colony's. ViewApi reads only `sim.colony`, so it gets a stand-in whose .colony is mine; at N=1 it gets the sim
## itself (no allocation). Ownership/selection helpers keep the real sim.
class MyColony extends RefCounted:
	var colony

func _cit_sim(sim):
	if sim == null or not MeView.is_mp(sim):
		return sim
	if _mine == null:
		_mine = MyColony.new()
	_mine.colony = MeView.colony(sim, me)
	return _mine

func _process(delta: float) -> void:
	var sim = main.sim if main != null else null
	if ViewApi.cit(_cit_sim(sim)) == null:
		if _on or not _people.is_empty() or not _builds.is_empty():
			_clear_all()
		return
	if sim.get_instance_id() != _sim_id:
		_clear_all()
		_sim_id = sim.get_instance_id()
		_mk_seen = int(ViewApi.cit(_cit_sim(sim)).get("_mk_day"))   # a loaded world: no bubbles for a market already past
	_on = true
	var wr: Node2D = main.world_root
	if labels.visible != wr.visible:          # the world hidden (map open, title): its labels too
		labels.visible = wr.visible
	if texture_filter != wr.texture_filter:   # nearest at zoom >= 1, mipmaps below (main sets it on world_root)
		texture_filter = wr.texture_filter
	if overlay == null:
		overlay = OwnershipView.new()
		overlay.setup(main)
		add_child(overlay)
	_acc += delta
	if _acc >= 1.0 / SYNC_HZ:
		_acc = 0.0
		sync_now()
		_keep_sig = _keep_now() if not _tags.is_empty() else null
	elif main.colony_view.owner_rev != _owner_rev:   # v021-ownerflags: a selection / Owners view change shows at once
		_owner_rev = int(main.colony_view.owner_rev)
		_sync_buildings(_cit_sim(sim))
	if main.zoom != _mark_zoom:
		_scale_marks()
	overlay.tick()
	if not bubbles.is_empty():
		for b in bubbles:
			b.t += delta
		bubbles = bubbles.filter(func(b): return b.t < BUBBLE_S)
		_redraw()
	else:
		var sum := _anchor_sum()
		if sum != _tag_sum:
			_tag_sum = sum
			_redraw()
	_hover(delta)

## One full sync (crests, sashes, banners, ghosts, scrolls, tags, market bubbles). SYNC_HZ from _process; tests
## call it directly.
func sync_now() -> void:
	var sim = main.sim
	var cs = _cit_sim(sim)
	if ViewApi.cit(cs) == null:
		return
	_owner_rev = int(main.colony_view.owner_rev)
	_sync_plans(cs)
	_sync_people(cs)
	_sync_buildings(cs)
	_sync_market(cs)
	if overlay != null:
		overlay.sync(sim)

func _clear_all() -> void:
	for id in _people:
		_drop_person(_people[id])
	_people.clear()
	for id in _builds:
		_drop_build(_builds[id])
	_builds.clear()
	plans.clear()
	_plan_by_site.clear()
	_pet_by_hid.clear()
	_tags.clear()
	bubbles.clear()
	_on = false
	_sim_id = 0
	_tag_sum = [INF]
	_mark_zoom = -1.0
	if overlay != null:
		overlay.clear()
	_hide_tip()
	_redraw()

# --- People: tunic crest, crew sash, homeless petition scroll ---------------------------------------------------

func _sync_people(sim) -> void:
	var cv = main.colony_view
	var ags: Dictionary = cv._ags
	var c = sim.colony
	for a in c.agents:
		var e = ags.get(a.id)
		if e == null:
			continue
		var n: AnimatedSprite2D = e.n
		var rec = _people.get(a.id)
		if rec == null or rec.n != n:
			if rec != null:
				_drop_person(rec)
			rec = {"n": n, "crest": -1, "sash": null, "kind": "", "scroll": null}
			_people[a.id] = rec
		var cr := ViewApi.crest_of(sim, a)
		if cr != rec.crest:
			rec.crest = cr
			n.material = CitArt.tunic_material(cr) if cr > 0 else null
		var kind := String(n.get_meta("kind", "colonist"))
		var want: bool = ViewApi.is_crew(a) and CitArt.SASH_KINDS.has(kind)
		if want and (rec.sash == null or rec.kind != kind):
			_drop_sash(rec)
			var s := AnimatedSprite2D.new()
			s.name = "CrewSash"
			s.sprite_frames = CitArt.sash_frames(cv.art, kind)
			s.centered = false
			n.add_child(s)
			rec.sash = s
			rec.kind = kind
			var cb := _step_sash.bind(n, s)
			n.frame_changed.connect(cb)
			n.animation_changed.connect(cb)
			rec["cb"] = cb
			_step_sash(n, s)
		elif not want and rec.sash != null:
			_drop_sash(rec)
		# the homeless family's petition rides on its first member (a home's scroll sits on the home instead)
		var hid := ViewApi.hid_of(a)
		var scroll := false
		if _pet_by_hid.has(hid) and ViewApi.home_of(sim, hid) == 0:
			var mem := ViewApi.members(sim, hid)
			scroll = mem.size() > 0 and mem[0] == int(a.id)
		_scroll_on(rec, n, scroll, Vector2(7, -46))
	for id in _people.keys():
		var r = _people[id]
		if not is_instance_valid(r.n) or c.agent(id) == null:
			_drop_person(r)
			_people.erase(id)

## Keep a sash child on its person's frame: same anim, frame, flip and foot offset.
func _step_sash(n: AnimatedSprite2D, s: AnimatedSprite2D) -> void:
	if not is_instance_valid(n) or not is_instance_valid(s):
		return
	var an := n.animation
	if not s.sprite_frames.has_animation(an):
		s.visible = false
		return
	s.visible = true
	if s.animation != an:
		s.animation = an
	s.frame = mini(n.frame, s.sprite_frames.get_frame_count(an) - 1)
	s.flip_h = n.flip_h
	s.offset = n.offset

func _drop_sash(rec: Dictionary) -> void:
	if rec.sash == null:
		return
	if is_instance_valid(rec.n) and rec.has("cb"):
		if rec.n.frame_changed.is_connected(rec.cb):
			rec.n.frame_changed.disconnect(rec.cb)
		if rec.n.animation_changed.is_connected(rec.cb):
			rec.n.animation_changed.disconnect(rec.cb)
	if is_instance_valid(rec.sash):
		rec.sash.queue_free()
	rec.sash = null
	rec.kind = ""

func _drop_person(rec: Dictionary) -> void:
	_drop_sash(rec)
	if is_instance_valid(rec.n):
		rec.n.material = null
	if rec.scroll != null and is_instance_valid(rec.scroll):
		rec.scroll.queue_free()
	rec.scroll = null

func _scroll_on(rec: Dictionary, parent: Node2D, want: bool, at: Vector2) -> void:
	if want and rec.scroll == null:
		var s := Sprite2D.new()
		s.name = "Petition"
		s.texture = CitArt.petition_icon()
		s.centered = false
		s.position = at
		parent.add_child(s)
		rec.scroll = s
	elif not want and rec.scroll != null:
		if is_instance_valid(rec.scroll):
			rec.scroll.queue_free()
		rec.scroll = null

# --- Plans, petitions --------------------------------------------------------------------------------------------

func _sync_plans(sim) -> void:
	var now: Array = ViewApi.plans(sim)
	var pets := {}
	for p in ViewApi.petitions(sim):
		pets[int(p.hid)] = String(p.text)
	_pet_by_hid = pets
	if now == plans:
		return
	plans = now
	_plan_by_site.clear()
	_tags.clear()
	for p in plans:
		_plan_by_site[int(p.site)] = p
		var why := CitWhy.plain_reason(String(p.why))
		if why.length() > TAG_WHY_MAX:
			why = why.substr(0, TAG_WHY_MAX - 3) + "..."
		var verb := "plans" if p.state == "supplying" else "builds"
		var l1 := "Family %d %s a %s" % [p.crest, verb, p.kind]
		var num := str(int(p.crest))
		_tags.append({"site": int(p.site), "crest": int(p.crest), "l1": l1, "l2": why, "num": num,
			"w1": PixelFont.text_width(l1), "w2": PixelFont.text_width(why), "wn": PixelFont.text_width(num)})
	_tag_sum = [INF]

# --- Buildings: banner, ghost, home scroll -------------------------------------------------------------------------

func _sync_buildings(sim) -> void:
	var cv = main.colony_view
	var bl: Dictionary = cv._bld
	var c = sim.colony
	var rents := ViewApi.stores_for_rent(sim)   # lane v022-storage: {} with jobs off (no sign ever made)
	for b in c.buildings:
		var own := int(b.get("own", 0))
		var rec = _builds.get(b.id)
		var e = bl.get(b.id)
		if e == null or e.s == null or (own == 0 and OwnershipView.NO_MARK.has(String(b.kind))):
			if rec != null:
				_drop_build(rec)
				_builds.erase(b.id)
			continue
		var cr := OwnershipView.code(sim, b)
		if rec == null or rec.s != e.s or rec.crest != cr:
			if rec != null:
				_drop_build(rec)
			rec = {"s": e.s, "crest": cr, "side": maxi(int(b.w), int(b.h)), "flag": null, "pin": null,
				"pole": null, "ghost": null, "scroll": null, "rsign": null}
			_builds[b.id] = rec
		var shown: bool = cv.owner_shown(int(b.id))   # v021-ownerflags: selected, or the Owners view on
		if not shown and rec.flag != null:
			_drop_flag(rec)
		elif shown and rec.flag == null:
			var f := Sprite2D.new()
			var pin := RemoteTransform2D.new()    # flies the mark from the top of the building's flag pole
			var spot: Array = cv.flag_spot(b)     # v0.2.1 pennant: same spot as colony_view (citizens off)
			if cr > 0:
				f.name = "CrestBanner"
				f.texture = OwnMarks.family_flag(cr)
				pin.name = "CrestPin"
			elif not OwnershipView.is_public(cr):   # its family is gone, or a company's: the plain stone flag, no number
				f.name = "VacantBanner"
				f.texture = OwnMarks.vacant_flag()
				pin.name = "VacantPin"
			else:
				f.name = "PublicStandard"
				f.texture = OwnMarks.standard()
				pin.name = "StandardPin"
			pin.position = OwnershipView.pin_standard(f, spot[0]) if OwnershipView.is_public(cr) else OwnershipView.pin_flag(f, spot[0])
			_mark_scale(f, rec.side)
			_banners.add_child(f)
			if int(spot[1]) > 0:
				rec.pole = OwnershipView.make_pole(spot[0], int(spot[1]))
				e.s.add_child(rec.pole)
			pin.update_rotation = false
			pin.update_scale = false
			e.s.add_child(pin)
			pin.remote_path = pin.get_path_to(f)
			rec.flag = f
			rec.pin = pin
		var plan = _plan_by_site.get(int(b.id))
		var want_ghost: bool = plan != null and not b.done
		if want_ghost and rec.ghost == null:
			var name_ := "building/" + String(b.kind)
			if Levels.has_levels(String(b.kind)) and cv.has_method("ghost_sprite"):   # v0.2.4 wire: a leveled site's own level
				name_ = cv.ghost_sprite(String(b.kind), int(b.get("lv", -1)))
			if cv.art.has(name_):
				var g: Sprite2D = cv.art.make_sprite(name_)
				g.name = "PlanGhost"
				var lt: Color = CitArt.light(cr)
				g.modulate = Color(lerpf(1.0, lt.r, 0.45), lerpf(1.0, lt.g, 0.45), lerpf(1.0, lt.b, 0.45), GHOST_ALPHA)
				e.s.add_child(g)
				e.s.move_child(g, 0)
				rec.ghost = g
		elif not want_ghost and rec.ghost != null:
			if is_instance_valid(rec.ghost):
				rec.ghost.queue_free()
			rec.ghost = null
		var home_scroll: bool = b.done and _pet_by_hid.has(own) and ViewApi.home_of(sim, own) == int(b.id)
		# top-right of the roof: the sprite's top relative to its foot is offset.y
		_scroll_on(rec, e.s, home_scroll, Vector2(int(b.w) * TPX * 0.5 - 14.0, e.s.offset.y + 2.0))
		_rent_sign_on(rec, e.s, b, rents)
	for id in _builds.keys():
		var r = _builds[id]
		if not is_instance_valid(r.s) or c.building(id) == null:
			_drop_build(r)
			_builds.erase(id)

## Zoomed out, a mark grows (OwnershipView.mark_k) so it still reads; crisp while it lands on whole screen pixels.
func _mark_scale(f: Sprite2D, side: int) -> void:
	var z: float = main.zoom
	var k := OwnershipView.mark_k(z, side)
	f.scale = Vector2(k, k)
	f.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if z * k >= 0.99 else CanvasItem.TEXTURE_FILTER_PARENT_NODE

## A zoom change only (not a frame): every mark's scale.
func _scale_marks() -> void:
	_mark_zoom = main.zoom
	mark_scales += 1
	for id in _builds:
		var r = _builds[id]
		if r.flag != null and is_instance_valid(r.flag):
			_mark_scale(r.flag, int(r.side))

## v021-ownerflags: take the owner mark down (deselected, the Owners view off); the ghost and scroll stay.
func _drop_flag(rec: Dictionary) -> void:
	for k in ["flag", "pin", "pole"]:
		var n = rec.get(k)
		if n != null and is_instance_valid(n):
			if n.get_parent() != null:
				n.get_parent().remove_child(n)   # out now: a mark raised again this frame keeps its own name
			n.queue_free()
		rec[k] = null

## Lane v022-storage (default 6): a store with room for rent gets HousingMarks' "For rent" sign out on the lawn past
## its front-right corner (as a house's): the owner's crest board with the family number, the town's slate and hall
## for a public store. Made / dropped on change only; one texture per crest.
func _rent_sign_on(rec: Dictionary, parent: Node2D, b, rents: Dictionary) -> void:
	var want: bool = b.done and rents.has(int(b.id))
	if want and rec.rsign == null:
		var n := int(rents[int(b.id)])
		if not _rent_tex.has(n):
			_rent_tex[n] = ImageTexture.create_from_image(HousingMarks.rent_sign(
				CitArt.ramp(n) if n > 0 else HousingMarks.PUBLIC_RAMP, n))
		var s := Sprite2D.new()
		s.name = "RentSign"
		s.texture = _rent_tex[n]
		s.centered = false
		s.position = Vector2(int(b.w) * TPX * 0.5 - 2.0, 3.0) - Vector2(HousingMarks.RENT_ORIGIN)
		parent.add_child(s)
		rec.rsign = s
	elif not want and rec.rsign != null:
		if is_instance_valid(rec.rsign):
			rec.rsign.queue_free()
		rec.rsign = null

func _drop_build(rec: Dictionary) -> void:
	for k in ["flag", "pin", "pole", "ghost", "scroll", "rsign"]:
		var n = rec.get(k)
		if n != null and is_instance_valid(n):
			n.queue_free()
		rec[k] = null

# --- Market day ----------------------------------------------------------------------------------------------------

func _sync_market(sim) -> void:
	var k := ViewApi.market_key(sim)
	if k == _mk_key:
		return
	_mk_key = k
	var m: Dictionary = ViewApi.market(sim)
	var day := int(m.day)
	if day <= 0 or day <= _mk_seen:
		return
	_mk_seen = day
	var c = sim.colony
	for sw in m.swaps:
		var aid := 0
		for id in ViewApi.members(sim, int(sw.hid)):
			var a = c.agent(id)
			if a != null and not a.inside:
				aid = id
				break
		if aid == 0:
			continue
		bubbles.append({"hid": int(sw.hid), "crest": int(sw.crest), "aid": aid,
			"gave": (sw.gave as Array).slice(0, 2), "got": (sw.got as Array).slice(0, 2), "t": 0.0})

# --- Drawing (tags + bubbles; world px, constant screen size) --------------------------------------------------

func _tag_t() -> float:
	return float(GameTheme.ui_scale) / maxf(main.zoom, 0.01)

## What the tags depend on: zoom + every ghost's site sprite position, and (laid out on screen) the camera, the
## window size and the HUD keep-outs (sampled at SYNC_HZ). Nothing changes = no redraw.
func _anchor_sum() -> Array:
	if _tags.is_empty():
		return [main.zoom]
	if _keep_sig == null:
		_keep_sig = _keep_now()
	var sx := 0.0
	var sy := 0.0
	var bl: Dictionary = main.colony_view._bld
	for tg in _tags:
		var e = bl.get(tg.site)
		if e != null and e.s != null:
			sx += e.s.position.x
			sy += e.s.position.y
	return [sx, sy, main.zoom, get_global_transform_with_canvas(), get_viewport_rect().size, _keep_sig]

## The keep-outs and the waypoint markers' boxes as they are now (a copy: the markers change theirs in place).
func _keep_now() -> Array:
	var wm = main.get("wp_markers")
	return [_tag_keep_outs(), wm.mark_rects().duplicate() if wm != null else []]

## Screen rects tags stay off: the colony HUD (resource bar, bottom cluster, menu bar, building panel, minimap,
## Speed/Zoom badge), the clock card and STORAGE FULL banner, and the COMMAND card while it shows.
func _tag_keep_outs() -> Array:
	var out: Array = []
	var hc = main.get("hud_colony")
	if hc != null and hc.has_method("side_rects"):
		out.append(hc.top_rect())
		out.append(hc.bottom_rect())
		out.append(hc.menu_bar_rect())
		out.append_array(hc.badge_rects())
		out.append_array(hc.side_rects())
	var hs = main.get("hud_survival")
	if hs != null:
		for n in ["_card", "banner"]:
			var c = hs.get(n)
			if c is Control and c.is_visible_in_tree():
				out.append(c.get_global_rect())
	var cm = main.get("command")
	if cm != null:
		var ui = cm.get("ui")
		var card = cm.get("card")
		if ui is CanvasLayer and ui.visible and card is Control and card.visible:
			out.append(card.get_global_rect())
	var sl = main.get("sleep")                    # lane first-hour: a site's words lay over the Sleep card
	if sl != null:
		for n in ["_offer", "_asleep_card"]:
			var c = sl.get(n)
			if c is Control and c.is_visible_in_tree():
				out.append(c.get_global_rect())
	return out.filter(func(r: Rect2) -> bool: return r.size.x > 0.0 and r.size.y > 0.0)

func _draw() -> void:
	draws += 1
	_chip_spots.clear()
	if not _on:
		return
	var cv = main.colony_view
	var t := _tag_t()
	if not _tags.is_empty():
		_draw_tags(cv._bld)
	if bubbles.is_empty():
		return
	var ags: Dictionary = cv._ags
	for b in bubbles:
		var e = ags.get(b.aid)
		if e == null or not e.n.visible:
			continue
		var life: float = b.t / BUBBLE_S
		var a := clampf(minf(b.t / 0.25, (BUBBLE_S - b.t) / 1.0), 0.0, 1.0)
		var at: Vector2 = e.n.position + Vector2(0, -52.0 - BUBBLE_RISE * life)
		_draw_bubble(at, b, t, a)

## Lay the tags out on screen (see TAG_WORDS_MAX) and draw them there (the canvas transform undone).
func _draw_tags(bl: Dictionary) -> void:
	var xf := get_global_transform_with_canvas()
	var view := get_viewport_rect().size
	var k := float(GameTheme.ui_scale)
	var edge := TAG_EDGE * k
	var keep := _tag_keep_outs()
	var two: bool = main.zoom >= 1.0              # zoomed out (command mode 0.5x): line 1 only, the reason on hover
	var mid := view * 0.5
	var order: Array = []                         # [distance to the centre squared, tag index, screen anchor]
	for i in _tags.size():
		var e = bl.get(_tags[i].site)
		if e == null or e.s == null:
			continue
		var sp: Sprite2D = e.s
		var r := sp.get_rect()
		var a: Vector2 = xf * (sp.position + Vector2(r.position.x + r.size.x * 0.5, r.position.y) * sp.scale)
		if a.x < 0.0 or a.y < 0.0 or a.x > view.x or a.y > view.y or _hit(a, keep):
			continue                              # off screen or under the HUD
		order.append([a.distance_squared_to(mid), i, a])
	if order.is_empty():
		return
	order.sort_custom(func(p: Array, q: Array) -> bool: return p[0] < q[0] or (p[0] == q[0] and p[1] < q[1]))
	if order.size() > TAG_SHOWN_MAX:
		order.resize(TAG_SHOWN_MAX)
	draw_set_transform_matrix(xf.affine_inverse())   # draw in screen px from here
	var wpb := _tag_wp_boxes(view)
	var spot_keep: Array = keep if wpb.is_empty() else keep + wpb   # waypoint names: never cover, never cull
	var placed: Array = []
	var shown: Array = []                         # [spot, anchor, tag, level], drawn after placement
	var words := 0
	for o in order:
		var tg: Dictionary = _tags[o[1]]
		var a: Vector2 = o[2]
		var spot := Rect2()
		var lv := 0 if words < TAG_WORDS_MAX else 2
		while lv <= 2:
			if lv == 1 and not two:
				lv = 2                            # zoomed out, level 0 is already one line
				continue
			spot = _tag_spot(a, _tag_size(tg, lv, two, k), view, edge, k, spot_keep, placed)
			if spot.size.x > 0.0:
				break
			lv += 1
		if lv > 2:
			continue
		placed.append(spot)
		if lv < 2:
			words += 1
		shown.append([spot, a, tg, lv])
	for d in shown:                               # leaders first, so no leader runs across another tag's words
		_draw_tag_leader(d[0], d[1], k)
	for d in shown:
		_draw_tag_box(d[0], d[2], d[3], two, k)
		_chip_spots.append([d[0], int(d[2].site)])
	draw_set_transform(Vector2.ZERO)

## Screen boxes (pin, name above, distance below) of the waypoint markers on screen, so a tag never sits on one.
## Mirrors game/waypoint_markers.gd: the hero at the view centre, unpinned markers only (pinned ones hug the edge).
func _tag_wp_boxes(view: Vector2) -> Array:
	var out: Array = []
	var wm = main.get("wp_markers")
	if wm == null or main.sim == null or main.sim.get("explore") == null:
		return out
	var cv = wm.get("canvas")
	if not (cv is CanvasItem and cv.visible):
		return out
	var ex = wm._ex(main.sim)
	if ex == null or ex.waypoints.is_empty():
		return out
	var sc := float(GameTheme.ui_scale)
	var fs := PixelFont.size_for(GameTheme.ui_scale, 1)
	var font := PixelFont.get_font_outlined()
	var ps := WaypointMarkers.pin_scale()
	var ht: Vector2 = WaypointMarkers.view_px(main) / float(Defs.TILE_PX)   # lane fs-int (e): the camera, as the markers
	var ppt := float(Defs.TILE_PX) * float(main.zoom)
	var mid := view * 0.5
	for wp in ex.waypoints:
		if wp.hidden:
			continue
		var p: Vector2 = mid + Explore.wp_offset(ht.x, ht.y, wp) * ppt
		if p.x < 0.0 or p.y < 0.0 or p.x > view.x or p.y > view.y:
			continue
		var w := maxf(float(wm._name_width(int(wp.id), String(wp.name), font, fs)), WaypointMarkers.PIN_W * ps)
		var top := p.y - WaypointMarkers.PIN_H * ps - 3.0 * sc - fs
		out.append(Rect2(p.x - w * 0.5 - sc, top, w + 2.0 * sc, p.y + fs + 2.0 * sc - top))
	# Lane first-hour: a pinned marker (Home) stands where the markers drew it, not at its true place: a site's words
	# went under it. Their own drawn boxes, pin and name.
	out.append_array(wm.mark_rects())
	return out

static func _hit(p: Vector2, rects: Array) -> bool:
	for r: Rect2 in rects:
		if r.has_point(p):
			return true
	return false

## Outer size (ink border included) in screen px: 0 = both lines (one zoomed out), 1 = line 1, 2 = crest chip.
static func _tag_size(tg: Dictionary, lv: int, two: bool, k: float) -> Vector2:
	if lv == 2:
		return Vector2((15 + int(tg.wn)) * k + 2.0 * k, (PixelFont.SIZE + 3) * k + 2.0 * k)
	var lines := 2 if two and lv == 0 else 1
	var w := maxi(int(tg.w1) + 9, int(tg.w2) if lines == 2 else 0)
	return Vector2((w + 6) * k + 2.0 * k, (PixelFont.SIZE * lines + 3) * k + 2.0 * k)

## First free spot: centred over the anchor, then nudged left / right, then the same one and two rows up.
static func _tag_spot(a: Vector2, sz: Vector2, view: Vector2, edge: float, k: float, keep: Array, placed: Array) -> Rect2:
	var gap := 2.0 * k
	for row in 3:
		var y := a.y - 2.0 * k - sz.y - row * (sz.y + gap)
		if y < edge:
			break
		for dx in [0.0, -0.6, 0.6]:
			var x := clampf(a.x - sz.x * 0.5 + dx * sz.x, edge, maxf(edge, view.x - edge - sz.x))
			var r := Rect2(roundf(x), roundf(y), sz.x, sz.y)   # whole screen px: crisp pixel font
			var free := true
			for q: Rect2 in keep:
				if q.intersects(r):
					free = false
					break
			if free:
				var g := r.grow(gap)
				for q: Rect2 in placed:
					if q.intersects(g):
						free = false
						break
			if free:
				return r
	return Rect2()

## Moved off its site (stacked or nudged): a thin ink leader from the box at screen rect `r` down to the site `a`.
func _draw_tag_leader(r: Rect2, a: Vector2, k: float) -> void:
	var foot := Vector2(clampf(a.x, r.position.x + 2.0 * k, r.end.x - 2.0 * k), r.end.y)
	if foot.distance_squared_to(a) > 16.0 * k * k:
		draw_line(foot, a, Color(P.INK, 0.75), k)

## One tag at screen rect `r` (outer, ink border included): parchment, crest swatch, words or the family number.
func _draw_tag_box(r: Rect2, tg: Dictionary, lv: int, two: bool, k: float) -> void:
	var box := r.grow(-k)
	draw_rect(r, P.INK)
	draw_rect(box, P.PARCHMENT[3])
	var sw := Rect2(box.position + Vector2(3.0 * k, 2.0 * k), Vector2(6.0 * k, 6.0 * k))
	draw_rect(sw.grow(k), P.INK)
	draw_rect(sw, CitArt.color(tg.crest))
	var font := PixelFont.get_font()
	var fs := int(PixelFont.SIZE * k)
	draw_string(font, box.position + Vector2(12.0 * k, 8.0 * k), tg.num if lv == 2 else tg.l1, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, P.UI_TEXT)
	if lv == 0 and two:
		draw_string(font, box.position + Vector2(3.0 * k, 17.0 * k), tg.l2, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, P.INK_SOFT)

## A speech bubble: [crest] gave icons > got icons.
func _draw_bubble(at: Vector2, b: Dictionary, t: float, alpha: float) -> void:
	var s := GameTheme.ui_scale
	var inv := t / float(s)
	var art = main.colony_view.art
	var n_gave: int = b.gave.size()
	var n_got: int = b.got.size()
	var arrow: bool = n_gave > 0 and n_got > 0
	var w := 6 + (n_gave + n_got) * 11 + (9 if arrow else 0) + 2
	var box := Rect2(Vector2(-w * 0.5 * s, -14.0 * s), Vector2(w * s, 12.0 * s))
	var fade := Color(1, 1, 1, alpha)
	draw_set_transform(at, 0.0, Vector2(inv, inv))
	draw_rect(box.grow(s), P.INK * fade)
	draw_rect(box, P.PARCHMENT[3] * fade)
	var tail := PackedVector2Array([Vector2(-2 * s, -2 * s), Vector2(2 * s, -2 * s), Vector2(0, 1 * s)])
	draw_colored_polygon(tail, P.PARCHMENT[3] * fade)
	var x := box.position.x + 2.0 * s
	var y := box.position.y + 1.0 * s
	draw_rect(Rect2(x, y + 2.0 * s, 4.0 * s, 6.0 * s), CitArt.color(b.crest) * fade)
	x += 6.0 * s
	for g in b.gave:
		_icon(art, int(g[0]), Vector2(x, y), s, fade)
		x += 11.0 * s
	if arrow:                             # gave -> got (a one-sided swap shows its goods only)
		draw_rect(Rect2(x, y + 4.0 * s, 5.0 * s, 2.0 * s), P.INK_SOFT * fade)
		draw_colored_polygon(PackedVector2Array([Vector2(x + 5 * s, y + 2 * s), Vector2(x + 8 * s, y + 5 * s),
			Vector2(x + 5 * s, y + 8 * s)]), P.INK_SOFT * fade)
		x += 9.0 * s
	for g in b.got:
		_icon(art, int(g[0]), Vector2(x, y), s, fade)
		x += 11.0 * s
	draw_set_transform(Vector2.ZERO)

func _icon(art, r: int, at: Vector2, s: int, fade: Color) -> void:
	var nm: String = "icon/" + Defs.RES_NAMES[r]
	if art != null and art.has(nm):
		draw_texture_rect(art.tex(nm), Rect2(at, Vector2(10 * s, 10 * s)), false, fade)
	else:
		draw_rect(Rect2(at, Vector2(10 * s, 10 * s)), P.BRASS[2] * fade)

# --- Tooltip --------------------------------------------------------------------------------------------------------

## Pin the tooltip on a person (a click on a private citizen: selection_layer). True when shown.
func pin_citizen(aid: int, sp: Vector2) -> bool:
	var c = _cit_sim(main.sim).colony if main.sim != null else null
	var a = c.agent(aid) if c != null else null
	if a == null or not _on:
		return false
	_show_tip(citizen_text(a), sp, "agent:%d" % aid)
	_pin_t = PIN_S
	return true

func _hover(delta: float) -> void:
	if tip_layer.visible and _covered():   # QA 12-10: the card stayed over the waypoint dialog (checked only while up)
		_pin_t = 0.0
		_hide_tip()
		return
	if tip_layer.visible and _in_the_way():
		_pin_t = 0.0
		_hover_t = 0.0                 # a pointer still over the world gets it again, beside the dock
		_hide_tip()
		return
	var sp: Vector2 = main._mouse_pos()
	if _pin_t > 0.0:
		_pin_t -= delta
		if _pin_t <= 0.0 or sp.distance_to(_tip_sp) > MOVE_PX * 6.0:
			_pin_t = 0.0
			_hide_tip()
		return
	if sp.distance_to(_hover_sp) > 1.0:
		_hover_sp = sp
		_hover_t = 0.0
		if tip_layer.visible and sp.distance_to(_tip_sp) > MOVE_PX:
			_hide_tip()
		return
	if tip_layer.visible:
		return
	_hover_t += delta
	if _hover_t < HOVER_S or _hover_t - delta >= HOVER_S:
		return
	if _covered() or _on_panel():
		return
	var hit := hover_at(sp)
	if not hit.is_empty():
		_show_tip(hit.text, sp, hit.what, int(hit.get("own", -2)))

## The pointer is on a panel or a button. The Build dock is asked by its place too: it can come up (key 1) under a still
## mouse, and the viewport names no control under the pointer until the mouse moves.
func _on_panel() -> bool:
	return main.get_viewport().gui_get_hovered_control() != null or _dock_rect().has_point(main._mouse_pos())

## The pointer is on a panel or a button now, or the Build dock came up (key 1) or grew under the tooltip.
func _in_the_way() -> bool:
	if _on_panel():
		return true
	var d := _dock_rect()
	return d != _tip_dock and d.intersects(Rect2(tip.position, tip.get_combined_minimum_size()))

## The Build dock's place on the screen, no area while it is not showing.
func _dock_rect() -> Rect2:
	var bm = main.get("build_mode")
	if bm == null or not bm.active or not bm.ui.visible or bm.dock == null or not bm.dock.visible:
		return Rect2()
	return bm.dock.get_global_rect()

## A dialog, the map or a full screen is up: no world tooltip (one already showing goes). Build and Command mode
## are world modes and keep their tooltips; so does the More popup.
const COVER_SLOTS := ["map", "people", "tech", "economy", "trade", "army"]
func _covered() -> bool:
	if main._modal() or main.map_view.visible:
		return true
	var reg = main.get("menus")
	if reg != null:
		for id: String in COVER_SLOTS:
			var i: int = reg.slot_of(id)
			if i >= 0 and reg.is_open(i):
				return true
	return false

## What a tooltip at screen point sp would show: {"what", "text"} or {} (tests call it directly). A building or
## site (public too, lane pub-priv) adds "own" (OwnershipView.code) and
## its text leads with the ownership line (the tooltip's chip row).
func hover_at(sp: Vector2) -> Dictionary:
	if not _on or main.sim == null:
		return {}
	if main.has_method(&"fog_hides_at") and main.fog_hides_at(sp):   # lane world-fog: nothing to read under the fog
		return {}
	var sim = main.sim
	var cs = _cit_sim(sim)
	var chip := 0                                     # the chip floats above its site: it answers for the site
	for c in _chip_spots:
		if (c[0] as Rect2).has_point(sp) and _plan_by_site.has(c[1]):
			chip = c[1]
	var id: int = main.selection.colonist_at(sp) if chip == 0 else 0
	if id != 0:
		var a = cs.colony.agent(id)
		if a != null and ViewApi.hid_of(a) != 0:
			return {"what": "agent:%d" % id, "text": citizen_text(a)}
	var bid: int = chip if chip != 0 else main.building_at(main.screen_to_tile(sp))
	var b = cs.colony.building(bid) if bid != 0 else null
	if b == null:
		return {}
	var own := int(b.get("own", 0))
	var k := OwnershipView.code(sim, b)
	var lines: Array = [OwnershipView.own_line(sim, b)]
	if k != OwnershipView.PUBLIC and main.selection != null and main.selection.has_selection():
		lines.append(OwnershipView.crew_line(sim, b))      # works crew selected: why they can't go there
	if own != 0 and _plan_by_site.has(bid):
		lines.append(plan_text(_plan_by_site[bid]))
		return {"what": "site:%d" % bid, "own": k, "text": "\n".join(lines)}
	lines.append(building_text(b, own))
	return {"what": "bld:%d" % bid, "own": k, "text": "\n".join(lines)}

func citizen_text(a: Dictionary) -> String:
	var sim = main.sim
	var cs = _cit_sim(sim)
	var hid := ViewApi.hid_of(a)
	var cr := ViewApi.crest(cs, hid)
	var crew := ViewApi.is_crew(a)
	var age: String = ["Adult", "Child", "Elder"][clampi(int(a.get("ls", 0)), 0, 2)]
	var lines: Array = []
	var known := Notables.tag(sim, int(a.id))         # lane notable: a known person's name and what they are known for
	if known != "":
		lines.append(known)
	lines.append("%s of Family %d%s" % [age, cr, ", works crew" if crew else ", private citizen"])
	lines.append("Job: " + _job_line(cs, a))
	lines.append("Doing: " + SelectionPanel.activity(sim, a))
	var p := ViewApi.plan_of(cs, hid)
	if not p.is_empty():
		lines.append("Family plan: %s (%s): %s" % [p.kind, p.state, CitWhy.plain_reason(String(p.why))])
	var why := ""
	if ViewApi.last_reason(cs, hid) != "":    # lane cit-view2: in words (ui/cit_why.gd, as the People screen), never raw scores
		var card: Dictionary = ViewApi.cit(cs).card(hid)
		why = CitWhy.latest(card.get("reasons", []), card)
	if why != "":
		lines.append("Why: " + why)
	var pet := ViewApi.petition_of(cs, hid)
	if pet != "":
		lines.append("Asks the government for " + pet)
	if not crew:
		lines.append(PRIVATE_HINT)
	else:
		lines.append(CREW_HINT)
	return "\n".join(lines)

func _job_line(sim, a: Dictionary) -> String:
	var job := ViewApi.job_name(a)
	var b = sim.colony.building(int(a.b)) if int(a.b) != 0 else null
	match job:
		"work":
			return "works at %s %s" % ["the family's" if b != null and int(b.get("own", 0)) == ViewApi.hid_of(a) else "the", b.kind if b != null else "workshop"]
		"gather":
			return "gathers for the family"
		"build":
			return "builds for the family"
		"crew":   # lane crew-work: where they work, in words (as the Government roster)
			var w := ViewApi.crew_where(sim, a)
			return "works crew: " + w if w != "" else "works crew (public jobs, takes your orders)"
	return "no work right now"

func plan_text(p: Dictionary) -> String:
	var lines: Array = ["Family %d %s a %s" % [p.crest, "plans" if p.state == "supplying" else "is building", p.kind]]
	lines.append("Why: " + CitWhy.plain_reason(String(p.why)))
	if String(p.where) != "":
		lines.append("Where: " + String(p.where))
	lines.append(ViewApi.site_wait(_cit_sim(main.sim), int(p.site)))
	return "\n".join(lines)

func building_text(b: Dictionary, own: int) -> String:
	var sim = _cit_sim(main.sim)   # friends' games: my colony's families, not the host's
	var rl := ViewApi.store_rent_line(sim, int(b.id)) if b.done else ""   # lane v022-storage
	if own == 0:   # lane pub-priv: public things too (their name, as the colony HUD)
		var nm := Levels.level_name(String(b.kind), Levels.lv(b)) if b.done and b.has("lv") else ""   # panel-1222: "Brick townhouse"
		return (nm if nm != "" else String(Defs.bdef(b.kind).name)) + ("" if b.done else " (construction site)") + ("\n" + rl if rl != "" else "")
	var cr := ViewApi.crest(sim, own)
	var who := "Family %d's" % cr if cr > 0 else "A gone family's"
	var lines: Array = ["%s %s%s" % [who, b.kind, "" if b.done else " (site)"]]
	if cr > 0 and ViewApi.home_of(sim, own) == int(b.id):
		lines[0] += ", their home"
	if not b.done:
		lines.append(ViewApi.site_wait(sim, int(b.id)))
	var pet := ViewApi.petition_of(sim, own)
	if pet != "":
		lines.append("Asks the government for " + pet)
	if rl != "":
		lines.append(rl)
	return "\n".join(lines)

## head (lane pub-priv): -2 = plain; else OwnershipView.code of a building: its first line goes on a head row with
## the public / family chip, in brass or the family's colour.
func _show_tip(text: String, sp: Vector2, what: String, head := -2) -> void:
	var vp: Vector2 = main.get_viewport().get_visible_rect().size
	var max_px := maxi(160, int(vp.x * TIP_MAX_W / float(maxi(1, GameTheme.ui_scale))))
	if head != -2:
		var cut := text.find("\n")
		var head_px := maxi(max_px, int(vp.x * TIP_HEAD_MAX_W / float(maxi(1, GameTheme.ui_scale))))
		_tip_head(head, wrap_text(text if cut < 0 else text.substr(0, cut), head_px - OwnMarks.CHIP_SIZE.x - 4))
		text = "" if cut < 0 else text.substr(cut + 1)
	elif tip_head != null:
		tip_head.visible = false
	tip_label.visible = text != ""
	tip_label.text = wrap_text(text, max_px)
	tip_what = what
	_tip_sp = sp
	tip_layer.visible = true
	tip.reset_size()
	var sz := tip.get_combined_minimum_size()
	var p := sp + Vector2(14, 14)
	if p.x + sz.x > vp.x:
		p.x = sp.x - sz.x - 8
	if p.y + sz.y > vp.y:
		p.y = sp.y - sz.y - 8
	p = Vector2(maxf(0.0, p.x), maxf(0.0, p.y))
	# QA 12-10: the Speed/Zoom badge (hud layer 10) printed over a tooltip (layer 7) shown near the minimap.
	# Placed once per show, so it costs nothing per frame: drop below the badge, else sit left of it.
	var hc = main.get("hud_colony")
	if hc != null and hc.has_method("badge_rects"):
		for b: Rect2 in hc.badge_rects():
			if b.size.x > 0.0 and Rect2(p, sz).intersects(b):
				if b.end.y + 4.0 + sz.y <= vp.y:
					p.y = b.end.y + 4.0
				else:
					p.x = maxf(0.0, b.position.x - sz.x - 4.0)
	# look-lk5b #3 (QA 12-10: a family-plan thought card over the Woodcutter panel title): the card (layer 7) never
	# sits on an open HUD panel (building panel, minimap, resource bar, bottom cluster, menu bar, badge, clock card,
	# COMMAND card). Once per show: no per-frame cost. The market bubbles draw on CitizenLabels (layer 2), under them.
	var keep := _tag_keep_outs()
	_tip_dock = _dock_rect()
	if _tip_dock.has_area():
		keep.append(_tip_dock)
	tip.position = tip_spot(p, sp, sz, vp, keep)

## Where a tooltip of size sz goes for cursor sp (look-lk5b #3): p (the usual spot) when it covers none of the keep-out
## rects, else the first free corner around the cursor, else the least covered spot. Always on screen.
static func tip_spot(p: Vector2, sp: Vector2, sz: Vector2, vp: Vector2, keep: Array) -> Vector2:
	var hi := Vector2(maxf(0.0, vp.x - sz.x), maxf(0.0, vp.y - sz.y))
	var spots := [p, sp + Vector2(14, 14), Vector2(sp.x - sz.x - 8.0, sp.y + 14.0),
		Vector2(sp.x + 14.0, sp.y - sz.y - 8.0), sp - sz - Vector2(8, 8)]
	# Then each of those pushed just below / left of every HUD rect it touches (the top bar over a panel's title
	# leaves no free spot among the five near the panel's top-left corner).
	for i in 5:
		var q0: Vector2 = (spots[i] as Vector2).clamp(Vector2.ZERO, hi)
		for k: Rect2 in keep:
			if Rect2(q0, sz).intersects(k):
				spots.append(Vector2(q0.x, k.end.y + 4.0))
				spots.append(Vector2(k.position.x - sz.x - 4.0, q0.y))
	var best := p.clamp(Vector2.ZERO, hi)
	var best_a := INF
	for q: Vector2 in spots:
		q = q.clamp(Vector2.ZERO, hi)
		var r := Rect2(q, sz)
		var a := 0.0
		for k: Rect2 in keep:
			a += r.intersection(k).get_area()
		if a <= 0.0:
			return q
		if a < best_a:
			best_a = a
			best = q
	return best

func _tip_head(code: int, line: String) -> void:
	if tip_head == null:
		tip_head = HBoxContainer.new()
		tip_head.name = "OwnHead"
		tip_head.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tip_chip = TextureRect.new()
		tip_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tip_chip.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tip_chip.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tip_chip.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		tip_chip.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		tip_head.add_child(tip_chip)
		tip_head_label = Label.new()
		tip_head_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		GameTheme.set_font(tip_head_label, 1)
		tip_head.add_child(tip_head_label)
		_tip_box.add_child(tip_head)
		_tip_box.move_child(tip_head, 0)
	tip_head.visible = true
	GameTheme.set_min(tip_chip, Vector2(OwnMarks.CHIP_SIZE))
	var pub := OwnershipView.is_public(code)
	tip_chip.visible = pub or code >= 0   # a company has neither chip
	tip_chip.texture = OwnMarks.public_chip() if pub else OwnMarks.family_chip(maxi(code, 0))
	# on the tooltip's parchment: dark brass / the crest darkened (shots 12-09: the light tones washed out)
	var col: Color = OwnMarks.PUBLIC_TEXT if pub else (CitArt.color(code).darkened(0.55) if code > 0 else OwnMarks.COMPANY_TEXT)
	tip_head_label.add_theme_color_override("font_color", col)
	tip_head_label.text = line

## Break each line at spaces so no line is wider than max_px art px (pixel font widths; no Label autowrap, whose
## first layout pass sized the panel from a zero width).
static func wrap_text(text: String, max_px: int) -> String:
	var out: PackedStringArray = []
	for line in text.split("\n"):
		var cur := ""
		for word in line.split(" "):
			var next := word if cur == "" else cur + " " + word
			if cur != "" and PixelFont.text_width(next) > max_px:
				out.append(cur)
				cur = "  " + word
			else:
				cur = next
		out.append(cur)
	return "\n".join(out)

func _hide_tip() -> void:
	if tip_layer != null:
		tip_layer.visible = false
	tip_what = ""
	_tip_sp = Vector2.INF
