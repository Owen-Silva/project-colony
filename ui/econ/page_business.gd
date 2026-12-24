extends "res://ui/econ/econ_page.gd"
## Businesses (stage 4): the job market and every company. Top: job-market plaque (labour force, employed,
## unemployed, vacancies, public jobs, companies, market wage per class, weekly hires and quits), every figure with a
## hover explanation. Middle: the company table (name, sector, status, level, staff, wage a day, profit last quarter,
## cash, debt, owner), sorted by clicking a carved header (again = reverse). Bottom left: the selected company's card
## with Nationalise (private) or Privatise (state company with a building). Bottom right: public buildings (jobs,
## daily cost, Privatise) or jobs by sector (bars). Reads snap.firms (+ the fake header's extension columns), hh,
## labor, gov.pub_jobs / pub_wage / benefit / min_wage, ind.u_bp. Rows are rebuilt in update(), never per frame.

const HostColony = preload("res://sim/citizens/host_colony.gd")   # lane v021-crewwage: ECON_SCALE
## [key, header, art width]. Money cells drop the currency symbol (the hint row says which currency).
const COLS := [
	["name", "Company", 120], ["sector", "Sector", 66], ["status", "Status", 62], ["level", "Lv", 28],
	["workers", "Staff", 46], ["wage", "Wage", 50], ["profit", "Profit", 56], ["cash", "Cash", 50],
	["debt", "Debt", 48], ["owner", "Owner", 56]]
const COL_SEP := 2
const OWNER_GAP := 6       # art px between the Owner column's left edge and its text (part of the column's width)
const ROW_W := 600         # sum of COLS + 9 separators
const ROW_H := 10
const ROWS_SHOWN := 8
const ROWS_H := ROW_H * ROWS_SHOWN + (ROWS_SHOWN - 1)   # v024-simp: whole rows (1 px apart), so the last one shown is never cut
const BOTTOM_H := 100
const DETAIL_W := 292
const SIDE_H := 69         # list inside the right card
const TIPS := {
	"name": "Company name. Click a row for its card.", "sector": "What it makes.",
	"status": "Active, building, mothballed (idle, keeps its building), in distress (losing money, may go bankrupt), liquidating.",
	"level": "Size level 1-5: more jobs and output per level.", "workers": "People employed now.",
	"wage": "Wage it pays one worker a day (its mix of classes).", "profit": "Profit last quarter (red = loss).",
	"cash": "Cash in the bank.", "debt": "Bank loans outstanding.",
	"owner": "Private, Listed (shares on the exchange), Gov n% (the state holds a stake) or State (state-owned)."}
const DESC_FIRST := ["workers", "wage", "profit", "cash", "debt", "level", "owner"]   # numbers sort high to low first

var jm := {}               # job-market labels by key
var head_btns := {}        # sort key -> Button
var sort_key := "workers"
var sort_desc := true
var rows_box: VBoxContainer
var row_btns := {}         # fid -> Button
var _group: ButtonGroup
var sel_fid := -1
var _sb_empty: StyleBoxEmpty
var _sb_hover: StyleBoxFlat
var _sb_sel: StyleBoxFlat

var d_box: VBoxContainer
var d_empty: Label
var d_name: Label
var d_sub: Label
var d_status: Label
var d_staff: Label
var d_profit: Label
var d_money: Label
var d_owner: Label
var nat_btn: Button
var priv_btn: Button
var d_note: Label
# v021-statefirm (Owen 12-11): a fully state-owned company's jobs and pay, set by the player (CE.set_state_firm)
var d_ctl: HBoxContainer
var jobs_st                # EconStepper: posts
var jobs_auto: Button
var pay_st                 # EconStepper: bp of the market wage
var pay_auto: Button
var ctl_btn: Button        # "Jobs & pay", disabled with the reason on a company the state does not fully own
var _sent := {}            # "jobs" / "pay" -> [fid, value, updates when sent]: shown until the snapshot has it
const SENT_UPDATES := 4    # a refused or lost order stops showing after this many refreshes
const TIP_MONEY := ("It pays from its own cash and bank loans; the treasury does not cover it. If it runs out of " +
	"both and cannot pay its workers for 6 days, it goes bankrupt and closes.")

var view := "public"       # right card: "public" | "sectors" | "crew" (v023-freight4: freight vessel crews)
var view_btns := {}
var side_list: VBoxContainer
var priv_btns := {}        # public building id -> Privatise Button

# --- Build ------------------------------------------------------------------------------------------------------

func build() -> void:
	_sb_empty = StyleBoxEmpty.new()
	_sb_hover = StyleBoxFlat.new()
	_sb_hover.bg_color = P.PARCHMENT[3]
	_sb_sel = StyleBoxFlat.new()
	_sb_sel.bg_color = Color(P.BRASS[3], 0.7)

	var jc := EUI.card(self)
	var l1 := EUI.hbox(jc, 9)
	for k in ["lf", "emp", "unemp", "vac", "pub", "firms"]:
		jm[k] = EUI.hover_label(l1, "")
	var l2 := EUI.hbox(jc, 9)
	for k in ["wage", "flow", "cur"]:
		jm[k] = EUI.hover_label(l2, "")
	(jm.cur as Label).add_theme_color_override(&"font_color", EUI.MUTED)

	var tv := EUI.vbox(self, 1)
	var hh := EUI.hbox(tv, COL_SEP)
	for c in COLS:
		var b := EUI.button(hh, String(c[1]))
		b.name = "Sort_" + String(c[0])
		b.toggle_mode = true
		b.clip_text = true
		GameTheme.set_min(b, Vector2(int(c[2]), 15))
		b.tooltip_text = String(TIPS.get(c[0], ""))
		var key: String = c[0]
		b.pressed.connect(func(): _sort_by(key))
		head_btns[key] = b
	rows_box = EUI.scroll(tv, Vector2(0, ROWS_H))

	var bot := EUI.hbox(self, 4)
	var dc := EUI.card(bot, Vector2(DETAIL_W, BOTTOM_H))
	d_empty = EUI.note(dc, "No companies yet.")
	d_box = EUI.vbox(dc, 1)
	var nh := EUI.hbox(d_box, 4)
	d_name = EUI.heading(nh, "")
	d_name.clip_text = true
	d_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	d_name.mouse_filter = Control.MOUSE_FILTER_PASS   # lane v021-govfix G10: the full name on hover when trimmed
	GameTheme.set_min(d_name, Vector2(170, 0))
	d_sub = EUI.cell(nh, "", 104)
	d_sub.add_theme_color_override(&"font_color", EUI.MUTED)
	d_status = _line(d_box)
	d_staff = _line(d_box)
	d_profit = _line(d_box)
	d_money = _line(d_box)
	d_owner = _line(d_box)
	d_ctl = EUI.hbox(d_box, 2)
	d_ctl.name = "StateFirmCtl"
	EUI.cell(d_ctl, "Jobs", 26)
	jobs_st = _stepper(d_ctl, 30, "JobsStepper")
	jobs_st.changed.connect(func(v): _order("jobs", v))
	jobs_auto = _auto_btn(d_ctl, "JobsAuto", "jobs")
	var gap := EUI.cell(d_ctl, "", 6)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	EUI.cell(d_ctl, "Pay", 20)
	pay_st = _stepper(d_ctl, 34, "PayStepper")
	pay_st.changed.connect(func(v): _order("pay", v))
	pay_auto = _auto_btn(d_ctl, "PayAuto", "pay")
	var ar := EUI.hbox(d_box, 4)
	nat_btn = EUI.button(ar, "Nationalise")
	nat_btn.name = "Nationalise"
	nat_btn.pressed.connect(_nationalise)
	priv_btn = EUI.button(ar, "Sell it")
	priv_btn.name = "PrivatiseFirm"
	priv_btn.pressed.connect(_privatise_selected)
	ctl_btn = EUI.button(ar, "Jobs & pay")
	ctl_btn.name = "StateCtlLocked"
	ctl_btn.disabled = true
	d_note = EUI.cell(ar, "", 120)
	d_note.add_theme_color_override(&"font_color", EUI.MUTED)

	var rc := EUI.card(bot, Vector2(0, BOTTOM_H))
	(rc.get_parent() as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var vr := EUI.hbox(rc, 2)
	for v in [["public", "Public jobs"], ["sectors", "Jobs by sector"], ["crew", "Freight crew"]]:
		var b := EUI.button(vr, String(v[1]))
		b.name = "View_" + String(v[0])
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var vid: String = v[0]
		b.pressed.connect(func(): _show_view(vid))
		view_btns[v[0]] = b
	view_btns.public.tooltip_text = "Government jobs paid from the treasury. Those that make goods can be sold."
	view_btns.sectors.tooltip_text = "Where people work: companies and public jobs, by sector."
	view_btns.crew.tooltip_text = "Crew jobs on your freight vessels, at each vessel's home port. A vessel leaves port only with its whole crew."
	side_list = EUI.scroll(rc, Vector2(0, SIDE_H))
	_mark_sort()
	_show_view("public")

func short_lists() -> Array:
	return [[rows_box, 0, ROWS_H]]

## A jobs / pay stepper on the detail card.
func _stepper(parent: Control, plaque_w: int, nm: String):
	var st = EconStepper.new()
	st.name = nm
	parent.add_child(st)
	st.set_plaque_width(plaque_w)
	return st

func _auto_btn(parent: Control, nm: String, what: String) -> Button:
	var b := EUI.button(parent, "Auto")
	b.name = nm
	b.toggle_mode = true
	b.pressed.connect(func(): _order(what, -1 if what == "jobs" else 0))
	return b

## A detail line (clipped to the card).
func _line(parent: Control) -> Label:
	var l := EUI.cell(parent, "", DETAIL_W - 14)
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	return l

# --- Update -----------------------------------------------------------------------------------------------------

func update(s: Dictionary) -> void:
	_market(s)
	_rows()
	_detail()
	_side()

func _market(s: Dictionary) -> void:
	var hh: Dictionary = s.get("hh", {})
	var lab: Dictionary = s.get("labor", {})
	var gov: Dictionary = s.get("gov", {})
	var lf_c = hh.get("lf", [])
	var emp_c = hh.get("emp", [])
	var lf := _sum(lf_c, 3)
	var emp := _sum(emp_c, 3)
	var un := maxi(0, lf - emp)
	var u_bp := int((s.get("ind", {}) as Dictionary).get("u_bp", un * 10000 / maxi(1, lf)))
	var vac_c = lab.get("vac", [])
	var pub_c = lab.get("public", [])
	var w = lab.get("wage", [])
	var pw = gov.get("pub_wage", [])
	_put(jm.lf, "Labour force %s" % EUI.num(lf), "People who want a job.\n%s" % _by_class(lf_c))
	_put(jm.emp, "Employed %s" % EUI.num(emp), "Working in companies and public jobs.\n%s" % _by_class(emp_c))
	_put(jm.unemp, "Unemployed %s (%s)" % [EUI.num(un), EUI.pct(u_bp)],
		"Looking for work. Benefit: %s a day each%s." % [money(int(gov.get("benefit", 0))),
			(", minimum wage " + money(int(gov.get("min_wage", 0)))) if int(gov.get("min_wage", 0)) > 0 else ", no minimum wage"])
	(jm.unemp as Label).add_theme_color_override(&"font_color", EUI.BAD if u_bp >= 800 else (EUI.GOOD if u_bp < 400 else P.UI_TEXT))
	_put(jm.vac, "Vacancies %s" % EUI.num(_sum(vac_c)),
		"Jobs companies are trying to fill.\n%s\nVacancies while people are unemployed = the wrong skills or too low a wage." % _by_class(vac_c))
	# lane v021-govfix G5: the header counts filled public jobs (labor), the rows list each building's posts: say both
	var posts := 0
	for row in gov.get("pub_jobs", []):
		posts += _at(row, 2) + _at(row, 3) + _at(row, 4)
	_put(jm.pub, "Public jobs %s of %s" % [EUI.num(_sum(pub_c)), EUI.num(posts)],
		("Jobs in government buildings, paid from the treasury: %s filled of the %s posts the public buildings list " +
		"below.\n%s\nPublic wage a day: %s.") % [EUI.num(_sum(pub_c)), EUI.num(posts), _by_class(pub_c), _wages(pw)])
	var f: Dictionary = s.get("firms", {})
	var st = f.get("status", [])
	var cnt := [0, 0, 0, 0, 0, 0]
	for v in st:
		if int(v) >= 0 and int(v) < cnt.size():
			cnt[int(v)] += 1
	# lane ui-words: the number counts the rows of the table below (_rows lists every firm that is not FS_FREE)
	_put(jm.firms, "Companies %d" % firm_rows(f).size(),
		"Every company in the list below: %d open for business, %d still building, %d shut for now, %d short of money, %d closing down." % [
			cnt[DE.FS_ACTIVE], cnt[DE.FS_BUILDING], cnt[DE.FS_MOTHBALL], cnt[DE.FS_DISTRESS], cnt[DE.FS_LIQUIDATING]])
	_put(jm.wage, "Wages a day: labour %s, skilled %s, professional %s" % [_coins(_at(w, 0)), _coins(_at(w, 1)), _coins(_at(w, 2))],
		"The market wage companies pay to hire, by class (moves with vacancies and unemployment).\nPublic wage: %s." % _wages(pw))
	_put(jm.flow, "Hires %s a week, quits %s" % [EUI.num(_sum(lab.get("hire_w", []))), EUI.num(_sum(lab.get("quit_w", [])))],
		"People hired and people quitting over about the last week (a fading count).\nMany quits = workers leaving for better pay.")
	var sym := EUI.sym(s)
	_put(jm.cur, ("money in " + sym) if sym != "" else "", "")

func _put(l: Label, text: String, tip: String) -> void:
	l.text = text
	l.tooltip_text = tip

func _by_class(a) -> String:
	return "Labour %s, skilled %s, professional %s" % [EUI.num(_at(a, 0)), EUI.num(_at(a, 1)), EUI.num(_at(a, 2))]

func _wages(a) -> String:
	return "labour %s, skilled %s, professional %s" % [money(_at(a, 0)), money(_at(a, 1)), money(_at(a, 2))]

static func _at(a, i: int) -> int:
	return int(a[i]) if i < a.size() else 0

## Sum of the first n entries (all when n < 0).
static func _sum(a, n: int = -1) -> int:
	var t := 0
	for i in (a.size() if n < 0 else mini(n, a.size())):
		t += int(a[i])
	return t

## Money without the symbol, for table cells ("17.50", "12.4k").
static func _coins(mills: int) -> String:
	return EUI.money_short({}, mills)

## Whole coins without the symbol ("84", "7,159", "14.4k").
static func _whole(mills: int) -> String:
	return EUI.short(mills / DE.MILLS)

## Profit last quarter for the table: "-" when none closed yet (0, e.g. a firm still building), like the detail.
## v0.2.0 QA nit 4: a bare "0" on every building firm read as a broken column next to the detail's figure.
static func _profit_cell(mills: int) -> String:
	if mills == 0:
		return "-"
	return ("+" if mills > 0 else "") + (_whole(mills) if absi(mills) >= DE.MILLS else _coins(mills))

static func _col(f: Dictionary, col: String, i: int) -> int:
	var a = f.get(col, [])
	return int(a[i]) if i < a.size() else 0

# --- Company table ----------------------------------------------------------------------------------------------

## The header stays on a phone: its buttons sort the companies.
func phone_tables() -> Array:
	return [{"rows": row_btns.values().map(func(b): return b.get_child(0)), "line": true,
		"caps": ["**", "Sector", "*", "Level", "Staff", "Wage", "Profit", "Cash", "Debt", "", "Owner"]}]

func _sort_by(key: String) -> void:
	if key == sort_key:
		sort_desc = not sort_desc
	else:
		sort_key = key
		sort_desc = key in DESC_FIRST
	_mark_sort()
	_rows()
	var dir := ("high to low" if sort_desc else "low to high") if key in DESC_FIRST else ("Z to A" if sort_desc else "A to Z")
	refit()
	status("Companies sorted by %s, %s." % [_head_text(key).to_lower(), dir])

func _head_text(key: String) -> String:
	for c in COLS:
		if c[0] == key:
			return String(c[1])
	return key

func _mark_sort() -> void:
	for k in head_btns:
		(head_btns[k] as Button).set_pressed_no_signal(k == sort_key)

func _key(f: Dictionary, i: int):
	match sort_key:
		"name":
			return _name(f, i).to_lower()
		"sector":
			return EUI.sector_name(_col(f, "kind", i))
		"status":
			return _col(f, "status", i)
		"level":
			return _col(f, "level", i)
		"workers":
			return _col(f, "workers", i)
		"wage":
			return _col(f, "wage", i)
		"profit":
			return _col(f, "profit_q", i)
		"cash":
			return _col(f, "cash", i)
		"debt":
			return _col(f, "debt", i)
		_:
			return 20000 if _col(f, "state", i) == 1 else _col(f, "gov_bp", i) * 2 + (1 if _col(f, "listed", i) != 0 else 0)

func _name(f: Dictionary, i: int) -> String:
	var names = f.get("name", [])
	if i < names.size() and String(names[i]) != "":
		return String(names[i])
	return "%s #%d" % [EUI.sector_name(_col(f, "kind", i)), _col(f, "fid", i)]

## The table's companies (indexes into the firms columns): every slot in use. The header counts the same list.
static func firm_rows(f: Dictionary) -> Array:
	var out: Array = []
	for i in f.get("fid", []).size():
		if _col(f, "status", i) != DE.FS_FREE:
			out.append(i)
	return out

func _rows() -> void:
	if rows_box == null:
		return
	EUI.clear(rows_box)
	row_btns.clear()
	_group = ButtonGroup.new()
	var f: Dictionary = snap.get("firms", {})
	var fids = f.get("fid", [])
	var order := firm_rows(f)
	var keys := {}
	for i in order:
		keys[i] = _key(f, i)
	var desc := sort_desc
	order.sort_custom(func(a, b):
		if keys[a] == keys[b]:
			return int(fids[a]) < int(fids[b])
		return keys[a] > keys[b] if desc else keys[a] < keys[b])
	var found := false
	for i in order:
		if int(fids[i]) == sel_fid:
			found = true
	if not found:
		sel_fid = int(fids[order[0]]) if not order.is_empty() else -1
	if order.is_empty():
		var l := EUI.note(rows_box, "No companies yet: they open on their own when people want something nobody sells.")
		l.clip_text = true
		return
	for i in order:
		_row(f, i)

func _row(f: Dictionary, i: int) -> void:
	var fid := _col(f, "fid", i)
	var b := Button.new()
	b.name = "Firm_%d" % fid
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.button_group = _group
	for k in [&"normal", &"focus", &"disabled"]:
		b.add_theme_stylebox_override(k, _sb_empty)
	b.add_theme_stylebox_override(&"hover", _sb_hover)
	b.add_theme_stylebox_override(&"pressed", _sb_sel)
	b.add_theme_stylebox_override(&"hover_pressed", _sb_sel)
	GameTheme.set_min(b, Vector2(ROW_W, ROW_H))
	rows_box.add_child(b)
	b.set_pressed_no_signal(fid == sel_fid)
	b.pressed.connect(func(): _select(fid))
	b.tooltip_text = _name(f, i)   # govfix2 G10: a long name ends in "..." in its column; the row's hover shows it whole
	row_btns[fid] = b
	var h := EUI.hbox(b, COL_SEP)
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var st := _col(f, "status", i)
	var profit := _col(f, "profit_q", i)
	var debt := _col(f, "debt", i)
	var vals := [_name(f, i), EUI.sector_name(_col(f, "kind", i)), _status_name(st), str(_col(f, "level", i)),
		EUI.num(_col(f, "workers", i)), _coins(_col(f, "wage", i)), _profit_cell(profit),
		_whole(_col(f, "cash", i)), _whole(debt) if debt != 0 else "-", _owner_short(f, i)]
	for c in COLS.size():
		var right: bool = c >= 3 and c <= 8
		var w := int(COLS[c][2])
		if String(COLS[c][0]) == "owner":   # Debt ends right before it: a gap inside the column, so "899" and "Private" read apart
			var gap := EUI.cell(h, "", OWNER_GAP - COL_SEP)
			gap.name = "OwnerGap"
			w -= OWNER_GAP
		var l := EUI.cell(h, String(vals[c]), w, right)
		match String(COLS[c][0]):
			"status":
				l.add_theme_color_override(&"font_color", _status_col(st))
			"profit":
				l.add_theme_color_override(&"font_color", EUI.trend_color(profit))
			"cash":
				if _col(f, "cash", i) < 0:
					l.add_theme_color_override(&"font_color", EUI.BAD)
			"owner":
				if _col(f, "state", i) == 1:
					l.add_theme_color_override(&"font_color", P.BRASS[0])

static func _status_name(st: int) -> String:
	return String(EUI.STATUS_NAMES[st]) if st >= 0 and st < EUI.STATUS_NAMES.size() else "?"

static func _status_col(st: int) -> Color:
	match st:
		DE.FS_ACTIVE:
			return EUI.GOOD
		DE.FS_DISTRESS, DE.FS_LIQUIDATING:
			return EUI.BAD
		DE.FS_MOTHBALL, DE.FS_FREE:
			return EUI.MUTED
	return P.UI_TEXT

func _owner_short(f: Dictionary, i: int) -> String:
	if _col(f, "state", i) == 1:
		return "State"
	var bp := _col(f, "gov_bp", i)
	if bp > 0:
		return "Gov " + EUI.pct(bp)
	return "Listed" if _col(f, "listed", i) != 0 else "Private"

func _select(fid: int) -> void:
	sel_fid = fid
	for k in row_btns:
		(row_btns[k] as Button).set_pressed_no_signal(int(k) == fid)
	_detail()

# --- Detail card ------------------------------------------------------------------------------------------------

func _detail() -> void:
	var f: Dictionary = snap.get("firms", {})
	var i := EUI.firm_row(snap, sel_fid) if sel_fid >= 0 else -1
	d_box.visible = i >= 0
	d_empty.visible = i < 0
	if i < 0:
		return
	var st := _col(f, "status", i)
	var state := _col(f, "state", i) == 1
	var bldg := _col(f, "bldg", i) if f.has("bldg") else -1
	d_name.text = _name(f, i)
	d_name.tooltip_text = d_name.text
	d_sub.text = "%s, level %d" % [EUI.sector_name(_col(f, "kind", i)), _col(f, "level", i)]
	d_status.text = "Status: %s" % _status_name(st)
	if state:
		d_status.text += ", owned by the state" + ((" (public building #%d)" % bldg) if bldg >= 0 else "")
	d_status.add_theme_color_override(&"font_color", _status_col(st))
	d_status.tooltip_text = String(TIPS.status)
	var wage := _col(f, "wage", i)
	var mkt := _col(f, "wage_mkt", i)
	var vs := (" (%s of market)" % EUI.pct(wage * DE.BP / mkt)) if mkt > 0 and wage > 0 else ""
	if f.has("want"):
		d_staff.text = "%s, %s a day%s" % [staff_words(_col(f, "workers", i), _col(f, "want", i)), money(wage), vs]
	else:
		d_staff.text = "Staff %s at %s a day%s" % [EUI.num(_col(f, "workers", i)), money(wage), vs]
	d_staff.tooltip_text = ("People working there of the posts it has open, and one worker's day wage against the " +
		"market wage for the same mix of workers.")
	var profit := _col(f, "profit_q", i)
	d_profit.text = ("Profit last quarter %s" % EUI.money_signed(snap, profit)) if profit != 0 else "Profit last quarter: none yet"
	d_profit.add_theme_color_override(&"font_color", EUI.trend_color(profit))
	d_money.text = "Cash %s, debt %s, payroll %s a day" % [money(_col(f, "cash", i)), money(_col(f, "debt", i)),
		money(_col(f, "payroll", i))]
	var bp := _col(f, "gov_bp", i)
	var listed := _col(f, "listed", i) != 0
	var live := st != DE.FS_FREE and st != DE.FS_LIQUIDATING and st != DE.FS_BUILDING
	d_owner.visible = not state
	d_ctl.visible = state
	if state:
		_ctl(f, i, live)
	if state:
		d_owner.text = "Owned by the state" + ((", public building #%d" % bldg) if bldg >= 0 else "")
	elif bp > 0:
		d_owner.text = "Private; the state holds %s%s" % [EUI.pct(bp), ", listed" if listed else ""]
	else:
		d_owner.text = "Private" + (", listed on the exchange" if listed else "")
	nat_btn.visible = not state and st != DE.FS_FREE and st != DE.FS_LIQUIDATING
	# lane v021-govfix G4: every state company offers Privatise (a public building's company sells the building; any
	# other sells the state's stake back at fair value). A listed one's state shares sell on the Exchange page.
	priv_btn.visible = state and st != DE.FS_FREE and st != DE.FS_LIQUIDATING
	priv_btn.disabled = bldg < 0 and listed
	ctl_btn.visible = not state and st != DE.FS_FREE and st != DE.FS_LIQUIDATING
	if bp > 0:
		ctl_btn.tooltip_text = ("The state holds only %s of %s, so its board sets its jobs and pay. Nationalise it to " +
			"own all of it; then you can set them here.") % [EUI.pct(bp), d_name.text]
	else:
		ctl_btn.tooltip_text = ("%s is private: its owners set its jobs and pay. Nationalise it to set them " +
			"yourself.") % d_name.text
	# v021-statefirm: the promise is real again (the detail card's Jobs and Pay controls)
	nat_btn.tooltip_text = ("The state buys out %s's private owners at its fair value plus 15%%. Its profits then go to " +
		"the treasury; it keeps running as a company with its own jobs and wages, which you can then set here.") % d_name.text
	if bldg >= 0:
		priv_btn.tooltip_text = ("Sell %s to private owners. The treasury gets the price; the jobs stay, and your jobs " +
			"and pay settings go back to Auto.") % d_name.text
	elif listed:
		priv_btn.tooltip_text = "%s is listed: sell the state's shares on the Exchange page." % d_name.text
	else:
		priv_btn.tooltip_text = ("Sell the state's stake in %s back to private owners at its fair value. The treasury " +
			"gets the price; the company and its workers stay, and your jobs and pay settings go back to Auto (its " +
			"owners set them).") % d_name.text
	if nat_btn.visible:
		d_note.text = "state buys them out"
	elif priv_btn.visible:
		d_note.text = "sell to private owners"
	elif st == DE.FS_LIQUIDATING:
		d_note.text = "being wound up"
	else:
		d_note.text = "state company"

## The Jobs / Pay row of a state company: the player's order, else (Auto) what the company does now.
func _ctl(f: Dictionary, i: int, live: bool) -> void:
	var oj := _col(f, "ov_jobs", i) if f.has("ov_jobs") else -1
	var op := _col(f, "ov_pay", i)
	var jmax := maxi(1, _col(f, "jmax", i))
	var want := _col(f, "want", i) if f.has("want") else _col(f, "workers", i)
	var mkt := _col(f, "wage_mkt", i)
	var now_bp := _col(f, "wage", i) * DE.BP / mkt if mkt > 0 else DE.BP
	now_bp = clampi((now_bp + CE.STATE_PAY_STEP / 2) / CE.STATE_PAY_STEP * CE.STATE_PAY_STEP, CE.STATE_PAY_MIN, CE.STATE_PAY_MAX)
	for what in ["jobs", "pay"]:
		var s: Array = _sent.get(what, [])
		if s.is_empty():
			continue
		var have := oj if what == "jobs" else op
		if int(s[0]) != sel_fid or have == int(s[1]) or updates - int(s[2]) > SENT_UPDATES:
			_sent.erase(what)
		elif what == "jobs":
			oj = int(s[1])
		else:
			op = int(s[1])
	jobs_st.setup(oj if oj >= 0 else mini(want, jmax), 1, 0, jmax, func(v): return EUI.num(v))
	pay_st.setup(op if op > 0 else now_bp, CE.STATE_PAY_STEP, CE.STATE_PAY_MIN, CE.STATE_PAY_MAX, func(v): return EUI.pct(v))
	jobs_auto.set_pressed_no_signal(oj < 0)
	pay_auto.set_pressed_no_signal(op <= 0)
	jobs_auto.disabled = oj < 0 or not live
	pay_auto.disabled = op <= 0 or not live
	if not live:
		jobs_st.set_disabled(true)
		pay_st.set_disabled(true)
	for c in [jobs_st.plaque, pay_st.plaque]:
		(c as Label).remove_theme_color_override(&"font_color")
	if oj < 0:
		jobs_st.plaque.add_theme_color_override(&"font_color", EUI.MUTED)
	if op <= 0:
		pay_st.plaque.add_theme_color_override(&"font_color", EUI.MUTED)
	var jt := ("Posts it keeps open (most at its size: %s). Auto: it hires for what it sells; the number shown is what " +
		"it wants now. -/+ sets them yourself (Shift = 10); they stay yours until you press Auto. Extra staff are paid " +
		"even with no work for them. ") % EUI.num(jmax)
	var pt := ("Its pay against the market wage, in 5%% steps from 90%% to 200%%. Auto: it sets its own pay (now about " +
		"%s). Higher pay fills posts faster and costs more; never below the minimum wage. It stays yours until you press " +
		"Auto. ") % EUI.pct(now_bp)
	jobs_st.tooltip_text = jt + TIP_MONEY
	jobs_st.minus.tooltip_text = jt + TIP_MONEY
	jobs_st.plus.tooltip_text = jt + TIP_MONEY
	pay_st.minus.tooltip_text = pt + TIP_MONEY
	pay_st.plus.tooltip_text = pt + TIP_MONEY
	jobs_auto.tooltip_text = "Auto: the company sets its own jobs again." if oj >= 0 else "Auto: the company sets its own jobs."
	pay_auto.tooltip_text = "Auto: the company sets its own pay again." if op > 0 else "Auto: the company sets its own pay."

## Send the player's jobs (-1 = Auto) or pay (0 = Auto) order for the selected company.
func _order(what: String, v: int) -> void:
	if sel_fid < 0:
		return
	var nm := EUI.firm_name(snap, sel_fid)
	_sent[what] = [sel_fid, v, updates]
	var msg := ""
	if what == "jobs":
		msg = ("%s: jobs back to Auto." % nm) if v < 0 else ("%s: %s posts." % [nm, EUI.num(v)])
	else:
		msg = ("%s: pay back to Auto." % nm) if v <= 0 else ("%s: pay %s of the market wage." % [nm, EUI.pct(v)])
	_act(CE.set_state_firm(tick(), sel_fid, what, v), msg)
	_detail()

func _nationalise() -> void:
	if sel_fid < 0:
		return
	var nm := EUI.firm_name(snap, sel_fid)
	_act(CE.nationalize(tick(), sel_fid), "Nationalising %s." % nm)

func _privatise_selected() -> void:
	if sel_fid < 0:
		return
	var f: Dictionary = snap.get("firms", {})
	var b := EUI.firm_col(snap, sel_fid, "bldg") if f.has("bldg") else -1
	var nm := EUI.firm_name(snap, sel_fid)
	if b >= 0:
		_act(CE.privatize(tick(), b), "Selling %s to private owners." % nm)
	else:
		_act(CE.privatize_firm(tick(), sel_fid), "Selling the state's stake in %s to private owners." % nm)   # G4

func _act(cmd: Dictionary, msg: String) -> void:
	var free := owner_of(cmd).is_empty()
	send(cmd)
	if free:
		status(msg)

# --- Right card: public buildings / jobs by sector ----------------------------------------------------------------

func _show_view(id: String) -> void:
	view = id
	for k in view_btns:
		(view_btns[k] as Button).set_pressed_no_signal(k == id)
	_side()
	refit()

func _pub_jobs() -> Array:
	var gov: Dictionary = snap.get("gov", {})
	return gov.get("pub_jobs", [])

func _side() -> void:
	if side_list == null:
		return
	EUI.clear(side_list)
	priv_btns.clear()
	if view == "public":
		_public_list()
	elif view == "crew":
		_crew_list()
	else:
		_sector_list()

## v023-freight4: the freight crew jobs board: one row per freight vessel (its home port, crew hired of needed, who
## pays). The town hires idle grown-ups onto a crew when the vessel next tries to sail.
func _crew_list() -> void:
	var rows: Array = screen.source.crew_rows() if screen != null and screen.source != null and \
		screen.source.has_method("crew_rows") else []
	if rows.is_empty():
		var l := EUI.note(side_list, "No freight crew jobs yet: they open when a barge, cargo ship or cargo plane runs a line after the charter.")
		l.clip_text = true
		return
	var w = (snap.get("labor", {}) as Dictionary).get("wage", [])
	for r in rows:
		var h := EUI.hbox(side_list, 2)
		h.name = "Crew_%d" % int(r.v)
		var nl := EUI.cell(h, "%s crew, %s" % [String(r.name), String(r.port)], 150)
		nl.mouse_filter = Control.MOUSE_FILTER_PASS
		nl.tooltip_text = ("%s #%d, based at %s. Needs %d crew; paid %s a day each by %s.") % [String(r.name), int(r.v),
			String(r.port), int(r.need), money(_at(w, 0)), String(r.payer)]
		var full: bool = int(r.have) >= int(r.need)
		var jl := EUI.cell(h, "%d of %d hired" % [int(r.have), int(r.need)], 90)
		jl.mouse_filter = Control.MOUSE_FILTER_PASS
		jl.add_theme_color_override(&"font_color", P.UI_TEXT if full else EUI.BAD)
		jl.tooltip_text = "Crew complete: it can leave." if full else "Short of crew: it waits at its home port until the town has free hands."

const CREW_NAME := "Camp crew"

## A public-jobs row's name: its sector ("Farm #12"), else the host building's own name, the supply crate being the
## camp crew (ECON_CONTRACT 10 item 4: the charter books every adult without a workplace there), else "Building #id".
func _pub_name(bldg: int, si: int) -> String:
	if si >= 0 and si < DE.SECTORS.size():
		return "%s #%d" % [EUI.sector_name(si), bldg]
	var k: String = screen.source.building_kind(bldg) if screen != null and screen.source != null else ""
	if k == "crate":
		return CREW_NAME
	if k != "":
		var nm: String = screen.source.building_name(bldg)
		if nm != "":
			return "%s #%d" % [nm, bldg]
	return "Building #%d" % bldg

func _public_list() -> void:
	var pj := _pub_jobs()
	if pj.is_empty():
		var l := EUI.note(side_list, "No public buildings with jobs yet.")
		l.clip_text = true
		return
	var gov: Dictionary = snap.get("gov", {})
	var pw = gov.get("pub_wage", [])
	for row in pj:
		var r = row
		var bldg := int(r[0]) if r.size() > 0 else -1
		var si := int(r[1]) if r.size() > 1 else -1
		var n := [_at(r, 2), _at(r, 3), _at(r, 4)]
		var jobs: int = n[0] + n[1] + n[2]
		var cost: int = n[0] * _at(pw, 0) + n[1] * _at(pw, 1) + n[2] * _at(pw, 2)
		var nm := _pub_name(bldg, si)
		var h := EUI.hbox(side_list, 2)
		var nl := EUI.cell(h, nm, 116)
		nl.mouse_filter = Control.MOUSE_FILTER_PASS
		nl.tooltip_text = "Public building #%d.\nJobs: labour %d, skilled %d, professional %d." % [bldg, n[0], n[1], n[2]]
		if nm == CREW_NAME:
			nl.tooltip_text = ("The camp crew: the works crew members with no public building of their own (haulers, " +
				"builders, crews), booked to the supply crate. With the jobs economy on, every public building's jobs follow " +
				"the works crew at each sunrise (each member counts as %d jobs), so hiring and firing on the Works crew tab " +
				"changes them.\nJobs: labour %d, skilled %d, professional %d.") % [HostColony.ECON_SCALE, n[0], n[1], n[2]]
		var jl := EUI.cell(h, "%d jobs, %s/d" % [jobs, _whole(cost)], 84)
		jl.mouse_filter = Control.MOUSE_FILTER_PASS
		jl.tooltip_text = "%d jobs cost the treasury %s a day in public wages." % [jobs, money(cost)]
		EUI.spacer(h)
		var b := EUI.button(h, "Sell it")
		b.name = "Privatise_%d" % bldg
		b.tooltip_text = "Sell %s as a new private company. The treasury gets the price; its workers move to the company payroll." % nm
		var bid := bldg
		b.pressed.connect(func(): _act(CE.privatize(tick(), bid), "Selling %s to private owners." % nm))
		b.disabled = bldg < 0 or si < 0
		if si < 0:
			b.tooltip_text = "Only a public workplace with a trade (a farm, a mill...) can be sold as a company."
		priv_btns[bldg] = b

func _sector_list() -> void:
	var f: Dictionary = snap.get("firms", {})
	var kinds = f.get("kind", [])
	var priv := {}
	var pub := {}
	for i in kinds.size():
		if _col(f, "status", i) == DE.FS_FREE:
			continue
		var si := int(kinds[i])
		priv[si] = int(priv.get(si, 0)) + _col(f, "workers", i)
	for row in _pub_jobs():
		var r = row
		var si := _at(r, 1)
		pub[si] = int(pub.get(si, 0)) + _at(r, 2) + _at(r, 3) + _at(r, 4)
	var all := {}
	for k in priv:
		all[k] = true
	for k in pub:
		all[k] = true
	var order: Array = all.keys()
	var tot := {}
	var top := 1
	for k in order:
		tot[k] = int(priv.get(k, 0)) + int(pub.get(k, 0))
		top = maxi(top, int(tot[k]))
	order.sort_custom(func(a, b): return tot[a] > tot[b] if tot[a] != tot[b] else int(a) < int(b))
	if order.is_empty():
		var l := EUI.note(side_list, "Nobody works anywhere yet.")
		l.clip_text = true
		return
	for k in order:
		var si := int(k)
		var h := EUI.hbox(side_list, 3)
		EUI.cell(h, EUI.sector_name(si) if si >= 0 else "Other public", 72)
		var bar := EUI.bar(h, 104)
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar.max_value = top
		bar.value = int(tot[k])
		var pv := int(pub.get(k, 0))
		bar.tooltip_text = "%s: %d in companies, %d in public jobs." % [EUI.sector_name(si), int(priv.get(k, 0)), pv]
		EUI.cell(h, EUI.num(int(tot[k])), 36, true)
		var pl := EUI.cell(h, ("%d public" % pv) if pv > 0 else "", 52)
		pl.add_theme_color_override(&"font_color", EUI.MUTED)

# --- Test hooks (scene_test_econ_ui_every_control_emits_its_command) ---------------------------------------------

func test_actions() -> Array:
	var fk: Dictionary = load("res://tools/econ_ui_fake.gd").make("boom")
	var f: Dictionary = fk.firms
	var priv_fid := -1
	var state_fid := -1
	var state_bldg := -1
	for i in (f.fid as Array).size():
		if priv_fid < 0 and int(f.state[i]) == 0 and int(f.status[i]) == DE.FS_ACTIVE:
			priv_fid = int(f.fid[i])
		if state_fid < 0 and int(f.state[i]) == 1 and int(f.bldg[i]) >= 0:
			state_fid = int(f.fid[i])
			state_bldg = int(f.bldg[i])
	var pj: Array = fk.gov.pub_jobs
	var bldg := int(pj[0][0])
	return [
		{"name": "nationalise", "scenario": "boom", "do": func(): _t_firm(priv_fid, nat_btn),
			"expect": [{"type": "econ_nationalize", "fid": priv_fid}]},
		{"name": "privatise a state company", "scenario": "boom", "do": func(): _t_firm(state_fid, priv_btn),
			"expect": [{"type": "econ_privatize", "bldg": state_bldg}]},
		{"name": "privatise a public building", "scenario": "boom", "do": func(): _t_pub(bldg),
			"expect": [{"type": "econ_privatize", "bldg": bldg}]},
		{"name": "state company: more posts", "scenario": "boom", "do": func(): _t_ctl(state_fid, "jobs", 1),
			"expect": [{"type": "econ_set_state_firm", "fid": state_fid, "what": "jobs"}]},
		{"name": "state company: pay up 5%", "scenario": "boom", "do": func(): _t_ctl(state_fid, "pay", 1),
			"expect": [{"type": "econ_set_state_firm", "fid": state_fid, "what": "pay"}]},
		{"name": "private company: jobs & pay locked", "scenario": "boom", "do": func(): _t_firm(priv_fid, ctl_btn),
			"expect": []},
		{"name": "sort by profit sends nothing", "scenario": "crash", "do": func(): (head_btns.profit as Button).pressed.emit(),
			"expect": []},
	]

func _t_firm(fid: int, btn: Button) -> void:
	var r: Button = row_btns.get(fid)
	if r != null:
		r.pressed.emit()
	if btn.visible:
		btn.pressed.emit()

func _t_ctl(fid: int, what: String, dir: int) -> void:
	var r: Button = row_btns.get(fid)
	if r != null:
		r.pressed.emit()
	var st = jobs_st if what == "jobs" else pay_st
	if d_ctl.visible:
		(st.plus if dir > 0 else st.minus).pressed.emit()

func _t_pub(bldg: int) -> void:
	(view_btns.public as Button).pressed.emit()
	var b: Button = priv_btns.get(bldg)
	if b != null:
		b.pressed.emit()

## Lane v024-simp: "Staff 7 of 8 posts"; more staff than posts reads "9 staff, 8 posts (1 over)", never "9 of 8". The sim
## lays the extra worker off the moment the posts drop (econ/labor.gd post); the firm's head count catches up at its next
## payroll (econ/firms.gd _payroll), so "over" lasts at most a day after a level or posts change.
static func staff_words(workers: int, posts: int) -> String:
	if workers > posts:
		return "%s staff, %s posts (%s over)" % [EUI.num(workers), EUI.num(posts), EUI.num(workers - posts)]
	return "Staff %s of %s posts" % [EUI.num(workers), EUI.num(posts)]
