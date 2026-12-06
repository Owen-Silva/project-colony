extends "res://sim/econ/econ_module.gd"
## L5 (finance) owns this file. STUB from L1: binding signatures, trivial bodies.
## Stock exchange (model 9): appears on its own once the economy is big enough; listing, earnings-driven prices,
## government stakes and control, ticker and charts.

var is_open := false

func reset() -> void:
	is_open = false

func open() -> bool:
	return is_open

## {fid, price, shares, gov_pct, hist[]} of a listed firm, {} if not listed. STUB: none listed.
func stock(_fid: int) -> Dictionary:
	return {}

## Top causes of the stock's latest move. STUB: none.
func explain_move(_fid: int) -> Array:
	return []

func buy_shares(_fid: int, _n: int) -> String:
	return "The exchange is not open yet."

func sell_shares(_fid: int, _n: int) -> String:
	return "The exchange is not open yet."

func set_directive(_fid: int, _d: Dictionary) -> String:
	return "The exchange is not open yet."

## Slot 7 at day end / quarter end. STUB: nothing.
func day(_d: int) -> void:
	pass

func quarter(_q: int) -> void:
	pass

func to_dict() -> Dictionary:
	return {"open": is_open}

func from_dict(d: Dictionary) -> void:
	reset()
	is_open = bool(d.get("open", false))

func snapshot_part() -> Dictionary:
	return {"open": is_open, "stocks": []}

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). STUB bodies; L5 fills them.
## Stock index, base DE.INDEX_BASE (L2's stats reads it when present), and why it moved.
func index() -> int:
	return DE.INDEX_BASE
func why_index() -> Array:
	return []

func listed(_fid: int) -> bool:
	return false
## Share price, mills per share (0 = not listed).
func share_price(_fid: int) -> int:
	return 0
