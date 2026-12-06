extends "res://sim/econ/econ_module.gd"
## L2 (markets and people) owns this file. STUB from L1: binding signatures, charter split, trivial phase bodies.
## Households are counts per class (model 3.2): pop, labour force, employed; deposits are the ledger HH accounts.
## Consumption function + needs waterfall (model 4.5), migration bounded +-2 %/day (L2).

var pop_c := PackedInt64Array()      # citizens per class (DE.Cls)
var lf_c := PackedInt64Array()       # labour force per class (OWN = 0)
var emp_c := PackedInt64Array()      # employed per class
var sat := PackedInt64Array()        # satisfaction bp, flat c * DE.TIERS + (tier - 1)

func reset() -> void:
	pop_c = F.zeros(DE.CLS_COUNT)
	lf_c = F.zeros(DE.CLS_COUNT)
	emp_c = F.zeros(DE.CLS_COUNT)
	sat = F.filled(DE.CLS_COUNT * DE.TIERS, DE.BP)

## Charter: owners = 2 % of pop; skilled/professional sized so their public jobs are fillable; labour = the rest.
## Uses inp.jobs_cls (public jobs per working class, added by the facade).
func charter_init(inp: Dictionary) -> void:
	var pop := maxi(0, int(inp.get("pop", 0)))
	var jobs: Array = inp.get("jobs_cls", [0, 0, 0])
	var own := DE.OWN_SHARE_BP * pop / DE.BP
	var working := pop - own
	var part := DE.PARTICIPATION_BP
	var skl: int = mini(working, F.divr(int(jobs[DE.Cls.SKL]) * DE.BP, part))
	var pro: int = mini(working - skl, F.divr(int(jobs[DE.Cls.PRO]) * DE.BP, part))
	pop_c[DE.Cls.OWN] = own
	pop_c[DE.Cls.SKL] = skl
	pop_c[DE.Cls.PRO] = pro
	pop_c[DE.Cls.LAB] = working - skl - pro
	for c in DE.WORK_CLS:
		lf_c[c] = pop_c[c] * part / DE.BP
		emp_c[c] = mini(lf_c[c], int(jobs[c]))

func pop(c: int) -> int:
	return pop_c[c]

func lf(c: int) -> int:
	return lf_c[c]

func emp(c: int) -> int:
	return emp_c[c]

func pop_total() -> int:
	return F.sum(pop_c)

## Slot 3: 1/24 of the day's budget through the needs waterfall. STUB: nothing bought.
func consume_hour(_h: int) -> void:
	pass

## Slot 6 at day end: participation, satisfaction EMA, migration. STUB: unchanged.
func day_close(_d: int) -> void:
	pass

func to_dict() -> Dictionary:
	return {"pop": F.unpack(pop_c), "lf": F.unpack(lf_c), "emp": F.unpack(emp_c), "sat": F.unpack(sat)}

func from_dict(d: Dictionary) -> void:
	reset()
	pop_c = F.pack(d.get("pop", []), DE.CLS_COUNT)
	lf_c = F.pack(d.get("lf", []), DE.CLS_COUNT)
	emp_c = F.pack(d.get("emp", []), DE.CLS_COUNT)
	sat = F.pack(d.get("sat", F.unpack(sat)), DE.CLS_COUNT * DE.TIERS)

func snapshot_part() -> Dictionary:
	var e = econ()
	var dep: Array = []
	for c in DE.CLS_COUNT:
		dep.append(e.ledger.bal(DE.ACC_HH + c) if e != null else 0)
	return {"pop": pop_c.duplicate(), "lf": lf_c.duplicate(), "emp": emp_c.duplicate(), "dep": dep, "sat": sat.duplicate()}
