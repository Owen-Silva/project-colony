extends "res://sim/econ/econ_module.gd"
## L2 (markets and people). The daily job market (model 4.4). Every employer is a ledger account (ACC_GOV for the
## public sector, ACC_FIRM + fid for firms) that posts, per working class, how many workers it wants and the wage it
## offers (post). Once a day (match_day) citizens quit low payers faster, the pool (unemployed + quitters) is hired
## by weight vacancies x (wage / mean)^2, capped at each employer's vacancies (no per-person dice; whole people go
## round by turns, so a farm of two is not passed over every day for a building site of forty), and each class's
## market wage moves on a Phillips rule: tight market (vacancies over unemployment) up, slack down (sticky), cost of
## living passed through, minimum wage as a floor. Every hire, layoff and wage move is logged with its cause.

const W := DE.WORK_CLS

# --- Saved state -----------------------------------------------------------------------------------------------
var wage_c := PackedInt64Array()      # market wage per class, mills per worker per day (OWN = 0)
var em_want := PackedInt64Array()     # flat acct * W + c: workers wanted
var em_wage := PackedInt64Array()     # flat acct * W + c: wage offered (mills/day)
var em_work := PackedInt64Array()     # flat acct * W + c: workers employed
var lay_d := PackedInt64Array()       # today's layoffs by class x cause (flat c * CAUSE_COUNT + cause)
var lay_w := PackedInt64Array()       # decaying weekly layoffs, same layout
var hire_w := PackedInt64Array()      # decaying weekly hires, flat c * 2 + (0 private, 1 public)
var quit_w := PackedInt64Array()      # decaying weekly quits per class
var vac_c := PackedInt64Array()       # unfilled vacancies per class after today's match
var wterm_w := PackedInt64Array()     # decaying weekly wage terms bp, flat c * 3 + (tight, index, min wage)
var wdrift := PackedInt64Array()      # unlogged wage drift per class (bp)
var cpi_prev := DE.INDEX_BASE

func reset() -> void:
	wage_c = F.zeros(DE.CLS_COUNT)
	em_want = PackedInt64Array()
	em_wage = PackedInt64Array()
	em_work = PackedInt64Array()
	lay_d = F.zeros(W * DE.CAUSE_COUNT)
	lay_w = F.zeros(W * DE.CAUSE_COUNT)
	hire_w = F.zeros(W * 2)
	quit_w = F.zeros(W)
	vac_c = F.zeros(W)
	wterm_w = F.zeros(W * 3)
	wdrift = F.zeros(W)
	cpi_prev = DE.INDEX_BASE

## Charter: market wages from the start guess; the public sector posts the charter's public jobs at the same wages.
## Workers on the public row are set by households.charter_init (it runs after this and knows the labour force).
func charter_init(inp: Dictionary) -> void:
	for c in DE.CLS_COUNT:
		wage_c[c] = DE.WAGE_LAB_START * int(DE.CLS_WAGE_MULT_BP[c]) / DE.BP
	var jobs: Array = inp.get("jobs_cls", [0, 0, 0])
	_ensure(DE.ACC_GOV)
	for c in W:
		em_want[DE.ACC_GOV * W + c] = int(jobs[c]) if c < jobs.size() else 0
		em_wage[DE.ACC_GOV * W + c] = wage_c[c]

func _ensure(acct: int) -> void:
	var need := (acct + 1) * W
	if em_want.size() < need:
		var old := em_want.size()
		em_want.resize(need)
		em_wage.resize(need)
		em_work.resize(need)
		for i in range(old, need):
			em_want[i] = 0
			em_wage[i] = 0
			em_work[i] = 0

# --- Public API ----------------------------------------------------------------------------------------------------

## Market wage of class c in mills per day.
func wage(c: int) -> int:
	return wage_c[c] if c >= 0 and c < wage_c.size() else 0

## An employer (ledger account) posts how many class-c workers it wants and the daily wage it offers (0 = the market
## wage). Fewer wanted than employed lays the excess off now, counted under `cause`; hiring happens at match_day.
func post(acct: int, c: int, want: int, p_wage: int, p_cause: int) -> void:
	if acct < 0 or c < 0 or c >= W:
		return
	_ensure(acct)
	var i := acct * W + c
	em_want[i] = maxi(0, want)
	em_wage[i] = p_wage if p_wage > 0 else wage_c[c]
	if em_work[i] > em_want[i]:
		var lay: int = em_work[i] - em_want[i]
		em_work[i] = em_want[i]
		var hh = econ().households
		hh.emp_c[c] = maxi(0, hh.emp_c[c] - lay)
		lay_d[c * DE.CAUSE_COUNT + clampi(p_cause, 0, DE.CAUSE_COUNT - 1)] += lay

## Lay off everyone at acct (a firm closing): post(acct, c, 0, 0, cause) for every class.
func release(acct: int, p_cause: int) -> void:
	for c in W:
		post(acct, c, 0, 0, p_cause)

## Class-c workers employed by acct.
func workers_at(acct: int, c: int) -> int:
	var i := acct * W + c
	return em_work[i] if acct >= 0 and c >= 0 and c < W and i < em_work.size() else 0

func wanted_at(acct: int, c: int) -> int:
	var i := acct * W + c
	return em_want[i] if acct >= 0 and c >= 0 and c < W and i < em_want.size() else 0

func offered_wage(acct: int, c: int) -> int:
	var i := acct * W + c
	return em_wage[i] if acct >= 0 and c >= 0 and c < W and i < em_wage.size() else 0

## Unfilled vacancies of class c after the last match.
func vacancies(c: int) -> int:
	return vac_c[c] if c >= 0 and c < W else 0

## Whole day's match, every class in order (the schedule runs match_class one class per slot instead).
func match_day(d: int) -> void:
	for c in W:
		match_class(d, c)

## Slots 6, 7, 8 at day end (class 0, 1, 2): quits, hires and the wage of working class c. Classes run in order and
## touch only their own rows. The day's CPI change is read against cpi_prev in every class's slot (the CPI only moves
## in the hour close, after all three) and cpi_prev rolls in the last class's slot, so a save between the class slots
## needs no extra state and the result equals the old one-slot match.
func match_class(d: int, c: int) -> void:
	var e = econ()
	var hh = e.households
	var n_acct := em_want.size() / W
	var cpi: int = e.stats.indicator(DE.Ind.CPI)
	var cpi_bp: int = F.ratio_bp(cpi - cpi_prev, cpi_prev) if cpi_prev > 0 else 0
	if c == W - 1:
		cpi_prev = cpi
	var mk: int = maxi(1, wage_c[c])
	var pool: int = maxi(0, hh.lf_c[c] - hh.emp_c[c])
	var quits := 0
	# Quits: low payers lose workers faster (factor 0.2..3 of the base turnover).
	for a in n_acct:
		var i := a * W + c
		var wk: int = em_work[i]
		if wk <= 0:
			continue
		var f_bp: int = clampi(DE.BP + 3 * (mk - em_wage[i]) * DE.BP / mk, 2000, 30000)
		var q: int = wk * DE.QUIT_BP * f_bp / (DE.BP * DE.BP)
		em_work[i] = wk - q
		quits += q
	pool += quits
	# Vacancies and wage-weighted search.
	var vac := PackedInt64Array()
	vac.resize(n_acct)
	var wts := PackedInt64Array()
	wts.resize(n_acct)
	var vsum := 0
	for a in n_acct:
		var i := a * W + c
		var v: int = maxi(0, em_want[i] - em_work[i])
		vac[a] = v
		vsum += v
		var r: int = em_wage[i] * 100 / mk            # wage relative to market, percent
		wts[a] = v * r * r
	var hires: int = mini(pool, vsum)
	var got := _alloc_capped(hires, wts, vac, turn_bp(d))
	var emp := 0
	var pub_h := 0
	for a in n_acct:
		var i := a * W + c
		em_work[i] += got[a]
		emp += em_work[i]
		if a == DE.ACC_GOV:
			pub_h += got[a]
	hh.emp_c[c] = mini(emp, hh.lf_c[c])
	vac_c[c] = vsum - hires
	# Weekly tallies (why) and the day's news.
	quit_w[c] = quit_w[c] * DE.WEEK_KEEP_BP / DE.BP + quits
	hire_w[c * 2] = hire_w[c * 2] * DE.WEEK_KEEP_BP / DE.BP + (hires - pub_h)
	hire_w[c * 2 + 1] = hire_w[c * 2 + 1] * DE.WEEK_KEEP_BP / DE.BP + pub_h
	var lay_tot := 0
	var lay_top := DE.Cause.NONE
	var lay_best := 0
	for k in DE.CAUSE_COUNT:
		var x: int = lay_d[c * DE.CAUSE_COUNT + k]
		lay_w[c * DE.CAUSE_COUNT + k] = lay_w[c * DE.CAUSE_COUNT + k] * DE.WEEK_KEEP_BP / DE.BP + x
		lay_d[c * DE.CAUSE_COUNT + k] = 0
		lay_tot += x
		if x > lay_best:
			lay_best = x
			lay_top = k
	var lf: int = maxi(1, hh.lf_c[c])
	var net_h: int = hires - quits
	if net_h != 0 and hires > 0:
		e.news.log(DE.NewsKind.HIRE, c, DE.Cause.GOV_SPEND if pub_h * 2 > hires else DE.Cause.DEMAND_UP,
			F.ratio_bp(hires, lf), hires, pub_h)
	if lay_tot > 0:
		e.news.log(DE.NewsKind.LAYOFF, c, lay_top, -F.ratio_bp(lay_tot, lf), lay_tot, lay_best)
	_move_wage(e, c, lf, emp, vac_c[c], cpi_bp)

## Phillips rule for class c's market wage (see the file header). Logs WAGE_MOVE once the drift reaches 2 %.
func _move_wage(e, c: int, lf: int, emp: int, unfilled: int, cpi_bp: int) -> void:
	var u_bp := F.ratio_bp(lf - emp, lf)
	var v_bp := F.ratio_bp(unfilled, lf)
	var tight := F.mulbp(v_bp - u_bp + DE.U_NAT_BP, DE.K_WAGE_BP)
	if tight < 0:
		tight = F.mulbp(mini(0, v_bp - u_bp + DE.U_CUT_BP), DE.K_WAGE_BP)
		tight = F.mulbp(tight, DE.DOWN_STICKY_BP)
	# Cost of living: workers ask for raises when prices rise; nobody takes a cut because prices fell.
	var index := F.mulbp(maxi(0, cpi_bp), DE.K_INDEX_BP)
	var mv: int = clampi(tight + index, -DE.WAGE_DOWN_MAX_BP, DE.WAGE_UP_MAX_BP)
	var old: int = wage_c[c]
	var nw: int = maxi(1, F.mulbp(old, DE.BP + mv))
	var floor_term := 0
	if c == DE.Cls.LAB:
		var mw := _min_wage()
		if mw > nw:
			floor_term = F.ratio_bp(mw - nw, maxi(1, nw))
			nw = mw
	wage_c[c] = nw
	wterm_w[c * 3] = wterm_w[c * 3] * DE.WEEK_KEEP_BP / DE.BP + tight
	wterm_w[c * 3 + 1] = wterm_w[c * 3 + 1] * DE.WEEK_KEEP_BP / DE.BP + index
	wterm_w[c * 3 + 2] = wterm_w[c * 3 + 2] * DE.WEEK_KEEP_BP / DE.BP + floor_term
	if nw == old:
		return
	wdrift[c] += F.ratio_bp(nw - old, old)
	if absi(wdrift[c]) >= DE.WAGE_LOG_BP:
		var why := DE.Cause.POLICY
		if floor_term == 0:
			if absi(index) > absi(tight):
				why = DE.Cause.INPUT_COST
			else:
				why = DE.Cause.SHORTAGE if tight > 0 else DE.Cause.DEMAND_DOWN
		e.news.log(DE.NewsKind.WAGE_MOVE, c, why, wdrift[c], F.mulbp(nw, DE.BP - wdrift[c]), nw)
		wdrift[c] = 0

func _min_wage() -> int:
	var gv = econ().gov
	if gv.has_method("min_wage_now"):
		return int(gv.min_wage_now())
	return int(gv.min_wage)

## Where today's round of hiring starts along the row of employers (bp of the row). A golden-section step a day spreads
## the starts evenly, so over some days each employer's hires add up to its share. The day alone sets it: no dice.
static func turn_bp(d: int) -> int:
	return posmod(d * 6181, DE.BP)

## total whole people over weights: everyone gets its exact share rounded down or up, and `turn` says who is rounded up
## today. (Largest remainder always rounded up the same big employers: with two hires a day a small firm never got one.)
static func _by_turns(total: int, weights: PackedInt64Array, turn: int) -> PackedInt64Array:
	var n := weights.size()
	var out := F.zeros(n)
	var sum := 0
	for w in weights:
		sum += w
	if total <= 0 or sum <= 0:
		return out
	var acc: int = sum * turn / DE.BP       # < sum
	for i in n:
		acc += weights[i] * total
		out[i] = acc / sum
		acc -= out[i] * sum
	return out

## Allocation of total by weights (by turns, see above), each item capped at caps[i]; what a capped item cannot take is
## re-offered to the rest (a few rounds), then handed out in id order to jobs with a positive weight (one paying ~0 draws nobody). No dice.
static func _alloc_capped(total: int, weights: PackedInt64Array, caps: PackedInt64Array, turn: int) -> PackedInt64Array:
	var n := weights.size()
	var out := F.zeros(n)
	var left := total
	var wts := weights.duplicate()
	for _round in 4:
		if left <= 0:
			break
		var part := _by_turns(left, wts, turn)
		var gave := 0
		for i in n:
			var x: int = mini(part[i], caps[i] - out[i])
			out[i] += x
			gave += x
			if out[i] >= caps[i]:
				wts[i] = 0
		left -= gave
		if gave == 0:
			break
	for i in n:
		if left <= 0:
			break
		if weights[i] <= 0:
			continue                  # a job whose weight is 0 (pay ~0 vs the market) draws nobody
		var x: int = mini(left, caps[i] - out[i])
		if x > 0:
			out[i] += x
			left -= x
	return out

## Why class c's wage moved this week: [[cause, bp], ...] for tightness, cost of living and the minimum wage.
func wage_terms(c: int) -> Array:
	var t: int = wterm_w[c * 3]
	return [[DE.Cause.SHORTAGE if t >= 0 else DE.Cause.DEMAND_DOWN, t], [DE.Cause.INPUT_COST, wterm_w[c * 3 + 1]],
		[DE.Cause.POLICY, wterm_w[c * 3 + 2]]]

# --- Save / snapshot ---------------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var rows: Array = []
	for i in em_want.size():
		if em_want[i] != 0 or em_work[i] != 0:
			rows.append_array([i, em_want[i], em_wage[i], em_work[i]])
	return {"wage": F.unpack(wage_c), "rows": rows, "n": em_want.size() / W, "lay_d": F.unpack(lay_d),
		"lay_w": F.unpack(lay_w), "hire_w": F.unpack(hire_w), "quit_w": F.unpack(quit_w), "vac": F.unpack(vac_c),
		"wterm_w": F.unpack(wterm_w), "wdrift": F.unpack(wdrift), "cpi_prev": cpi_prev}

func from_dict(d: Dictionary) -> void:
	reset()
	wage_c = F.pack(d.get("wage", []), DE.CLS_COUNT)
	var n := int(d.get("n", 0))
	if n > 0:
		_ensure(n - 1)
	var rows: Array = d.get("rows", [])
	for k in range(0, rows.size() - 3, 4):
		var i := int(rows[k])
		_ensure(i / W)
		em_want[i] = int(rows[k + 1])
		em_wage[i] = int(rows[k + 2])
		em_work[i] = int(rows[k + 3])
	lay_d = _load_cause_tallies(d.get("lay_d", []), W)
	lay_w = _load_cause_tallies(d.get("lay_w", []), W)
	hire_w = F.pack(d.get("hire_w", []), W * 2)
	quit_w = F.pack(d.get("quit_w", []), W)
	vac_c = F.pack(d.get("vac", []), W)
	wterm_w = F.pack(d.get("wterm_w", []), W * 3)
	wdrift = F.pack(d.get("wdrift", []), W)
	cpi_prev = int(d.get("cpi_prev", DE.INDEX_BASE))

func snapshot_part() -> Dictionary:
	var pub := PackedInt64Array()
	pub.resize(W)
	for c in W:
		pub[c] = workers_at(DE.ACC_GOV, c)
	return {"wage": wage_c.duplicate(), "vac": vac_c.duplicate(), "public": pub, "hire_w": hire_w.duplicate(),
		"quit_w": quit_w.duplicate()}
