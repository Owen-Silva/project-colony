extends "res://sim/econ/econ_module.gd"
## L4 (state) owns this file. STUB from L1: binding signatures, a contract list, trivial bodies.
## Government contracts (model 8): post with a budget, firms bid, award (manual or auto), delivery, penalties, re-post.

var items: Array = []                # Dictionaries in cid order: {cid, spec, state, bids, fid}
var next_cid := 0
var auto_on := false
var auto_mode := "cheapest"

func reset() -> void:
	items = []
	next_cid = 0
	auto_on = false
	auto_mode = "cheapest"

## Post a contract. spec keys are L4's (validator requires kind + budget). Returns cid.
func post(spec: Dictionary) -> int:
	var cid := next_cid
	next_cid += 1
	items.append({"cid": cid, "spec": spec.duplicate(true), "state": "open", "bids": [], "fid": -1})
	econ().news.log(DE.NewsKind.CONTRACT_POSTED, cid, DE.Cause.POLICY, 0, int(spec.get("budget", 0)), 0)
	return cid

## Bids on cid: [{fid, price, days}]. STUB: no bidders yet.
func bids(_cid: int) -> Array:
	return []

func award(_cid: int, _fid: int) -> String:
	return "No bids yet."

func cancel(cid: int) -> void:
	for c in items:
		if int(c.cid) == cid and c.state == "open":
			c.state = "cancelled"

func set_auto_award(on: bool, mode: String) -> void:
	auto_on = on
	auto_mode = mode

## Slot 6 at day end (deliveries) / quarter end (awards). STUB: nothing.
func day(_d: int) -> void:
	pass

func quarter(_q: int) -> void:
	pass

func to_dict() -> Dictionary:
	return {"items": items.duplicate(true), "next_cid": next_cid, "auto_on": auto_on, "auto_mode": auto_mode}

func from_dict(d: Dictionary) -> void:
	reset()
	items = d.get("items", []).duplicate(true)
	next_cid = int(d.get("next_cid", 0))
	auto_on = bool(d.get("auto_on", false))
	auto_mode = String(d.get("auto_mode", "cheapest"))

func snapshot_part() -> Dictionary:
	return {"items": items.duplicate(true), "auto_on": auto_on, "auto_mode": auto_mode}

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). STUB bodies; L4b fills them.
## spec keys (econ_post_contract): {"kind": "supply"|"build", "budget": mills, "good": DE good id String (supply),
## "qty": units (supply), "days": deadline in days, "bkind": building kind String (build), "cell": int (build, -1 = any)}.
const KINDS := ["supply", "build"]

## Units firm fid still owes on its awarded supply contracts (firms add it to planned output).
func backlog(_fid: int) -> int:
	return 0

## Why the last post() returned -1 ("" when it did not).
func last_error() -> String:
	return ""
