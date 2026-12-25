extends "res://ui/econ/econ_page.gd"
## Overview page (lane econui): the economy at a glance. Eight headline plaques (treasury, GDP + growth,
## unemployment, inflation, average wage, interest rate, population, government debt), each with its value, a
## pixel trend arrow and change since the start of stats.hist, and a hover "why" (EUI.why_text of why(Ind)).
## Four pixel charts from stats.hist (GDP, unemployment, inflation + rate, treasury), the three latest headlines
## and one-line advisor hints worked out from the numbers. Read-only: no commands.
## Lane simp-b (simplicity review item 4): until EARLY_DAYS days of history exist the four charts (nearly empty lines)
## give way to a plain three-line summary: money, work, prices (and when the charts start).

const PixelFont = preload("res://ui/theme/pixel_font.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const FoodChain = preload("res://ui/econ/food_chain.gd")   # lane ui-words: what is missing between wheat and bread

const CHART_H := 86          # art px of each chart
const CHART_LEAST := 50
const CHART_H_3 := 76        # simp-a: with a third Advisor line the charts give up its 10 art px, so the page still fits
const PLAQUE_W := 149        # art px of each plaque (4 per row)
const PLAQUE_PAD := 14       # art px of the ResourceBar frame's left + right content margins (7 + 7)
const SUB_SEP := 4           # art px between the 2x value and the sub note
const EARLY_DAYS := 5        # simp-b: days of stats.hist before the charts replace the short summary
const EARLY_HEAD := "The first days, in short"

## Plaque keys in display order: [key, title, hist key, good_up (1 up good, -1 up bad, 0 neutral), Ind].
const PLAQUES := [
	["treasury", "Treasury", "treasury", 1, DE.Ind.TREASURY],
	["gdp", "GDP a year", "gdp_y", 1, DE.Ind.GDP_GROWTH_BP],
	["unemp", "Unemployment", "u_bp", -1, DE.Ind.U_BP],
	["infl", "Inflation", "infl_bp", -1, DE.Ind.INFL_BP],
	["wage", "Average wage", "wage_index", 1, DE.Ind.WAGE_INDEX],
	["rate", "Interest rate", "rate_bp", 0, DE.Ind.RATE_BP],
	["pop", "People", "pop", 1, DE.Ind.POP],     # simp-a: the top bar's count (set_people); citizens in the hover
	["debt", "Public debt", "gov_debt", -1, DE.Ind.GOV_DEBT],
]

var plaques := {}            # key -> {pc, arrow, chg, val, sub}
var charts := {}             # key -> EconChart
var chart_vals := {}         # key -> Label (latest value in the chart title)
const NEWS_W := 400          # art px of a line of a Latest story
var news_rows: Array = []    # [{row, when, text}]
var news_box: Control        # the frame round them
var news_art := NEWS_W       # where a story is broken by hand; 0 on an upright phone: it breaks where the window ends
var advice: Array = []       # 3 Labels: two warnings, the third only for the hidden-Freight line (simp-a)
var people := -1             # lane simp-a: the top bar's people count (econ_screen sets it; -1 = not given)
var chart_row: Control       # simp-b: the four charts (hidden while early)
var early_box: Control       # simp-b: the short summary's card (shown while early)
var early_lines: Array = []  # its 3 Labels: money, work, prices

func build() -> void:
	GameTheme.set_sep(self, 3)
	# v021-simp-econ: the Advisor line comes first (it tells the player what to do), then the numbers.
	var ac := EUI.card(self)
	ac.get_parent().name = "Advisor"
	var ah := EUI.hbox(ac, 4)
	var av := EUI.vbox(ah, 1)
	var at := EUI.label(av, "Advisor")
	at.add_theme_color_override(&"font_color", P.BRASS[1])
	var al := EUI.vbox(ah, 1)
	al.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in 3:
		var l := EUI.cell(al, "", 60)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		advice.append(l)

	for r in 2:
		var row := EUI.hbox(self, 4)
		for i in 4:
			_plaque(row, PLAQUES[r * 4 + i])

	var ec := EUI.card(self)
	early_box = ec.get_parent()
	early_box.name = "EarlySummary"
	var eh := EUI.label(ec, EARLY_HEAD)
	eh.add_theme_color_override(&"font_color", P.BRASS[1])
	for i in 3:
		var l := EUI.label(ec, "")
		l.name = "Early%d" % i
		early_lines.append(l)
	early_box.visible = false
	var crow := EUI.hbox(self, 4)
	chart_row = crow
	_chart(crow, "gdp", "GDP a year", [])
	_chart(crow, "unemp", "Unemployment", [])
	_chart(crow, "infl", "Inflation", [["rate", EconChart.LINE_BRASS]])
	_chart(crow, "treasury", "Treasury", [])

	var bottom := EUI.hbox(self, 4)
	var lc := EUI.card(bottom)
	news_box = lc.get_parent()
	news_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lh := EUI.hbox(lc, 4)
	var side := EUI.vbox(lh, 1)
	EUI.heading(side, "Latest")
	var more := EUI.button(side, "All news", 15)
	more.name = "AllNews"
	more.tooltip_text = "Open the News page"
	more.pressed.connect(func():
		if screen != null:
			screen.show_page("news"))
	var lines := EUI.vbox(lh, 1)
	lines.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in 3:
		var row := EUI.hbox(lines, 4)
		row.mouse_filter = Control.MOUSE_FILTER_PASS
		var w := EUI.cell(row, "", 96)    # fs-fix-econ #8: "Year 1, day 12"
		w.add_theme_color_override(&"font_color", EUI.MUTED)
		w.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		var t := EUI.label(row, "")       # look-fix: a long story is broken by hand and takes an older one's line (_fit_news)
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		news_rows.append({"row": row, "when": w, "text": t})


## One headline plaque: [title ... arrow change] over [VALUE (2x) ... sub note].
func _plaque(parent: Control, def: Array) -> void:
	var v := EUI.card(parent, Vector2(PLAQUE_W, 0))
	var pc := v.get_parent() as PanelContainer
	pc.name = "Plaque_" + String(def[0])
	var top := EUI.hbox(v, 2)
	var name_l := EUI.label(top, String(def[1]))
	name_l.add_theme_color_override(&"font_color", EUI.MUTED)
	EUI.spacer(top)
	var arrow := Arrow.new()
	top.add_child(arrow)
	var chg := EUI.label(top, "")
	var bot := EUI.hbox(v, SUB_SEP)
	var val := EUI.hover_label(bot, "-")
	GameTheme.set_font(val, 2)
	val.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	var sub := EUI.cell(bot, "", 20, true)
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sub.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	sub.add_theme_color_override(&"font_color", EUI.MUTED)
	plaques[String(def[0])] = {"pc": pc, "arrow": arrow, "chg": chg, "val": val, "sub": sub}

## A chart with a title row ([title (+ extra series names)] ... [latest value]).
func _chart(parent: Control, key: String, ttl: String, extra: Array) -> void:
	var v := EUI.vbox(parent, 1)
	var head := EUI.hbox(v, 3)
	var t := EUI.label(head, ttl)
	t.add_theme_color_override(&"font_color", _chart_color(key))
	for e in extra:
		var x := EUI.label(head, "+ " + String(e[0]))
		x.add_theme_color_override(&"font_color", e[1])
	EUI.spacer(head)
	chart_vals[key] = EUI.label(head, "")
	var ch = EconChart.new()
	ch.name = "Chart_" + key
	ch.art_size = Vector2i(PLAQUE_W, CHART_H)
	ch.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	ch.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	v.add_child(ch)
	charts[key] = ch

func _chart_color(key: String) -> Color:
	match key:
		"unemp": return EconChart.LINE_RED
		"infl": return EconChart.LINE_TEAL
		"treasury": return EconChart.LINE_GREEN
	return EconChart.LINE_BRASS

# --- Update ----------------------------------------------------------------------------------------------------

## Lane simp-a (review item 6): the People plaque's value, the top bar's count (only the label changes; on change).
func set_people(n: int) -> void:
	if n == people:
		return
	people = n
	if plaques.has("pop"):
		var v: Label = plaques.pop.val
		if v.text != "" and v.text != EUI.num(n):
			v.text = EUI.num(n)

func update(s: Dictionary) -> void:
	var ind: Dictionary = s.get("ind", {})
	var hist: Dictionary = (s.get("stats", {}) as Dictionary).get("hist", {})
	var bank: Dictionary = s.get("bank", {})
	var rate := int(bank.get("rate_bp", ind.get("rate_bp", 0)))
	var out_of_work := _unemployed(s)
	var at_work := _sum(s, "hh", "emp")
	var bal_y := budget_balance_y(s)
	var days := hist_days(hist)
	var d0 := maxi(0, int(s.get("day", 0)) - days + 1)
	var since := (" since " + EUI.day_text(d0)) if days > 1 else ""

	# Treasury
	var tre := int(ind.get("treasury", 0))
	var pend := budget_pending(s)
	_fill(s, "treasury", money_short(tre), [] if pend else (["deficit"] if bal_y < 0 else (["surplus", "saving"] if bal_y > 0 else ["balanced", "even"])),
		_chg_rel(hist, "treasury"), ("Treasury %s. The budget a year shows once the first economy day ends." % money(tre)) if pend
			else "Treasury %s. The budget runs %s a year%s." % [money(tre),
			("a surplus of " + money(bal_y)) if bal_y >= 0 else ("a deficit of " + money(-bal_y)),
			(": at that pace the treasury lasts about %d days" % _days_left(tre, bal_y)) if bal_y < 0 else ""])
	# GDP: growth on the change line
	var gdp := int(ind.get("gdp_y", 0))
	var g := int(ind.get("gdp_growth_bp", 0))
	var gt: Array = gdp_card(s, gdp_day(_world(), s))
	_fill(s, "gdp", String(gt[0]), gt[1], gt[2], String(gt[3]))
	# Unemployment
	var u := int(ind.get("u_bp", 0))
	_fill(s, "unemp", EUI.pct(u), ["%s looking" % EUI.short(out_of_work)], _chg_pts(hist, "u_bp"),
		"Unemployment %s: %s of the %s citizens in the labour force (citizens who want a job) are looking for work." % [
			EUI.pct(u), EUI.num(out_of_work), EUI.num(_sum(s, "hh", "lf"))])
	# Inflation
	var inf := int(ind.get("infl_bp", 0))
	_fill(s, "infl", EUI.pct(inf), ["prices %s" % EUI.index_text(int(ind.get("cpi", DE.INDEX_BASE)))], _chg_pts(hist, "infl_bp"),
		"Inflation %s a year (price index %s, 100 at the charter)." % [EUI.pct(inf), EUI.index_text(int(ind.get("cpi", DE.INDEX_BASE)))])
	# Average wage (employment-weighted market wage)
	var aw := avg_wage(s)
	_fill(s, "wage", money(aw), ["a day"], _chg_rel(hist, "wage_index"),
		"Average wage %s a day (wage index %s). %s" % [money(aw), EUI.index_text(int(ind.get("wage_index", DE.INDEX_BASE))),
			_class_wages(s)])
	# Interest rate
	var gov_row := EUI.owner_row(s, "econ_set_rate")
	var mode := "auto" if bool(bank.get("auto", false)) else "manual"
	if not gov_row.is_empty():
		mode = "governor"
	_fill(s, "rate", EUI.pct(rate), [mode], _chg_pts(hist, "rate_bp"),
		"Interest rate %s (%s). Real rate after inflation: %s.%s" % [EUI.pct(rate),
			"auto: the bank follows inflation and jobs" if mode == "auto" else ("set by the central bank governor" if mode == "governor" else "set by you"),
			EUI.pct(rate - inf), "" if inf <= rate else " Inflation is above the rate: money is cheap."])
	# Population. Lane simp-a (review item 6): one number, "People" as the top bar counts them; the economy's citizens
	# (its own count of the same people) are the hover, and the share at work the note under it.
	var pop := int(ind.get("pop", _sum(s, "hh", "pop")))
	# Lane fs-fix-econ #8: the note was "N% at work" = citizens at work / all citizens (children, elders and owners
	# too), next to Unemployment's share of the labour force: 61% at work beside 14% unemployed read as a contradiction.
	# The note now names the economy's own count; the hover splits it into the labour force and the rest.
	var lf_n := _sum(s, "hh", "lf")
	_fill(s, "pop", EUI.num(people if people >= 0 else pop), ["in town = %s citizens" % EUI.short(pop), "= %s citizens" % EUI.short(pop)], [],
		("People: everyone in your town, as the top bar counts them. The economy counts the same people as %s citizens. Labour force (citizens who want a job): %s, "
		+ "of them %s at work and %s looking. The other %s are children, elders and owners. %s") % [
			EUI.num(pop), EUI.num(lf_n), EUI.num(at_work), EUI.num(out_of_work), EUI.num(maxi(0, pop - lf_n)), EUI.citizens_tip()])
	# Debt
	var debt := int(ind.get("gov_debt", 0))
	var dg := debt_gdp_now(ind)
	_fill(s, "debt", money_short(debt), [], _chg_rel(hist, "gov_debt"),
		("No borrowing: the treasury has %s. The state borrows when the treasury runs out, or when you press Borrow (Taxes & levers)." % money(tre))
			if debt <= 0 else "Government debt %s (%s of GDP). Interest: about %s a year." % [money(debt), EUI.pct(dg),
			money(debt_interest_y(s))])
	# Debt: the debt/GDP ratio takes the change line when there is no debt history (the 2x value leaves no room).
	var dp: Dictionary = plaques.debt
	if debt <= 0:      # v021-govborrow G6: say why the debt is 0
		(dp.chg as Label).text = _fit_line(["No borrowing: treasury %s" % money_short(tre), "No borrowing: %s" % money_short(tre), "No borrowing"],
			"Public debt")
		(dp.chg as Label).add_theme_color_override(&"font_color", EUI.MUTED)
		(dp.sub as Label).text = ""
		(dp.arrow as Arrow).set_dir(0, EUI.MUTED)
		(dp.arrow as Control).visible = false     # no change to show: a flat-arrow dash would read as a minus sign
	elif (dp.chg as Label).text == "":
		(dp.chg as Label).text = "%s of GDP" % EUI.pct(dg)
		(dp.chg as Label).add_theme_color_override(&"font_color", EUI.BAD if dg > 6000 else EUI.MUTED)
		(dp.arrow as Control).visible = false     # a level, not a change: "- 8.6% of GDP" read as negative
	else:
		(dp.arrow as Control).visible = true
		(dp.sub as Label).text = fit_sub((dp.val as Label).text, ["%s of GDP" % EUI.pct(dg), "%s GDP" % EUI.pct(dg)])
	(plaques.treasury.sub as Label).add_theme_color_override(&"font_color", EUI.BAD if bal_y < 0 else (EUI.GOOD if bal_y > 0 else EUI.MUTED))
	for k in plaques:
		(plaques[k].pc as Control).tooltip_text += ("\nChange%s." % since) if since != "" else ""

	var hints := advisor_hints(s)
	var ch_h := CHART_H_3 if hints.size() > 2 else CHART_H
	_set_charts(ch_h)
	_update_charts(s, hist)
	_update_early(s, days)
	_update_news(s)
	for i in advice.size():
		var l: Label = advice[i]
		l.text = String(hints[i]) if i < hints.size() else ""
		l.tooltip_text = l.text + ("\nThe levers are on the Taxes & levers page." if l.text.ends_with("a step.")
			or l.text.ends_with("public wages.") or l.text.contains(": tax is ") or l.text.ends_with("take back taxes.") else "")
		l.visible = i < 2 or i < hints.size()

func _set_charts(h: int) -> void:
	for k in charts:
		if (charts[k].art_size as Vector2i).y != h:
			charts[k].art_size = Vector2i(PLAQUE_W, h)

## Lane edge-032: no list on this page, so the charts give up the height a low window lacks.
func fit_short() -> void:
	var h := CHART_H_3 if (advice[2] as Label).visible else CHART_H
	_set_charts(h)
	_set_charts(maxi(h - over(), CHART_LEAST))

## The first sub note in `subs` (longest first) that fits whole beside the 2x value, else "" (the tooltip still says it).
## Widths in art px from the pixel font, so the same choice at every UI scale (720p 2x, 1080p 3x): the value takes
## 2 x (its text + the 1 px trailing advance), the note its text + 1, with SUB_SEP between them.
static func fit_sub(val: String, subs: Array) -> String:
	var room := PLAQUE_W - PLAQUE_PAD - SUB_SEP - 2 * (PixelFont.text_width(val) + 1)
	for sub in subs:
		if PixelFont.text_width(String(sub)) + 1 <= room:
			return String(sub)
	return ""

## Fill one plaque. subs = the sub note, longest wording first (fit_sub picks); chg = [signed change for the
## arrow/colour, text] or [] (no history).
func _fill(s: Dictionary, key: String, val: String, subs: Array, chg: Array, head: String) -> void:
	var p: Dictionary = plaques[key]
	var def: Array = []
	for d in PLAQUES:
		if d[0] == key:
			def = d
	(p.val as Label).text = val
	(p.sub as Label).text = fit_sub(val, subs)
	var up := int(def[3])
	var tip := EUI.why_text(s, head, why(int(def[4])))
	(p.pc as Control).tooltip_text = tip
	(p.val as Label).tooltip_text = tip
	if chg.is_empty():
		(p.arrow as Arrow).set_dir(0, EUI.MUTED)
		(p.chg as Label).text = ""
		return
	var d := int(chg[0])
	var col: Color = P.BRASS[1] if up == 0 or d == 0 else EUI.trend_color(d, up > 0)
	(p.arrow as Arrow).set_dir(signi(d), col if d != 0 else Color(0, 0, 0, 0))     # no change = no arrow, no dash
	(p.chg as Label).text = String(chg[1])
	(p.chg as Label).add_theme_color_override(&"font_color", col)

## look-fix: a change that reads as 0: the words, no arrow, no colour.
const NO_CHANGE := [0, "no change"]

## Change in percentage points since the first day of the history.
func _chg_pts(hist: Dictionary, k: String) -> Array:
	var a: Array = hist.get(k, [])
	if a.size() < 2:
		return []
	var d := int(a[a.size() - 1]) - int(a[0])
	return [d, EUI.pct_signed(d).replace("%", " pts")] if EUI.shown_bp(d) != 0 else NO_CHANGE

## Relative change (bp of the first value) since the first day of the history.
func _chg_rel(hist: Dictionary, k: String) -> Array:
	var a: Array = hist.get(k, [])
	if a.size() < 2 or int(a[0]) == 0:
		return []
	var d := int((float(a[a.size() - 1]) - float(a[0])) * 10000.0 / absf(float(a[0])))
	return [d, EUI.pct_signed(d)] if EUI.shown_bp(d) != 0 else NO_CHANGE

func _chg_abs(hist: Dictionary, k: String) -> Array:
	var a: Array = hist.get(k, [])
	if a.size() < 2:
		return []
	var d := int(a[a.size() - 1]) - int(a[0])
	return [d, ("+" if d > 0 else "") + EUI.short(d)] if d != 0 else NO_CHANGE

func _update_charts(s: Dictionary, hist: Dictionary) -> void:
	var day := int(s.get("day", 0))
	var xl := func(i: int, n: int) -> String:
		var d := day - (n - 1 - i)
		return EUI.day_text(d)
	var gdp: Array = hist.get("gdp_y", [])
	var u: Array = hist.get("u_bp", [])
	var inf: Array = hist.get("infl_bp", [])
	var rt: Array = hist.get("rate_bp", [])
	var tr: Array = hist.get("treasury", [])
	var mfmt := func(v: int) -> String: return money_short(v)
	var pfmt := func(v: int) -> String: return EUI.pct(v)
	var gdp_pts: Array = gdp_chart_series(s, gdp)    # look-lk5: only the closes the GDP tile calls ready
	charts.gdp.set_data([gdp_pts], [EconChart.LINE_BRASS], {"fill": true, "fmt": mfmt, "x_label": func(i): return xl.call(i, gdp_pts.size())})
	charts.unemp.set_data([u], [EconChart.LINE_RED], {"fill": true, "lo": 0, "fmt": pfmt, "x_label": func(i): return xl.call(i, u.size())})
	var infl_series: Array = [inf]
	var infl_cols: Array = [EconChart.LINE_TEAL]
	if not rt.is_empty():
		infl_series.append(rt)
		infl_cols.append(EconChart.LINE_BRASS)
	charts.infl.set_data(infl_series, infl_cols, {"zero": true, "fmt": pfmt, "x_label": func(i): return xl.call(i, inf.size())})
	charts.treasury.set_data([tr], [EconChart.LINE_GREEN], {"fill": true, "zero": true, "fmt": mfmt, "x_label": func(i): return xl.call(i, tr.size())})
	var ind: Dictionary = s.get("ind", {})
	chart_vals.gdp.text = money_short(int(ind.get("gdp_y", 0))) if gdp_ready(s) else GDP_WAIT_SHORT
	chart_vals.unemp.text = EUI.pct(int(ind.get("u_bp", 0)))
	chart_vals.infl.text = "%s / %s" % [EUI.pct(int(ind.get("infl_bp", 0))), EUI.pct(int((s.get("bank", {}) as Dictionary).get("rate_bp", ind.get("rate_bp", 0))))]
	chart_vals.treasury.text = money_short(int(ind.get("treasury", 0)))
	for k in charts:
		(charts[k] as Control).tooltip_text = " " if hist_days(hist) > 1 else "History builds up day by day."
	if not gdp_ready(s):
		(charts.gdp as Control).tooltip_text = String(gdp_card(s, gdp_day(_world(), s))[3])   # the empty chart says why, in the tile's words

## simp-b: the short summary while fewer than EARLY_DAYS days are recorded (the charts after that).
func _update_early(s: Dictionary, days: int) -> void:
	var early := days < EARLY_DAYS
	if early_box.visible != early:
		early_box.visible = early
		chart_row.visible = not early
	if not early:
		return
	var txt := early_text(s, days)
	for i in early_lines.size():
		if (early_lines[i] as Label).text != String(txt[i]):
			(early_lines[i] as Label).text = String(txt[i])
	early_box.tooltip_text = "The charts start once %d days of figures are recorded." % EARLY_DAYS

## The three lines of the short summary (tests and shots read them too).
func early_text(s: Dictionary, days: int) -> Array:
	var ind: Dictionary = s.get("ind", {})
	var tax: Dictionary = (s.get("gov", {}) as Dictionary).get("tax", {})
	return [
		"Money: the treasury holds %s. Taxes: %s on wages, %s on sales." % [money(int(ind.get("treasury", 0))),
			EUI.pct(int(tax.get("income", 0))), EUI.pct(int(tax.get("sales", 0)))],
		"Work: %s citizens at work, %s looking for work. Average wage %s a day." % [EUI.num(_sum(s, "hh", "emp")),
			EUI.num(_unemployed(s)), money(avg_wage(s))],
		"Prices: %s (100 at the charter). The charts start after %d days of figures (%d so far)." % [
			EUI.index_text(int(ind.get("cpi", DE.INDEX_BASE))), EARLY_DAYS, days],
	]

## Lane v033-join: on an upright phone each story stands beside its own date. Its row was too wide, so it was folded: two
## dates stood under each other, and the second one's story under both.
func phone_tables() -> Array:
	_break_news(0)
	for r: Dictionary in news_rows:       # the date by the story's first line (restore() puts it back)
		EconPhone._keep(r.when, "sfv", r.when.size_flags_vertical)
		r.when.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return [{"rows": news_rows.map(func(r): return r.row), "head": null, "caps": [EconPhone.LEAD, EconPhone.MAIN],
		"inset": news_box.get_theme_stylebox(&"panel").get_minimum_size().x}]

## The window is wide (again): the stories are broken by hand, as they were.
func widen(_w: int) -> void:
	_break_news(NEWS_W)

func _break_news(art: int) -> void:
	news_art = art
	for r: Dictionary in news_rows:
		var words := GameTheme.note_text(r.text)
		(r.text as Label).text = words if art == 0 else GameTheme.wrap_note(words, art)
	_fit_news()

## The Latest card keeps its three lines of text: when a story needs two, the oldest story steps aside.
func _fit_news() -> void:
	var used := 0
	for i in news_rows.size():
		var row: Control = news_rows[i].row
		var n := (news_rows[i].text as Label).text.count("\n") + 1
		var on := i == 0 or used + n <= news_rows.size()
		used = used + n if on else news_rows.size()
		if row.visible != on:
			row.visible = on

func _update_news(s: Dictionary) -> void:
	var items := _newest(s, news_rows.size())
	for i in news_rows.size():
		var r: Dictionary = news_rows[i]
		if i >= items.size():
			(r.when as Label).text = ""
			GameTheme.set_note(r.text, "No news yet." if i == 0 else "", NEWS_W)
			(r.text as Label).remove_theme_color_override(&"font_color")
			(r.row as Control).tooltip_text = ""
			continue
		var it: Dictionary = items[i]
		var h := int(it.get("h", 0))
		var d := h / DE.HOURS_PER_DAY
		(r.when as Label).text = EUI.day_short(d)
		var t := EUI.news_text(s, it)
		GameTheme.set_note(r.text, t, NEWS_W)
		if EUI.is_big(it):
			(r.text as Label).add_theme_color_override(&"font_color", EUI.BAD)
		else:
			(r.text as Label).remove_theme_color_override(&"font_color")
		var why_words := EUI.news_why(it)
		(r.row as Control).tooltip_text = t + ("\nWhy: " + why_words if why_words != "" else "")
	_break_news(news_art)

static func _newest(s: Dictionary, n: int) -> Array:
	var items: Array = []
	for it in (s.get("news", {}) as Dictionary).get("items", []):
		if typeof(it) == TYPE_DICTIONARY:
			items.append(it)
	items.sort_custom(func(a, b): return int(a.get("seq", 0)) > int(b.get("seq", 0)))
	return items.slice(0, n)

# --- Numbers from the snapshot (static: tests and other pages may reuse them) ----------------------------------

static func _sum(s: Dictionary, part: String, key: String) -> int:
	var t := 0
	for v in (s.get(part, {}) as Dictionary).get(key, []):
		t += int(v)
	return t

static func _unemployed(s: Dictionary) -> int:
	var hh: Dictionary = s.get("hh", {})
	var lf: Array = hh.get("lf", [])
	var emp: Array = hh.get("emp", [])
	var t := 0
	for c in mini(lf.size(), emp.size()):
		t += maxi(0, int(lf[c]) - int(emp[c]))
	return t

## Market wage averaged over working classes, weighted by employment (mills/day).
static func avg_wage(s: Dictionary) -> int:
	var w: Array = (s.get("labor", {}) as Dictionary).get("wage", [])
	var emp: Array = (s.get("hh", {}) as Dictionary).get("emp", [])
	var num := 0.0
	var den := 0.0
	for c in mini(DE.WORK_CLS, w.size()):
		var e := float(emp[c]) if c < emp.size() else 0.0
		num += float(w[c]) * e
		den += e
	if den <= 0.0:
		return int(w[0]) if not w.is_empty() else 0
	return int(num / den)

func _class_wages(s: Dictionary) -> String:
	var w: Array = (s.get("labor", {}) as Dictionary).get("wage", [])
	var parts: Array = []
	for c in mini(DE.WORK_CLS, w.size()):
		parts.append("%s %s" % [EUI.class_name_of(c), money(int(w[c]))])
	return ("Market wages a day: " + ", ".join(parts) + ".") if not parts.is_empty() else ""

## Yearly budget balance (mills): gov.budget rev - spend - interest when the sim gives it, else yesterday's
## ledger flows x YEAR_DAYS (tax_* in, public wages / benefit / contracts / subsidy / salaries / interest out).
static func budget_balance_y(s: Dictionary) -> int:
	var gov: Dictionary = s.get("gov", {})
	var b: Dictionary = gov.get("budget", {})
	if b.has("bal_rate"):           # v021-govborrow: the true yearly rate (gov.budget)
		return int(b.bal_rate)
	if b.has("rev") and b.has("spend"):
		var t := 0
		for k in b.rev:
			t += int(b.rev[k])
		for k in b.spend:
			t -= int(b.spend[k])
		return t - int(b.get("interest", 0))
	var f: Dictionary = (s.get("ledger", {}) as Dictionary).get("flows_prev_day", {})
	var d := 0
	for k in f:
		var v := int(f[k])
		if String(k).begins_with("tax_"):
			d += v
		elif String(k) in ["wage_public", "benefit", "contract_pay", "subsidy", "official_salary", "interest_loan"]:
			d -= v
	return d * DE.YEAR_DAYS

## Days the cash lasts at the yearly rate's daily net (bal_y / YEAR_DAYS: the trailing days' average), integer.
static func _days_left(cash: int, bal_y: int) -> int:
	if bal_y >= 0:
		return 9999
	return maxi(0, cash) * DE.YEAR_DAYS / -bal_y

## No full economy day closed yet: the budget has no yearly rate (gov.budget.rate_days == 0).
## Lane fs-econ-4 (Owen 12-16): "GDP a year" is only shown once a whole economy year has closed. The sim's gdp_y is
## the sum of the last min(days, YEAR_DAYS) days x YEAR_DAYS / that many: in the first days it multiplied a 2-4 day
## window up to a year (one busy charter day read as a boom). From YEAR_DAYS closed days on it is the plain sum of the
## last YEAR_DAYS days, so the card shows exactly the sim stat; before that it says so and gives the real total so far.
const GDP_WAIT := "Not enough data yet"
const GDP_WAIT_SHORT := "Not yet"    # the plaque's 2x value has room for ~10 letters; the tooltip starts with GDP_WAIT

static func gdp_ready(s: Dictionary) -> bool:
	return int((s.get("stats", {}) as Dictionary).get("days", 0)) >= DE.YEAR_DAYS

## Lane look-lk5: the GDP chart plots only the day closes whose gdp_y is a whole year (the close that made stats.days
## reach YEAR_DAYS and every one after), so it never shows a number the tile calls "Not yet". hist is the daily
## gdp_y series, oldest first, newest = the close that made stats.days; sample i of n was close days - (n - 1 - i).
## Before the first full year: [] (an empty chart, no axis labels; its tooltip gives the tile's "so far" line).
static func gdp_chart_series(s: Dictionary, hist: Array) -> Array:
	var closed := int((s.get("stats", {}) as Dictionary).get("days", 0))
	if closed < DE.YEAR_DAYS:
		return []
	var keep := mini(hist.size(), closed - DE.YEAR_DAYS + 1)
	return hist.slice(hist.size() - keep)

## [value, sub tags, change pill, tooltip head] for the GDP plaque (a static so tests read the same words).
## words-1222: `from` = the world day the first full year ends on (gdp_day), 0 = not known.
static func gdp_card(s: Dictionary, from := 0) -> Array:
	var ind: Dictionary = s.get("ind", {})
	var gdp := int(ind.get("gdp_y", 0))
	var g := int(ind.get("gdp_growth_bp", 0))
	var closed := int((s.get("stats", {}) as Dictionary).get("days", 0))
	var subs := ["from day %d" % from, "by day %d" % from, "day %d" % from] if from > 0 else ["%d of %d days" % [closed, DE.YEAR_DAYS], "soon"]
	var when := (" It shows from Day %d." % from) if from > 0 else ""
	if closed <= 0:
		return [GDP_WAIT_SHORT, subs, [],
			GDP_WAIT + ". GDP needs a full economy year (%d days) and the first day isn't over yet.%s" % [DE.YEAR_DAYS, when]]
	if closed < DE.YEAR_DAYS:
		# gdp_y x days / YEAR_DAYS undoes the sim's scaling: the output of the days so far (to the integer rounding)
		var so_far: int = gdp * closed / DE.YEAR_DAYS
		return [GDP_WAIT_SHORT, subs, [],
			GDP_WAIT + ". GDP a year needs a full economy year (%d days): %d %s so far, %s of output.%s" % [
				DE.YEAR_DAYS, closed, "day" if closed == 1 else "days", EUI.money(s, so_far), when]]
	# stats._growth: the last year on the year before, or (in the second year) the last days/2 on the days/2 before
	var vs := "real output %s on last year" % EUI.pct_signed(g) if closed >= 2 * DE.YEAR_DAYS \
		else "real output of the last %d days %s on the %d before" % [closed / 2, EUI.pct_signed(g), closed / 2]
	return [EUI.money_short(s, gdp), ["output"], [g, EUI.pct_signed(g) + (" yr" if closed >= 2 * DE.YEAR_DAYS else "")] if EUI.shown_bp(g) != 0 else NO_CHANGE,
		"GDP %s over the last %d days (a year); %s." % [EUI.money(s, gdp), DE.YEAR_DAYS, vs]]

## The world day (the top bar's "Day N") on which the first economy year since the charter is over; 0 = no world.
static func gdp_day(sim, s: Dictionary) -> int:
	if sim == null:
		return 0
	var left: int = DE.YEAR_DAYS * DE.HOURS_PER_DAY - int(s.get("h", 0))
	return int(sim.day) + (int(sim.day_time) / DE.HOUR_TICKS + maxi(0, left)) / DE.HOURS_PER_DAY

func _world():
	return screen.source.sim if screen != null and screen.source != null else null

static func budget_pending(s: Dictionary) -> bool:
	var b: Dictionary = (s.get("gov", {}) as Dictionary).get("budget", {})
	return b.has("rate_days") and int(b.rate_days) == 0

## Bond interest a year: gov.budget.interest (the bank's rate for the state, as the budget strip), else debt x rate.
static func debt_interest_y(s: Dictionary) -> int:
	var b: Dictionary = (s.get("gov", {}) as Dictionary).get("budget", {})
	if b.has("interest"):
		return int(b.interest)
	var rate := int((s.get("bank", {}) as Dictionary).get("rate_bp", (s.get("ind", {}) as Dictionary).get("rate_bp", 0)))
	return int((s.get("ind", {}) as Dictionary).get("gov_debt", 0)) * rate / 10000

## The first line that fits a plaque's change line.
## title = the plaque's title on the same row (its width + the row gap come off the room).
static func _fit_line(opts: Array, title := "") -> String:
	var room := PLAQUE_W - PLAQUE_PAD - 12 - ((PixelFont.text_width(title) + 1 + 2) if title != "" else 0)     # 12: the arrow + its gap
	for o in opts:
		if PixelFont.text_width(String(o)) + 1 <= room:
			return String(o)
	return String(opts[opts.size() - 1])

## Debt as bp of GDP from the live debt. The DEBT_GDP_BP indicator closes once a day while gov_debt moves within the
## hour (Borrow / Pay back, the day-end pass), so a stale ratio said "Debt is 127% of GDP" over a 0.00 debt tile.
static func debt_gdp_now(ind: Dictionary) -> int:
	var debt := int(ind.get("gov_debt", 0))
	var gdp := int(ind.get("gdp_y", 0))
	if debt <= 0:
		return 0
	if gdp <= 0:
		return maxi(0, int(ind.get("debt_gdp_bp", 0)))
	return maxi(0, int(round(float(debt) * 10000.0 / float(gdp))))

static func hist_days(hist: Dictionary) -> int:
	var n := 0
	for k in hist:
		n = maxi(n, (hist[k] as Array).size())
	return n

## Up to two plain advisor lines, most urgent first, from the numbers on screen; then, while the Freight tab is hidden,
## the line saying when it opens (lane simp-a: always shown, never pushed out by warnings).
func advisor_hints(s: Dictionary) -> Array:
	var ind: Dictionary = s.get("ind", {})
	var bank: Dictionary = s.get("bank", {})
	var gov: Dictionary = s.get("gov", {})
	var inf := int(ind.get("infl_bp", 0))
	var rate := int(bank.get("rate_bp", ind.get("rate_bp", 0)))
	var u := int(ind.get("u_bp", 0))
	var g := int(ind.get("gdp_growth_bp", 0))
	var out: Array = []     # [severity, text]
	var bud: Dictionary = gov.get("budget", {})
	if bool(bud.get("in_arrears", false)):
		out.append([5, ("Behind on the bills, tax already at %s: cut spending now (Taxes & levers)." % EUI.pct(income_tax(s)))
			if taxes_high(s) else "Behind on the bills: raise taxes or cut spending now (Taxes & levers)."])
	var bal := budget_balance_y(s)
	var cash := int(ind.get("treasury", 0))
	# lane ui-words: bread short while its grain lies unsold = say which step is missing (live sim only, never a guess)
	var bread := FoodChain.line(screen.source.sim, s) if screen != null and screen.source.econ() != null else ""
	if bread != "":
		out.append([5, bread, BREAD_MAX])
	var hist: Dictionary = (s.get("stats", {}) as Dictionary).get("hist", {})
	var tf := falling_streak(hist.get("treasury", []))   # [days, from, to] or []
	if bal < 0 and not budget_pending(s):
		var days := _days_left(cash, bal)
		var sev := 4 if days < 2 * DE.YEAR_DAYS else (3 if not tf.is_empty() else 1)
		out.append([sev, _with_budget_action(s, "Budget %s a year, cash for %d days: " % [money_short(bal), days])])
	elif not tf.is_empty():
		out.append([3, _with_budget_action(s, "Treasury down %s in %d days: " % [
			EUI.pct(int((int(tf[1]) - int(tf[2])) * 10000 / maxi(1, int(tf[1])))), int(tf[0])])])
	var ir := rising_streak(hist.get("infl_bp", []))      # [days, from, to] or []
	if not ir.is_empty() and inf > 0:
		out.append([3, "Inflation up from %s to %s in %d days: %s" % [EUI.pct(int(ir[1])), EUI.pct(int(ir[2])), int(ir[0]),
			_cool_prices_action(s)]])
	elif inf > rate:
		var who := "the bank will likely raise it" if bool(bank.get("auto", false)) else ("the governor may raise it"
			if not EUI.owner_row(s, "econ_set_rate").is_empty() else "raise it to cool prices")
		out.append([3 if inf - rate > 200 else 2, "Inflation %s is above the rate %s: %s." % [EUI.pct(inf), EUI.pct(rate), who]])
	elif inf < 0:
		out.append([3, "Prices falling %s a year: a lower rate or more spending lifts demand." % EUI.pct(inf)])
	if u >= 1000:
		out.append([3, "Unemployment %s is high: lower the rate or taxes, or offer public contracts." % EUI.pct(u)])
	elif u >= 700:
		out.append([2, "Unemployment %s is getting high: watch the news for layoffs." % EUI.pct(u)])
	if g < 0 and gdp_ready(s):   # play-fix: a few days scaled to a year are no trend; the GDP tile says "Not yet" too
		out.append([2, "Output is shrinking %s a year: people buy too little. Lower taxes or spend more." % EUI.pct(-g)])
	var dg := debt_gdp_now(ind)
	if int(ind.get("gov_debt", 0)) > 0 and dg > 6000:
		out.append([2, "Debt is %s of GDP: interest costs about %s a year." % [EUI.pct(dg), money_short(debt_interest_y(s))]])
	if out.is_empty() and int((s.get("stats", {}) as Dictionary).get("days", 1)) <= 0:
		out.append([0, "Charts fill in as days end. Meanwhile, set taxes and the bank rate (Taxes & levers)."])
	if out.is_empty():
		out.append([0, "No warnings: prices, jobs and the budget look steady."])
	out.sort_custom(func(a, b): return int(a[0]) > int(b[0]))
	var lines: Array = []
	for o in out.slice(0, 2):
		lines.append(cap_line(String(o[1]), int(o[2]) if o.size() > 2 else ADVICE_MAX))
	var later := EUI.freight_later(s)     # lane simp-a: a hidden tab says when it opens, always, under the warnings
	if later != "":
		lines.append(later)
	return lines

## simp-c item 3: an Advisor line is at most two short sentences and ADVICE_MAX characters (the warnings are written
## to fit, and tests/test_simp_c.gd checks they do; this only guards a long money figure: longer text is cut at the
## last word that fits, with an ellipsis).
const ADVICE_MAX := 84
## Lane v033-join: the bread line alone may be longer. It names the building, what holds its crew back and what to do.
const BREAD_MAX := 96
static func cap_line(t: String, most := ADVICE_MAX) -> String:
	var parts := t.split(". ", false)
	if parts.size() > 2:
		t = parts[0] + ". " + parts[1] + "."
	if t.length() <= most:
		return t
	var cut := t.substr(0, most - 3)
	var sp := cut.rfind(" ")
	return (cut.substr(0, sp) if sp > most / 2 else cut).rstrip(",:;") + "..."

## Trend advice (lane late-clarity): a run of TREND_DAYS+ day closes in one direction that moved at least
## min_bp (relative to the start, in bp; for rates: percentage points in bp) counts as "keeps rising/falling".
const TREND_DAYS := 3            # day-to-day steps in a row
const TREND_FALL_BP := 300       # treasury: at least 3 % lower over the run
const TREND_RISE_BP := 100       # inflation: at least 1 point higher over the run

## [days, from, to] when the newest TREND_DAYS+ steps of a never rise and it fell by TREND_FALL_BP of its start.
static func falling_streak(a: Array) -> Array:
	var n := _streak(a, -1)
	if n < TREND_DAYS:
		return []
	var v0 := int(a[a.size() - 1 - n])
	var v1 := int(a[a.size() - 1])
	if v0 <= 0 or (v0 - v1) * 10000 < v0 * TREND_FALL_BP:
		return []
	return [n, v0, v1]

## [days, from, to] when the newest TREND_DAYS+ steps of a never fall and it rose TREND_RISE_BP (absolute bp).
static func rising_streak(a: Array) -> Array:
	var n := _streak(a, 1)
	if n < TREND_DAYS:
		return []
	var v0 := int(a[a.size() - 1 - n])
	var v1 := int(a[a.size() - 1])
	if v1 - v0 < TREND_RISE_BP:
		return []
	return [n, v0, v1]

## Steps at the end of a that move in direction dir (1 up, -1 down) or stay flat; flat-only runs count 0.
static func _streak(a: Array, dir: int) -> int:
	var n := 0
	var moved := false
	for i in range(a.size() - 1, 0, -1):
		var d := signi(int(a[i]) - int(a[i - 1]))
		if d == -dir:
			break
		moved = moved or d == dir
		n += 1
	return n if moved else 0

## One concrete step against a falling treasury (short: the Advisor line is one row; the levers are on Taxes & levers,
## which the line's tooltip names).
static func _budget_action(s: Dictionary) -> String:
	if taxes_high(s):
		return _high_tax_actions(s)[0]
	if not EUI.owner_row(s, "econ_set_tax").is_empty():
		return "cut public wages or take back taxes."
	return "raise a tax or cut public wages."

## Lane ui-words: with the income tax already high (a small town can start at the 60% cap), "raise a tax" is no advice.
## High = two thirds of the cap or more. What is left: spend less, or have more people at work paying it.
static func income_tax(s: Dictionary) -> int:
	return int(((s.get("gov", {}) as Dictionary).get("tax", {}) as Dictionary).get("income", 0))

static func taxes_high(s: Dictionary) -> bool:
	return income_tax(s) * 3 >= int(DE.TAX_CAP_BP[0]) * 2

## The same advice, longest first (the line shows the first that fits). Public wages only when the state pays some.
static func _high_tax_actions(s: Dictionary) -> Array:
	var cut := "cut public wages" if int((s.get("gov", {}) as Dictionary).get("payroll_day", 0)) > 0 else "cut spending"
	return ["tax is already %s, so %s or add jobs." % [EUI.pct(income_tax(s)), cut], "tax is high: %s or add jobs." % cut,
		"tax is high: %s." % cut]

static func _with_budget_action(s: Dictionary, head: String) -> String:
	if taxes_high(s):
		for a in _high_tax_actions(s):
			if (head + String(a)).length() <= ADVICE_MAX:
				return head + String(a)
	return head + _budget_action(s)

## One concrete step against rising inflation for whoever holds the bank rate.
static func _cool_prices_action(s: Dictionary) -> String:
	if not EUI.owner_row(s, "econ_set_rate").is_empty():
		return "take the rate back, raise it a step."
	if bool((s.get("bank", {}) as Dictionary).get("auto", false)):
		return "turn rate Auto off, raise it a step."
	return "raise the bank rate a step."

## No commands on this page.
func test_actions() -> Array:
	return []

## Pixel trend arrow: a 5x3 art-px triangle (up / down) or a 3 px dash (flat), drawn once per change.
class Arrow extends Control:
	const GT = preload("res://ui/game_theme.gd")
	var dir := 0
	var col := Color(0, 0, 0, 0)

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		GT.set_min(self, Vector2(5, 9))

	func set_dir(d: int, c: Color) -> void:
		if d == dir and c == col:
			return
		dir = d
		col = c
		queue_redraw()

	func _draw() -> void:
		if col.a <= 0.0:
			return
		var k := size.x / 5.0
		var y0 := floorf(size.y / k / 2.0) - 1.0
		if dir == 0:
			draw_rect(Rect2(1 * k, (y0 + 1) * k, 3 * k, k), col)
			return
		for r in 3:
			var w := 1 + r * 2
			var y := y0 + (r if dir > 0 else 2 - r)
			draw_rect(Rect2((2 - r) * k, y * k, w * k, k), col)
