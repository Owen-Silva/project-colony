extends RefCounted
## Lane econland: the economy's in-game hookups. The trade money adapter (sim/trade.gd's coin side settles with the
## treasury through ACC_FOREIGN) and the daily host sync of pop and beds (QA S-3), on the harness host.

const DE = preload("res://sim/econ/defs_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")

func _chartered(pop: int = 2000):
	var host = Host.new(7, pop)
	var e = Econ.new()
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	return [e, host, why]

func test_econ_land_trade_adapter(t) -> void:
	var u = Econ.new()
	t.check(not u.trade_ready() and u.trade_cash() == 0, "unchartered: not ready, no cash (trade stays barter)")
	var r: Array = _chartered()
	var e = r[0]
	t.check(r[2] == "", "charter: %s" % r[2])
	t.check(e.trade_ready(), "chartered: ready")
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	var keep: int = e.gov.public_payroll_day() * Econ.TRADE_KEEP_DAYS
	t.check(e.trade_cash() == maxi(0, gov0 - keep), "trade_cash = treasury above %d days of payroll (%d, %d)" % [
		Econ.TRADE_KEEP_DAYS, e.trade_cash(), gov0 - keep])
	t.check(e.fx.convert(12345, "civ:3") == 12345, "fx: an unregistered civ coin converts at par")
	var f0: int = e.ledger.bal(DE.ACC_FOREIGN)
	e.trade_settle("civ:3", 40000, 15000, "Trade with test")
	t.check(e.ledger.bal(DE.ACC_GOV) == gov0 - 25000, "treasury pays imports, takes exports: %d" % (e.ledger.bal(DE.ACC_GOV) - gov0))
	t.check(e.ledger.bal(DE.ACC_FOREIGN) == f0 + 25000, "the outside world takes the net")
	t.check(e.ledger.flow(DE.Tag.IMPORT, DE.PER_DAY) == 40000 and e.ledger.flow(DE.Tag.SALE_EXPORT, DE.PER_DAY) == 15000,
		"booked as IMPORT and SALE_EXPORT (GDP net exports)")
	e.trade_settle("civ:3", 0, 0, "nothing")
	e.trade_settle("civ:3", -5, -5, "negative ignored")
	t.check(e.ledger.bal(DE.ACC_GOV) == gov0 - 25000, "zero / negative amounts move nothing")
	t.check(e.ledger.check().is_empty(), "I1 holds after trade: %s" % str(e.ledger.check()))

func test_econ_land_host_sync_pop_and_beds(t) -> void:
	var r: Array = _chartered(2000)
	var e = r[0]
	var host = r[1]
	var p0: int = e.households.pop_total()
	t.check(e.households.host_pop == host.colony.pop, "charter records the host's pop")
	for i in 24:
		e.hour(host)
	var p1: int = e.households.pop_total()
	t.check(e.households.beds == host.colony.beds, "no host change: beds stay %d" % e.households.beds)
	# The town grows: 100 more citizens, 300 more beds.
	host.colony.pop += 100
	host.colony.beds += 300
	var lab_lf0: int = e.households.lf(DE.Cls.LAB)
	for i in 24:
		e.hour(host)
	var p2: int = e.households.pop_total()
	t.check(e.households.beds == host.colony.beds, "beds follow the host: %d" % e.households.beds)
	t.check(e.households.host_pop == host.colony.pop, "host pop seen: %d" % e.households.host_pop)
	t.check(p2 - p1 >= 100 - 30 and p2 - p1 <= 100 + 30, "the host's 100 arrivals land in pop (%d -> %d, own migration on top)" % [p1, p2])
	t.check(e.households.lf(DE.Cls.LAB) > lab_lf0, "arrivals join the labour force")
	# The town shrinks by more than its non-employed: leavers are never the employed (I3 holds).
	host.colony.pop -= 100000
	for i in 48:
		e.hour(host)
	for c in DE.CLS_COUNT:
		var p: int = e.households.pop(c)
		var l: int = e.households.lf(c)
		var m: int = e.households.emp(c)
		t.check(m >= 0 and m <= l and l <= p, "I3 class %d after a big loss: emp %d lf %d pop %d" % [c, m, l, p])
	t.check(e.households.host_pop > host.colony.pop, "the loss the employed could not take waits (seen %d, host %d)" % [
		e.households.host_pop, host.colony.pop])
	t.check(e.check_invariants().is_empty(), "invariants: %s" % str(e.check_invariants()))
	t.check(p0 > 0, "charter pop %d" % p0)

func test_econ_land_host_sync_save_roundtrip(t) -> void:
	var r: Array = _chartered(1500)
	var e = r[0]
	var host = r[1]
	for i in 24:
		e.hour(host)
	var e2 = Econ.new()
	e2.from_dict(e.to_dict())
	t.check(e2.households.host_pop == e.households.host_pop, "host_pop saved and loaded")
	t.check(e2.state_hash() == e.state_hash(), "same hash after a load")
	var d: Dictionary = e.to_dict()
	d["hh"].erase("host_pop")
	var e3 = Econ.new()
	e3.from_dict(d)
	t.check(e3.households.host_pop == -1, "an old save without host_pop: first sync only records")
	e3.households.host_sync(1234, 999)
	t.check(e3.households.host_pop == 1234 and e3.households.beds == 999, "first sync records pop, sets beds")
