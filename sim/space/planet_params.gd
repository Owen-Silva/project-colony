extends RefCounted
## PlanetParams v2: what a planet is made from, as plain integers. The dictionary has exactly the fields
## Biomes.PARAMS_FIELDS lists; the bit layouts are the ones in sim/biomes/BIOMES_CONTRACT.md. This file packs,
## checks and describes them; sim/space/galaxy.gd rolls them. All zeros = the home planet's neutral look and rules.
##   biomes  PackedByteArray, 1-7 biome ids, slot 0 first; empty = no surface (a gas giant)
##   pal     PackedByteArray, one byte per biome slot: foliage bits 0-1, ground 2-3 (0-2 used), water 4-5
##   sky     0-3        flora   mix 0-2 + 3 * density (0 normal, 1 sparse, 2 dense)
##   warmth  -2..2      moist   -1..1      water  -1..1      mods  Biomes.Mod bit fields

const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Defs = preload("res://sim/defs.gd")
const WD = preload("res://sim/weather_defs.gd")
const B = Biomes.B
const Mod = Biomes.Mod

const SKY_COUNT := 4
const FLORA_COUNT := 9
const PAL_COUNT := [4, 3, 4]        # foliage, ground, water

const SKY_TEXT := ["Clear", "Soft", "Deep", "Hazy"]
const MIX_TEXT := ["Usual plants", "Mixed plants", "Unusual plants"]
const DENSITY_TEXT := ["", ", sparse", ", dense"]
const WARMTH_TEXT := ["Freezing", "Cold", "Mild", "Warm", "Scorching"]
const MOIST_TEXT := ["Dry", "Average", "Wet"]
const WATER_TEXT := ["Little", "Average", "A lot"]
const MOD_LABEL := ["Day", "Sun", "In the sky", "Gravity", "Air", "Weather", "Deposits", "Spin"]
## What each setting DOES, in the numbers of planet_rules.gd (tests/test_planet_rules.gd holds the two together).
const MOD_TEXT := [
	["Normal length", "Short", "Long"],
	["One sun", "Twin suns", "Red sun"],
	["No moons", "A moon or two", "Many moons", "Rings"],
	["Normal", "Low: everyone walks faster", "High: everyone walks slower"],
	["Good to breathe", "Thin: work outside is slower", "Toxic: keep near your buildings or a town you hold"],
	["Changing", "Calm: few storms", "Stormy: lots of storms"],
	["Normal", "Poor", "Rich"],
	["Turns normally", "One side always lit"],
]

static func neutral(biomes: PackedByteArray) -> Dictionary:
	return Biomes.neutral_params(biomes)

static func is_neutral(p: Dictionary) -> bool:
	for v in p.pal:
		if v != 0:
			return false
	return p.sky == 0 and p.flora == 0 and p.warmth == 0 and p.moist == 0 and p.water == 0 and p.mods == 0

static func pal_pack(foliage: int, ground: int, water: int) -> int:
	return foliage | ground << 2 | water << 4

static func flora_pack(plant_mix: int, density: int) -> int:
	return plant_mix + 3 * density

static func flora_mix(flora: int) -> int:
	return flora % 3

## 0 normal, 1 sparse, 2 dense.
static func flora_density(flora: int) -> int:
	return flora / 3

## Every rule a params dictionary must obey; "" = fine, else the first broken one.
static func problem(p: Dictionary) -> String:
	if p.size() != Biomes.PARAMS_FIELDS.size() or not p.has_all(Biomes.PARAMS_FIELDS):
		return "fields"
	var set_b: PackedByteArray = p.biomes
	var pal: PackedByteArray = p.pal
	# The home planet's start set may be wider than MAX_SET (Climate.roll_start_set_wide).
	if set_b.size() > Biomes.MAX_SET and not is_neutral(p):
		return "too many biomes"
	if pal.size() != set_b.size():
		return "pal size"
	for i in set_b.size():
		if set_b[i] >= Biomes.COUNT or set_b.count(set_b[i]) != 1:
			return "biome %d" % set_b[i]
		if pal[i] > 63 or ((pal[i] >> 2) & 3) >= PAL_COUNT[1]:
			return "pal %d" % pal[i]
	if set_b.find(B.TEMPERATE) > 0:
		return "temperate not in slot 0"
	if p.sky < 0 or p.sky >= SKY_COUNT or p.flora < 0 or p.flora >= FLORA_COUNT:
		return "sky or flora"
	if absi(p.warmth) > 2 or absi(p.moist) > 1 or absi(p.water) > 1:
		return "climate"
	if p.mods < 0 or p.mods >= 1 << 15:
		return "mods"
	for f in MOD_TEXT.size():
		if Biomes.mod_get(p.mods, f) >= MOD_TEXT[f].size():
			return "mod %d" % f
	return ""

## The biome names, slot order: "Taiga, Tundra, Crystal".
static func biome_text(p: Dictionary) -> String:
	var out := PackedStringArray()
	for b in p.biomes:
		out.append(Biomes.name_of(b))
	return ", ".join(out) if not out.is_empty() else "No surface"

## Is any ground drawn in other colours than the same ground on the home planet? Home's own ground (id 0) has one look,
## and a roll in pal the art has no look for changes nothing (tests/test_planet_rules.gd asks the art).
static func unusual_colours(p: Dictionary) -> bool:
	for i in p.biomes.size():
		var b: int = p.biomes[i]
		var pal: int = p.pal[i]
		if b == B.TAIGA and pal >> 4 == 3:
			pal &= 15                  # taiga water has 3 looks, not 4
		if b >= B.FUNGAL:              # the strange grounds and the barren one: 3 looks of plants and water
			if (pal & 3) == 3:
				pal &= ~3
			if pal >> 4 == 3:
				pal &= 15
		if pal != 0 and b > B.TEMPERATE:
			return true
	return false

## One [label, text] line for everything that is true when you stand there, and nothing else (lane planet-rules).
## Never Day and Spin: every planet has home's day. Weather, Sun and In the sky only where live weather or the real sun
## is on (off for new worlds). Gravity and Air only where there is ground to stand on.
static func lines(p: Dictionary, weather := WD.WEATHER_NEW_WORLDS, sun := Defs.SUN_NEW_WORLDS) -> Array:
	var ground: bool = not p.biomes.is_empty()
	var bare: bool = not ground or (p.biomes.size() == 1 and p.biomes[0] == B.BARREN)
	var out := [
		["Biomes" if p.biomes.size() != 1 else "Biome", biome_text(p)],
		["Colours", "None" if bare else "Unusual" if unusual_colours(p) else "Usual"],
		["Sky", SKY_TEXT[p.sky]],
		["Plants", "None" if not ground else "Hardly any" if bare else MIX_TEXT[flora_mix(p.flora)] + DENSITY_TEXT[flora_density(p.flora)]],
		["Warmth", WARMTH_TEXT[p.warmth + 2]],
		["Rain", MOIST_TEXT[p.moist + 1]],
		["Open water", WATER_TEXT[p.water + 1]],
	]
	var told := {Mod.SUNS: sun, Mod.MOONS: sun, Mod.GRAVITY: ground, Mod.AIR: ground, Mod.WEATHER: weather and ground,
		Mod.DEPOSITS: true}
	for f in MOD_TEXT.size():
		if not told.get(f, false):
			continue
		out.append([MOD_LABEL[f], MOD_TEXT[f][Biomes.mod_get(p.mods, f)]])
	return out
