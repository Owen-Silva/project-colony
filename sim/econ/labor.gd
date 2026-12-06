extends "res://sim/econ/econ_module.gd"
## L2 (markets and people) owns this file. STUB from L1: binding signatures, trivial bodies.
## Daily job market (model 4.4): vacancies vs job seekers by class, market wage per class, Phillips-curve wage moves.

var wage_c := PackedInt64Array()     # market wage per class, mills per worker per day (OWN = 0)

func reset() -> void:
	wage_c = F.zeros(DE.CLS_COUNT)

func charter_init(_inp: Dictionary) -> void:
	for c in DE.CLS_COUNT:
		wage_c[c] = DE.WAGE_LAB_START * int(DE.CLS_WAGE_MULT_BP[c]) / DE.BP

## Market wage of class c in mills per day.
func wage(c: int) -> int:
	return wage_c[c] if c >= 0 and c < wage_c.size() else 0

## Slot 6 at day end: match job seekers to vacancies, move wages. STUB: nothing moves.
func match_day(_d: int) -> void:
	pass

func to_dict() -> Dictionary:
	return {"wage": F.unpack(wage_c)}

func from_dict(d: Dictionary) -> void:
	reset()
	wage_c = F.pack(d.get("wage", []), DE.CLS_COUNT)

func snapshot_part() -> Dictionary:
	return {"wage": wage_c.duplicate()}
