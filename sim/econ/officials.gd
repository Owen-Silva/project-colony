extends "res://sim/econ/econ_module.gd"
## L7 (officials) owns this file. STUB from L1: binding signatures, trivial bodies, no policy logic.
## Optional named officials who run government levers (DESIGN "Officials (optional)"). Each role in DE.ROLES owns some
## econ_* command types; while filled, the official issues those commands through econ.apply_official(role, cmd) from
## day(d) / quarter(q) (rule-based by skill and style, never dice), and the player's own commands of those types are
## refused until he fires them. Salary and any corruption are ordinary ledger transfers (DE.Tag.OFFICIAL_SALARY,
## CORRUPTION, SEIZURE) to/from the official's account DE.ACC_OFFICIAL + role, so skimming is conserved and traceable.
## Names/traits come from F.hash3(world_seed, role * 1000 + cand, DE.NS_OFFICIAL).

var holder := PackedInt64Array()     # per role: candidate id in office, -1 = vacant (the player runs it)

func reset() -> void:
	holder = F.filled(DE.ROLE_COUNT, -1)

## Role index of a role id ("governor" ...), or -1.
static func role_index(id: String) -> int:
	return DE.ROLE_IDS.find(id)

func filled(role: int) -> bool:
	return role >= 0 and role < holder.size() and holder[role] >= 0

## The filled role that owns this command (its type, and for "goods" roles its good), or -1 = the player decides.
## STUB: nobody is ever hired, so always -1.
func owner_role(_cmd: Dictionary) -> int:
	return -1

## Name of the official holding role ("" when vacant). STUB: "".
func official_name(_role: int) -> String:
	return ""

## Shortlist for a role: [{role, cand, name, skill, style, salary}] (salary mills/day). STUB: empty.
func candidates(_role: int) -> Array:
	return []

## Commands (validated by CE first). Return "" or a refusal the sim shows. STUB: not built yet.
func hire(_role: int, _cand: int) -> String:
	return "Officials are not available yet."

func fire(_role: int) -> String:
	return "Officials are not available yet."

func investigate(_role: int) -> String:
	return "Officials are not available yet."

## Slot 4 at day end (before the day's payroll/prices): salaries, each filled role's daily decision (via
## econ.apply_official), corruption and the anti-corruption chief's checks. STUB: nothing.
func day(_d: int) -> void:
	pass

## Slot 4 at quarter end, before bank.quarter_meeting: quarterly decisions (e.g. the governor's rate). STUB: nothing.
func quarter(_q: int) -> void:
	pass

func to_dict() -> Dictionary:
	return {"holder": F.unpack(holder)}

func from_dict(d: Dictionary) -> void:
	reset()
	holder = F.pack(d.get("holder", F.unpack(holder)), DE.ROLE_COUNT)

## {roles: [{role, id, name, filled, official: {} }], candidates: []}. L7 fills the official dicts.
func snapshot_part() -> Dictionary:
	var roles: Array = []
	for r in DE.ROLE_COUNT:
		roles.append({"role": r, "id": DE.ROLE_IDS[r], "name": DE.ROLES[r].name, "filled": filled(r), "official": {}})
	return {"roles": roles, "candidates": []}
