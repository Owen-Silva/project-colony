extends RefCounted
## Synthetic "sim" for the economy harness and tests: no world, no agents. It has `.tick` and `.colony`, and the colony
## implements exactly the host API L1b adds to colony.gd (ECON_CONTRACT 3.2), so the facade cannot tell them apart.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Levels = preload("res://sim/levels.gd")
const LevelsGrowth = preload("res://sim/levels_growth.gd")

class StubColony extends RefCounted:
	var seed := 0
	var difficulty := 1
	var pop := 0
	var beds := 0
	var tick := 0
	var stock: Array = []
	var reserve: Array = []
	var buildings: Array = []

	func econ_charter_input() -> Dictionary:
		return {"seed": seed, "tick": tick, "difficulty": difficulty, "pop": pop, "beds": beds,
			"stock": stock.duplicate(), "reserve": reserve.duplicate(), "buildings": buildings.duplicate(true)}

	func econ_stock(r: int) -> int:
		return int(stock[r]) if r >= 0 and r < stock.size() else 0

	func econ_remove(r: int, n: int) -> int:
		if r < 0 or r >= stock.size() or n <= 0:
			return 0
		var x: int = mini(n, int(stock[r]))
		stock[r] = int(stock[r]) - x
		return x

	func econ_add(r: int, n: int) -> int:
		if r < 0 or r >= stock.size() or n <= 0:
			return 0
		stock[r] = int(stock[r]) + n
		return n

	# --- v0.2.4 LV-C level hooks (ECON_CONTRACT 3.2): a cell model with no world. Every level is researched; land
	# scores are flat (homes / commerce 50, industry 30, as LevelsGrowth's LAND with nothing wired); every fourth cell
	# (cell % 4 == 3) has no road, so it stops at L2. lots: cell -> {kind, lv, eo, ab?, eup?} (test reads only).
	var home := Vector2i.ZERO
	var lots := {}
	var max_cap := -1        # tests: cap econ_level_max (research not done); -1 = the ladder's top
	var placed := 0
	var demolished := 0
	var abandoned := 0

	func econ_level_max(kind: String) -> int:
		if not Levels.has_levels(kind):
			return 1
		var m := Levels.max_level(kind)
		return mini(m, max_cap) if max_cap >= 0 else m

	func _score(kind: String) -> int:
		var f := Levels.family(kind)
		return 50 if f == "homes" or f == "storage" or f == "" else 30

	func econ_desirability(cell: int, kind: String = "house", lv: int = 1) -> Dictionary:
		var to := lv
		var k := kind
		var ab := false
		if lots.has(cell):
			k = String(lots[cell].kind)
			to = int(lots[cell].lv) + 1
			ab = lots[cell].has("ab")
		var block := ""
		if ab:
			block = "abandoned"
		elif not Levels.valid_level(k, to) or to > econ_level_max(k):
			block = "locked"
		elif to >= 3 and posmod(cell, 4) == 3:
			block = "no_road"
		return {"score": _score(k), "need": LevelsGrowth.need(to), "block": block, "parts": []}

	func econ_place(kind: String, cell: int, owner_acct: int, lvl: int = 1) -> int:
		if cell < 0:
			return 0
		if lots.has(cell):
			lots[cell].eo = owner_acct
			lots[cell].erase("ab")
			return cell + 1
		lots[cell] = {"kind": kind, "lv": maxi(1, lvl), "eo": owner_acct}
		placed += 1
		return cell + 1

	func econ_upgrade_begin(cell: int, owner_acct: int, to: int) -> void:
		if lots.has(cell) and to > int(lots[cell].lv):
			lots[cell].eup = to
			lots[cell].eo = owner_acct

	func econ_upgrade_end(cell: int, done: bool) -> bool:
		if not lots.has(cell) or not lots[cell].has("eup"):
			return true
		var to := int(lots[cell].eup)
		lots[cell].erase("eup")
		if done and to > int(lots[cell].lv):
			lots[cell].lv = to
		return true

	var waits := {}       # cell -> true: a hero stands on that lot (ColonySim.lot_waits)
	func lot_waits(cell: int) -> bool:
		return waits.has(cell)

	func econ_abandon(cell: int, _cause: int) -> void:
		if lots.has(cell):
			lots[cell].ab = tick
			lots[cell].erase("eup")
			abandoned += 1

	func econ_demolish(cell: int, _cause: int) -> void:
		if lots.erase(cell):
			demolished += 1

	func econ_beds() -> int:
		var n := 0
		for c in lots:
			var l: Dictionary = lots[c]
			if not l.has("ab"):
				n += Levels.beds(String(l.kind), int(l.lv)) * 5
		return beds + n

## Stage 1-3 kinds the synthetic colony runs as public buildings (any kind works; unknown ones use the default mix).
const PUBLIC_KINDS := ["woodcutter", "quarry", "forager", "farm", "sawmill", "mill", "bakery", "weaver", "mason",
	"ranch", "storage", "research_hut"]

var colony: StubColony
var tick := 0

## A colony of p_pop citizens with n_public finished public buildings employing public_jobs_bp of the pop.
func _init(p_seed: int = 1, p_pop: int = 150, n_public: int = 12, public_jobs_bp: int = 5000) -> void:
	colony = StubColony.new()
	colony.seed = p_seed
	colony.pop = p_pop
	colony.beds = p_pop + p_pop / 10
	for r in Defs.RES_COUNT:
		colony.stock.append(100 + p_pop / 2)
		colony.reserve.append(20)
	var jobs := p_pop * public_jobs_bp / DE.BP
	n_public = maxi(1, n_public)
	for i in n_public:
		var w := jobs / n_public + (1 if i < jobs % n_public else 0)
		colony.buildings.append({"id": i + 1, "kind": PUBLIC_KINDS[i % PUBLIC_KINDS.size()], "workers": w, "cap": w,
			"done": true})

## Public buildings make their output into colony stock every day (the stage 1-3 work the economy does not run): the
## state's headcount now, shared by each building's charter staff, x units per worker-day of its sector; inputs
## (a sawmill's logs) come out of stock first. The state office sells what is above reserve (government._office_to).
func public_day(e) -> void:
	var tot := 0
	for b in colony.buildings:
		tot += int(b.workers)
	if tot <= 0:
		return
	var now := 0
	for c in DE.WORK_CLS:
		now += int(e.labor.workers_at(DE.ACC_GOV, c))
	for b in colony.buildings:
		var si := DE.sector(String(b.kind))
		if si < 0:
			continue
		var r: int = Defs.RES_IDS.find(String(DE.SECTORS[si].out))
		if r < 0:
			continue
		var n: int = now * int(b.workers) / tot * DE.units_per_worker_day(si)
		for pair in DE.sector_inputs(si):
			var ri: int = Defs.RES_IDS.find(DE.GOOD_IDS[int(pair[0])])
			var need: int = n * int(pair[1]) / 1000
			if ri < 0 or need <= 0:
				continue
			var got: int = colony.econ_remove(ri, need)
			if got < need:
				n = n * got / need
		colony.econ_add(r, n)
