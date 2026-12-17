extends RefCounted
## Lane fs-rc (friends build RC): the two UI fixes fs-fix-econ found, on the signed 20-family citizens town of
## tests/test_econ_pay.gd.
##  3a. A public build short of a material while the colony store is full said only "short: stone 0/20"; it now says
##      why ("(storage full)"), from the same room the state office's market buys stop at (Colony.econ_room).
##  3b. A firm building's status (fs-fix-econ #4, HostColony.FIRM_WHY) is one the building panel spells out.

const Defs = preload("res://sim/defs.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const BuildDock = preload("res://ui/build_dock.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")

const KIND := "barracks"     # 20 logs, 20 stone, 10 planks (run1b s7: "barracks not placed: short: stone 0/20")

func test_fsrc_short_text_says_storage_full(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	if c.cit == null or not c.cit.chartered:
		t.check(false, "the citizens town signs its charter")
		return
	var cost: Array = Defs.bdef(KIND).cost
	var stone := Defs.res_index("stone")
	c.stock_take(stone, int(c.cit.public_stock(stone)))
	t.check(int(c.cit.public_stock(stone)) == 0, "no public stone (%d)" % int(c.cit.public_stock(stone)))
	var free0 := int(c.storage_free())
	var st0 := BuildDock.short_text(s, cost)
	t.check(st0.begins_with("short: ") and st0.contains("stone 0/%d" % int(cost[stone])), "names the stone gap: '%s'" % st0)
	if free0 >= int(cost[stone]):
		t.check(not st0.contains("storage"), "room for the stone (%d free): no storage words ('%s')" % [free0, st0])
	# fill the store (logs) to the last unit: the state office can buy no stone into it (econ_room 0)
	var logs := Defs.res_index("logs")
	c.deposit(logs, maxi(0, int(c.storage_free())))
	var room := int(c.econ_room(stone))
	var st1 := BuildDock.short_text(s, cost)
	t.check(room == 0, "the store is full (econ_room %d, free %d)" % [room, int(c.storage_free())])
	t.check(st1.contains("stone 0/%d" % int(cost[stone])) and st1.ends_with(" (storage full)"),
		"full store: '%s'" % st1)
	# a store with a little room left: the gap does not fit, and the text says how much does
	c.stock_take(logs, 5)
	var room2 := int(c.econ_room(stone))
	var st2 := BuildDock.short_text(s, cost)
	t.check(room2 > 0 and room2 < int(cost[stone]) and st2.ends_with(" (storage has room for %d)" % room2),
		"nearly full store (room %d): '%s'" % [room2, st2])
	# a cost the stock covers: no text
	t.check(BuildDock.short_text(s, [0]) == "", "nothing short: ''")
	print("FSRC 3a free %d -> room %d / %d: '%s' | '%s' | '%s'" % [free0, room, room2, st0, st1, st2])

func test_fsrc_s3_status_has_firm_states(t) -> void:
	for st in HostColony.FIRM_WHY.values():
		t.check(ColonyHud.S3_STATUS.has(String(st)), "S3_STATUS spells out '%s'" % st)
	t.check(ColonyHud.S3_STATUS.has("firm resting"), "S3_STATUS spells out 'firm resting'")

## The firm building's panel shows its firm's state as a Status line (the same text building_status returns).
func test_fsrc_firm_building_panel_line(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var e = c.econ
	var hst = c.cit_host
	if e == null or hst == null:
		t.check(false, "the signed town has an economy")
		return
	var fb = null
	for row in e.handover_firms():
		var b = c.building(int(row[0]))
		if b != null and b.done and hst.firm_rests(b):
			fb = b
			break
	if fb == null:
		t.check(false, "the signed town has a resting firm building (handover rows %d)" % e.handover_firms().size())
		return
	var st: String = c.building_status(fb)
	var lines: Array = ColonyHud.s3_lines(s, fb, Defs.bdef(fb.kind))
	t.check(st.begins_with("firm ") and lines.has("Status: " + st), "%s panel: 'Status: %s' in %s" % [fb.kind, st, str(lines)])
	print("FSRC 3b %s #%d '%s' lines %s" % [fb.kind, int(fb.id), st, str(lines)])
