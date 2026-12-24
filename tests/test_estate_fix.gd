extends RefCounted
## Lane estate-fix (12-24): what becomes of a family's goods, house, plan, loads and debts when it ends, and what a raid
## may take. One test or more a fault; tools/estate_findings.py takes each repair out again and expects its test to fail.
## Auto-discovered by run_tests.gd.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const StoreSells = preload("res://tests/test_store_sells.gd")
const StoreFix = preload("res://tests/test_store_fix.gd")
const Housing = preload("res://sim/citizens/housing.gd")
const Storage = preload("res://sim/citizens/storage.gd")

const LOGS := Defs.Res.LOGS
const STONE := Defs.Res.STONE
const FOOD := Defs.Res.FOOD
const RES := Defs.RES_COUNT
const VP := DC.BASE_VP

var ss = StoreSells.new()      # its town on the stub host
var sf = StoreFix.new()        # its market day and its real colony

func _ledger(t, cit, tag: String) -> void:
	t.check(cit.check_ledger() == "", "%s: the ledger holds: %s" % [tag, cit.check_ledger()])

# === 1: a raid while the market is open =========================================================================

func test_a_raid_leaves_what_lies_in_the_market(t) -> void:
	var s = sf._world()
	var c = s.colony
	var cit = c.cit
	for h in cit.household_ids():
		sf._holds(s, h, STONE, 0)
	var h0: int = sf._families(s, 1)[0]
	sf._holds(s, 0, STONE, 5)
	sf._holds(s, h0, STONE, 2)
	cit._mk_ids = cit.hh.ids().duplicate()
	cit._mk_escrow.resize(cit._mk_ids.size() * RES)
	cit._mk_escrow.fill(0)
	cit._mk_state = 2
	cit._mk_escrow[STONE] = 7
	c.stock[STONE] += 7
	_ledger(t, cit, "the market is open")
	t.check(c.stock_take(STONE, 1000) == 7, "taken: the town's 5 and the 2 a family has at home")
	t.check(int(c.stock[STONE]) == 7 and int(cit.pub[STONE]) == 0 and cit.held(h0, STONE) == 0, "the 7 on offer stay (%d)" % int(c.stock[STONE]))
	_ledger(t, cit, "after the raid")
	t.check(c.stock_take(STONE, 1000) == 0, "a second raid finds nothing")
	cit._mk_state = 0
	cit._mk_escrow.fill(0)
	cit.hh.add_claim(h0, STONE, 7)
	t.check(c.stock_take(STONE, 1000) == 7, "with the market over they are the family's, and can be taken")
	_ledger(t, cit, "after the market")
