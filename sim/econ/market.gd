extends "res://sim/econ/econ_module.gd"
## L2 (markets and people) owns this file. STUB from L1: binding signatures, trivial bodies.
## One national market per planet: every good has ONE integer price (model 3.5, 4.2). Goods clearing with proportional
## rationing, daily price update by shortage/glut and cost, demand categories, price history ring.

var prices := PackedInt64Array()     # mills per unit, by good index (DE.GOOD_IDS)
var ref_cost := PackedInt64Array()   # EMA of average variable cost across active producers
var short_bp := PackedInt64Array()   # unfilled demand share, EMA

func reset() -> void:
	prices = DE.base_prices()
	ref_cost = prices.duplicate()
	short_bp = F.zeros(DE.G)

func charter_init(_inp: Dictionary) -> void:
	prices = DE.base_prices()
	ref_cost = prices.duplicate()

## Price of good g in mills per unit.
func price(g: int) -> int:
	return prices[g] if g >= 0 and g < prices.size() else 0

## Buy up to qty units of g now for account buyer_acct in category cat (DE.CAT_*); the buyer pays the seller(s)
## through the ledger. Returns units bought. STUB: no sellers yet.
func order(_buyer_acct: int, _g: int, _qty: int, _cat: int) -> int:
	return 0

## Offer qty units of g for sale this hour from seller_acct. STUB: ignored.
func supply_add(_seller_acct: int, _g: int, _qty: int) -> void:
	pass

## Slot 2: firm inputs, construction, government and export orders cleared in DE.chain_order().
func clear_b2b_hour(_h: int) -> void:
	pass

## Slot 6 at day end: price update from shortage/glut and cost.
func update_prices_day(_d: int) -> void:
	pass

func to_dict() -> Dictionary:
	return {"price": F.unpack(prices), "ref_cost": F.unpack(ref_cost), "short_bp": F.unpack(short_bp)}

func from_dict(d: Dictionary) -> void:
	reset()
	prices = F.pack(d.get("price", F.unpack(prices)), DE.G)
	ref_cost = F.pack(d.get("ref_cost", F.unpack(ref_cost)), DE.G)
	short_bp = F.pack(d.get("short_bp", []), DE.G)

func snapshot_part() -> Dictionary:
	return {"ids": DE.GOOD_IDS, "names": DE.GOOD_NAMES, "price": prices.duplicate(), "short_bp": short_bp.duplicate()}
