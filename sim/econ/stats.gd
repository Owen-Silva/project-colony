extends "res://sim/econ/econ_module.gd"
## L2 (markets and people) owns this file. STUB from L1: binding signatures, trivial bodies.
## Indicators (model 6.1): GDP, CPI, inflation, growth, bankruptcies, debt/GDP, indices; each with why() = top 3 causes.
## The facade answers the exact ones itself (U, rate, treasury, gov debt, money, firms, pop); the rest come from here.

const HIST_YEARS := 128              # yearly ring of every indicator (charts)

var ind := PackedInt64Array()        # current values by DE.Ind
var hist := PackedInt64Array()       # HIST_YEARS * IND_COUNT ring, row = closed year
var hist_head := 0
var hist_n := 0

func reset() -> void:
	ind = F.zeros(DE.IND_COUNT)
	ind[DE.Ind.CPI] = DE.INDEX_BASE
	ind[DE.Ind.WAGE_INDEX] = DE.INDEX_BASE
	ind[DE.Ind.STOCK_INDEX] = DE.INDEX_BASE
	hist = F.zeros(HIST_YEARS * DE.IND_COUNT)
	hist_head = 0
	hist_n = 0

func indicator(id: int) -> int:
	return ind[id] if id >= 0 and id < ind.size() else 0

## Top 3 causes [{cause, pct_bp, evidence}] behind an indicator's latest move. STUB: none yet.
func why(_id: int) -> Array:
	return []

## Yearly series of indicator id, oldest first.
func series(id: int) -> Array:
	var out: Array = []
	for i in hist_n:
		var row := (hist_head - hist_n + i + HIST_YEARS) % HIST_YEARS
		out.append(hist[row * DE.IND_COUNT + id])
	return out

## Slot 7 every hour. STUB: nothing to accumulate.
func hour_close(_h: int) -> void:
	pass

## Slot 7 at year end: store the closing values of every indicator (the facade's view, exact ones included).
func year_close(_y: int) -> void:
	var e = econ()
	var row := hist_head * DE.IND_COUNT
	for i in DE.IND_COUNT:
		hist[row + i] = e.indicator(i) if e != null else ind[i]
	hist_head = (hist_head + 1) % HIST_YEARS
	hist_n = mini(hist_n + 1, HIST_YEARS)

func to_dict() -> Dictionary:
	return {"ind": F.unpack(ind), "hist": F.unpack(hist), "hist_head": hist_head, "hist_n": hist_n}

func from_dict(d: Dictionary) -> void:
	reset()
	ind = F.pack(d.get("ind", F.unpack(ind)), DE.IND_COUNT)
	hist = F.pack(d.get("hist", []), HIST_YEARS * DE.IND_COUNT)
	hist_head = int(d.get("hist_head", 0))
	hist_n = int(d.get("hist_n", 0))

func snapshot_part() -> Dictionary:
	return {"years": hist_n}
