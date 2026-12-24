extends "res://sim/econ/econ_module.gd"
## L2 (markets and people). Households are counts per class (model 3.2): pop, labour force, employed; deposits are
## the ledger HH accounts. Income is measured, not assumed: a day's income = deposit change + what was spent (wages,
## benefits, dividends, interest, minus taxes, whoever paid them). Consumption function (model 4.5): budget = income
## x (1 - saving rate) + a draw on savings above a buffer; the saving rate rises with the policy rate and with
## unemployment. The budget is spent 1/24 an hour through the needs waterfall (meals, cheapest per meal first ->
## shelter, clothing -> household goods -> luxury, leisure). Participation follows the wage over the reservation
## wage; migration (bounded) follows satisfaction, jobs and free beds. Every pop move is logged with its cause.

const W := DE.WORK_CLS
const NEED_N := 6                     # DE.NEEDS rows

# --- Saved state -----------------------------------------------------------------------------------------------
var pop_c := PackedInt64Array()       # citizens per class (DE.Cls)
var lf_c := PackedInt64Array()        # labour force per class (OWN = 0)
var emp_c := PackedInt64Array()       # employed per class (labor.match_class keeps it = sum of employer rows)
var sat := PackedInt64Array()         # satisfaction bp, flat c * DE.TIERS + (tier - 1)
var part_bp := PackedInt64Array()     # participation per class
var inc_ema := PackedInt64Array()     # measured income per day, EMA (mills)
var budget_d := PackedInt64Array()    # today's spending budget (mills)
var dep_open := PackedInt64Array()    # deposit at the last day close
var spent_d := PackedInt64Array()     # spent today (goods, retail, sales tax)
var carry := PackedInt64Array()       # unbought fraction of a unit per class x need (mu, 0..999)
var need_d := PackedInt64Array()      # today's need per class x tier (mu)
var got_d := PackedInt64Array()       # today's bought per class x tier (mu)
var beds := 0                         # housing capacity (charter input; housing firms add beds later)
var beds_x := 0                       # v0.2.4 LV-C: beds of housing firms with no map site (firms.levels_day)
var migr_w := PackedInt64Array()      # decaying weekly net migration by cause (flat CAUSE_COUNT)
var migr_carry := PackedInt64Array()  # per class: migrants not yet moved, in 1/10000 of a person (sign = direction)
var host_pop := -1                    # the host's citizens as of the last host_sync (-1 = not seen since the load)
var meal_carry := PackedInt64Array()  # per meal good (_meal_g order): bought units not yet landed as a whole host unit

# --- Derived -------------------------------------------------------------------------------------------------------
var _meal_g := PackedInt64Array()     # meal goods and their meal value
var _meal_v := PackedInt64Array()
var _need_g := PackedInt64Array()     # first good of each need row (non-meal rows)
var _buyers := PackedInt64Array()     # ACC_HH + c for every class, ascending

func reset() -> void:
	pop_c = F.zeros(DE.CLS_COUNT)
	lf_c = F.zeros(DE.CLS_COUNT)
	emp_c = F.zeros(DE.CLS_COUNT)
	sat = F.filled(DE.CLS_COUNT * DE.TIERS, DE.BP)
	part_bp = F.filled(DE.CLS_COUNT, DE.PARTICIPATION_BP)
	part_bp[DE.Cls.OWN] = 0
	inc_ema = F.zeros(DE.CLS_COUNT)
	budget_d = F.zeros(DE.CLS_COUNT)
	dep_open = F.zeros(DE.CLS_COUNT)
	spent_d = F.zeros(DE.CLS_COUNT)
	carry = F.zeros(DE.CLS_COUNT * NEED_N)
	need_d = F.zeros(DE.CLS_COUNT * DE.TIERS)
	got_d = F.zeros(DE.CLS_COUNT * DE.TIERS)
	beds = 0
	beds_x = 0
	migr_w = F.zeros(DE.CAUSE_COUNT)
	migr_carry = F.zeros(DE.CLS_COUNT)
	host_pop = -1
	meal_carry = F.zeros(DE.NEEDS[0].goods.size())
	_derive()

func _derive() -> void:
	_meal_g = PackedInt64Array()
	_meal_v = PackedInt64Array()
	for id in DE.NEEDS[0].goods:
		var g := DE.good(id)
		var r := DE.res_of(g)
		_meal_g.append(g)
		_meal_v.append(maxi(1, int(DE.Defs.MEAL_VALUE[r]) if r >= 0 and r < DE.Defs.MEAL_VALUE.size() else 1))
	_need_g = F.zeros(NEED_N)
	for n in NEED_N:
		_need_g[n] = DE.good(DE.NEEDS[n].goods[0])
	_buyers = PackedInt64Array()
	for c in DE.CLS_COUNT:
		_buyers.append(DE.ACC_HH + c)

## Charter: owners = 2 % of pop; skilled/professional sized so their public jobs are fillable; labour = the rest.
## Uses inp.jobs_cls (public jobs per working class, added by the facade). Puts the employed on the public row.
func charter_init(inp: Dictionary) -> void:
	var pop := maxi(0, int(inp.get("pop", 0)))
	var jobs: Array = inp.get("jobs_all", inp.get("jobs_cls", [0, 0, 0]))   # lane charter-handover: firm jobs count too
	var own := DE.OWN_SHARE_BP * pop / DE.BP
	var working := pop - own
	var part := DE.PARTICIPATION_BP
	var skl: int = mini(working, F.divr(int(jobs[DE.Cls.SKL]) * DE.BP, part))
	var pro: int = mini(working - skl, F.divr(int(jobs[DE.Cls.PRO]) * DE.BP, part))
	pop_c[DE.Cls.OWN] = own
	pop_c[DE.Cls.SKL] = skl
	pop_c[DE.Cls.PRO] = pro
	pop_c[DE.Cls.LAB] = working - skl - pro
	beds = maxi(int(inp.get("beds", 0)), 0)
	host_pop = pop
	var e = econ()
	for c in W:
		lf_c[c] = pop_c[c] * part / DE.BP
		emp_c[c] = mini(lf_c[c], int(jobs[c]))
		if e != null:
			e.labor._ensure(DE.ACC_GOV)
			e.labor.em_work[DE.ACC_GOV * W + c] = emp_c[c]
	# First day's income guess = the wages the employed will earn (measured from day 1 on). The charter grants land
	# after charter_init, so deposits are opened and the first budgets planned at the first consume_hour.
	if e != null:
		for c in W:
			inc_ema[c] = emp_c[c] * e.labor.wage(c)
	dep_open = F.filled(DE.CLS_COUNT, -1)

func pop(c: int) -> int:
	return pop_c[c]

func lf(c: int) -> int:
	return lf_c[c]

func emp(c: int) -> int:
	return emp_c[c]

func pop_total() -> int:
	return F.sum(pop_c)

func unemp(c: int) -> int:
	return maxi(0, lf_c[c] - emp_c[c])

## Slot 3: this hour's slice of each class's budget through the needs waterfall. Batches all classes per good so the
## market rations them together.
func consume_hour(h: int) -> void:
	var e = econ()
	var m = e.market
	var led = e.ledger
	var hr := h % DE.HOURS_PER_DAY
	if dep_open[0] < 0:
		for c in DE.CLS_COUNT:
			dep_open[c] = led.bal(DE.ACC_HH + c)
		_plan_budgets(e)
	var mult: int = DE.BP + m.retail_bp + m.sales_tax_bp()
	var left := F.zeros(DE.CLS_COUNT)
	var value := F.zeros(DE.CLS_COUNT)
	for c in DE.CLS_COUNT:
		var b: int = budget_d[c]
		left[c] = clampi(b * (hr + 1) / 24 - b * hr / 24, 0, maxi(0, led.bal(DE.ACC_HH + c)))
	var want := F.zeros(DE.CLS_COUNT)
	var qty := F.zeros(DE.CLS_COUNT)
	for n in NEED_N:
		var row: Dictionary = DE.NEEDS[n]
		var tier: int = int(row.tier) - 1
		for c in DE.CLS_COUNT:
			var day_mu: int = pop_c[c] * int(row.per_cap_mu)
			var add: int = day_mu * (hr + 1) / 24 - day_mu * hr / 24
			need_d[c * DE.TIERS + tier] += add
			carry[c * NEED_N + n] += add
			want[c] = carry[c * NEED_N + n] / 1000           # whole units (meals for row 0)
		if bool(row.meals):
			# Meals: cheapest per meal first; a short good leaves the rest of the meals to the next one.
			var ord := _meal_order(m)
			var div := _meal_div(e)
			var pan = e.host().econ_pantry() if div > 0 else null
			var gap: int = int(pan.pantry_gap()) if pan != null else 0      # host meals the families still want at home
			for k in ord:
				var g: int = _meal_g[k]
				var mv: int = _meal_v[k]
				var unit: int = m.prices[g] * mult / DE.BP
				var any := false
				for c in DE.CLS_COUNT:
					qty[c] = mini((want[c] + mv - 1) / mv, left[c] / maxi(1, unit))
					any = any or qty[c] > 0
				if any and div > 0:
					# Lane fs-fix-econ #3: no more than the host's storage can take is bought (a purchase lands).
					var room: int = int(e.host().econ_room(DE.res_of(g)))
					if pan != null:
						room = mini(room, (gap + mv - 1) / mv)      # lane econ-owed: nor more than they want at home
					var cap: int = maxi(0, room * div - meal_carry[k])
					if F.sum(qty) > cap:
						qty = F.alloc_largest_remainder(cap, qty)
						any = cap > 0
				if not any:
					continue
				var got: PackedInt64Array = m.clear_batch(g, _buyers, qty, DE.CAT_HOUSEHOLD)
				if div > 0:
					gap = maxi(0, gap - _meal_land(e, k, F.sum(got), div) * mv)
				for c in DE.CLS_COUNT:
					var meals: int = mini(want[c], got[c] * mv)
					want[c] -= meals
					left[c] -= got[c] * unit
					value[c] += got[c] * m.prices[g]
					carry[c * NEED_N + n] -= meals * 1000
					got_d[c * DE.TIERS + tier] += meals * 1000
			if pan != null and gap == 0:
				# Lane econ-owed: every family has its days of food at home, so the meals not bought are not hunger.
				for c in DE.CLS_COUNT:
					got_d[c * DE.TIERS + tier] += want[c] * 1000
		else:
			var g: int = _need_g[n]
			var unit: int = m.prices[g] * mult / DE.BP
			var any := false
			for c in DE.CLS_COUNT:
				qty[c] = mini(want[c], left[c] / maxi(1, unit))
				any = any or qty[c] > 0
			if any:
				var got: PackedInt64Array = m.clear_batch(g, _buyers, qty, DE.CAT_HOUSEHOLD)
				for c in DE.CLS_COUNT:
					left[c] -= got[c] * unit
					value[c] += got[c] * m.prices[g]
					carry[c * NEED_N + n] -= got[c] * 1000
					got_d[c * DE.TIERS + tier] += got[c] * 1000
		# Unmet whole units are gone (people went without); only the fraction carries.
		for c in DE.CLS_COUNT:
			carry[c * NEED_N + n] = clampi(carry[c * NEED_N + n], 0, 999)
	_luxury_hour(m, hr, mult, left, value, qty)
	var bal0 := F.zeros(DE.CLS_COUNT)
	for c in DE.CLS_COUNT:
		bal0[c] = led.bal(DE.ACC_HH + c) + value[c]
	m.checkout(_buyers, value)
	for c in DE.CLS_COUNT:
		spent_d[c] += bal0[c] - led.bal(DE.ACC_HH + c)

## Lane fs-fix-econ #3 (fs-econ-4 lead review: household food bought in the market never landed physically; the
## town ate from the public store while the families' money went to the firms): in a chartered citizens town the
## host gives its citizens per colonist (econ_meal_scale; 0 = no physical bridge, e.g. the synthetic host). The
## economy's meals per colonist a day are NEEDS[0].per_cap_mu x scale, a colonist's are DAY_TICKS / EAT_INTERVAL, so
## div market units of a meal good are one host unit (3 with today's numbers). 0 = no bridge.
func _meal_div(e) -> int:
	var hst = e.host()
	if hst == null or not hst.has_method("econ_meal_scale"):
		return 0
	var sc: int = int(hst.econ_meal_scale())
	if sc <= 0:
		return 0
	return maxi(1, int(DE.NEEDS[0].per_cap_mu) * sc * DE.Defs.EAT_INTERVAL / (1000 * DE.Defs.DAY_TICKS))

## The meal good k the households just bought (n market units) lands in the host's storage as whole host units, the
## families' own (lane econ-owed: Citizens.pantry_add; they eat it before the public store's); the remainder carries
## to the next purchase (saved), so every unit bought lands. Returns the host units landed.
func _meal_land(e, k: int, n: int, div: int) -> int:
	if n <= 0:
		return 0
	var t: int = meal_carry[k] + n
	var units: int = t / div
	meal_carry[k] = t - units * div
	if units > 0:
		var r: int = DE.res_of(_meal_g[k])
		var x: int = int(e.host().econ_add(r, units))
		meal_carry[k] += (units - x) * div      # storage filled since the cap was read: the rest lands next hour
		var pan = e.host().econ_pantry()
		if pan != null:
			pan.pantry_add(r, x)
		return x
	return 0

## Engel curve: once the waterfall is funded, what is left of the hour's budget goes to tier 4 (luxury, leisure) in
## proportion to their base value, up to DE.LUX_MAX_X times the base need. Richer towns buy more, not save everything.
## Spillover (substitution under rationing): the share meant for a tier-4 good that is sold out this hour goes to the
## tier-4 goods still on offer, in a second pass. Without it, a vanished good (whose price climbs while nobody can
## supply it) would draw an ever larger share of every budget into money that is never spent.
func _luxury_hour(m, hr: int, mult: int, left: PackedInt64Array, value: PackedInt64Array, qty: PackedInt64Array) -> void:
	var bought := F.zeros(NEED_N * DE.CLS_COUNT)
	for p in 2:
		var tot_v := 0
		for n in NEED_N:
			if int(DE.NEEDS[n].tier) == DE.TIERS and (p == 0 or m.supply(_need_g[n]) > 0):
				tot_v += int(DE.NEEDS[n].per_cap_mu) * m.prices[_need_g[n]]
		if tot_v <= 0:
			return
		var share := F.zeros(DE.CLS_COUNT)
		var any_left := false
		for c in DE.CLS_COUNT:
			share[c] = left[c]
			any_left = any_left or left[c] > 0
		if not any_left:
			return
		for n in NEED_N:
			if int(DE.NEEDS[n].tier) != DE.TIERS:
				continue
			var g: int = _need_g[n]
			if p == 1 and m.supply(g) <= 0:
				continue
			var unit: int = m.prices[g] * mult / DE.BP
			var vbp: int = F.muldiv(int(DE.NEEDS[n].per_cap_mu) * m.prices[g], DE.BP, tot_v)
			var any := false
			for c in DE.CLS_COUNT:
				var day_cap: int = pop_c[c] * int(DE.NEEDS[n].per_cap_mu) * (DE.LUX_MAX_X - 1)
				var cap_h: int = (day_cap * (hr + 1) / 24 - day_cap * hr / 24) / 1000 - bought[n * DE.CLS_COUNT + c]
				qty[c] = maxi(0, mini(cap_h, F.mulbp(share[c], vbp) / maxi(1, unit)))
				any = any or qty[c] > 0
			if not any:
				continue
			var got: PackedInt64Array = m.clear_batch(g, _buyers, qty, DE.CAT_HOUSEHOLD)
			for c in DE.CLS_COUNT:
				left[c] -= got[c] * unit
				value[c] += got[c] * m.prices[g]
				bought[n * DE.CLS_COUNT + c] += got[c]

func _meal_order(m) -> PackedInt64Array:
	var ord := PackedInt64Array([0, 1, 2])
	# Insertion sort by price per meal (ties: listed order).
	for i in range(1, ord.size()):
		var j := i
		while j > 0 and m.prices[_meal_g[ord[j]]] * _meal_v[ord[j - 1]] < m.prices[_meal_g[ord[j - 1]]] * _meal_v[ord[j]]:
			var t: int = ord[j]
			ord[j] = ord[j - 1]
			ord[j - 1] = t
			j -= 1
	return ord

## Slot 10 at day end (after the labour match): measure income, satisfaction, participation, migration, and plan
## tomorrow's budgets.
func day_close(_d: int) -> void:
	var e = econ()
	var led = e.ledger
	for c in DE.CLS_COUNT:
		var bal: int = led.bal(DE.ACC_HH + c)
		var inc: int = bal - dep_open[c] + spent_d[c]
		inc_ema[c] = F.ema(inc_ema[c], maxi(0, inc), DE.INC_EMA_BP)
		dep_open[c] = bal
		spent_d[c] = 0
		for t in DE.TIERS:
			var i := c * DE.TIERS + t
			if need_d[i] > 0:
				sat[i] = F.ema(sat[i], mini(DE.BP, F.ratio_bp(got_d[i], need_d[i])), DE.SAT_EMA_BP)
			need_d[i] = 0
			got_d[i] = 0
	_participation(e)
	_train(e)
	_migrate(e)
	_plan_budgets(e)

func _participation(e) -> void:
	var p: PackedInt64Array = e.market.prices
	var need2: int = DE.needs_cost(p, 2)
	var benefit: int = int(e.gov.benefit)
	for c in W:
		if pop_c[c] <= 0:
			continue
		var reserv: int = maxi(need2 * DE.RESERV_DEP / DE.BP, benefit * DE.RESERV_BENEFIT_BP / DE.BP)
		var w: int = e.labor.wage(c)
		var gap := F.ratio_bp(w - reserv, maxi(1, reserv))
		var target: int = clampi(DE.PARTICIPATION_BP + F.mulbp(gap, DE.K_PART_BP), DE.PARTICIPATION_MIN_BP, DE.PARTICIPATION_MAX_BP)
		part_bp[c] = clampi(target, part_bp[c] - DE.PART_STEP_BP, part_bp[c] + DE.PART_STEP_BP)
		lf_c[c] = clampi(pop_c[c] * part_bp[c] / DE.BP, emp_c[c], pop_c[c])

## Class mobility (model 3.2 LAB -> SKL -> PRO by training): while a class has more unfilled vacancies than
## unemployed and its wage premium over labour is at least its base multiple, unemployed workers of the class below
## (or of labour, if the class below has none idle) train up, with their dependants. A class with idle workers and a
## premium under its base sheds them back down. Bounded per day, logged as MIGRATION (subject = class gaining,
## a = workers, b = class losing) with cause SHORTAGE (up) or DEMAND_DOWN (down).
func _train(e) -> void:
	var w_lab: int = maxi(1, e.labor.wage(DE.Cls.LAB))
	for c in range(1, W):
		var prem: int = e.labor.wage(c) * DE.BP / w_lab
		var base: int = int(DE.CLS_WAGE_MULT_BP[c])
		var gap: int = e.labor.vacancies(c) - unemp(c)
		if gap > 0 and prem >= base:
			var src := c - 1
			if unemp(src) <= 0:
				src = DE.Cls.LAB
			var k: int = mini(gap, mini(unemp(src), maxi(1, pop_c[src] * DE.TRAIN_MAX_BP / DE.BP)))
			if k > 0:
				_move_cls(e, src, c, k, DE.Cause.SHORTAGE)
		elif gap < 0 and prem < base:
			var surplus: int = unemp(c) - lf_c[c] * DE.U_NAT_BP / DE.BP
			var k: int = mini(surplus, maxi(1, pop_c[c] * DE.TRAIN_MAX_BP / DE.BP))
			if k > 0:
				_move_cls(e, c, c - 1, k, DE.Cause.DEMAND_DOWN)

## Move k unemployed workers (plus dependants at the source's participation) from class a to class b.
func _move_cls(e, a: int, b: int, k: int, why: int) -> void:
	var people: int = mini(pop_c[a] - emp_c[a], k * DE.BP / maxi(1, part_bp[a]))
	k = mini(k, people)
	if k <= 0:
		return
	pop_c[a] -= people
	lf_c[a] -= k
	pop_c[b] += people
	lf_c[b] += k
	lf_c[a] = clampi(lf_c[a], emp_c[a], pop_c[a])
	lf_c[b] = clampi(lf_c[b], emp_c[b], pop_c[b])
	e.news.log(DE.NewsKind.MIGRATION, b, why, F.ratio_bp(people, maxi(1, pop_c[b])), k, a)

## Net migration per class, bounded: satisfaction of tiers 1-2 and the class's unemployment pull or push; free beds
## cap arrivals. Leavers are never the employed. Logged as MIGRATION with the stronger reason.
func _migrate(e) -> void:
	var tot := pop_total()
	var room: int = maxi(0, beds + beds_x - tot) if beds > 0 else 1 << 40
	for c in DE.CLS_COUNT:
		if pop_c[c] <= 0:
			continue
		var s12: int = (sat[c * DE.TIERS] + sat[c * DE.TIERS + 1]) / 2
		var t_sat := F.mulbp(s12 - DE.MIGR_SAT_OK_BP, DE.K_MIGR_SAT_BP)
		var t_u := 0
		if c < W and lf_c[c] > 0:
			# Labour-market pull: unfilled vacancies draw people in as unemployment pushes them out (a boomtown with
			# jobs going begging fills up; keyed on unemployment alone, a shortage pulled no harder than 0 % jobless).
			# Same two-sided form as the wage rule (labor.gd): shortage pulls below DE.U_NAT_BP; slack pushes only once it
			# passes DE.U_CUT_BP, where pay starts being cut; in between, jobs are normal and only satisfaction moves
			# people. (Pushing from 5 % while the cycle averages ~10 % made the colony shrink forever: jobs scale with
			# pop, so leaving never brought unemployment down to 5 %.)
			var u_bp := F.ratio_bp(lf_c[c] - emp_c[c], lf_c[c])
			var v_bp := F.ratio_bp(e.labor.vacancies(c), lf_c[c])
			var gap: int = DE.U_NAT_BP - u_bp + v_bp
			if gap < 0:
				gap = mini(0, DE.U_CUT_BP - u_bp + v_bp)
			t_u = F.mulbp(gap, DE.K_MIGR_U_BP)
		var mbp: int = clampi(t_sat + t_u, -DE.MIGR_MAX_BP, DE.MIGR_MAX_BP)
		# People move whole; the fraction carries to the next day (a class under 334 people moved 0 a day at the cap).
		migr_carry[c] += pop_c[c] * mbp
		var dn: int = migr_carry[c] / DE.BP
		migr_carry[c] -= dn * DE.BP
		if dn > 0:
			dn = mini(dn, room)
			room -= dn
		elif dn < 0:
			dn = -mini(-dn, pop_c[c] - emp_c[c])
		if mbp == 0 or (dn == 0 and migr_carry[c] * mbp < 0):
			migr_carry[c] = 0
		if dn == 0:
			continue
		var why := DE.Cause.MIGRATION
		if absi(t_sat) > absi(t_u):
			why = DE.Cause.SUBSISTENCE if t_sat < 0 else DE.Cause.POP_GROWTH
		elif t_u < 0:
			why = DE.Cause.DEMAND_DOWN
		var p0: int = pop_c[c]
		pop_c[c] += dn
		if c < W:
			lf_c[c] = clampi(pop_c[c] * part_bp[c] / DE.BP, emp_c[c], pop_c[c])
		migr_w[why] = migr_w[why] * 8571 / DE.BP + dn
		e.news.log(DE.NewsKind.MIGRATION, c, why, F.ratio_bp(dn, p0), p0, pop_c[c])

## Once a day before day_close: the host colony's own people and housing (QA S-3: both were read once, at the
## charter). Beds follow the host's housing; the host's births, settlers and deaths since the last sync move pop by the
## same count on top of the economy's own migration. Arrivals split by the class mix and join the labour force
## unemployed; leavers are never the employed (I3), so a loss larger than the non-employed waits for the next day.
## Booked in the weekly migration terms as POP_GROWTH / POP_DECLINE (no news: one settler is not a headline).
func host_sync(p_pop: int, p_beds: int) -> void:
	beds = maxi(0, p_beds)
	p_pop = maxi(0, p_pop)
	if host_pop < 0:
		host_pop = p_pop
		return
	var d := p_pop - host_pop
	if d == 0:
		return
	var room := F.zeros(DE.CLS_COUNT)
	var tot := 0
	for c in DE.CLS_COUNT:
		room[c] = pop_c[c] if d > 0 else pop_c[c] - (emp_c[c] if c < W else 0)
		tot += room[c]
	if tot <= 0:
		if d > 0:
			room[DE.Cls.LAB] = 1                         # an empty town: settlers arrive as labourers
		else:
			return
	var n: int = d if d > 0 else -mini(-d, tot)
	var split := F.alloc_largest_remainder(absi(n), room)
	for c in DE.CLS_COUNT:
		var k: int = split[c] if n > 0 else -mini(split[c], room[c])
		if k == 0:
			continue
		pop_c[c] += k
		if c < W:
			lf_c[c] = clampi(pop_c[c] * part_bp[c] / DE.BP, emp_c[c], pop_c[c])
	var why: int = DE.Cause.POP_GROWTH if n > 0 else DE.Cause.POP_DECLINE
	migr_w[why] = migr_w[why] + n
	host_pop += n

## Tomorrow's budgets (model 4.5 consumption function).
func _plan_budgets(e) -> void:
	var p: PackedInt64Array = e.market.prices
	var need2: int = DE.needs_cost(p, 2)
	var need1: int = DE.needs_cost(p, 1)
	var rate: int = e.bank.rate_bp()
	for c in DE.CLS_COUNT:
		var dep: int = maxi(0, e.ledger.bal(DE.ACC_HH + c))
		var u_gap := 0
		if c < W and lf_c[c] > 0:
			u_gap = maxi(0, F.ratio_bp(lf_c[c] - emp_c[c], lf_c[c]) - DE.U_NAT_BP)
		var save: int = clampi(int(DE.BASE_SAVE_BP[c]) + F.mulbp(rate - DE.R_NEUTRAL_BP, DE.K_RATE_SAVE_BP)
			+ F.mulbp(u_gap, DE.K_UNC_SAVE_BP), DE.SAVE_MIN_BP, DE.SAVE_MAX_BP)
		var buffer: int = need2 * pop_c[c] * DE.BUFFER_DAYS
		var draw: int = clampi(F.mulbp(dep - buffer, int(DE.MPC_WEALTH_BP[c])), 0, dep / 4)
		var b: int = F.mulbp(inc_ema[c], DE.BP - save) + draw
		# Food first: savings are spent on meals before anyone goes hungry.
		b = maxi(b, mini(dep, need1 * pop_c[c]))
		budget_d[c] = b

## Why pop moved this week: [[cause, net], ...].
func migration_terms() -> Array:
	var out: Array = []
	for k in DE.CAUSE_COUNT:
		if migr_w[k] != 0:
			out.append([k, migr_w[k]])
	return out

# --- Save / snapshot ---------------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var d := _dict()
	if beds_x != 0:
		d["beds_x"] = beds_x
	return d

func _dict() -> Dictionary:
	return {"pop": F.unpack(pop_c), "lf": F.unpack(lf_c), "emp": F.unpack(emp_c), "sat": F.unpack(sat),
		"part": F.unpack(part_bp), "inc": F.unpack(inc_ema), "budget": F.unpack(budget_d), "dep_open": F.unpack(dep_open),
		"spent": F.unpack(spent_d), "carry": F.unpack(carry), "need_d": F.unpack(need_d), "got_d": F.unpack(got_d),
		"beds": beds, "migr_w": _save_cause_tallies(migr_w), "migr_carry": F.unpack(migr_carry), "host_pop": host_pop,
		"meal_carry": F.unpack(meal_carry)}

func from_dict(d: Dictionary) -> void:
	reset()
	pop_c = F.pack(d.get("pop", []), DE.CLS_COUNT)
	lf_c = F.pack(d.get("lf", []), DE.CLS_COUNT)
	emp_c = F.pack(d.get("emp", []), DE.CLS_COUNT)
	sat = F.pack(d.get("sat", F.unpack(sat)), DE.CLS_COUNT * DE.TIERS)
	part_bp = F.pack(d.get("part", F.unpack(part_bp)), DE.CLS_COUNT)
	inc_ema = F.pack(d.get("inc", []), DE.CLS_COUNT)
	budget_d = F.pack(d.get("budget", []), DE.CLS_COUNT)
	dep_open = F.pack(d.get("dep_open", []), DE.CLS_COUNT)
	spent_d = F.pack(d.get("spent", []), DE.CLS_COUNT)
	carry = F.pack(d.get("carry", []), DE.CLS_COUNT * NEED_N)
	need_d = F.pack(d.get("need_d", []), DE.CLS_COUNT * DE.TIERS)
	got_d = F.pack(d.get("got_d", []), DE.CLS_COUNT * DE.TIERS)
	beds = int(d.get("beds", 0))
	beds_x = int(d.get("beds_x", 0))
	migr_w = _load_cause_tallies(d.get("migr_w", []))
	migr_carry = F.pack(d.get("migr_carry", []), DE.CLS_COUNT)
	host_pop = int(d.get("host_pop", -1))
	meal_carry = F.pack(d.get("meal_carry", []), DE.NEEDS[0].goods.size())

func snapshot_part() -> Dictionary:
	var e = econ()
	var dep: Array = []
	for c in DE.CLS_COUNT:
		dep.append(e.ledger.bal(DE.ACC_HH + c) if e != null else 0)
	return {"pop": pop_c.duplicate(), "lf": lf_c.duplicate(), "emp": emp_c.duplicate(), "dep": dep, "sat": sat.duplicate(),
		"part_bp": part_bp.duplicate(), "income": inc_ema.duplicate(), "budget": budget_d.duplicate(), "beds": beds}
