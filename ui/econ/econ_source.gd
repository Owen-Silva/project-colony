extends RefCounted
## Where the economy screens get their data: the live sim (`sim.colony.econ`, ECON_CONTRACT section 3 facade)
## or a fake snapshot (tools/econ_ui_fake.gd) for tests, screenshots and play before the sim lands.
## Read-only: snapshot(), why(ind), lever_owner(cmd), tick(), drain_refusals(). Never mutates sim state
## (drain_refusals clears econ.refusals, the view-only queue the contract says the UI drains).

const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Contract = preload("res://ui/contract.gd")
const Levels = preload("res://sim/levels.gd")
const DTr = preload("res://sim/transport/defs_transport.gd")   # v023-freight4: vessel names for the crew rows   # lane mp-ui-s1b: MY colony / trade / hero (player 0 in single player)

var sim = null              # the game's Sim (real data) or null
var fake: Dictionary = {}   # a fake snapshot (used when not empty)
var fake_tick := 0          # tick stamped on commands while faking

## The economy facade (null before L1b adds colony.econ, or with a fake).
func econ():
	if not fake.is_empty() or sim == null:
		return null
	var col = Contract.colony(sim)   # MY colony's economy (player 0 in single player)
	if col == null or not "econ" in col:
		return null
	return col.econ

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

## The market snapshot has price and sales_ema, but omits the ring and today's running sales.
## Copy the ring only when Prices needs a new day. Keep the shared sim snapshot untouched.
func price_history() -> Dictionary:
	var e = econ()
	if e == null:
		return fake.get("market", {})
	var m = e.market
	return {"ph": m.ph.duplicate(), "ph_head": m.ph_head, "ph_n": m.ph_n}

func sold_today() -> PackedInt64Array:
	var e = econ()
	if e == null:
		return PackedInt64Array(fake.get("market", {}).get("sold_d", []))
	return e.market.sold_d.duplicate()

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

## Lane econ-pay: the host building's kind for a public-jobs row ("" with a fake snapshot or no such building).
## Read-only; the econ keeps only building ids, so the Businesses page asks the colony what a row is.
func building_kind(bid: int) -> String:
	if not fake.is_empty() or sim == null:
		return ""
	var col = Contract.colony(sim)
	if col == null or not col.has_method("building"):
		return ""
	var b = col.building(bid)
	return String(b.get("kind", "")) if b is Dictionary else ""

## Its name at its own level ("" when building_kind has none).
func building_name(bid: int) -> String:
	return Levels.name_of(Contract.colony(sim).building(bid)) if building_kind(bid) != "" else ""

## v023-freight4: MY town's freight crew jobs (the Businesses page's Freight crew list), ascending vessel id:
## [{v, kind, name, port, have, need, payer}] (name = the vessel kind, port = its home port's name, payer = who pays the
## wages: the town or the owning company). [] with a fake snapshot, no transport, or a town without citizens.
func crew_rows() -> Array:
	if not fake.is_empty() or sim == null or not ("transport" in sim) or sim.transport == null:
		return []
	var col = Contract.colony(sim)
	var e = econ()
	var out: Array = []
	for r in sim.transport.crew_rows(sim, Contract.me(sim)):
		var v: Dictionary = sim.transport.vessels.get(int(r.v), {})
		var payer := "the town"
		var fl := int(v.get("fl", -1))
		if e != null and fl >= 0 and fl < e.freight.ln_co.size() and int(e.freight.ln_co[fl]) >= 0:
			payer = e.freight.company_name(int(e.freight.ln_co[fl]))
		var pn: String = sim.transport.port_name(int(r.port))
		out.append({"v": int(r.v), "kind": int(r.kind), "name": String(DTr.vdef(int(r.kind)).get("name", "Boat")),
			"port": pn if pn != "" else "(gone)", "have": int(r.have), "need": int(r.need), "payer": payer})
	return out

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

## v021-edminister: the sim's overrule toasts since the last call (each {role, name, key, n, resigned, text}).
## officials.overrules is derived, view-only state (never saved or hashed), like econ.refusals.
func drain_overrules() -> Array:
	var e = econ()
	if e == null or not "officials" in e or e.officials == null or not "overrules" in e.officials:
		return []
	var r: Array = e.officials.overrules
	if r.is_empty():
		return []
	var out := r.duplicate()
	r.clear()
	return out

## Pages that need an economy layer beyond the core (ECON_CONTRACT section 2): page id -> [facade member, a
## method only the real layer has (the L1 stub lacks it)]. Until that layer is in the build the page shows
## "Not running yet" instead of empty data; it lights up on its own once the layer lands.
const LAYERS := {
	"business": ["firms", "why_firm"],          # L3
	"contracts": ["contracts", "backlog"],      # L4
	"exchange": ["exchange", "listed_ids"],     # L5
	"officials": ["officials", "traits"],       # L7
}

## True when the layer behind page `page_id` runs (pages without an entry always do). A fake snapshot runs
## every layer unless it lists the page id in its "_missing" Array (tests).
func layer_running(page_id: String) -> bool:
	if not LAYERS.has(page_id):
		return true
	if not fake.is_empty():
		return not (page_id in fake.get("_missing", []))
	var e = econ()
	if e == null:
		return false
	var l: Array = LAYERS[page_id]
	if not String(l[0]) in e:
		return false
	var m = e.get(String(l[0]))
	return m is Object and is_instance_valid(m) and m.has_method(String(l[1]))
