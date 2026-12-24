extends VBoxContainer
## Lane bldg-crew (Owen 12-09 "ok good yes and yes"): the building panel's crew section in a citizens world, in place of
## the old " - " / " + " row (that row stays exactly as it was with citizens off: ui/colony_hud.gd).
##   Public building (own 0): "Who works here", one row per person working there (crest, family, ", kept here" when
##     Owen put them there) with Move (the Government roster's own picker: ui/gov_screen.gd open_picker, through
##     cit_ui), and "Add crew": the nearest works crew member Owen has not put anywhere (no cit_post pin, no order of
##     his) goes there by cit_post. Nobody free or no room: a toast says why.
##   Private building (own != 0): who works there (the family's own people), no Add or Move, and a short caption
##     naming the family (polish-1210: the panel's ownership line above already says the government can't set its
##     work, so the caption no longer repeats it; a gone family's building shows no caption).
##   Lane v021-J4 (wage jobs on, cit.jobs_on): one row per person in both kinds of building, each with a dim line of
##     their skill for this work and, for a hire, the wage ("Crafting 41 Trained", then "6 meals/day, on notice"); hires who
##     are away right now show too ("off shift"); and the building's open job, if any ("1 opening: 6 meals/day" / "Needs
##     School"). Jobs off: exactly the rows above.
## UI only: it reads the sim and sends command dicts (`command`, with the tick); the sim (cit_post) decides.
## Cost: colony_hud refreshes the open panel 4x a second; this walks the agents once then and rebuilds its rows only
## when the people at the building (or their pins) changed. Never built in a world with citizens off.

signal command(cmd: Dictionary)
signal move(aid: int)
signal toast(text: String)

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")   # lane panel-1222: crew_max, a building's places at its level
const UiApi = preload("res://sim/citizens/ui_api.gd")
const Automation = preload("res://sim/automation.gd")   # fs-int (d): read-only (target_reached)
const Contract = preload("res://ui/contract.gd")   # lane mp-ui-s1b: MY colony / trade / hero (player 0 in single player)
const Families = preload("res://sim/families.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")
const OwnershipView = preload("res://game/ownership_view.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const CitUi = preload("res://ui/cit_ui.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const FireConfirm = preload("res://ui/fire_confirm.gd")   # simp-b item 8: Fire staff asks once, fires on the 2nd press

const HEAD := "Who works here"
const NOBODY := "Nobody works here yet"
## Lane fs-int (d): at its Stop at target the crew leave on purpose; the head and Add crew say so.
const NOBODY_TARGET := "Nobody works here now"
const AT_TARGET := "At its target, so crew stay away. They come back by themselves when the stock drops below it."
const AT_SAVED := "The town keeps its last %s for building, so crew stay away. They come back when there is more."
const ADD := "Add crew"
const ADD_TIP := "Send the nearest free works crew member; with none free, an idle grown-up joins the crew and goes"
const MOVE_TIP := "Send them to another public job, a site or a work area"
const PRIVATE_NOTE := "Family %d's own people."
const NO_CREW := "No works crew yet. Hire them in Government (G)."
const NONE_FREE := "No free crew: each one is kept at a job or on an order you gave. Move one, or hire more in Government (G)."
const FULL := "%s is full (%d of %d)."
const UNFIT := "%d free crew member%s, but none qualifies: %s"   # fs-sim; unused since owen-recs (any free hand goes)
## Lane owen-recs (Owen 12-16: "Add crew always takes any idle adult"): the one refusal left before the charter
## (besides a full building), and the toast when an idle grown-up joins the crew to go there.
const NOBODY_IDLE := "Nobody is idle: every grown-up works, is on an order you gave, or can't work (children and the hurt)."
const JOINS := "No free crew, so an idle grown-up joins the works crew and goes here."
const JOINS_NO_PAY := " They get no pay, so they may leave again. Raise the Pay in Government (G)."
## Lane v021-crewwage (Owen 12-11: "an easy way to fire the people that manage buildings"): the panel's Fire staff
## sets the building's staff count to 0 (cit_staff, the Works crew tab's own command): the building stops and its
## crew go back to the works crew (and, after the charter, the places and public jobs follow at sunrise). Stopped,
## the button says Restart and sets the count back to the building's cap.
const FIRE := "Fire staff"
const RESTART := "Restart"
const FIRE_TIP := "Stop this building: its staff go back to the works crew (Government, Works crew lists every public building)"
const RESTART_TIP := "Stopped: no staff. Staff it again from the works crew"

var building_id := 0
var rows := {}                 # aid -> the row's HBox (tests read it)
var add_button: Button
var add_why: Label             # lane simp-b (review item 3): why Add crew is greyed, the toast a press would give
var fire_button: Button        # lane v021-crewwage: Fire staff / Restart (cit_staff 0 / cap), public buildings only
var _btns: HBoxContainer
var _head: Label
var _note: Label
var _box: VBoxContainer
var _sig := ""
var _pub := true
var _staff_n := 0                # simp-b item 8: the people at this building at the last refresh (the Fire ask count)
var _sim = null
var _jobs := false
var _tails := {}               # aid -> the dim skill / wage Label under the row (jobs on only)
var _saved := ""                 # v0.3.1: the input the town keeps from it (Contract.saved_input)
var _left := ""                  # lane brick-first: whom it leaves that input for, a whole sentence (Contract.left_for)
var _at_target := false         # fs-int (d): the building sits at its Stop at target (show_building)
var _opening: Label            # the open job line (jobs on only; made on first use)

func _init() -> void:
	name = "BldgCrew"
	GameTheme.set_sep(self, 1)
	_head = _label(self, 15)
	_head.name = "CrewHead"
	_box = VBoxContainer.new()
	_box.name = "CrewRows"
	GameTheme.set_sep(_box, 1)
	add_child(_box)
	_note = _label(self, 12)
	_note.name = "CrewNote"
	_note.add_theme_color_override("font_color", OwnMarks.FAMILY_TEXT)
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(_note, Vector2(150, 0))
	_note.visible = false
	_btns = HBoxContainer.new()
	_btns.name = "CrewButtons"
	GameTheme.set_sep(_btns, 4)
	add_child(_btns)
	add_button = _button(_btns, ADD)
	add_button.name = "CrewAdd"
	add_button.tooltip_text = ADD_TIP
	add_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_button.pressed.connect(add_crew)
	add_why = _label(self, 12)
	add_why.name = "CrewAddWhy"
	add_why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(add_why, Vector2(150, 0))
	add_why.visible = false
	fire_button = _button(_btns, FIRE)
	fire_button.name = "CrewFireStaff"
	fire_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	fire_button.pressed.connect(fire_staff)

static func _label(parent: Node, size: int) -> Label:
	var l := Label.new()
	GameTheme.set_font(l, 1 if size < 22 else 2)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

static func _button(parent: Node, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GameTheme.set_font(b, 1)
	parent.add_child(b)
	return b

## The panel shows building b (ui/colony_hud.gd show_building, 4x a second while open). Labels change only on a new
## value; the rows only on a new signature.
func show_building(sim, b: Dictionary) -> void:
	_sim = sim
	if building_id != int(b.id):
		FireConfirm.disarm(fire_button)   # another building: its Fire never inherits an ask
	building_id = int(b.id)
	var cap := Levels.crew_max(b)
	var k := OwnershipView.code(sim, b)
	_pub = k == OwnershipView.PUBLIC   # a company's or a state public work: colony_hud hides this section
	_jobs = UiApi.jobs_on(sim)
	var people := staff_rows(sim, building_id) if _jobs else rows_at(sim, building_id)
	# QA 1210: empty = one line with the count (was the head plus a "Nobody works here yet" row)
	_at_target = bool(b.get("done", false)) and Automation.target_reached(Contract.colony(sim), b)
	_saved = Contract.saved_input(Contract.colony(sim), b) if _at_target else ""
	_left = Contract.left_for(Contract.colony(sim), b) if _saved != "" else ""
	var h := "%s  %d/%d" % [(NOBODY_TARGET if _at_target else NOBODY) if people.is_empty() else HEAD, people.size(), cap]
	if _head.text != h:
		_head.text = h
	var nt := "" if k <= 0 or _jobs else PRIVATE_NOTE % k   # jobs on: the badge names the owner; staff are hires
	if _note.text != nt:
		_note.text = nt
		_note.visible = nt != ""
	if add_button.visible != _pub:
		add_button.visible = _pub
	_show_refusal(sim)
	var stopped := _pub and staff_want(sim, building_id, cap) == 0
	var ft := RESTART if stopped else FIRE
	_staff_n = people.size()
	if fire_button.text != ft and not FireConfirm.armed(fire_button):   # an armed button keeps its ask
		fire_button.text = ft
		fire_button.tooltip_text = RESTART_TIP if stopped else FIRE_TIP
	if fire_button.visible != _pub:
		fire_button.visible = _pub
	_show_opening(sim, String(b.kind))
	var sig := "%d|%s|%s|" % [building_id, _pub, _jobs]
	for r in people:
		sig += "%d:%d:%d:%d:%d," % [int(r.aid), int(r.crest), int(r.pinned), int(r.crew), int(r.get("off", false))]
	if sig == _sig or (_sig.begins_with("%d|" % building_id) and EUI.held(_box)):   # (another building never waits)
		_show_tails(sim, String(b.kind))
		return
	_sig = sig
	for c in _box.get_children():
		_box.remove_child(c)
		c.queue_free()
	rows.clear()
	_tails.clear()
	# a private building: one row per family ("Family 5 x2"), not one per person; the government can't
	# move them, so a row each only repeats the name (QA 1210 s3 1280 20). rows[] keys the first member.
	var fam_row := {}                  # crest -> [label, count] (private only)
	for r in people:
		var aid := int(r.aid)
		if not _pub and not _jobs and fam_row.has(int(r.crest)):
			var fr: Array = fam_row[int(r.crest)]
			fr[1] = int(fr[1]) + 1
			(fr[0] as Label).text = "Family %d  x%d" % [int(r.crest), int(fr[1])]
			continue
		var row := HBoxContainer.new()
		row.name = "CrewAt_%d" % aid
		GameTheme.set_sep(row, 3)
		_box.add_child(row)
		CitUi.crest_rect(row, int(r.crest))
		var l := _label(row, 13)
		l.text = "Family %d%s%s" % [int(r.crest), ", kept here" if bool(r.pinned) else "",
			", off shift" if bool(r.get("off", false)) else ""]
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if not _pub:
			fam_row[int(r.crest)] = [l, 1]
		if _pub and bool(r.crew):
			var mv := _button(row, "Move")
			mv.name = "CrewAtMove_%d" % aid
			mv.tooltip_text = MOVE_TIP
			mv.pressed.connect(func(): move.emit(aid))
		rows[aid] = row
		if _jobs:
			var t := _label(_box, 12)
			t.name = "CrewSkill_%d" % aid
			t.modulate = Color(1, 1, 1, 0.75)
			t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			GameTheme.set_min(t, Vector2(140, 0))
			_tails[aid] = t
	_show_tails(sim, String(b.kind))

## Lane v021-J4: each row's skill / wage line (labels change only on a new value).
func _show_tails(sim, kind: String) -> void:
	for aid in _tails:
		var t: Label = _tails[aid]
		var s := "   " + staff_words(UiApi.staff_tail(sim, int(aid), kind)).replace("\n", "\n   ")
		if t.text != s:
			t.text = s

const NO_NEEDS := "No training needed"   # lane v021-uipolish: an opening with no skill or credential asked

## Lane v021-J4: the open job line under the rows ("" = hidden; never made with jobs off).
func _show_opening(sim, kind: String) -> void:
	var t := UiApi.opening_text(sim, building_id, kind) if _jobs else ""
	# Lane v021-uipolish: UiApi's "Anyone can start" means the job needs no skill level or credential (needs_text
	# ""); on a family's private building next to "Government can't use it" it read like an open door, so say what
	# it means. (sim/ isn't this lane's: reworded here.)
	t = t.replace("\nAnyone can start", "\n" + NO_NEEDS)
	if t == "" and _opening == null:
		return
	if _opening == null:
		_opening = _label(self, 12)
		_opening.name = "CrewOpening"
		_opening.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		GameTheme.set_min(_opening, Vector2(150, 0))
		_opening.tooltip_text = "An open job here. An adult who qualifies may take it at the wage shown."
		_opening.mouse_filter = Control.MOUSE_FILTER_PASS
		move_child(_opening, _box.get_index() + 1)
	if _opening.text != t:
		_opening.text = t
	if _opening.visible != (t != ""):
		_opening.visible = t != ""

## Lane v021-crewwage: the staff count kept at public building bid (Owen's + / - or Fire staff; the cap when unset).
static func staff_want(sim, bid: int, cap: int) -> int:
	var col = _cit_col(sim)
	if col == null or col.cit_host == null:
		return cap
	return int(col.cit_host.held.get(bid, cap))

## Lane v021-crewwage: Fire staff (count 0: the building stops) or, stopped, Restart (count back to the cap).
func fire_staff() -> void:
	if _sim == null or building_id == 0 or not _pub:
		return
	var col = _cit_col(_sim)
	var b = col.building(building_id) if col != null else null
	if b == null:
		return
	var cap := Levels.crew_max(b)
	var n := cap if staff_want(_sim, building_id, cap) == 0 else 0
	# simp-b item 8: firing anyone asks first ("Fire 2? Click again"); Restart and an empty building go at once
	if n == 0 and _staff_n > 0 and not FireConfirm.press(fire_button, FireConfirm.ask(_staff_n, false)):
		return
	FireConfirm.disarm(fire_button)
	command.emit({"type": "cit_staff", "tick": int(_sim.tick), "id": building_id, "n": n})

## Forget the shown rows (a fresh open rebuilds them).
func reset() -> void:
	_sig = ""

## Who works at bid, ascending id: [{aid, hid, crest, pinned (Owen put them here: cit_post), crew (works crew)}].
## MY colony when citizens are on in it (UiApi.on, but for the shown player), else null.
static func _cit_col(sim):
	var col = Contract.colony(sim) if sim != null else null
	return col if col != null and col.cit != null else null

static func rows_at(sim, bid: int) -> Array:
	var out: Array = []
	var col = _cit_col(sim)
	if col == null or bid == 0:
		return out
	var c = col.cit
	var host = col.cit_host
	for a in col.agents:
		if a == null or int(a.b) != bid:
			continue
		var aid := int(a.id)
		var hid := int(a.get("hh", 0))
		out.append({"aid": aid, "hid": hid, "crest": int(c.hh.crest[hid]) if c.hh.is_alive(hid) else 0,
			"pinned": host != null and host.pin_of(aid) == bid, "crew": int(a.get("gov", 0)) == 1})
	out.sort_custom(func(p, q): return int(p.aid) < int(q.aid))
	return out

## Add crew's pick for public building bid: {aid (0 = nobody), why ("" when someone goes)}. The nearest works crew
## member who can work (not a child, not hurt), is not already there, and is not where Owen put them: no cit_post pin
## and no order of his (a build order, a work area...). Distance: straight line to the building's middle, the world
## wrapping east-west; a tie goes to the lower id. Integer maths only. cit_posts still in the queue count: their person
## is taken and, sent here, fills a place (rapid clicks never send one person twice or overfill).
## Lane v021-J4 (jobs on): rows_at plus the building's hires who are away right now (Jobs.hires_of), marked
## "off" and kept in ascending id order. Same as rows_at with jobs off.
static func staff_rows(sim, bid: int) -> Array:
	var out := rows_at(sim, bid)
	var hires := UiApi.hires_of(sim, bid)
	if hires.is_empty():
		return out
	var col = _cit_col(sim)
	var c = col.cit
	var here := {}
	for r in out:
		here[int(r.aid)] = true
	var added := false
	for aid in hires:
		if here.has(int(aid)):
			continue
		var a = col.agent(int(aid))
		if a == null:
			continue
		var hid := int(a.get("hh", 0))
		out.append({"aid": int(aid), "hid": hid, "crest": int(c.hh.crest[hid]) if c.hh.is_alive(hid) else 0,
			"pinned": false, "crew": false, "off": true})
		added = true
	if added:
		out.sort_custom(func(p, q): return int(p.aid) < int(q.aid))
	return out

## Who Add crew sends (Owen 12-16, lane owen-recs: "Add crew always takes any idle adult"), nearest first in each
## tier: a free crew member who qualifies for the job; else any free crew member ("any": the sim skips the skill
## test); else, before the charter, an idle grown-up (host cit_idle_adults, no order of yours), qualified first, who
## joins the crew and goes ("any" + "join": citizens._post_any). "Free" = not here, not pinned, no order, not already
## sent. After the charter no grown-up is taken directly: NONE_FREE / NO_CREW and add_crew asks hire_pick (sunrise).
## {"aid": 0, "why": reason} = nobody to send.
static func add_pick(sim, bid: int) -> Dictionary:
	var col = _cit_col(sim)
	if col == null:
		return {"aid": 0, "why": ""}
	var b = col.building(bid)
	if b == null:
		return {"aid": 0, "why": "That building is gone."}
	var cap := Levels.crew_max(b)
	var sent := {}                                       # cit_posts still queued (rapid clicks): taken, and the room
	var n := int(b.workers)
	var queued = sim.get("_queue")
	if queued != null:
		for q in queued:
			if String(q.get("type", "")) == "cit_post":
				sent[int(q.get("aid", 0))] = true
				if int(q.get("bid", 0)) == bid:
					n += 1
	if n >= cap:
		return {"aid": 0, "why": FULL % [String(Levels.row(b).name), mini(n, cap), cap]}
	if col.cit == null:
		return {"aid": 0, "why": NO_CREW}
	var ids = col.cit.crew_ids()
	var host = col.cit_host
	var kind := String(b.kind)
	var fit_test: bool = host != null and bool(col.cit_jobs)
	var cx := (int(b.x) * 2 + int(b.w)) * Defs.SUB          # doubled sub-tile units
	var cy := (int(b.y) * 2 + int(b.h)) * Defs.SUB
	var span := Defs.WORLD_W * Defs.SUB * 2
	var ord = Contract.orders(sim)
	var best := [0, 0]                                   # [qualified, any] aid
	var best_d := [-1, -1]
	for aid in ids:
		var a = col.agent(int(aid))
		if a == null or int(a.get("gov", 0)) != 1 or not Families.can_work(a) or bool(a.get("down", false)):
			continue
		if int(a.b) == bid or sent.has(int(aid)) or (host != null and host.pin_of(int(aid)) != 0):
			continue
		if ord != null and not ord.get_order(int(aid)).is_empty():
			continue
		var tier := 0 if not fit_test or host.cit_post_ok(int(aid), kind) else 1
		var d := _dist2(a, cx, cy, span)
		if best_d[tier] < 0 or d < best_d[tier] or (d == best_d[tier] and int(aid) < best[tier]):
			best[tier] = int(aid)
			best_d[tier] = d
	if best[0] != 0:
		return {"aid": best[0], "why": ""}
	if best[1] != 0:
		return {"aid": best[1], "why": "", "any": true}
	if host == null or col.cit.crew_money():
		return {"aid": 0, "why": NO_CREW if ids.is_empty() else NONE_FREE}
	if ids.size() >= DC.CREW_SLOTS_MAX and ids.size() >= int(col.cit.crew_places()):
		return {"aid": 0, "why": NO_HIRE_MAX % ["No free crew", DC.CREW_SLOTS_MAX]}
	var pick := 0
	var pick_q := 0                                      # 0 = qualified, 1 = not (with jobs on)
	var pick_d := 0
	for aid in host.cit_idle_adults():
		var a = col.agent(int(aid))
		if a == null or sent.has(int(aid)) or Families.is_child(a):
			continue
		if ord != null and not ord.get_order(int(aid)).is_empty():
			continue
		var q := 0 if not fit_test or host.cit_post_ok(int(aid), kind) else 1
		var d := _dist2(a, cx, cy, span)
		if pick == 0 or q < pick_q or (q == pick_q and (d < pick_d or (d == pick_d and int(aid) < pick))):
			pick = int(aid)
			pick_q = q
			pick_d = d
	if pick != 0:
		return {"aid": pick, "why": "", "any": true, "join": true}
	return {"aid": 0, "why": NOBODY_IDLE}

## Squared distance (doubled sub-tile units, wrapped east-west) from agent a to a building's middle (cx, cy).
static func _dist2(a, cx: int, cy: int, span: int) -> int:
	var dx := wrapi(int(a.x) * 2 - cx, -span / 2, span / 2)
	var dy := int(a.y) * 2 - cy
	return dx * dx + dy * dy

## Lane fs-econ (qa-1216 #4: "No free crew" while 10-28 grown-ups stood idle; run2 s23 crew 7/7 all kept at jobs,
## public seats 7/27, + on the mine stayed 0 twenty times): with no free crew member but an idle grown-up in a family
## and room under the cap, Add crew takes one more works crew place (the Government tab's own cit_crew, pay kept):
## before the charter the families answer at once; after it the state hires at sunrise. {} = nothing to hire.
static func hire_pick(sim) -> Dictionary:
	var col = _cit_col(sim)
	if col == null or col.cit == null or col.cit_host == null:
		return {}
	var gov = col.cit.gov
	var pay := int(gov.crew_pay)
	var money: bool = col.cit.crew_money()
	if pay <= 0 and not money:
		return {}
	if col.cit_host.cit_idle_adults().is_empty():
		return {}
	var slots := maxi(int(gov.crew_slots), col.cit.crew_ids().size()) + 1
	if slots > DC.CREW_SLOTS_MAX:
		return {}
	return {"type": "cit_crew", "tick": int(sim.tick), "slots": slots, "pay": pay}

const HIRE := "No free crew, so the works crew takes one more: %d places (Government, G)."
const HIRE_DAWN := "No free crew, so the state hires one more at sunrise: %d places (Government, G)."

## Lane simp-b (review item 3: the HUD said people were free while Add crew refused, and only a toast said why):
## what a press of Add crew would do right now. "" = it goes (a free crew member is sent, or the crew takes one more
## via hire_pick); else the one-line reason, the same text the press would toast. Read-only.
const NO_HIRE_IDLE := "%s, and nobody is free to hire: every grown-up already works somewhere (children and the hurt can't join)."
const NO_HIRE_PAY := "%s, and nobody joins without pay. Raise the Pay in Government (G)."
const NO_HIRE_MAX := "%s, and the crew is at its most (%d places)."
static func add_refusal(sim, bid: int) -> String:
	var col = _cit_col(sim)
	if col == null:
		return ""
	var p := add_pick(sim, bid)
	if int(p.aid) != 0:
		return ""
	var why := String(p.why)
	if why != NONE_FREE and why != NO_CREW:
		return why
	if not hire_pick(sim).is_empty():
		return ""
	# hire_pick's own checks, in its order, said as the reason
	var head := "No crew yet" if why == NO_CREW else "No free crew"
	if col.cit == null or col.cit_host == null:
		return why
	if int(col.cit.gov.crew_pay) <= 0 and not col.cit.crew_money():
		return NO_HIRE_PAY % head
	if col.cit_host.cit_idle_adults().is_empty():
		return NO_HIRE_IDLE % head
	return NO_HIRE_MAX % [head, DC.CREW_SLOTS_MAX]

## Grey Add crew with its reason under the buttons (labels change only on a new value).
func _show_refusal(sim) -> void:
	var why := add_refusal(sim, building_id) if _pub else ""
	if add_button.disabled != (why != ""):
		add_button.disabled = why != ""
	var tip := why if why != "" else ADD_TIP
	if add_button.tooltip_text != tip:
		add_button.tooltip_text = tip
	var line := why if why != "" or not (_pub and _at_target) else (AT_TARGET if _saved == "" else (AT_SAVED % _saved if _left == "" else _left))   # fs-int (d): explained, not greyed
	if add_why.text != line:
		add_why.text = line
	if add_why.visible != (line != ""):
		add_why.visible = line != ""

## The Add crew button: the pick goes out as cit_post (the sim checks it again), one more crew place (hire_pick), or
## a toast says why not (add_refusal: the reason the greyed button shows).
func add_crew() -> void:
	if not _pub or _cit_col(_sim) == null:
		return
	var p := add_pick(_sim, building_id)
	if int(p.aid) == 0:
		if String(p.why) == NONE_FREE or String(p.why) == NO_CREW:
			var h := hire_pick(_sim)
			if not h.is_empty():
				command.emit(h)
				toast.emit((HIRE_DAWN if _cit_col(_sim).cit.crew_money() else HIRE) % int(h.slots))
				return
		toast.emit(add_refusal(_sim, building_id))
		return
	var cmd := {"type": "cit_post", "tick": int(_sim.tick), "aid": int(p.aid), "bid": building_id}
	if bool(p.get("any", false)):
		cmd["any"] = true                  # lane owen-recs: any free hand (citizens._post_any)
	command.emit(cmd)
	if bool(p.get("join", false)):
		var cit = _cit_col(_sim).cit
		toast.emit(JOINS + (JOINS_NO_PAY if int(cit.gov.crew_pay) <= 0 else ""))

## look-fix: "Learning 0 Novice" says nothing: someone with no skill in the job yet is "new to Learning".
static func staff_words(tail: String) -> String:
	var first := tail.get_slice("\n", 0)
	var at := first.find(" 0 ")
	return tail if at < 0 else "new to " + first.substr(0, at) + tail.substr(first.length())
