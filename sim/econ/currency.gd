extends "res://sim/econ/econ_module.gd"
## L5 (finance) owns this file. STUB from L1: a working generated name (planet-name style) and a display formatter.
## Each planet or civilisation has its own currency (DESIGN "Currency").

const Names = preload("res://sim/names.gd")

var cur_name := ""
var cur_symbol := ""

func reset() -> void:
	cur_name = ""
	cur_symbol = ""

func charter_init(inp: Dictionary) -> void:
	generate(int(inp.get("seed", 0)))

## Name and symbol from the world seed (deterministic).
func generate(seed: int) -> void:
	cur_name = Names.planet_name(seed, DE.NS_CURRENCY)
	cur_symbol = cur_name.substr(0, 3).to_upper()

func name() -> String:
	return cur_name

func symbol() -> String:
	return cur_symbol

## "12.34 SYM" from mills (coins with 2 decimals, truncated toward zero). Display only.
func format(mills: int) -> String:
	var neg := mills < 0
	var m := absi(mills)
	var s := "%d.%02d %s" % [m / DE.MILLS, (m % DE.MILLS) / 10, cur_symbol]
	return "-" + s if neg else s

func to_dict() -> Dictionary:
	return {"name": cur_name, "symbol": cur_symbol}

func from_dict(d: Dictionary) -> void:
	reset()
	cur_name = String(d.get("name", ""))
	cur_symbol = String(d.get("symbol", ""))

func snapshot_part() -> Dictionary:
	return {"name": cur_name, "symbol": cur_symbol}
