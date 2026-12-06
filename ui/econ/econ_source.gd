extends RefCounted
## Where the economy screens get their data: the live sim (`sim.colony.econ`, ECON_CONTRACT section 3 facade)
## or a fake snapshot (tools/econ_ui_fake.gd) for tests, screenshots and play before the sim lands.
## Read-only: snapshot(), why(ind), lever_owner(cmd), tick(), drain_refusals(). Never mutates sim state
## (drain_refusals clears econ.refusals, the view-only queue the contract says the UI drains).

const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")

var sim = null              # the game's Sim (real data) or null
var fake: Dictionary = {}   # a fake snapshot (used when not empty)
var fake_tick := 0          # tick stamped on commands while faking

## The economy facade (null before L1b adds colony.econ, or with a fake).
func econ():
	if not fake.is_empty() or sim == null or sim.colony == null:
		return null
	if not "econ" in sim.colony:
		return null
	return sim.colony.econ

## The current snapshot (the same Dictionary instance until the sim rebuilds it: compare with is_same()).
func snapshot() -> Dictionary:
	if not fake.is_empty():
		return fake
	var e = econ()
	if e == null:
		return _EMPTY
	return e.snapshot()

const _EMPTY := {"chartered": false}

func chartered() -> bool:
	return bool(snapshot().get("chartered", false))

## Top causes of an indicator (DE.Ind): [{cause, pct_bp, evidence}]. Fakes carry them in stats.why[ind_id].
func why(ind: int) -> Array:
	var e = econ()
	if e != null:
		return e.why(ind)
	var st: Dictionary = snapshot().get("stats", {})
	var w: Dictionary = st.get("why", {})
	return w.get(DE.IND_IDS[ind], [])

## {} = the player holds this lever, else the owning role (same dict as econ.lever_owner).
func lever_owner(cmd: Dictionary) -> Dictionary:
	var e = econ()
	if e != null and e.has_method("lever_owner"):
		return e.lever_owner(cmd)
	return EUI.lever_owner_snap(snapshot(), cmd)

## Tick to stamp on a command.
func tick() -> int:
	if not fake.is_empty() or sim == null:
		return fake_tick
	return int(sim.tick)

## Role refusals queued by the sim since the last call (each {role, role_id, role_name, official, reason, cmd}).
func drain_refusals() -> Array:
	var e = econ()
	if e == null or not "refusals" in e:
		return []
	var r: Array = e.refusals
	if r.is_empty():
		return []
	var out := r.duplicate()
	r.clear()
	return out
