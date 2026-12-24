extends VBoxContainer
## v0.2.1 lane L20: the arms market, the lower half of the Army screen's Arms tab (army_screen.gd hosts it in its
## kept "ArmsMarketPanel" slot). Family workshops sell arms to the armoury only: their offers (2 days, no haggling),
## the government's requests (a form, then up to 3 family bids over about a day beside the public workshops' quote),
## the open deals (a late delivery pays 25% less) and what squads still need. Every family row carries the family's
## banner swatch (its crest colour, the swallow-tail pennant) and "Family N"; every public row the square brass
## standard and "Public", so private work the government can't use never looks like the public workshops'.
## Read-only on the sim: everything the player does leaves as a command dict through `command` (sim/commands.gd).

signal command(cmd: Dictionary)

const Commands = preload("res://sim/commands.gd")
const MarketScr = preload("res://sim/army/arms_market.gd")
const Arms = preload("res://sim/army/arms.gd")
const Industry = preload("res://sim/industry.gd")
const B = preload("res://sim/army/barracks.gd")
const Defs = preload("res://sim/defs.gd")
const MeView = preload("res://game/me_view.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")

const HEADING := Color("#5e3424")
const DIM := Color("#7d5c47")
const WARN := Color("#9c2f22")
const GOOD := Color("#3d6b2c")
const GRADE_NAMES := ["Standard", "Fine", "Superior"]
const STATE_NAMES := ["Being made", "Ready at the shop", "On the cart"]
const MISS_TEXT := ["", "No family workshop can make this.", "Every family workshop is busy.",
	"No family workshop can finish it by day %d.", "Every family asks more than your top price."]
const COUNT_STEP := 5
const PRICE_STEP := 5
const WANT_ROWS := 4                 # "Ask for these" shortcuts shown from the want list

var sim = null
var me := 0
var styles: Dictionary = {}          # the Army screen's compact button styleboxes (set before sync)
var items: Array = []                # what the colony can have made (the Army screen's _makeable())
var builds := 0                      # rebuilds so far (tests)
var _sig := -1

# The request form (kept across rebuilds).
var req_item := -1
var req_count := 10
var req_due := 0                     # shown day (1-based); 0 = pick today + 2 at the next sync
var req_max := 0                     # top price each, 0 = any
var req_auto := true

func _init() -> void:
	name = "ArmsMarket"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(self, 2)

## Rebuild the rows only when what they show changed (or force). Called by the Army screen at its refresh rate.
func sync(s, me_id: int, makeable: Array, force := false) -> void:
	sim = s
	me = me_id
	items = makeable
	var mk = market()
	if mk == null:
		if force or (_sig != -2 and not EUI.held(self)):
			_sig = -2
			_clear()
			_wrap(self, "No market here yet.", DIM)
		return
	var today := MarketScr.day_of(_now()) + 1
	if req_due <= today:
		req_due = today + 2
	if not items.is_empty() and not items.has(req_item):
		req_item = int(items[0])
	var sig := _signature(mk, today)
	if not force and (sig == _sig or EUI.held(self)):
		return
	_sig = sig
	_rebuild(mk, today)

func market():
	if sim == null:
		return null
	var c = MeView.colony(sim, me)
	return null if c == null else c.get("arms_market")

func _now() -> int:
	var c = MeView.colony(sim, me) if sim != null else null
	return int(c.tick) if c != null else (int(sim.tick) if sim != null else 0)

func _money() -> bool:
	var mk = market()
	var h = mk.host if mk != null else null
	return h != null and bool(h.am_money())

static func _mix(h: int, v: int) -> int:
	return (h * 31 + v) & 0x3fffffffffff

func _signature(mk, today: int) -> int:
	var h := 17
	for a in [mk.of, mk.rq, mk.bd, mk.dl]:
		h = _mix(h, (a as PackedInt32Array).size())
		for v in a:
			h = _mix(h, v)
	for v in mk.want_list():
		h = _mix(h, v)
	h = _mix(h, today)
	h = _mix(h, req_item * 7919 + req_count * 31 + req_due)
	h = _mix(h, req_max * 2 + int(req_auto))
	h = _mix(h, int(_money()))
	h = _mix(h, items.size() * 97 + styles.size())
	var c = MeView.colony(sim, me)
	if c != null:   # owners and crests of the shops in the market (a family can move out)
		for d in mk.offers_view():
			h = _mix(h, int(d.hid) * 13 + family_n(sim, int(d.hid)))
		for d in mk.deals_view():
			h = _mix(h, int(d.hid) * 13 + family_n(sim, int(d.hid)) + 5 * int(bool(d.late)) + 11 * int(bool(d.can_cancel)))
	return h

# --- Build ------------------------------------------------------------------------------------------------------

func _clear() -> void:
	for ch in get_children():
		remove_child(ch)
		ch.queue_free()

func _rebuild(mk, today: int) -> void:
	builds += 1
	_clear()
	_wrap(self, "Today is day %d. Family workshops sell to the armoury only and never to other colonies. Their arms are private: the government can't put them to work until it buys them." % today, DIM).name = "MarketIntro"
	_build_offers(mk, today)
	_build_requests(mk, today)
	_build_deals(mk)

func _build_offers(mk, _today: int) -> void:
	var offers: Array = mk.offers_view()
	var hr := _hbox(self)
	_label(hr, "Offers (%d)" % offers.size(), HEADING)
	_label(hr, "  An offer lasts 2 days. The price is fixed.", DIM)
	if offers.is_empty():
		_label(self, "No family offers right now.", DIM).name = "NoOffers"
		return
	var box := VBoxContainer.new()
	box.name = "Offers"
	GameTheme.set_sep(box, 1)
	add_child(box)
	for o in offers:
		var id := int(o.id)
		var r := _hbox(box)
		r.name = "Offer_%d" % id
		_family_tag(r, int(o.hid))
		var what := "%d %s %s" % [int(o.count), GRADE_NAMES[clampi(int(o.grade), 0, 2)], _word(int(o.item), int(o.count))]
		var l := _label(r, "%s  %s each (%d in all)  %s  ends day %d" % [what, _price(int(o.price_each), int(o.cur)),
			int(o.total), "in stock" if bool(o.held) else "ready day %d" % (int(o.ready_day) + 1),
			MarketScr.day_of(int(o.expires_tick)) + 1])
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.clip_text = true
		var a := _button(r, "Accept")
		a.name = "Accept_%d" % id
		a.pressed.connect(_emit.bind(Commands.arms_offer(0, id, "accept")))
		var d := _button(r, "Decline")
		d.name = "Decline_%d" % id
		d.pressed.connect(_emit.bind(Commands.arms_offer(0, id, "decline")))
		_tail(r)
	var all := _button(self, "Decline all")
	all.name = "DeclineAll"
	all.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	all.pressed.connect(_on_decline_all.bind(offers.map(func(o): return int(o.id))))

func _build_requests(mk, today: int) -> void:
	var reqs: Array = mk.requests_view()
	var hr := _hbox(self)
	_label(hr, "Requests (%d/%d)" % [reqs.size(), MarketScr.REQUESTS_MAX], HEADING)
	_label(hr, "  Up to 3 families bid within about a day. Public workshops quote too.", DIM)
	_build_form(mk, today)
	if reqs.is_empty():
		_label(self, "No open requests.", DIM).name = "NoRequests"
		return
	var box := VBoxContainer.new()
	box.name = "Requests"
	GameTheme.set_sep(box, 1)
	add_child(box)
	for q in reqs:
		_build_request(box, mk, q)

func _build_form(mk, today: int) -> void:
	# Want-list shortcuts: one click fills the form with what squads still need.
	var want: PackedInt32Array = mk.want_list()
	var wr := HFlowContainer.new()
	wr.name = "MarketWant"
	GameTheme.set_sep(wr, 2)
	var shown := 0
	for item in mini(want.size(), Arms.ARMS_COUNT):
		if want[item] <= 0 or shown >= WANT_ROWS or not items.has(item):
			continue
		if shown == 0:
			_label(wr, "Squads need:", HEADING)
		var b := _button(wr, "%d %s" % [want[item], _word(item, want[item])])
		b.name = "Want_%d" % item
		b.tooltip_text = "Fill the request form with this"
		b.pressed.connect(_on_want.bind(item, want[item]))
		shown += 1
	if shown > 0:
		add_child(wr)
	else:
		wr.free()
	if items.is_empty():
		_wrap(self, "Research the Armoury before asking families for arms.", DIM).name = "FormLocked"
		return
	var f := HFlowContainer.new()
	f.name = "RequestForm"
	GameTheme.set_sep(f, 2)
	add_child(f)
	_label(f, "Ask for:", HEADING)
	_button(f, "<", Vector2(12, 0)).pressed.connect(_on_item.bind(-1))
	var il := _label(f, _title(req_item))
	il.name = "ReqItem"
	GameTheme.set_min(il, Vector2(64, 0))
	il.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_button(f, ">", Vector2(12, 0)).pressed.connect(_on_item.bind(1))
	_gap(f, 4)
	_button(f, "-", Vector2(12, 0)).pressed.connect(_on_count.bind(-COUNT_STEP))
	var cl := _label(f, str(req_count))
	cl.name = "ReqCount"
	GameTheme.set_min(cl, Vector2(18, 0))
	cl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_button(f, "+", Vector2(12, 0)).pressed.connect(_on_count.bind(COUNT_STEP))
	_gap(f, 4)
	_label(f, "by day", DIM)
	_button(f, "-", Vector2(12, 0)).pressed.connect(_on_due.bind(-1, today))
	var dl := _label(f, str(req_due))
	dl.name = "ReqDue"
	GameTheme.set_min(dl, Vector2(14, 0))
	dl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_button(f, "+", Vector2(12, 0)).pressed.connect(_on_due.bind(1, today))
	_gap(f, 4)
	_label(f, "top price", DIM)
	_button(f, "-", Vector2(12, 0)).pressed.connect(_on_max.bind(-PRICE_STEP))
	var ml := _label(f, "any" if req_max <= 0 else str(req_max))
	ml.name = "ReqMax"
	GameTheme.set_min(ml, Vector2(18, 0))
	ml.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_button(f, "+", Vector2(12, 0)).pressed.connect(_on_max.bind(PRICE_STEP))
	_gap(f, 4)
	var au := _button(f, "Auto pick: On" if req_auto else "Auto pick: Off")
	au.name = "ReqAuto"
	au.tooltip_text = "On: the best bid is taken when bidding closes"
	au.pressed.connect(_on_auto_form)
	var why: String = mk.can_post(req_item, req_count, req_due - 1)
	var post := _button(f, "Post request")
	post.name = "PostRequest"
	post.disabled = why != ""
	post.pressed.connect(_on_post)
	if why != "":
		_label(f, _plain(why), WARN).name = "PostWhy"

func _build_request(box: Control, mk, q: Dictionary) -> void:
	var id := int(q.id)
	var r := _hbox(box)
	r.name = "Request_%d" % id
	var what := "%d %s by day %d" % [int(q.count), _word(int(q.item), int(q.count)), int(q.due_day) + 1]
	if int(q.max_price) > 0:
		what += ", top price %s" % _price(int(q.max_price), -1)
	var status := ""
	if bool(q.window_open):
		status = "bids close day %d" % (MarketScr.day_of(int(q.posted_tick) + MarketScr.BID_WINDOW) + 1)
	else:
		status = "bidding closed"
	var l := _label(r, "%s   (%s)" % [what, status], HEADING)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.clip_text = true
	var au := _button(r, "Auto pick: On" if bool(q.auto) else "Auto pick: Off")
	au.name = "Auto_%d" % id
	au.pressed.connect(_emit.bind(Commands.arms_request(0, "auto", {"id": id, "on": not bool(q.auto)})))
	var x := _button(r, "Cancel")
	x.name = "CancelReq_%d" % id
	x.pressed.connect(_emit.bind(Commands.arms_request(0, "cancel", {"id": id})))
	_tail(r)
	var bids: Array = q.bids
	for bdd in bids:
		var row := int(bdd.row)
		var br := _hbox(box)
		br.name = "Bid_%d_%d" % [id, row]
		_gap(br, 8)
		_family_tag(br, int(bdd.hid))
		var rec := "new workshop" if int(bdd.deliveries) == 0 else "%d of %d on time" % [int(bdd.on_time), int(bdd.deliveries)]
		var bl := _label(br, "%s each, %s, ready day %d, %s" % [_price(int(bdd.price_each), int(bdd.cur)),
			GRADE_NAMES[clampi(int(bdd.grade), 0, 2)], int(bdd.ready_day) + 1, rec])
		bl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bl.clip_text = true
		if int(bdd.ready_day) > int(q.due_day):
			bl.add_theme_color_override(&"font_color", WARN)
		var p := _button(br, "Pick")
		p.name = "Pick_%d_%d" % [id, row]
		p.disabled = not bool(mk.can_pick(id, row))
		p.pressed.connect(_emit.bind(Commands.arms_request(0, "pick", {"id": id, "row": row})))
		_tail(br)
	var pub: Dictionary = q.public
	var pr := _hbox(box)
	pr.name = "Public_%d" % id
	_gap(pr, 8)
	_public_tag(pr)
	var pl: Label
	if pub.is_empty():
		pl = _label(pr, "Public workshops can't quote this now.", DIM)
	else:
		pl = _label(pr, "Public workshops: %s each in materials, ready day %d" % [_price(int(pub.cost_each), -1),
			int(pub.ready_day) + 1])
	pl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pl.clip_text = true
	var pp := _button(pr, "Pick")
	pp.name = "Pick_%d_public" % id
	pp.disabled = pub.is_empty() or not bool(mk.can_pick(id, -1))
	pp.pressed.connect(_emit.bind(Commands.arms_request(0, "pick", {"id": id, "row": -1})))
	_tail(pr)
	if bids.is_empty():
		var why := ""
		if bool(q.window_open):
			why = "Waiting for family bids."
		else:
			var m := clampi(int(q.reason), 0, MISS_TEXT.size() - 1)
			why = String(MISS_TEXT[m]) % (int(q.due_day) + 1) if m == MarketScr.MISS_TOO_SLOW else String(MISS_TEXT[m])
			if why == "":
				why = "No family bid."
		var wl := _label(box, "      " + why, DIM if bool(q.window_open) else WARN)
		wl.name = "ReqNote_%d" % id

func _build_deals(mk) -> void:
	var deals: Array = mk.deals_view()
	var hr := _hbox(self)
	_label(hr, "Deliveries (%d)" % deals.size(), HEADING)
	_label(hr, "  On time pays the full price. A late delivery pays 25% less.", DIM)
	if deals.is_empty():
		_label(self, "No deals yet. Accept an offer or pick a bid.", DIM).name = "NoDeals"
		return
	var box := VBoxContainer.new()
	box.name = "Deals"
	GameTheme.set_sep(box, 1)
	add_child(box)
	for d in deals:
		var id := int(d.id)
		var r := _hbox(box)
		r.name = "Deal_%d" % id
		_family_tag(r, int(d.hid))
		var cur := int(d.cur)
		var txt := "%d of %d %s   %s each   due day %d   %s" % [int(d.made), int(d.count), _word(int(d.item), int(d.count)),
			_price(int(d.price_each), cur), maxi(int(d.due_day) + 1, 1), STATE_NAMES[clampi(int(d.state), 0, 2)]]
		var l := _label(r, txt)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.clip_text = true
		if bool(d.late):
			var lt := _label(r, "Late: pays 25% less", WARN)
			lt.name = "Late_%d" % id
		if bool(d.can_cancel):
			var x := _button(r, "Cancel")
			x.name = "CancelDeal_%d" % id
			x.pressed.connect(_emit.bind(Commands.arms_deal(0, id)))
		_tail(r)
		if bool(d.waiting_pay):
			var w := _label(box, "      Waiting for payment: the treasury is %s short." % _price(int(d.short), cur), WARN)
			w.name = "Short_%d" % id

# --- Ownership marks ---------------------------------------------------------------------------------------------

## The number a family is shown with: ViewApi.crest in both modes (v0.2.1 arms2: no household-id fallback here;
## 0 = its family is gone, shown grey).
static func family_n(s, hid: int) -> int:
	return int(ViewApi.crest(s, hid)) if s != null else 0

## A family row's lead: its banner swatch (the swallow-tail pennant in its crest colour) and "Family N".
func _family_tag(parent: Control, hid: int) -> HBoxContainer:
	var t := HBoxContainer.new()
	t.name = "FamilyTag"
	GameTheme.set_sep(t, 2)
	parent.add_child(t)
	var n := family_n(sim, hid)
	_chip(t, OwnMarks.family_chip(n)).name = "FamilyChip"
	var l := _label(t, "%s %d" % [OwnMarks.FAMILY_WORD, n], OwnMarks.FAMILY_TEXT)
	l.name = "FamilyWord"
	GameTheme.set_min(l, Vector2(44, 0))
	return t

## A public row's lead: the square brass standard and "Public".
func _public_tag(parent: Control) -> HBoxContainer:
	var t := HBoxContainer.new()
	t.name = "PublicTag"
	GameTheme.set_sep(t, 2)
	parent.add_child(t)
	_chip(t, OwnMarks.public_chip()).name = "PublicChip"
	var l := _label(t, OwnMarks.PUBLIC_WORD, OwnMarks.PUBLIC_TEXT)
	l.name = "PublicWord"
	GameTheme.set_min(l, Vector2(44, 0))
	return t

func _chip(parent: Control, tex: Texture2D) -> TextureRect:
	var c := TextureRect.new()
	c.texture = tex
	c.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	c.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	c.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(c, Vector2(OwnMarks.CHIP_SIZE))
	parent.add_child(c)
	return c

# --- Building info panel (colony_hud) ---------------------------------------------------------------------------

## Lines for a private arms shop's building panel: who it sells to, then its open deals (plain English).
static func shop_lines(c, b) -> PackedStringArray:
	var out := PackedStringArray()
	out.append("Arms shop: the government can't use its arms until it buys them.")   # the one Private line sits on top (ownership_view)
	out.append("Sells to the armoury only. Never to other colonies.")
	var mk = c.get("arms_market") if c != null else null
	if mk == null:
		return out
	var deals: Array = mk.deals_of(int(b.id))
	if deals.is_empty():
		out.append("No deals with the government.")
		return out
	for d in deals:
		var s := "Deal: %d of %d %s, due day %d, %s each" % [int(d.made), int(d.count),
			_word(int(d.item), int(d.count)), maxi(int(d.due_day) + 1, 1), _price(int(d.price_each), int(d.cur))]
		if bool(d.late):
			s += " (late: pays 25% less)"
		out.append(s)
	return out

## True for a family-owned arms workshop (its panel shows shop_lines instead of recipe and staffing).
static func is_private_shop(b) -> bool:
	if b == null or int(b.get("own", 0)) == 0:
		return false
	return bool(Defs.bdef(String(b.get("kind", ""))).get("arms_shop", false))

# --- Text ----------------------------------------------------------------------------------------------------------

static func _title(item: int) -> String:
	if item < 0 or item >= Industry.ARMS_NAMES.size():
		return "?"
	return String(Industry.ARMS_NAMES[item]).capitalize()

static func _word(item: int, n: int) -> String:
	return B.arms_word(item, n)

## cur: 1 coins, 0 goods (value points before a charter), -1 the market's current unit.
static func _price(v: int, cur: int) -> String:
	if cur == 1:
		return "%d coins" % v
	if cur == 0:
		return "%d in goods" % v
	return str(v)

static func _plain(why: String) -> String:
	match why:
		"latest day must be after today":
			return "Pick a day after today."
		"at most 8 open requests":
			return "8 requests are open already."
		"not researched":
			return "Not researched yet."
		"count must be 1-999":
			return "Ask for 1 to 999."
	return why.capitalize()

# --- Handlers ------------------------------------------------------------------------------------------------------

func _emit(cmd: Dictionary) -> void:
	var c := cmd.duplicate()
	c["tick"] = int(sim.tick) if sim != null else 0
	command.emit(c)

## `shown`: the offers on the list the button stands under. One that came in while it was held is not declined unseen.
func _on_decline_all(shown: Array) -> void:
	var mk = market()
	if mk == null:
		return
	for o in mk.offers_view():
		if int(o.id) in shown:
			_emit(Commands.arms_offer(0, int(o.id), "decline"))

func _on_post() -> void:
	var mk = market()
	if mk == null or mk.can_post(req_item, req_count, req_due - 1) != "":
		return
	_emit(Commands.arms_request(0, "post", {"item": req_item, "count": req_count, "due_day": req_due - 1,
		"max_price": req_max, "auto": req_auto}))

func _on_want(item: int, n: int) -> void:
	req_item = item
	req_count = clampi(n, 1, MarketScr.COUNT_MAX)
	_resync()

func _on_item(step: int) -> void:
	if items.is_empty():
		return
	var i := items.find(req_item)
	req_item = int(items[posmod(i + step, items.size())])
	_resync()

func _on_count(step: int) -> void:
	var n := req_count + step
	if step > 0 and req_count == 1:
		n = step
	req_count = clampi(n, 1, MarketScr.COUNT_MAX)
	_resync()

func _on_due(step: int, today: int) -> void:
	req_due = maxi(today + 1, req_due + step)
	_resync()

func _on_max(step: int) -> void:
	req_max = maxi(0, req_max + step)
	_resync()

func _on_auto_form() -> void:
	req_auto = not req_auto
	_resync()

func _resync() -> void:
	if sim != null:
		sync(sim, me, items, false)

# --- Widgets (as army_screen.gd) -----------------------------------------------------------------------------------

func _hbox(parent: Control) -> HBoxContainer:
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 3)
	parent.add_child(h)
	return h

func _gap(parent: Control, art: int) -> void:
	var g := Control.new()
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(g, Vector2(art, 1))
	parent.add_child(g)

## Keeps a row's last button clear of the scroll bar.
func _tail(parent: Control) -> void:
	_gap(parent, 10)

func _button(parent: Control, text: String, art_min := Vector2.ZERO) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	b.focus_mode = Control.FOCUS_NONE
	GameTheme.set_font(b, 1)
	if art_min != Vector2.ZERO:
		GameTheme.set_min(b, art_min)
	for st in styles:
		b.add_theme_stylebox_override(st, styles[st])
	parent.add_child(b)
	return b

func _label(parent: Control, text: String, color = null) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, 1)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if color != null:
		l.add_theme_color_override(&"font_color", color)
	parent.add_child(l)
	return l

func _wrap(parent: Control, text: String, color = null) -> Label:
	var l := _label(parent, text, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l
