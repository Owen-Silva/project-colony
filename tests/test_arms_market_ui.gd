extends RefCounted
## v0.2.1 lane L20 (arms market UI): ui/arms_market_panel.gd on the Army screen's Arms tab, and a private arms
## shop's building panel lines (ui/colony_hud.gd). A real Sim; the market is seeded by the test itself through its
## row tables (seed_market below, also used by tools/qa/army_screen_shots.gd), never by the UI. Checks read only
## what the panel built or emitted.

const Defs = preload("res://sim/defs.gd")
const Arms = preload("res://sim/army/arms.gd")
const MarketScr = preload("res://sim/army/arms_market.gd")
const ColonyArmy = preload("res://sim/colony_army.gd")
const Commands = preload("res://sim/commands.gd")
const MarketPanel = preload("res://ui/arms_market_panel.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")
const AS = preload("res://tests/test_army_screen.gd")
const Colony = preload("res://sim/colony.gd")

const SEED := 7272

## A host with a fixed public quote (the colony host's real one, lane arms2, needs staffed public workshops; these
## tests keep a set quote so the panel's public row is there whatever the seed's town holds).
class QuoteHost extends ColonyArmy.ArmsHost:
	func am_public_ready(_item: int, n: int) -> int:
		return am_now() + MarketScr.DAY * (2 + int(n / 20.0))

# --- seeding (QA + tests) -----------------------------------------------------------------------------------

static func _spot(c, kind: String) -> Vector2i:
	var sz: Vector2i = Defs.bdef(kind).size
	for off: Vector2i in Colony._rings(24):
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) != "":
			continue
		var ok := true
		for oy in range(-1, sz.y + 1):
			for ox in range(-1, sz.x + 1):
				if not c.world.passable(x + ox, y + oy):
					ok = false
		if ok:
			return Vector2i(posmod(x, Defs.WORLD_W), y)
	return Vector2i(-1, -1)

## Three family smithies (owners 2, 3, 5) as market makers; returns their building ids.
static func family_shops(c) -> Array:
	var out: Array = []
	for own in [2, 3, 5]:
		var p := _spot(c, "smithy")
		if p.x < 0:
			print("arms market seed: no spot for a smithy (%s)" % c.placement_error("smithy", c.home.x + 3, c.home.y + 3))
			break
		var id: int = c.place_for("smithy", p.x, p.y, own)
		if id <= 0:
			break
		c.complete(c.building(id))
		out.append(id)
	return out

## A market with 2 offers, 1 request with 3 bids (and the public quote), and 2 deals (one late and waiting for
## payment). Returns {shops, offers, request, deals}; {} when the shops could not be placed.
static func seed_market(c) -> Dictionary:
	if c.get("arms_market") == null:
		ColonyArmy.arms_init(c)
	if c.tech != null:
		c.tech.unlock_all(true)   # the smithy and the modern arms need their research
	c.arms_host = QuoteHost.new(c)
	var m = c.arms_market
	m.attach(c.arms_host)
	var shops := family_shops(c)
	if shops.size() < 3:
		return {}
	var now: int = c.arms_host.am_now()   # the market's clock (the sim tick; the colony's own tick can trail it)
	var day := MarketScr.DAY
	var today := MarketScr.day_of(now)
	for k in shops.size():
		m.add_maker(int(shops[k]))
		var mi: int = m._maker_idx(int(shops[k]))
		m.mk[mi * MarketScr.MC + MarketScr.M_ON_TIME] = [4, 1, 0][k]
		m.mk[mi * MarketScr.MC + MarketScr.M_LATE] = [0, 2, 0][k]
	var A = Arms.Arms
	var cur := 1 if bool(c.arms_host.am_money()) else 0
	# offers: [id, bid, item, count, grade, price, ready, expires, held, cur]
	m.of.append_array(PackedInt32Array([1, int(shops[0]), A.RIFLE, 12, 1, 46, now + day, now + 2 * day - (day >> 2), 0, cur]))
	m.of.append_array(PackedInt32Array([2, int(shops[1]), A.CARTRIDGES, 200, 0, 2, now, now + 2 * day, 1, cur]))
	# request: [id, item, count, due, max, auto, posted, state, miss]
	m.rq.append_array(PackedInt32Array([3, A.MACHINE_GUN, 4, MarketScr.end_of_day(now + 4 * day), 0, 0, now, 0, 0]))
	# bids: [req, bid, price, ready, grade, cur]
	m.bd.append_array(PackedInt32Array([3, int(shops[0]), 130, now + 3 * day, 1, cur]))
	m.bd.append_array(PackedInt32Array([3, int(shops[1]), 118, now + 4 * day, 0, cur]))
	m.bd.append_array(PackedInt32Array([3, int(shops[2]), 150, now + 2 * day, 2, cur]))
	# deals: one on time, being made; one late and waiting for payment
	var d1 := PackedInt32Array(MarketScr.D_DEF)
	d1[MarketScr.D_ID] = 4
	d1[MarketScr.D_BID] = int(shops[2])
	d1[MarketScr.D_ITEM] = A.ASSAULT_RIFLE
	d1[MarketScr.D_COUNT] = 10
	d1[MarketScr.D_MADE] = 0
	d1[MarketScr.D_GRADE] = 1
	d1[MarketScr.D_PRICE] = 70
	d1[MarketScr.D_DUE] = MarketScr.end_of_day(now + 3 * day)
	d1[MarketScr.D_CUR] = cur
	var d2 := PackedInt32Array(MarketScr.D_DEF)
	d2[MarketScr.D_ID] = 5
	d2[MarketScr.D_BID] = int(shops[1])
	d2[MarketScr.D_ITEM] = A.GRENADE
	d2[MarketScr.D_COUNT] = 30
	d2[MarketScr.D_MADE] = 30
	d2[MarketScr.D_M0] = 22
	d2[MarketScr.D_M0 + 1] = 8
	d2[MarketScr.D_PRICE] = 9
	d2[MarketScr.D_DUE] = MarketScr.end_of_day(now) - day if today > 0 else now - 1   # a tick before now: late even on day 1
	d2[MarketScr.D_CUR] = cur
	d2[MarketScr.D_STATE] = MarketScr.HELD
	d2[MarketScr.D_WFROM] = now
	d2[MarketScr.D_SHORT] = 84
	m.dl.append_array(d1)
	m.dl.append_array(d2)
	m.next_id = 6
	return {"shops": shops, "offers": [1, 2], "request": 3, "deals": [4, 5]}

# --- helpers ----------------------------------------------------------------------------------------------------

static func _panel(t, s):
	if s.colony.tech != null:
		s.colony.tech.unlock_all(true)
	var p = MarketPanel.new()
	t.root.add_child(p)
	p.sync(s, 0, [Arms.Arms.SPEAR, Arms.Arms.RIFLE, Arms.Arms.MACHINE_GUN], true)
	return p

static func _f(n: Node, name: String):
	return n.find_child(name, true, false)

# --- tests ------------------------------------------------------------------------------------------------------

func scene_test_arms_market_ui_empty(t) -> void:
	var r := AS._with_barracks(SEED)
	var s = r[0]
	var p = _panel(t, s)
	t.check(p.builds == 1, "built once (%d)" % p.builds)
	for nm in ["NoOffers", "NoRequests", "NoDeals", "RequestForm", "PostRequest"]:
		t.check(_f(p, nm) != null, "empty market shows %s" % nm)
	t.check(_f(p, "DeclineAll") == null, "no Decline all without offers")
	var post = _f(p, "PostRequest")
	t.check(post != null and not post.disabled, "a valid default request can be posted")
	p.sync(s, 0, p.items, false)
	t.check(p.builds == 1, "unchanged market: no rebuild (%d)" % p.builds)
	# No market at all (a colony before arms_init) builds a one-line panel, never an error.
	var keep = s.colony.arms_market
	s.colony.arms_market = null
	p.sync(s, 0, p.items, false)
	t.check(_f(p, "NoOffers") == null and p.get_child_count() == 1, "no market: one line")
	s.colony.arms_market = keep
	p.queue_free()

func scene_test_arms_market_ui_rows(t) -> void:
	var r := AS._with_barracks(SEED)
	var s = r[0]
	var sd := seed_market(s.colony)
	t.check(not sd.is_empty(), "seeded the market (3 family shops)")
	if sd.is_empty():
		return
	var p = _panel(t, s)
	t.check(_f(p, "Offer_1") != null and _f(p, "Offer_2") != null, "two offer cards")
	t.check(_f(p, "Accept_1") != null and _f(p, "Decline_2") != null and _f(p, "DeclineAll") != null, "offer buttons")
	t.check(_f(p, "Request_3") != null, "the request row")
	for k in 3:
		t.check(_f(p, "Bid_3_%d" % k) != null and _f(p, "Pick_3_%d" % k) != null, "bid row %d with Pick" % k)
	t.check(_f(p, "Public_3") != null and _f(p, "Pick_3_public") != null, "the public row with Pick")
	t.check(not _f(p, "Pick_3_public").disabled, "the public row can be picked (queue has room)")
	# best first: 118 (shop 1) before 130 (shop 0) before 150 (shop 2)
	var b0 = _f(p, "Bid_3_0")
	var bl := ""
	for ch in (b0.get_children() if b0 != null else []):
		if ch is Label:
			bl += ch.text
	t.check(bl.contains("118"), "cheapest bid first (%s)" % bl)
	t.check(_f(p, "Deal_4") != null and _f(p, "Deal_5") != null, "two deal rows")
	t.check(_f(p, "CancelDeal_4") != null, "a deal not started can be cancelled")
	t.check(_f(p, "CancelDeal_5") == null, "a made deal waiting for pay can't be cancelled yet")
	var late = _f(p, "Late_5")
	t.check(late != null and String(late.text).contains("25% less"), "the late deal says it pays 25% less")
	t.check(_f(p, "Late_4") == null, "the on-time deal has no late mark")
	var sh = _f(p, "Short_5")
	t.check(sh != null and String(sh.text).contains("Waiting for payment"), "waiting for payment shown")
	var n0: int = p.builds
	s.colony.arms_market.of = s.colony.arms_market.of.slice(0, MarketScr.OC)   # an offer goes
	p.sync(s, 0, p.items, false)
	t.check(p.builds == n0 + 1 and _f(p, "Offer_2") == null, "a changed market rebuilds")
	p.queue_free()

func scene_test_arms_market_ui_commands(t) -> void:
	var r := AS._with_barracks(SEED)
	var s = r[0]
	if seed_market(s.colony).is_empty():
		t.check(false, "seeded the market")
		return
	if s.colony.tech != null:
		s.colony.tech.unlock_all(true)
	var scr = AS.new()._screen(t, s)
	var got: Array = []
	scr.command.connect(func(x): got.append(x))
	scr.show_tab(ArmyScreen.T_ARMS)
	var p = scr.market
	t.check(p != null and p.get_parent() == scr.market_slot and p.is_inside_tree(), "the panel sits in the Arms tab's slot")
	t.check(AS._find(scr, "MarketPending") == null, "no placeholder once the panel is there")
	t.check(_f(p, "Offer_1") != null, "the screen synced the panel")
	_f(p, "Pick_3_1").pressed.emit()
	_f(p, "Pick_3_public").pressed.emit()
	_f(p, "Accept_1").pressed.emit()
	_f(p, "CancelDeal_4").pressed.emit()
	_f(p, "Auto_3").pressed.emit()
	_f(p, "CancelReq_3").pressed.emit()
	var want := [Commands.arms_request(s.tick, "pick", {"id": 3, "row": 1}),
		Commands.arms_request(s.tick, "pick", {"id": 3, "row": -1}),
		Commands.arms_offer(s.tick, 1, "accept"),
		Commands.arms_deal(s.tick, 4),
		Commands.arms_request(s.tick, "auto", {"id": 3, "on": true}),
		Commands.arms_request(s.tick, "cancel", {"id": 3})]
	t.check(got.size() == want.size(), "%d commands (%d)" % [want.size(), got.size()])
	for i in mini(got.size(), want.size()):
		t.check(str(got[i]) == str(want[i]), "command %d: %s == %s" % [i, got[i], want[i]])
	got.clear()
	_f(p, "DeclineAll").pressed.emit()
	var gs := [str(got[0]), str(got[1])] if got.size() == 2 else []
	t.check(got.size() == 2 and gs.has(str(Commands.arms_offer(s.tick, 1, "decline")))
		and gs.has(str(Commands.arms_offer(s.tick, 2, "decline"))), "Decline all declines each offer (%s)" % [got])
	# The form: item, count, day, top price, auto off; Post sends a 0-based due day.
	got.clear()
	t.check(p.items.has(Arms.Arms.RIFLE), "rifles can be asked for once researched (%s)" % [p.items])
	p.req_item = Arms.Arms.RIFLE
	p.req_count = 25
	p._on_max(5)
	p._on_auto_form()
	var today := MarketScr.day_of(int(s.colony.arms_host.am_now())) + 1
	p._on_due(1, today)
	var due: int = p.req_due
	_f(p, "PostRequest").pressed.emit()
	t.check(got.size() == 1 and str(got[0]) == str(Commands.arms_request(s.tick, "post", {"item": Arms.Arms.RIFLE,
		"count": 25, "due_day": due - 1, "max_price": 5, "auto": false})), "post (%s)" % [got])
	p._on_due(-99, today)
	t.check(p.req_due == today + 1, "the day never goes below tomorrow (%d)" % p.req_due)
	p.req_count = 1
	p._on_count(-5)
	t.check(p.req_count == 1, "count stays at least 1")
	scr.queue_free()

func scene_test_arms_market_ui_markers(t) -> void:
	var r := AS._with_barracks(SEED)
	var s = r[0]
	if seed_market(s.colony).is_empty():
		t.check(false, "seeded the market")
		return
	var p = _panel(t, s)
	for nm in ["Offer_1", "Bid_3_0", "Bid_3_2", "Deal_4"]:
		var row = _f(p, nm)
		var chip = _f(row, "FamilyChip") if row != null else null
		var word = _f(row, "FamilyWord") if row != null else null
		t.check(chip is TextureRect and chip.texture != null, "%s: the family banner swatch" % nm)
		t.check(word is Label and String(word.text).begins_with(OwnMarks.FAMILY_WORD)
			and word.get_theme_color(&"font_color") == OwnMarks.FAMILY_TEXT, "%s: \"Family N\" in the family red" % nm)
		t.check(_f(row, "PublicChip") == null, "%s: never the public standard" % nm)
	var pub = _f(p, "Public_3")
	var pc = _f(pub, "PublicChip")
	var pw = _f(pub, "PublicWord")
	t.check(pc is TextureRect and pc.texture != null, "the public row: the brass standard")
	t.check(pw is Label and pw.text == OwnMarks.PUBLIC_WORD and pw.get_theme_color(&"font_color") == OwnMarks.PUBLIC_TEXT,
		"the public row: \"Public\" in brass")
	t.check(_f(pub, "FamilyChip") == null, "the public row has no family pennant")
	var fc: TextureRect = _f(_f(p, "Bid_3_0"), "FamilyChip")
	t.check(fc != null and pc != null and fc.texture.get_image().get_data() != pc.texture.get_image().get_data(),
		"the two marks are different pictures")
	p.queue_free()

func scene_test_arms_market_ui_shop_panel(t) -> void:
	var r := AS._with_barracks(SEED)
	var s = r[0]
	var sd := seed_market(s.colony)
	if sd.is_empty():
		t.check(false, "seeded the market")
		return
	var shop = s.colony.building(int(sd.shops[2]))
	t.check(MarketPanel.is_private_shop(shop), "a family smithy is a private arms shop")
	var lines: PackedStringArray = MarketPanel.shop_lines(s.colony, shop)
	t.check(lines.size() == 3 and lines[0].contains("government can't use"), "the private line first (%s)" % [lines])
	t.check(lines.size() == 3 and lines[1].begins_with("Sells to the armoury only"), "then who it sells to (%s)" % [lines])
	t.check(lines.size() == 3 and lines[2].contains("0 of 10") and lines[2].contains("due day"), "its open deal (%s)" % [lines])
	var late: PackedStringArray = MarketPanel.shop_lines(s.colony, s.colony.building(int(sd.shops[1])))
	t.check(late.size() == 3 and late[2].contains("25% less"), "a late deal says so (%s)" % [late])
	var hud = ColonyHud.new()
	t.root.add_child(hud)
	hud.show_building(s, int(sd.shops[2]))
	var txt := String(hud._info.text)
	t.check(txt.contains("Sells to the armoury only") and txt.contains("government can't use"), "the building panel shows the shop lines:\n%s" % txt)
	t.check(txt.begins_with("Private - "), "the building panel leads with whose it is:\n%s" % txt)
	t.check(not hud.auto.visible and not hud._workers_row.visible, "no automation or staffing controls")
	t.check(hud.crew == null or not hud.crew.visible, "no crew section")
	# A public smithy keeps its normal panel.
	var p := _spot(s.colony, "smithy")
	var pid: int = s.colony.place("smithy", p.x, p.y) if p.x >= 0 else 0
	if pid > 0:
		s.colony.complete(s.colony.building(pid))
		t.check(not MarketPanel.is_private_shop(s.colony.building(pid)), "a public smithy is not private")
		hud.show_building(s, pid)
		t.check(not String(hud._info.text).contains("Sells to the armoury only"), "the public smithy: normal lines")
	hud.queue_free()
