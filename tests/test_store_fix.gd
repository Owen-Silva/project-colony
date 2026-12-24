extends RefCounted
## Lane store-fix (12-24): faults a second reader found in the town store's sale and credit before the charter. One test
## or more a fault; tools/store_findings.py takes each repair out again and expects its test to fail.
## Auto-discovered by run_tests.gd.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const StoreSells = preload("res://tests/test_store_sells.gd")

const LOGS := Defs.Res.LOGS
const STONE := Defs.Res.STONE
const FOOD := Defs.Res.FOOD
const VP := DC.BASE_VP

var ss = StoreSells.new()      # its town, its market day and its hands are used here too

# === A family that ends during the market day ====================================================================

## The market day begins the way it does in a game, and every family has made its offers.
func _open_market(t, host, cit) -> void:
	host._day = DC.MARKET_FROM_DAY
	host._day_time = DC.MARKET_TIME
	cit._mk_day = 0
	cit._market_step(DC.MARKET_FROM_DAY, false)
	while cit._mk_state == 1:
		cit._market_step(DC.MARKET_FROM_DAY, false)
	t.check(cit._mk_state == 2, "the market is on (%d)" % cit._mk_state)

func _end_market(cit) -> void:
	var guard := 0
	while cit._mk_state != 0 and guard < 5000:
		cit._market_step(DC.MARKET_FROM_DAY, false)
		guard += 1

func test_newcomers_do_not_get_a_dead_familys_goods(t) -> void:
	var ends := []
	for saved in [false, true]:
		var w: Array = ss._town(400)
		var host = w[0]
		var cit = w[1]
		var dead: int = cit.household_ids()[1]
		ss._put(host, cit, dead, STONE, 50)
		_open_market(t, host, cit)
		t.check(cit.held(dead, STONE) == 0, "its 50 stone lie in the market (%d in its hands)" % cit.held(dead, STONE))
		cit._dissolve(dead, -1)
		if saved:
			var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
			cit = Citizens.new()
			cit.setup(host, 3, 1, d)
			host.cit = cit                  # rebind only: attach() would pay the stock in a second time
		var fresh: int = cit.hh.create(0)
		var was: int = cit.pub[STONE]
		_end_market(cit)
		t.check(fresh != dead, "saved %s: the newcomers get another number than the dead family's %d" % [saved, dead])
		t.check(cit.held(fresh, STONE) == 0, "saved %s: and none of its stone (%d)" % [saved, cit.held(fresh, STONE)])
		t.check(int(cit.pub[STONE]) == was + 50, "saved %s: it goes to the public (%d)" % [saved, int(cit.pub[STONE]) - was])
		t.check(cit.check_ledger() == "", "saved %s: the ledger holds: %s" % [saved, cit.check_ledger()])
		t.check(cit.hh.create(0) == dead, "saved %s: with the market over the number is free again" % saved)
		ends.append(JSON.stringify(cit.canonical()).sha256_text())
	t.check(ends[0] == ends[1], "through a save the same")

func test_whose_goods_lie_in_the_market_is_in_the_hash(t) -> void:
	var w: Array = ss._town(400)
	var cit = w[1]
	_open_market(t, w[0], cit)
	t.check(not JSON.stringify(cit.canonical()).contains("\"mk\""), "every family is in it: nothing extra in the hash")
	cit._dissolve(cit.household_ids()[1], -1)
	var with := JSON.stringify(cit.canonical())
	t.check(with.contains("\"mk\""), "a family ended: the hash knows whose goods are there")
	var i: int = cit._mk_ids.size() - 1
	cit._mk_ids[i] += 1
	t.check(JSON.stringify(cit.canonical()) != with, "and it changes with them")
	cit._mk_ids[i] -= 1
	_end_market(cit)
	t.check(not JSON.stringify(cit.canonical()).contains("\"mk\""), "the market is over: nothing extra again")
