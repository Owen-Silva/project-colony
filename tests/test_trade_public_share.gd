extends RefCounted
## Lane pub-priv-trade: trade counts and sells only what the government may use. Citizens on: the depot holds public
## goods and families' goods; trade's lack / spare / colony price (and so plan and the caravan swap) read only the
## public share (cit.public_stock), so families' goods never count toward "keep at least" and are never sold; what a
## caravan takes comes out of the public ledger (check_ledger stays clean, every family's claims unchanged).
## Citizens off: lack / spare / colony price are exactly the old formulas on the whole depot.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Trade = preload("res://sim/trade.gd")
const LC = preload("res://sim/civs/life_constants.gd")
const R = Defs.Res

const SEED := 4242

static func _world(on: bool, keep: Array):
	Sim.citizens_new_worlds = on
	var s = Sim.new()
	keep.append(s)
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	if on:
		s.step()                       # the landing party (and its families) arrives on the first step
	return s

static func _near(s) -> int:
	var best := -1
	var bd := 1 << 30
	for cid in s.civs.civ_ids():
		var d: int = s.trade.dist_of(cid)
		if d >= 0 and d < bd and s.civs.life.civ[cid].alive:
			bd = d
			best = cid
	return best

## The civ holds plenty of food, little goods and much coin (it sells food, takes goods).
static func _prime_civ(s, cid: int) -> void:
	var c = s.civs.life.civ[cid]
	c.food = maxi(int(c.need), 1000) * 20
	c.goods = 0
	c.wealth = 1000000

static func _run_trade(s, until: int) -> void:
	var guard := 0
	while guard < 100000:
		guard += 1
		var due: int = s.trade.next_due
		if due > until:
			break
		s.tick = maxi(s.tick, due)
		s.trade.step(s)
	s.tick = maxi(s.tick, until)

## Citizens world: resource r holds `pub` public units and `fam` units owned by household hid (ledger kept whole).
static func _hold(s, r: int, pub: int, hid: int, fam: int) -> void:
	var c = s.colony
	var cit = c.cit
	for h in cit.household_ids():
		cit.hh.add_claim(h, r, -int(cit.hh.claim(h, r)))
	cit.hh.add_claim(hid, r, fam)
	cit.pub[r] = pub
	c.stock[r] = pub + fam
	c.stock_reserved[r] = 0

# --- the old (whole-depot) formulas, for the citizens-off identity check --------------------------------------

static func _old_lack(tr, c, r: int) -> int:
	return maxi(0, tr.keep_of(c, r) - int(c.stock[r]))

static func _old_spare(tr, c, r: int) -> int:
	return maxi(0, int(c.stock[r]) - int(c.stock_reserved[r]) - tr.keep_of(c, r))

static func _old_pct(tr, c, r: int) -> int:
	var tgt := maxi(1, tr.keep_of(c, r))
	var st := maxi(int(c.stock[r]), tgt * 100 / Trade.CD.PRICE_MAX_PCT)
	return clampi(100 * tgt / maxi(1, st), Trade.CD.PRICE_MIN_PCT, Trade.CD.PRICE_MAX_PCT)

func test_trade_public_share_off_unchanged(t) -> void:
	var keep: Array = []
	var s = _world(false, keep)
	var c = s.colony
	var tr = s.trade
	t.check(c.cit == null, "off: no citizens")
	var bad := 0
	var cases := 0
	for k in 6:                                          # several depots: empty, thin, around keep, far over keep
		for r in Defs.RES_COUNT:
			c.stock[r] = [0, 3, 30, 75, 400, 5000][k] + r
			c.stock_reserved[r] = [0, 0, 5, 20, 100, 0][k]
		for r in Defs.RES_COUNT:
			cases += 1
			if tr.lack(c, r) != _old_lack(tr, c, r) or tr.spare(c, r) != _old_spare(tr, c, r) \
					or tr.colony_pct(c, r) != _old_pct(tr, c, r):
				bad += 1
	t.check(bad == 0, "off: lack / spare / colony price = the whole-depot formulas (%d of %d differ)" % [bad, cases])
	# plan on a fixed seed: same as a second identical world (no hidden state), deal found as before
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	_prime_civ(s, cid)
	c.stock[R.LOGS] = 150
	c.stock[R.FOOD] = 20
	c.stock[R.STONE] = 10
	for r in Defs.RES_COUNT:
		c.stock_reserved[r] = 0
	var p1: Dictionary = tr.plan(s, cid, s.tick)
	var s2 = _world(false, keep)
	s2.trade.meet(s2, cid, "explored")
	_prime_civ(s2, cid)
	for r in Defs.RES_COUNT:
		s2.colony.stock[r] = c.stock[r]
		s2.colony.stock_reserved[r] = 0
	var p2: Dictionary = s2.trade.plan(s2, cid, s2.tick)
	t.check(str(p1) == str(p2), "off: plan is deterministic on seed %d (%s vs %s)" % [SEED, p1, p2])
	t.check(bool(p1.ok), "off: a deal as before (%s)" % [p1])

func test_trade_public_share_on_families_goods_apart(t) -> void:
	var keep: Array = []
	var s = _world(true, keep)
	var c = s.colony
	var tr = s.trade
	var cit = c.cit
	t.check(cit != null, "on: citizens in the new world")
	if cit == null:
		return
	var hids = cit.household_ids()
	t.check(hids.size() > 0, "on: a family exists after landing")
	if hids.size() == 0:
		return
	var hid: int = hids[0]
	t.check(cit.check_ledger() == "", "on: ledger clean at start (%s)" % cit.check_ledger())
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	_prime_civ(s, cid)
	for r in Defs.RES_COUNT:                             # only logs and stone for sale (the rest stays out of it)
		s.enqueue(Trade.cmd_policy(r, null, r == R.LOGS or r == R.STONE, null))
	s.enqueue(Trade.cmd_policy(R.LOGS, 10, null, null))     # keep at least 10 logs
	s.enqueue(Trade.cmd_policy(R.STONE, 0, null, null))     # keep no stone
	s.apply_due()
	var fk: int = tr.keep_of(c, R.FOOD)
	_hold(s, R.LOGS, 60, hid, 40)                          # 60 public logs, 40 the family's
	_hold(s, R.STONE, 0, hid, 20)                          # stone: all the family's
	_hold(s, R.FOOD, 0, hid, fk + 5)                       # food: over the keep, but all the family's
	t.check(cit.check_ledger() == "", "on: ledger clean after setup (%s)" % cit.check_ledger())
	# keep-count and spare read the public share only
	t.check(tr.spare(c, R.LOGS) == 50, "on: spare logs = public 60 - keep 10 (%d), the family's 40 not counted" % tr.spare(c, R.LOGS))
	t.check(tr.spare(c, R.STONE) == 0, "on: the family's stone is not spare (%d)" % tr.spare(c, R.STONE))
	t.check(tr.lack(c, R.FOOD) == fk, "on: lack food = the whole keep %d (%d): families' food does not count" % [fk, tr.lack(c, R.FOOD)])
	t.check(tr.lack(c, R.LOGS) == 0, "on: no lack of logs (public 60 >= keep 10)")
	t.check(tr.colony_pct(c, R.FOOD) == Trade.CD.PRICE_MAX_PCT, "on: food priced as none held (%d %%)" % tr.colony_pct(c, R.FOOD))
	c.stock_reserved[R.LOGS] = 20                         # reservations can't be sold either: min(stock - reserved, public)
	t.check(tr.spare(c, R.LOGS) == 50, "on: spare logs with 20 reserved = min(100 - 20, 60) - 10 (%d)" % tr.spare(c, R.LOGS))
	c.stock_reserved[R.LOGS] = 70
	t.check(tr.spare(c, R.LOGS) == 20, "on: spare logs with 70 reserved = min(30, 60) - 10 (%d)" % tr.spare(c, R.LOGS))
	c.stock_reserved[R.LOGS] = 0
	# plan: what it would take of you is within the public spare
	var p: Dictionary = tr.plan(s, cid, s.tick)
	t.check(int(p.give_cents) <= 50 * tr.unit_price(c, R.LOGS, tr._civ_pct(s, cid)), "on: plan gives at most the 50 public spare logs' worth (%s)" % [p])
	# a caravan swap: only public goods leave, out of the public ledger
	var fam_logs: int = cit.hh.claim(hid, R.LOGS)
	var fam_stone: int = cit.hh.claim(hid, R.STONE)
	var fam_food: int = cit.hh.claim(hid, R.FOOD)
	if bool(p.ok):
		tr._dispatch(s, cid, p, s.tick)
		tr.far_ticks = 1
		var cv: Dictionary = tr.caravans[0]
		cv.t1 = s.tick + 1                                 # skip the long road
		_run_trade(s, s.tick + 4000)
	else:
		# no plan (not worth a caravan): force the swap path on the same depot
		var cv2 := {"civ": cid, "load": {R.FOOD: fk}, "crew": tr._crew(s, cid)}
		tr._swap(s, cv2, s.tick)
	var gave_logs := 0
	var gave_stone := 0
	for d in tr.deals:
		gave_logs += int((d.gave as Dictionary).get(R.LOGS, 0))
		gave_stone += int((d.gave as Dictionary).get(R.STONE, 0))
	t.check(gave_logs <= 50, "on: at most the 50 public spare logs sold (%d)" % gave_logs)
	t.check(gave_stone == 0, "on: none of the family's stone sold (%d)" % gave_stone)
	t.check(cit.public_stock(R.LOGS) >= 10, "on: public logs kept >= keep 10 (%d)" % cit.public_stock(R.LOGS))
	t.check(cit.public_stock(R.LOGS) == 60 - gave_logs, "on: sold logs came out of the public share (%d, sold %d)" % [cit.public_stock(R.LOGS), gave_logs])
	t.check(cit.hh.claim(hid, R.LOGS) == fam_logs and cit.hh.claim(hid, R.STONE) == fam_stone \
			and cit.hh.claim(hid, R.FOOD) == fam_food, "on: the family's logs / stone / food untouched")
	t.check(cit.check_ledger() == "", "on: ledger clean after the trade (%s)" % cit.check_ledger())
