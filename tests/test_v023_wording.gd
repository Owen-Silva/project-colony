extends RefCounted
## Lane v023-wording (2026-12-15): UI-text honesty. Plane lines count "flying / parked", boat lines "sailing / docked"
## (ui/transport/lines_panel.gd fleet_text); the freight page's Buy out status says the shown price is only an estimate
## and, once the sim's news records the buy-out, the price really paid (ui/econ/page_freight.gd buyout_*).

const LinesPanel = preload("res://ui/transport/lines_panel.gd")
const PageFreight = preload("res://ui/econ/page_freight.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const News = preload("res://sim/econ/news.gd")
const Freight = preload("res://sim/econ/freight.gd")

func test_plane_vs_boat_words(t) -> void:
	t.check(LinesPanel.motion_words(DT.V_CARGO_PLANE) == ["flying", "parked"], "cargo plane: flying / parked")
	t.check(LinesPanel.motion_words(DT.V_PASSENGER_PLANE) == ["flying", "parked"], "passenger plane: flying / parked")
	t.check(LinesPanel.motion_words(DT.V_BARGE) == ["sailing", "docked"], "barge: sailing / docked")
	t.check(LinesPanel.motion_words(DT.V_SHIP) == ["sailing", "docked"], "ship: sailing / docked")

func test_fleet_text(t) -> void:
	var p := LinesPanel.fleet_text(DT.V_CARGO_PLANE, 0, 1)
	t.check(p == "1 cargo plane (0 flying, 1 parked)", "plane line: %s" % p)
	t.check(not p.contains("sail") and not p.contains("dock"), "no boat words on a plane line")
	var b := LinesPanel.fleet_text(DT.V_BARGE, 1, 1)
	t.check(b == "2 river barges (1 sailing, 1 docked)", "barge line: %s" % b)
	var s := LinesPanel.fleet_text(DT.V_SHIP, 3, 0)
	t.check(s == "3 cargo ships (3 sailing, 0 docked)", "ship line: %s" % s)

func test_buyout_sent_text(t) -> void:
	var a := PageFreight.buyout_sent_text("Hale Freight", "178")
	t.check(a == "Sent: buy out Hale Freight (about 178; final price when it goes through, within the hour).", a)
	t.check(not a.contains(" for 178"), "the shown price is not promised")
	var u := PageFreight.buyout_sent_text("Hale Freight", "")
	t.check(u.begins_with("Sent: buy out Hale Freight at fair value + 20%") and u.contains("priced when it goes through"), u)
	var d := PageFreight.buyout_done_text("Hale Freight", "181")
	t.check(d == "Bought out Hale Freight for 181 (the price when it went through).", d)

func test_buyout_paid_reads_the_sim_news(t) -> void:
	# The page's copies of the sim's record layout must match the sim (freight._news).
	t.check(PageFreight.NEWS_POL_FREIGHT == News.POL_FREIGHT, "POL_FREIGHT matches news.gd")
	t.check(PageFreight.EV_NATIONALIZED == Freight.EV_NATIONALIZED, "EV_NATIONALIZED matches freight.gd")
	var pk := DE.NewsKind.POLICY_CHANGE
	var items: Array = [
		{"kind": pk, "subject": News.POL_FREIGHT_CAP, "a": 2, "b": 0},                                   # another policy
		{"kind": pk, "subject": News.POL_FREIGHT, "a": 2, "b": 0 * PageFreight.EV_SCALE + 5000},          # co 2 founded
		{"kind": pk, "subject": News.POL_FREIGHT, "a": 1, "b": Freight.EV_NATIONALIZED * PageFreight.EV_SCALE + 7777},
		{"kind": DE.NewsKind.CHARTER, "subject": News.POL_FREIGHT, "a": 2, "b": PageFreight.EV_SCALE + 1},  # not policy
	]
	t.check(PageFreight.buyout_paid(items, 1) == 7777, "company 1's buy-out price read back")
	t.check(PageFreight.buyout_paid(items, 2) == -1, "company 2 not bought out yet (founded only)")
	t.check(PageFreight.buyout_paid([], 1) == -1, "no news: not yet")
	items.append({"kind": pk, "subject": News.POL_FREIGHT, "a": 2, "b": Freight.EV_NATIONALIZED * PageFreight.EV_SCALE + 178000})
	t.check(PageFreight.buyout_paid(items, 2) == 178000, "company 2's buy-out lands")
