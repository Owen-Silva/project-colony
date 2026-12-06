extends RefCounted
## Synthetic "sim" for the economy harness and tests: no world, no agents. It has `.tick` and `.colony`, and the colony
## implements exactly the host API L1b adds to colony.gd (ECON_CONTRACT 3.2), so the facade cannot tell them apart.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")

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
