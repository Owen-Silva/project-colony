extends "res://sim/econ/econ_module.gd"
## L3 (firms) owns this file. STUB from L1: binding signatures, a project list, trivial work.
## Construction projects (model 7.3): private builds, contract builds and in-house builds, paid builder-hours (CONSTR)
## plus materials; hourly progress limited by the colony's construction capacity.

var projects: Array = []             # Dictionaries in pid order: {pid, owner, kind, cell, work_h, done_h, materials, approved, state}
var next_pid := 0

func reset() -> void:
	projects = []
	next_pid = 0

## Queue a project for account owner_acct. materials = [[good, qty], ...]. Returns pid.
func post(owner_acct: int, kind: String, cell: int, work_hours: int, materials: Array) -> int:
	var pid := next_pid
	next_pid += 1
	projects.append({"pid": pid, "owner": owner_acct, "kind": kind, "cell": cell, "work_h": maxi(0, work_hours),
		"done_h": 0, "materials": materials.duplicate(true), "approved": true, "state": "queued"})
	return pid

## Builder-hours available this hour across the colony. STUB: 0.
func capacity_h() -> int:
	return 0

func status(pid: int) -> Dictionary:
	for p in projects:
		if int(p.pid) == pid:
			return p.duplicate(true)
	return {}

func approve(pid: int, yes: bool) -> void:
	for p in projects:
		if int(p.pid) == pid:
			p.approved = yes

## Slot 4 every hour. STUB: no progress.
func work_hour(_h: int) -> void:
	pass

func to_dict() -> Dictionary:
	return {"projects": projects.duplicate(true), "next_pid": next_pid}

func from_dict(d: Dictionary) -> void:
	reset()
	projects = d.get("projects", []).duplicate(true)
	next_pid = int(d.get("next_pid", 0))

func snapshot_part() -> Dictionary:
	return {"projects": projects.duplicate(true)}

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). STUB bodies; L3b fills them.
## Materials a build of `kind` at level lvl needs: [[good index, units], ...].
func materials_for(_kind: String, _lvl: int) -> Array:
	return []

## Builder-hours a build of `kind` at level lvl needs.
func work_hours_for(kind: String, lvl: int) -> int:
	var si := DE.sector(kind)
	return (int(DE.SECTORS[si].build_h) if si >= 0 else 24) * int(DE.LEVEL_MULT[clampi(lvl, 1, DE.LEVEL_MULT.size()) - 1])

## Expected total cost at today's prices and builder rates, mills (entry's investment test, contract budgets).
func cost_estimate(_kind: String, _lvl: int) -> int:
	return 0

## A government contract hands project pid to builder firm fid (its crew works it; the owner pays per contract).
func assign(_pid: int, _fid: int) -> void:
	pass

## Drop a project (owner gave up, firm went bankrupt). Owner callbacks run (firms.on_project_failed).
func cancel(_pid: int, _cause: int) -> void:
	pass
