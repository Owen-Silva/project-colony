extends "res://sim/econ/econ_module.gd"
## L5 (finance) owns this file. The planet's (or civilisation's) own currency (DESIGN "Currency", model 10): a
## pronounceable generated name and a 3-letter symbol, fixed at the charter from the world seed, plus the display
## formatter every screen uses. Pure function of the seed: syllables are picked with F.hash3(seed, k, DE.NS_CURRENCY)
## (its own namespace, so the currency never correlates with firm names or traits). Saved; never changes after.

# --- tunables (move to defs_econ)
## Syllable tables. Every syllable is onset + vowel, so two vowels never meet; the last may take a coda.
const ONSETS := ["b", "d", "f", "g", "k", "l", "m", "n", "p", "r", "s", "t", "v", "z", "br", "dr", "kr", "tr",
	"st", "th", "sh", "gr", "vel", "cor"]
const VOWELS := ["a", "e", "i", "o", "u", "a", "o", "e", "ai", "ou"]
const CODAS := ["", "", "", "n", "r", "l", "s", "m", "x", "th", "nd", "rn"]
const SYL_MIN := 2
const SYL_MAX := 3
const NAME_LEN_MIN := 4
const NAME_LEN_MAX := 12
const NAME_TRIES := 16
const FALLBACK_NAME := "Marek"
const CIV_SALT := 7001             # hash salt of the civilisations' currencies
const CIV_TRIES := 64

var cur_name := ""
var cur_symbol := ""

func reset() -> void:
	cur_name = ""
	cur_symbol = ""

func charter_init(inp: Dictionary) -> void:
	generate(int(inp.get("seed", 0)))

## Name and symbol from the world seed (deterministic: same seed, same currency).
func generate(seed: int) -> void:
	cur_name = FALLBACK_NAME
	for attempt in NAME_TRIES:
		var n := _build(seed, attempt)
		if n.length() >= NAME_LEN_MIN and n.length() <= NAME_LEN_MAX:
			cur_name = n
			break
	cur_symbol = _symbol(cur_name)

## Word of SYL_MIN..SYL_MAX syllables; picks k = attempt * 16 + slot so each attempt draws fresh syllables.
func _build(seed: int, attempt: int) -> String:
	var k0 := attempt * 16
	var syl := SYL_MIN + F.hash3(seed, k0, DE.NS_CURRENCY) % (SYL_MAX - SYL_MIN + 1)
	var w := ""
	for i in syl:
		w += String(ONSETS[F.hash3(seed, k0 + 1 + 2 * i, DE.NS_CURRENCY) % ONSETS.size()])
		w += String(VOWELS[F.hash3(seed, k0 + 2 + 2 * i, DE.NS_CURRENCY) % VOWELS.size()])
	w += String(CODAS[F.hash3(seed, k0 + 15, DE.NS_CURRENCY) % CODAS.size()])
	return w.substr(0, 1).to_upper() + w.substr(1)

## An AI civilisation's money, [name, symbol]: a pure function of the WORLD seed and the civ id, so every player reads
## the same names in whatever order they meet. `ids` = every civ id of the world, ascending: names are handed out in
## that order and none repeats an earlier one or the player's own. [] = no such civ.
func civ_money(p_seed: int, ids: Array, cid: int) -> Array:
	var used := {cur_name.to_lower(): true}
	var used_sym := {cur_symbol: true}
	for id in ids:
		var s2 := F.hash3(p_seed, CIV_SALT + int(id), DE.NS_CURRENCY)
		var nm := ""
		var sm := ""
		for attempt in CIV_TRIES:
			nm = _build(s2, attempt)
			sm = _symbol(nm)
			if nm.length() >= NAME_LEN_MIN and nm.length() <= NAME_LEN_MAX and not used.has(nm.to_lower()) \
					and not used_sym.has(sm):
				break
		used[nm.to_lower()] = true
		used_sym[sm] = true
		if int(id) == cid:
			return [nm, sm]
	return []

## First letter + the next two consonants (then any letters) of the name, upper case: "Darimon" -> "DRM".
static func _symbol(n: String) -> String:
	var up := n.to_upper()
	var s := up.substr(0, 1)
	for i in range(1, up.length()):
		if s.length() >= 3:
			break
		if not "AEIOU".contains(up[i]):
			s += up[i]
	for i in range(1, up.length()):
		if s.length() >= 3:
			break
		if "AEIOU".contains(up[i]):
			s += up[i]
	while s.length() < 3:
		s += "X"
	return s

func name() -> String:
	return cur_name

func symbol() -> String:
	return cur_symbol

## "1,234.56 SYM" from mills (coins with 2 decimals, truncated toward zero; a value that shows as zero has no sign).
## Display only.
func format(mills: int) -> String:
	var m := absi(mills)
	var coins := m / DE.MILLS
	var cents := (m % DE.MILLS) / 10
	var neg := mills < 0 and (coins > 0 or cents > 0)
	return "%s%s.%02d %s" % ["-" if neg else "", group(coins), cents, cur_symbol]

## Thousands separators for a whole number >= 0: 1234567 -> "1,234,567".
static func group(v: int) -> String:
	var digits := str(absi(v))
	var out := ""
	var k := 0
	for i in range(digits.length() - 1, -1, -1):
		if k > 0 and k % 3 == 0:
			out = "," + out
		out = digits[i] + out
		k += 1
	return out

func to_dict() -> Dictionary:
	return {"name": cur_name, "symbol": cur_symbol}

func from_dict(d: Dictionary) -> void:
	reset()
	cur_name = String(d.get("name", ""))
	cur_symbol = String(d.get("symbol", ""))

func snapshot_part() -> Dictionary:
	return {"name": cur_name, "symbol": cur_symbol}
