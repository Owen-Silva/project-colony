extends "res://sim/econ/econ_module.gd"
## L5 (finance) owns this file. STUB from L1 (stage 6 plug): exchange rates between planets/civilisations that move
## with each economy (DESIGN "Currency"). One planet today, so every rate is par.

## Units of our currency per unit of `other`, in bp (10000 = par). STUB: par.
func rate_bp(_other: String) -> int:
	return DE.BP

## Slot 11 at day end. STUB: nothing.
func day(_d: int) -> void:
	pass
