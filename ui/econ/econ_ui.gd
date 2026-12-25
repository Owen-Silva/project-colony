extends RefCounted
## Shared helpers for the economy screens (stage 4, lane econui): number / money / percent text, cause words,
## "why" sentences, news fallback text, firm names, lever ownership read from a snapshot, and the themed
## widget builders every page uses (labels, buttons, rows, bars). Pure static: no state, no sim access.
## Every page reads ONLY the ECON_CONTRACT section 8 snapshot (plus the extension keys listed in
## tools/econ_ui_fake.gd's header) and talks to the sim only through Command dicts.

const DE = preload("res://sim/econ/defs_econ.gd")
const OF = preload("res://sim/econ/officials.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")
const Colony = preload("res://sim/colony.gd")
const News = preload("res://sim/econ/news.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")   # lane simp-a: people_count reads the top bar's source

## Readable words for DE.Cause (index = cause id). Short, plain, lower case: used inside sentences.
const CAUSE_TEXT := ["no clear cause", "demand rose", "demand fell", "a shortage", "a glut", "input costs rose",
	"wage costs", "the interest rate", "taxes", "government spending", "government cuts", "credit got tight",
	"credit got easy", "a fire", "a storm", "a raid", "a deposit ran out", "new technology", "population growth",
	"people leaving", "trade", "a bankruptcy", "competition", "a policy change", "the town charter", "a contract",
	"earnings", "a controlling stake", "power", "migration", "your decision", "people falling to subsistence",
	"an official's decision", "corruption", "market mood", "a budget deficit",
	"no road", "no power", "too few services", "low land value", "crowding", "no tenants", "decay",
	"outside a tower district"]

## Headline words for DE.NewsKind when the sim's template text is empty.
const NEWS_TEXT := ["Town charter signed", "Price move", "Wages move", "New business opens", "Business expands",
	"Business mothballed", "Business in distress", "Business goes bankrupt", "Hiring", "Layoffs", "Interest rate changed",
	"Tax changed", "Policy changed", "Shock", "Contract posted", "Contract awarded", "Contract delivered",
	"Contract failed", "New listing", "Share price move", "Controlling stake", "Sold to private owners", "Nationalised",
	"Recession", "Recovery", "Inflation rising", "Prices falling", "Financial crisis", "Migration", "Stock exchange opens",
	"Official hired", "Official fired", "Official's decision", "Official caught", "Investigation",
	"Official overruled", "Official resigned", "New school ordered", "Empty building pulled down", "Food is running out",
	"A notable person"]

## News kinds big enough for a toast while the screens are closed (crash, recession, strike-like waves).
const BIG_NEWS := [DE.NewsKind.RECESSION, DE.NewsKind.FIN_CRISIS, DE.NewsKind.FIRM_BANKRUPT, DE.NewsKind.EXCHANGE_OPEN,
	DE.NewsKind.OFFICIAL_CAUGHT, DE.NewsKind.OFFICIAL_RESIGNED, DE.NewsKind.INFLATION, DE.NewsKind.DEFLATION, DE.NewsKind.RECOVERY,
	DE.NewsKind.FOOD_LOW]
## Layoffs this big (jobs, news `a`) also toast (the closest thing to a strike the sim logs).
const BIG_LAYOFF := 25

const SECTOR_NAMES := {
	"woodcutter": "Logging", "quarry": "Quarrying", "forager": "Foraging", "farm": "Farming", "ranch": "Ranching",
	"butcher": "Butchery", "sawmill": "Sawmill", "mill": "Flour mill", "bakery": "Bakery", "weaver": "Weaving",
	"mason": "Masonry", "mine": "Iron mining", "coal_mine": "Coal mining", "smelter": "Smelting",
	"machine_shop": "Machine shop", "workshop": "Workshop", "atelier": "Atelier", "housing": "Housing",
	"builder": "Construction", "shop": "Retail", "tavern": "Tavern",
}
const STATUS_NAMES := ["Free", "Building", "Active", "Mothballed", "In distress", "Liquidating"]

## Good (up) and bad (down) colours on parchment; neutral = UI_TEXT.
const GOOD := Color("#2f7a3f")
const BAD := Color("#a8282f")
const MUTED := Color("#6e5a4a")

# --- Numbers ------------------------------------------------------------------------------------------------

## 1234567 -> "1,234,567".
static func num(n: int) -> String:
	var neg := n < 0
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	out = s + out
	return "-" + out if neg else out

## Compact count: 950, 12.4k, 3.2M, 1.1B.
static func short(n: int) -> String:
	var a := absi(n)
	var sg := "-" if n < 0 else ""
	if a < 10000:
		return sg + num(a)
	if a < 1000000:
		return sg + _one_dec(a, 1000) + "k"
	if a < 1000000000:
		return sg + _one_dec(a, 1000000) + "M"
	return sg + _one_dec(a, 1000000000) + "B"

static func _one_dec(a: int, div: int) -> String:
	var t := a * 10 / div
	if t >= 1000:
		return str(t / 10)
	return "%d.%d" % [t / 10, t % 10]

## Basis points -> "12.5%" (one decimal; whole numbers drop the ".0").
static func pct(bp: int) -> String:
	var neg := bp < 0
	var a := absi(bp)
	var whole := a / 100
	var dec := (a % 100) / 10
	var s := ("%d%%" % whole) if dec == 0 else ("%d.%d%%" % [whole, dec])
	return "-" + s if neg and a >= PCT_STEP else s

## look-fix: the smallest change pct() can show (0.1%). A smaller one reads as 0: no sign, no arrow, plain colour.
const PCT_STEP := 10

## A change in basis points as the screen shows it: 0 when it reads as 0%.
static func shown_bp(bp: int) -> int:
	return bp if absi(bp) >= PCT_STEP else 0

## Signed: "+1.2%", "-4%", "0%".
static func pct_signed(bp: int) -> String:
	return ("+" if shown_bp(bp) > 0 else "") + pct(bp)

## Index (base 10000) -> "104.2".
static func index_text(v: int) -> String:
	return "%d.%d" % [v / 100, (absi(v) % 100) / 10]

## The snapshot's currency symbol ("" before the charter).
static func sym(snap: Dictionary) -> String:
	var c: Dictionary = snap.get("currency", {})
	return String(c.get("symbol", ""))

static func cur_name(snap: Dictionary) -> String:
	var c: Dictionary = snap.get("currency", {})
	return String(c.get("name", ""))

## Mills -> "12,345 VEL" (whole coins; "12.34 VEL" under 100 coins so small wages keep their pennies).
static func money(snap: Dictionary, mills: int) -> String:
	var s := sym(snap)
	var a := absi(mills)
	var txt: String
	if a < 100 * DE.MILLS:
		txt = "%d.%02d" % [a / DE.MILLS, (a % DE.MILLS) / 10]
	else:
		txt = num(a / DE.MILLS)
	return ("-" if mills < 0 else "") + txt + (" " + s if s != "" else "")

## Mills -> "12.4k VEL" for tight cells.
static func money_short(snap: Dictionary, mills: int) -> String:
	var s := sym(snap)
	var a := absi(mills)
	var txt := ("%d.%02d" % [a / DE.MILLS, (a % DE.MILLS) / 10]) if a < 100 * DE.MILLS else short(a / DE.MILLS)
	return ("-" if mills < 0 else "") + txt + (" " + s if s != "" else "")

## Signed money: "+1,200 VEL".
static func money_signed(snap: Dictionary, mills: int) -> String:
	return ("+" if mills > 0 else "") + money(snap, mills)

## Colour for a signed change (good_up = false for things where up is bad: unemployment, inflation, debt).
static func trend_color(v: int, good_up: bool = true) -> Color:
	if v == 0:
		return P.UI_TEXT
	return GOOD if (v > 0) == good_up else BAD

## v021-simp-econ: tabs that appear only once there is something in them (Owen 12-12, simplicity review fix 10).
const CONTENT_TABS := ["prices", "freight", "business", "exchange", "officials"]

## Lane simp-a: the Overview advisor's line while the Freight tab is hidden for want of content (chartered, shown).
const FREIGHT_LATER := "Freight opens once a carrier company or a boat line runs: build docks, then open a line."

## FREIGHT_LATER while the Freight tab waits for content, else "".
static func freight_later(snap: Dictionary) -> String:
	var fr: Dictionary = snap.get("freight", {})
	if bool(snap.get("chartered", false)) and bool(fr.get("shown", false)) and not tab_has_content(snap, "freight"):
		return FREIGHT_LATER
	return ""

## True when the page `id` has something to show in `snap` (pages not in CONTENT_TABS always do). Cheap: run on
## the window's open and on its snapshot refresh only.
##   prices: the charter starts the market in the planet's currency.
##   freight: the same, while DE.FREIGHT_SHOWN, once there is a carrier company, a freight line or a booking (lane
##     simp-a, review item 5: before that the page was two empty lines; the Overview advisor says when it opens);
##   exchange: at least one listed stock (before that the exchange is still forming; nothing to trade);
##   business: at least one company (private or state, any status but a free slot). The first ones are founded by
##     the sim itself (sim/econ/entry.gd, from the end of charter quarter 1), so the tab never locks a door shut;
##   officials: an official in office, or a shortlisted candidate to hire (the page's Hire is the only door to one).
static func tab_has_content(snap: Dictionary, id: String) -> bool:
	match id:
		"prices":
			return bool(snap.get("chartered", false))
		"freight":   # v023-freightui + simp-a: from the charter while DE.FREIGHT_SHOWN, once it has a carrier, line or booking
			var fr: Dictionary = snap.get("freight", {})
			return bool(snap.get("chartered", false)) and bool(fr.get("shown", false)) \
				and (not (fr.get("companies", []) as Array).is_empty() or not (fr.get("lines", []) as Array).is_empty()
					or int(fr.get("open_bookings", 0)) > 0)
		"exchange":
			var ex: Dictionary = snap.get("exch", {})
			return bool(ex.get("open", false)) and ((ex.get("stocks", []) as Array).size() > 0 or int(ex.get("listed", 0)) > 0 \
				or not (ex.get("foreign", []) as Array).is_empty())   # companies abroad alone keep the tab: we may hold some
		"business":
			for v in (snap.get("firms", {}) as Dictionary).get("status", []):
				if int(v) != DE.FS_FREE:
					return true
			return false
		"officials":
			var o: Dictionary = snap.get("officials", {})
			if not (o.get("candidates", []) as Array).is_empty():
				return true
			for r in o.get("roles", []):
				if bool((r as Dictionary).get("filled", false)):
					return true
			return false
	return true

## "Charter year 3, day 5": the economy's own calendar, counted from the charter (a charter year is DE.YEAR_DAYS
## world days). No hour: the world clock in the top bar is the one clock.
static func date_text(snap: Dictionary) -> String:
	var d: int = int(snap.get("day", 0))
	return "Charter year %d, day %d" % [int(snap.get("year", 0)) + 1, d % DE.YEAR_DAYS + 1]

## Lane fs-fix-econ #8: the one calendar format for an economy day counted from the charter (absolute econ day d,
## 0 = the charter day): "Charter year 1, day 5". Every page (Overview, Prices, Freight, News) uses these two.
static func day_text(d: int) -> String:
	return "Charter year %d, day %d" % [maxi(0, d) / DE.YEAR_DAYS + 1, maxi(0, d) % DE.YEAR_DAYS + 1]

## The same date in a narrow cell (the News list): "Year 1, day 5" (the hover gives day_text).
static func day_short(d: int) -> String:
	return "Year %d, day %d" % [maxi(0, d) / DE.YEAR_DAYS + 1, maxi(0, d) % DE.YEAR_DAYS + 1]

## Lane simp-a (review item 6): the header shows the world's "Day N" (the top bar's day); the charter year is this
## tooltip: "Charter year 1, day 4: the economy's own calendar, ... Day 14 is the world day on the game clock."
static func calendar_note(day: int, snap: Dictionary = {}) -> String:
	var cy := (date_text(snap) + ": the economy's own calendar, counted from the charter") if snap.has("day") \
		else "The economy keeps its own calendar from the charter"
	return "%s (a charter year is %d days). Day %d is the world day on the game clock." % [cy, DE.YEAR_DAYS, day]

## Lane simp-a (review item 6): the one people number, read exactly as the top bar reads it (ui/colony_hud.gd: wage
## jobs on = the people row's count, UiApi.people_parts; off = the "People N" line, colony.population()).
static func people_count(sim) -> int:
	var c = UiApi.my_colony(sim) if sim != null else null
	if c == null:
		return 0
	if "cit" in c and UiApi.jobs_on(sim):
		return UiApi.people_parts(sim)[0]
	return int(c.population()) if c.has_method("population") else 0

## words-1222: an official's style in plain words (the sim keeps its own word; one not listed is plain already).
const STYLE_WORDS := {"hawk": "high rate", "dove": "low rate", "austere": "saver", "permissive": "relaxed",
	"interventionist": "hands-on", "free-market": "hands-off", "zealous": "fierce", "aggressive": "bold"}

static func style_text(style: String) -> String:
	return String(STYLE_WORDS.get(style, style))

## One short line on what "citizens" are (how the economy counts your people); citizens_tip says more.
static func citizens_note() -> String:
	return "Citizens are how the economy counts your people: about %d per person." % Colony.ECON_SCALE

static func citizens_tip() -> String:
	return ("The economy counts your people as citizens: %d for each person at the charter. Since then they move in and"
		+ " out with jobs, satisfaction and free beds. People (the top bar's count) is the number to watch.") % Colony.ECON_SCALE

# --- Words --------------------------------------------------------------------------------------------------

static func cause_text(cause: int) -> String:
	return CAUSE_TEXT[cause] if cause >= 0 and cause < CAUSE_TEXT.size() else "no clear cause"

## Kinds whose record has a cause only for the books: "Why" stays empty (look-fix).
const NO_WHY := [DE.NewsKind.EXCHANGE_OPEN, DE.NewsKind.LISTING]

## A news item's cause in words, "" when there is none worth reading.
static func news_why(it: Dictionary) -> String:
	var cause := int(it.get("cause", 0))
	if int(it.get("kind", -1)) == DE.NewsKind.POLICY_CHANGE and int(it.get("subject", -1)) == News.POL_RESERVE_AUTO:
		return ""                        # small-6: "your decision" beside "back to its rules" said the opposite
	return "" if cause == DE.Cause.NONE or int(it.get("kind", -1)) in NO_WHY else cause_text(cause)

static func good_name(g: int) -> String:
	return String(DE.GOOD_NAMES[g]) if g >= 0 and g < DE.G else "goods"

static func class_name_of(c: int) -> String:
	return String(DE.CLS_NAMES[c]) if c >= 0 and c < DE.CLS_COUNT else "workers"

static func sector_kind(si: int) -> String:
	return String(DE.SECTORS[si].kind) if si >= 0 and si < DE.SECTORS.size() else ""

static func sector_name(si: int) -> String:
	return String(SECTOR_NAMES.get(sector_kind(si), sector_kind(si).capitalize()))

static func role_index(role_id: String) -> int:
	return DE.ROLE_IDS.find(role_id)

static func role_name(r: int) -> String:
	return String(DE.ROLES[r].name) if r >= 0 and r < DE.ROLE_COUNT else ""

## Row index of fid in the firms SoA (-1 = not active).
static func firm_row(snap: Dictionary, fid: int) -> int:
	var f: Dictionary = snap.get("firms", {})
	var ids = f.get("fid", [])
	for i in ids.size():
		if int(ids[i]) == fid:
			return i
	return -1

## A firm's generated name (snapshot extension firms.name[]), else "<Sector> #fid".
static func firm_name(snap: Dictionary, fid: int) -> String:
	var f: Dictionary = snap.get("firms", {})
	var i := firm_row(snap, fid)
	if i < 0:
		return "Company #%d" % fid
	var names = f.get("name", [])
	if i < names.size() and String(names[i]) != "":
		return String(names[i])
	var kinds = f.get("kind", [])
	return "%s #%d" % [sector_name(int(kinds[i]) if i < kinds.size() else -1), fid]

## SoA column value for fid (0 when the column or row is missing).
static func firm_col(snap: Dictionary, fid: int, col: String) -> int:
	var f: Dictionary = snap.get("firms", {})
	var i := firm_row(snap, fid)
	var arr = f.get(col, [])
	return int(arr[i]) if i >= 0 and i < arr.size() else 0

## One why() item -> "the sawmill closed (54%)". Evidence keys understood: fid/firm, good, class, jobs, wage, n, text.
static func why_line(snap: Dictionary, it: Dictionary) -> String:
	var ev: Dictionary = it.get("evidence", {}) if typeof(it.get("evidence")) == TYPE_DICTIONARY else {}
	var s := String(ev.get("text", ""))
	if s == "":
		s = cause_text(int(it.get("cause", 0)))
		var bits: Array = []
		if ev.has("fid"):
			bits.append(firm_name(snap, int(ev.fid)))
		if ev.has("good"):
			var g = ev.good
			bits.append(good_name(DE.GOOD_IDS.find(g) if typeof(g) == TYPE_STRING else int(g)))
		if ev.has("class"):
			var c = ev["class"]
			bits.append(class_name_of(DE.CLS_IDS.find(c) if typeof(c) == TYPE_STRING else int(c)))
		if ev.has("jobs"):
			bits.append("%s jobs" % num(int(ev.jobs)))
		if not bits.is_empty():
			s += " (" + ", ".join(bits) + ")"
	var p := int(it.get("pct_bp", 0))
	return s + (" - %s of the move" % pct(p) if p > 0 else "")

## "Unemployment 12%: the sawmill closed, 40 jobs lost (60% of the move); ..." from a why() list.
static func why_text(snap: Dictionary, head: String, items: Array) -> String:
	if items.is_empty():
		return head + "\nNo single cause stands out yet."
	var lines: Array = [head]
	for it in items.slice(0, 3):
		if typeof(it) == TYPE_DICTIONARY:
			lines.append("- " + why_line(snap, it))
	return "\n".join(lines)

## News item text: the sim's template text, else kind + cause words.
static func news_text(snap: Dictionary, it: Dictionary) -> String:
	var t := String(it.get("text", ""))
	if t != "":
		return t
	var k := int(it.get("kind", 0))
	var head: String = NEWS_TEXT[k] if k >= 0 and k < NEWS_TEXT.size() else "News"
	var c := int(it.get("cause", 0))
	if k >= DE.NewsKind.FIRM_OPEN and k <= DE.NewsKind.FIRM_BANKRUPT:
		head += ": " + firm_name(snap, int(it.get("subject", 0)))
	elif k == DE.NewsKind.PRICE_MOVE:
		head = "%s %s" % [good_name(int(it.get("subject", 0))), pct_signed(int(it.get("mag_bp", 0)))]
	return head + (" - " + cause_text(c) if c != DE.Cause.NONE else "")

## True for news that deserves a toast.
static func is_big(it: Dictionary) -> bool:
	var k := int(it.get("kind", -1))
	if k in BIG_NEWS:
		return true
	return k == DE.NewsKind.LAYOFF and int(it.get("a", 0)) >= BIG_LAYOFF

# --- Lever ownership (same rule as officials.owner_role, read from the snapshot) -----------------------------

## {} = the player holds the lever, else {role, role_id, role_name, official, reason} (= econ.lever_owner).
static func lever_owner_snap(snap: Dictionary, cmd: Dictionary) -> Dictionary:
	var ty := String(cmd.get("type", ""))
	if ty in ["econ_hire_official", "econ_fire_official", "econ_investigate", "econ_hand_back"]:
		return {}
	var offs: Dictionary = snap.get("officials", {})
	for row in offs.get("roles", []):
		if not bool(row.get("filled", false)):
			continue
		var r := int(row.get("role", -1))
		if r < 0 or r >= DE.ROLE_COUNT:
			continue
		var def: Dictionary = DE.ROLES[r]
		if not ty in def.cmds:
			continue
		if def.has("goods") and cmd.has("good") and not String(cmd.good) in def.goods:
			continue
		var who := String((row.get("official", {}) as Dictionary).get("name", ""))
		var key := OF.setting_key(cmd)
		var held := false
		for h in row.get("held", []):
			held = held or (key != "" and String((h as Dictionary).get("key", "")) == key)
		return {"role": r, "role_id": DE.ROLE_IDS[r], "role_name": def.name, "official": who, "held": held,
			"reason": "The %s%s runs this. You can still set it yourself: they stay on." % [String(def.name).to_lower(),
				(" (" + who + ")") if who != "" else ""]}
	return {}

## The role row (snapshot officials.roles[]) that owns command type `ty`, {} when none is filled.
static func owner_row(snap: Dictionary, ty: String) -> Dictionary:
	var offs: Dictionary = snap.get("officials", {})
	for row in offs.get("roles", []):
		var r := int(row.get("role", -1))
		if bool(row.get("filled", false)) and r >= 0 and r < DE.ROLE_COUNT and ty in DE.ROLES[r].cmds:
			return row
	return {}

# --- Widgets (all themed; sizes in art px) ------------------------------------------------------------------

## Dark body label on parchment. k = font multiple.
static func label(parent: Control, text: String, k: int = 1) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, k)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if parent != null:
		parent.add_child(l)
	return l

## Section heading: dark brown, outlined face.
static func heading(parent: Control, text: String) -> Label:
	var l := label(parent, text)
	l.theme_type_variation = &"PanelTitle"
	GameTheme.set_font(l, 1)
	return l

## Muted small note.
static func note(parent: Control, text: String) -> Label:
	var l := label(parent, text)
	l.add_theme_color_override(&"font_color", MUTED)
	return l

## A label that shows a tooltip on hover (mouse filter PASS so the tooltip fires).
static func hover_label(parent: Control, text: String, tip: String = "") -> Label:
	var l := label(parent, text)
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	l.tooltip_text = tip
	return l

## Carved wood button.
static func button(parent: Control, text: String, art_h: int = 15) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	b.focus_mode = Control.FOCUS_NONE
	GameTheme.set_font(b, 1)
	GameTheme.set_min(b, Vector2(0, art_h))
	if parent != null:
		parent.add_child(b)
	return b

static func hbox(parent: Control, sep: int = 4) -> HBoxContainer:
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, sep)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if parent != null:
		parent.add_child(h)
	return h

static func vbox(parent: Control, sep: int = 2) -> VBoxContainer:
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, sep)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if parent != null:
		parent.add_child(v)
	return v

static func grid(parent: Control, cols: int, sep: int = 2) -> GridContainer:
	var g := GridContainer.new()
	g.columns = cols
	GameTheme.set_sep(g, sep)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if parent != null:
		parent.add_child(g)
	return g

static func spacer(parent: Control) -> Control:
	var c := Control.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(c)
	return c

## A parchment well (Slot look) to group a block; returns the inner VBox.
static func card(parent: Control, art_min := Vector2.ZERO) -> VBoxContainer:
	var pc := PanelContainer.new()
	pc.theme_type_variation = &"ResourceBar"
	pc.mouse_filter = Control.MOUSE_FILTER_PASS
	if art_min != Vector2.ZERO:
		GameTheme.set_min(pc, art_min)
	parent.add_child(pc)
	return vbox(pc, 1)

## Vertical scroll area (themed scrollbars) holding a VBox; returns the VBox.
static func scroll(parent: Control, art_min := Vector2.ZERO) -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if art_min != Vector2.ZERO:
		GameTheme.set_min(sc, art_min)
	parent.add_child(sc)
	var v := vbox(sc, 1)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return v

## Slim themed progress bar (0..max).
static func bar(parent: Control, art_w: int = 60) -> ProgressBar:
	var b := ProgressBar.new()
	b.show_percentage = false
	b.mouse_filter = Control.MOUSE_FILTER_PASS
	GameTheme.set_min(b, Vector2(art_w, 6))
	parent.add_child(b)
	return b

## Fixed-width cell label (art px) for table columns.
static func cell(parent: Control, text: String, art_w: int, right := false) -> Label:
	var l := label(parent, text)
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	GameTheme.set_min(l, Vector2(art_w, 0))
	if right:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return l

## Remove every child (rows rebuilt on data change only).
static func clear(c: Node) -> void:
	for ch in c.get_children():
		c.remove_child(ch)
		ch.queue_free()

## Is a button under `root` held down right now (pressed, not let go yet)? A button acts when it is let go, so a list that
## makes new ones in between loses the click: a timed redraw asks this once it has something new to show, and waits for
## its next look. A toggle's is_pressed() is its on / off state; held down, it draws the other one.
static func held(root: Node) -> bool:
	for b in root.find_children("*", "BaseButton", true, false):
		if not b.toggle_mode:
			if b.is_pressed():
				return true
		elif b.get_draw_mode() == (BaseButton.DRAW_NORMAL if b.button_pressed else BaseButton.DRAW_PRESSED):
			return true
	return false
