extends "res://ui/econ/econ_page.gd"
## "Officials" page (lane econui). Left: the 17 offices as a list (cameo, office, holder or "Vacant", skill bar,
## style, pay a day; stage 5/6 offices greyed "later"). Right, for the selected office: what it runs (its levers
## in plain words), then either the holder's card (portrait, skill, style, salary, time in office, honesty hint,
## warnings, how annoyed being overruled made them, the settings the player holds from them each with Hand back
## (v021-edminister), Investigate / Fire (the only way to fire), and "what they did and why", newest first) or the shortlist (portrait, skill,
## style, salary, honesty hint, Hire each). Hiring, firing and investigating are always the player's own levers.
## Built once; update(snap) rewrites texts in place (the why log is rebuilt only when it changed).
## Reads: officials {roles[] {role, id, name, filled, official {name, skill, style, salary, hired_day, why[],
## unpaid_days, investigated_day, honesty, portrait}}, candidates[] {role, cand, name, skill, style, salary,
## honesty, portrait}}, day and the currency. Portraits: official/candidate `portrait` seed, else a hash of the name.

const Art = preload("res://game/art/econ_art.gd")
const Officials = preload("res://sim/econ/officials.gd")   # polish-1210b: later_words (one wording)

const LIST_W := 360
const DETAIL_W := 244
const INNER_W := DETAIL_W - 14
const CAND_W := 144     # a shortlist card's "style, pay a day" line, up to its Hire button
const ROW_H := 13
const LIST_H := 234
const WHY_H := 96
const WHY_LEAST := 24
## List columns after the cameo: [header, art width, right-aligned].
const COLS := [["Office", 126, false], ["Holder", 76, false], ["Skill", 26, false], ["Style", 50, false], ["Pay", 36, true]]
## Short office names for the list (the card shows the full name).
const SHORT := {"planning": "Planning & housing", "industry": "Industry & research", "food": "Agriculture & food",
	"anticorruption": "Anti-corruption chief"}
## Plain words for each lever an office takes over (DE.ROLES[r].cmds).
const LEVER_WORDS := {"econ_set_rate": "interest rate", "econ_set_rate_auto": "automatic rate rule",
	"econ_set_tax": "taxes", "econ_post_contract": "posting contracts", "econ_award": "awarding contracts",
	"econ_auto_award": "auto-award", "econ_cancel_contract": "cancelling contracts",
	"econ_set_min_wage": "minimum wage", "econ_set_benefit": "jobless benefit", "econ_set_pub_wage": "public wages",
	"econ_set_jobs": "public jobs", "econ_zone_paint": "zoning", "econ_approve_project": "approving projects",
	"econ_district_paint": "tower districts",
	"econ_set_subsidy": "subsidies", "econ_set_reserve": "food reserves", "econ_buy_shares": "buying shares",
	"econ_sell_shares": "selling shares", "econ_set_school": "building schools, study grant, skilled post bonus",
	"econ_set_freight_cap": "freight price limit", "econ_freight_cover": "freight cover"}
## The job of offices with no levers yet (DESIGN "Officials (optional)").
const ROLE_JOB := {"trade": "deals, tariffs and exchange rates", "energy": "the power grid and generators",
	"transport": "roads and hauling", "regulator": "exchange rules and insider trading",
	"anticorruption": "investigating other officials", "statistics": "helping your other officials read the numbers faster",
	"defence": "defence", "foreign": "foreign relations"}
## Where you do a vacant office's work, when it is not on this screen (the tooltip above its shortlist).
const WHERE := {
	"planning": "You run this yourself. Paint zones and tower districts in Command mode.",
	"education": "You run this yourself. The study grant and the skilled post bonus are in Government, Laws."}
const HONESTY_TIP := "Gossip and past posts: a hint, never proof."

var summary: Label
var list: VBoxContainer
var rows: Array = []            # per role: {"btn", "cameo", "cells": [office, holder, style, pay], "bar"}
var sel := -1

var d_title: Label
var d_levers: Label
var off_box: VBoxContainer
var o_portrait: TextureRect
var o_name: Label
var o_bar: ProgressBar
var hdr: HBoxContainer
var o_skill: Label
var o_style: Label
var o_pay: Label
var o_hired: Label
var o_hint: Label
var o_warn: Label
var o_annoy: Label
var held_box: VBoxContainer     # "Set by you: <setting>  [Hand back]" rows
var _held_last: Array = []
var inv_btn: Button
var fire_btn: Button
var why_list: VBoxContainer
var _why_last: Array = []
var cand_box: VBoxContainer
var cand_note: Label
var cand_cards: Array = []      # {"card", "portrait", "name", "bar", "skill", "style", "hint", "hire"}
var _cands: Array = []          # candidates shown for the selected office
var later_box: HBoxContainer
var later_note: Label

var _why_h := WHY_H

func build() -> void:
	var body := EUI.hbox(self, 4)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_build_list(body)
	_build_detail(body)

func phone_tables() -> Array:
	return [{"rows": rows.map(func(r): return r.box), "head": hdr, "caps": ["", "*", "**", "*", "Skill", "Style", "Pay"]}]

func short_lists() -> Array:
	return [[list, LIST_W, LIST_H]]

## The list of offices first; a holder's card that is still too tall gives up lines of the Why list.
func fit_short() -> void:
	super()
	var box := why_list.get_parent() as Control
	GameTheme.set_min(box, Vector2(INNER_W, _why_h))
	GameTheme.set_min(box, Vector2(INNER_W, maxi(_why_h - over(), mini(_why_h, WHY_LEAST))))

func _build_list(body: HBoxContainer) -> void:
	var col := EUI.vbox(body, 3)
	GameTheme.set_min(col, Vector2(LIST_W, 0))
	summary = EUI.label(col, "")
	hdr = EUI.hbox(col, 2)
	_pad(hdr, 8 + 12)
	for c in COLS:
		var l := EUI.cell(hdr, String(c[0]), int(c[1]), bool(c[2]))
		l.add_theme_color_override(&"font_color", EUI.MUTED)
	list = EUI.scroll(col, Vector2(LIST_W, LIST_H))
	list.name = "Roles"
	for r in DE.ROLE_COUNT:
		rows.append(_make_row(r))

func _make_row(r: int) -> Dictionary:
	var b := Button.new()
	b.theme_type_variation = &"WorldListItem"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.name = "Role_" + String(DE.ROLE_IDS[r])
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_min(b, Vector2(0, ROW_H))
	list.add_child(b)
	var h := EUI.hbox(null, 2)
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	b.add_child(h)
	_pad(h, 6)
	var cam := Art.tex_rect(h, Art.vacant(false), Art.CAMEO)
	var cells: Array = []
	cells.append(EUI.cell(h, String(SHORT.get(DE.ROLE_IDS[r], DE.ROLES[r].name)), int(COLS[0][1])))
	cells.append(EUI.cell(h, "", int(COLS[1][1])))
	var bar := EUI.bar(h, int(COLS[2][1]))
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cells.append(EUI.cell(h, "", int(COLS[3][1])))
	cells.append(EUI.cell(h, "", int(COLS[4][1]), true))
	b.pressed.connect(_select.bind(r))
	return {"btn": b, "cameo": cam, "cells": cells, "bar": bar, "box": h}

func _build_detail(body: HBoxContainer) -> void:
	var dc := EUI.card(body, Vector2(DETAIL_W, 0))
	(dc.get_parent() as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	(dc.get_parent() as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(dc, 2)
	d_title = EUI.heading(dc, "")
	d_levers = EUI.cell(dc, "", INNER_W)
	GameTheme.set_min(d_levers, Vector2(INNER_W, 18))
	d_levers.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	d_levers.add_theme_color_override(&"font_color", EUI.MUTED)
	# the holder
	off_box = EUI.vbox(dc, 2)
	off_box.name = "Holder"
	var top := EUI.hbox(off_box, 5)
	o_portrait = Art.tex_rect(top, null, Art.PORTRAIT)
	var info := EUI.vbox(top, 1)
	o_name = EUI.cell(info, "", INNER_W - 29)
	var sk := EUI.hbox(info, 3)
	o_bar = EUI.bar(sk, 50)
	o_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	o_skill = EUI.label(sk, "")
	o_style = EUI.cell(info, "", INNER_W - 29)
	o_pay = EUI.cell(info, "", INNER_W - 29)
	o_hired = EUI.cell(off_box, "", INNER_W)
	o_hint = EUI.cell(off_box, "", INNER_W)
	o_hint.mouse_filter = Control.MOUSE_FILTER_PASS
	o_hint.tooltip_text = HONESTY_TIP
	o_warn = EUI.cell(off_box, "", INNER_W)
	o_warn.add_theme_color_override(&"font_color", EUI.BAD)
	o_annoy = EUI.cell(off_box, "", INNER_W)
	o_annoy.name = "Annoyed"
	o_annoy.add_theme_color_override(&"font_color", EUI.BAD)
	held_box = EUI.vbox(off_box, 1)
	held_box.name = "Held"
	var btns := EUI.hbox(off_box, 4)
	inv_btn = EUI.button(btns, "Investigate")
	inv_btn.name = "Investigate"
	inv_btn.tooltip_text = "Order an investigation into this official's money."
	inv_btn.pressed.connect(_investigate)
	fire_btn = EUI.button(btns, "Fire")
	fire_btn.name = "Fire"
	fire_btn.tooltip_text = "Fire them: their levers come back to you at once. (Changing a lever yourself only overrules them.)"
	fire_btn.pressed.connect(_fire)
	EUI.heading(off_box, "What they did and why")
	why_list = EUI.scroll(off_box, Vector2(INNER_W, WHY_H))
	why_list.name = "Why"
	# the shortlist
	cand_box = EUI.vbox(dc, 2)
	cand_box.name = "Shortlist"
	cand_note = EUI.cell(cand_box, "", INNER_W)
	cand_note.mouse_filter = Control.MOUSE_FILTER_PASS   # its tooltip says where the controls are (WHERE)
	for i in DE.CANDIDATES_PER_ROLE:
		cand_cards.append(_make_cand(i))
	# not open yet
	later_box = EUI.hbox(dc, 5)
	Art.tex_rect(later_box, Art.vacant(true), Art.PORTRAIT)
	var lv := EUI.vbox(later_box, 1)
	EUI.label(lv, "Not open yet")
	later_note = EUI.note(lv, "")

func _make_cand(i: int) -> Dictionary:
	var c := EUI.card(cand_box)
	c.name = "Cand_%d" % i
	var h := EUI.hbox(c, 4)
	var pt := Art.tex_rect(h, null, Art.PORTRAIT)
	var info := EUI.vbox(h, 0)
	var nm := EUI.cell(info, "", 128)
	var sk := EUI.hbox(info, 3)
	var bar := EUI.bar(sk, 40)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var skl := EUI.label(sk, "")
	var st := EUI.cell(info, "", CAND_W)
	var hint := EUI.cell(info, "", 128)
	hint.mouse_filter = Control.MOUSE_FILTER_PASS
	hint.tooltip_text = HONESTY_TIP
	EUI.spacer(h)
	var hire := EUI.button(h, "Hire")
	hire.name = "Hire_%d" % i
	hire.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hire.pressed.connect(_hire.bind(i))
	return {"card": c.get_parent(), "portrait": pt, "name": nm, "bar": bar, "skill": skl, "style": st, "hint": hint, "hire": hire}

static func _pad(parent: Control, art_w: int) -> void:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(c, Vector2(art_w, 0))
	parent.add_child(c)

# --- Data helpers -----------------------------------------------------------------------------------------------

func _roles() -> Array:
	return (snap.get("officials", {}) as Dictionary).get("roles", [])

func _row_of(r: int) -> Dictionary:
	for row in _roles():
		if int(row.get("role", -1)) == r:
			return row
	return {"role": r, "id": DE.ROLE_IDS[r], "name": DE.ROLES[r].name, "filled": false, "official": {}}

func _cands_of(r: int) -> Array:
	var out: Array = []
	for c in (snap.get("officials", {}) as Dictionary).get("candidates", []):
		if int(c.get("role", -1)) == r:
			out.append(c)
	return out

static func _stage(r: int) -> int:
	return int(DE.ROLES[r].get("stage", 4))

## polish-1210: a role that is not in the game yet, in a player's words (never "stage N"). polish-1210b: one
## wording with the sim's hire refusal (Officials.later_words).
static func later_words(r: int) -> String:
	return Officials.later_words(r)

static func _seed(p: Dictionary) -> int:
	return int(p.portrait) if p.has("portrait") else Art.name_seed(String(p.get("name", "")))

## Coins a day without the symbol ("95.00", "1,240").
static func _amt(mills: int) -> String:
	var a := absi(mills)
	return ("%d.%02d" % [a / DE.MILLS, (a % DE.MILLS) / 10]) if a < 100 * DE.MILLS else EUI.num(a / DE.MILLS)

static func _honesty(h: String) -> Array:
	match h:
		"clean":
			return ["Clean record", EUI.GOOD]
		"rumours":
			return ["Rumours about money", EUI.BAD]
		"doubts":
			return ["Doubts from past posts", P.BRASS[1]]
	return ["", EUI.MUTED]

## "Runs: taxes." / "Job: investigating other officials." / "Arrives in a later update." / "Arrives in stage 5: defence."
static func levers_text(r: int) -> String:
	var cmds: Array = DE.ROLES[r].cmds
	var rid: String = DE.ROLE_IDS[r]
	if not cmds.is_empty():
		var words: Array = []
		for c in cmds:
			words.append(String(LEVER_WORDS.get(c, String(c).trim_prefix("econ_").replace("_", " "))))
		var t := "Runs: " + ", ".join(words) + "."
		if DE.ROLES[r].has("goods"):
			t = t.trim_suffix(".") + " (food goods only)."
		return _wrap2(t, 44)
	if _stage(r) > 4:
		return _wrap2("%s: %s." % [later_words(r), String(ROLE_JOB.get(rid, "later systems"))], 44)
	if rid == "anticorruption" or rid == "statistics":   # v030-clicks 13: these two do their work without a lever
		return _wrap2("Job: %s." % String(ROLE_JOB[rid]), 44)
	return "Arrives in a later update."

## An empty office in the list's tooltip: who does its work now.
static func vacant_words(r: int) -> String:
	if _stage(r) > 4:
		return later_words(r).to_lower()
	return "vacant" if (DE.ROLES[r].cmds as Array).is_empty() else "vacant, you run it"

## The line above the shortlist of an empty office.
static func shortlist_words(r: int) -> String:
	return "Vacant. Shortlist:" if (DE.ROLES[r].cmds as Array).is_empty() else "Vacant: you run this yourself. Shortlist:"

## Split at the last space before `n` chars into at most two lines.
static func _wrap2(t: String, n: int) -> String:
	if t.length() <= n:
		return t
	var cut := t.rfind(" ", n)
	return t if cut <= 0 else t.substr(0, cut) + "\n" + t.substr(cut + 1)

# --- Update ---------------------------------------------------------------------------------------------------

func update(_s: Dictionary) -> void:
	var filled := 0
	var open := 0
	var pay := 0
	for r in DE.ROLE_COUNT:
		var row := _row_of(r)
		var on := bool(row.get("filled", false))
		var off: Dictionary = row.get("official", {}) if typeof(row.get("official")) == TYPE_DICTIONARY else {}
		var later := _stage(r) > 4
		open += 0 if later else 1
		var ui: Dictionary = rows[r]
		var cells: Array = ui.cells
		var bar := ui.bar as ProgressBar
		(ui.box as Control).modulate = Color(1, 1, 1, 0.5) if later else Color.WHITE
		if on:
			filled += 1
			pay += int(off.get("salary", 0))
			(ui.cameo as TextureRect).texture = Art.cameo(_seed(off), r)
			(cells[1] as Label).text = String(off.get("name", ""))
			(cells[1] as Label).add_theme_color_override(&"font_color", P.UI_TEXT)
			bar.value = int(off.get("skill", 0))
			bar.self_modulate = Color.WHITE
			var cross := String(off.get("annoyed", "")).begins_with("Annoyed")
			(cells[2] as Label).text = "annoyed" if cross else EUI.style_text(String(off.get("style", "")))
			if cross:
				(cells[2] as Label).add_theme_color_override(&"font_color", EUI.BAD)
			else:
				(cells[2] as Label).remove_theme_color_override(&"font_color")
			(cells[3] as Label).text = _amt(int(off.get("salary", 0)))
		else:
			(ui.cameo as TextureRect).texture = Art.vacant(false)
			(cells[1] as Label).text = "Later" if later else "Vacant"
			(cells[1] as Label).add_theme_color_override(&"font_color", EUI.MUTED)
			bar.value = 0
			bar.self_modulate = Color(1, 1, 1, 0)
			(cells[2] as Label).text = ""
			(cells[3] as Label).text = ""
		(ui.btn as Button).tooltip_text = "%s: %s" % [String(DE.ROLES[r].name),
			String(off.get("name", "")) if on else vacant_words(r)]
	summary.text = "No officials hired yet: all %d offices are open." % open if filled == 0 \
		else "Officials run %d of %d offices. Their pay: %s a day." % [filled, open, money(pay)]
	if sel < 0:
		sel = 0
		for r in DE.ROLE_COUNT:
			if bool(_row_of(r).get("filled", false)):
				sel = r
				break
	_show_detail()

func _select(r: int) -> void:
	sel = r
	_show_detail()

func _show_detail() -> void:
	for r in rows.size():
		(rows[r].btn as Button).set_pressed_no_signal(r == sel)
	var row := _row_of(sel)
	var on := bool(row.get("filled", false))
	var later := _stage(sel) > 4
	d_title.text = String(DE.ROLES[sel].name)
	d_levers.text = levers_text(sel)
	off_box.visible = on
	cand_box.visible = not on and not later
	later_box.visible = not on and later
	if on:
		_show_holder(row.get("official", {}))
		_show_held(row.get("held", []))
	elif later:
		later_note.text = later_words(sel) + "."   # polish-1210: no stage talk
	else:
		_show_cands()

func _show_holder(off: Dictionary) -> void:
	o_portrait.texture = Art.portrait(_seed(off), sel)
	o_name.text = String(off.get("name", ""))
	o_bar.value = int(off.get("skill", 0))
	o_skill.text = "Skill %d" % int(off.get("skill", 0))
	o_style.text = "Style: %s" % EUI.style_text(String(off.get("style", "")))
	o_pay.text = "Salary %s a day" % money(int(off.get("salary", 0)))
	var days := int(snap.get("day", 0)) - int(off.get("hired_day", 0))
	o_hired.text = "In office %d day%s" % [days, "" if days == 1 else "s"]
	var hh := _honesty(String(off.get("honesty", "")))
	o_hint.text = String(hh[0])
	o_hint.add_theme_color_override(&"font_color", hh[1])
	o_hint.visible = String(hh[0]) != ""
	var warn: Array = []
	if int(off.get("unpaid_days", 0)) > 0:
		warn.append("Unpaid for %d days" % int(off.unpaid_days))
	if int(off.get("investigated_day", -1)) >= 0:
		warn.append("Investigated %d days ago" % maxi(0, int(snap.get("day", 0)) - int(off.investigated_day)))
	o_warn.text = ", ".join(warn)
	o_warn.visible = not warn.is_empty()
	o_annoy.text = String(off.get("annoyed", ""))
	o_annoy.visible = o_annoy.text != ""
	o_annoy.tooltip_text = "Overrule an official %d times within a few days and they resign. Handing a setting back calms them a little." % int(off.get("quit_at", 5))
	o_annoy.mouse_filter = Control.MOUSE_FILTER_PASS
	var why: Array = off.get("why", [])
	if why != _why_last:
		_why_last = why.duplicate()
		EUI.clear(why_list)
		if why.is_empty():
			EUI.note(why_list, "Nothing yet.")
		for line in why:
			var l := Label.new()
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.mouse_filter = Control.MOUSE_FILTER_IGNORE
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			GameTheme.set_font(l, 1)
			GameTheme.set_min(l, Vector2(INNER_W - 12, 0))
			l.text = "- " + String(line)
			why_list.add_child(l)

## One row per setting the player holds from this office: "Set by you: Tax (income, class 0)" + Hand back.
func _show_held(held: Array) -> void:
	held_box.visible = not held.is_empty()
	var n := mini(held.size(), 3)
	_why_h = WHY_H - (ROW_H + 1) * n - (12 if o_annoy.visible else 0)
	GameTheme.set_min(why_list.get_parent() as Control, Vector2(INNER_W, _why_h))
	if held == _held_last:
		return
	_held_last = held.duplicate(true)
	EUI.clear(held_box)
	for i in n:
		var h: Dictionary = held[i]
		var hr := EUI.hbox(held_box, 3)
		var l := EUI.cell(hr, "Set by you: " + String(h.get("label", "")), INNER_W - 54)
		l.add_theme_color_override(&"font_color", P.BRASS[1])
		var b := EUI.button(hr, "Hand back", 15)
		b.name = "HandBack_%d" % i
		var key := String(h.get("key", ""))
		b.tooltip_text = "Give this back to the %s; they run it again from their next decision. Calms them a little." % String(DE.ROLES[sel].name).to_lower()
		b.pressed.connect(func(): _hand_back(key))
	if held.size() > n:
		var b := EUI.button(held_box, "Hand back all %d" % held.size(), 15)
		b.name = "HandBackAll"
		b.pressed.connect(func(): _hand_back(""))

func _show_cands() -> void:
	_cands = _cands_of(sel)
	cand_note.text = shortlist_words(sel) if not _cands.is_empty() else "Nobody applies for this office yet."
	cand_note.tooltip_text = String(WHERE.get(DE.ROLE_IDS[sel], ""))
	for i in cand_cards.size():
		var cc: Dictionary = cand_cards[i]
		var has := i < _cands.size()
		(cc.card as Control).visible = has
		if not has:
			continue
		var c: Dictionary = _cands[i]
		(cc.portrait as TextureRect).texture = Art.portrait(_seed(c), sel)
		(cc.name as Label).text = String(c.get("name", ""))
		(cc.bar as ProgressBar).value = int(c.get("skill", 0))
		(cc.skill as Label).text = "Skill %d" % int(c.get("skill", 0))
		(cc.style as Label).text = "%s, %s a day" % [EUI.style_text(String(c.get("style", ""))), money(int(c.get("salary", 0)))]
		var hh := _honesty(String(c.get("honesty", "")))
		(cc.hint as Label).text = String(hh[0])
		(cc.hint as Label).add_theme_color_override(&"font_color", hh[1])
		(cc.hire as Button).tooltip_text = "Hire %s: they take over these levers and draw %s a day from the treasury." % [
			String(c.get("name", "")), money(int(c.get("salary", 0)))]

# --- Commands ---------------------------------------------------------------------------------------------------

func _hire(i: int) -> void:
	if i >= _cands.size():
		return
	var c: Dictionary = _cands[i]
	send(CE.hire_official(tick(), DE.ROLE_IDS[sel], int(c.get("cand", 0))))
	status("Hiring %s as %s." % [String(c.get("name", "")), String(DE.ROLES[sel].name).to_lower()])

func _investigate() -> void:
	send(CE.investigate(tick(), DE.ROLE_IDS[sel]))
	status("Investigation ordered into the %s." % String(DE.ROLES[sel].name).to_lower())

func _hand_back(key: String) -> void:
	hand_back(DE.ROLE_IDS[sel], key)
	status("Handed back to the %s." % String(DE.ROLES[sel].name).to_lower())

func _fire() -> void:
	send(CE.fire_official(tick(), DE.ROLE_IDS[sel]))
	status("Fired the %s: those levers are yours again." % String(DE.ROLES[sel].name).to_lower())

# --- Test protocol (tests/test_econ_ui.gd) -----------------------------------------------------------------------

func test_actions() -> Array:
	return [
		{"name": "hire the first candidate (works)", "scenario": "boom", "do": _t_hire,
			"expect": [{"type": "econ_hire_official", "role": "works", "cand": 3}]},
		{"name": "investigate the governor", "scenario": "boom", "do": _t_investigate,
			"expect": [{"type": "econ_investigate", "role": "governor"}]},
		{"name": "fire the finance minister", "scenario": "boom", "do": _t_fire,
			"expect": [{"type": "econ_fire_official", "role": "finance"}]},
		{"name": "hand back a held setting", "scenario": "boom", "do": func():
			_t_pick("finance")
			_hand_back("tax:income:0"),
			"expect": [{"type": "econ_hand_back", "role": "finance", "key": "tax:income:0"}]},
	]

func _t_pick(rid: String) -> void:
	(rows[DE.ROLE_IDS.find(rid)].btn as Button).pressed.emit()

func _t_hire() -> void:
	_t_pick("works")
	(cand_cards[0].hire as Button).pressed.emit()

func _t_investigate() -> void:
	_t_pick("governor")
	inv_btn.pressed.emit()

func _t_fire() -> void:
	_t_pick("finance")
	fire_btn.pressed.emit()
