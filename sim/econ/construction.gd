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
