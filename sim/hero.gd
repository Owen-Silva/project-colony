extends RefCounted
## Multiplayer stage 2 (lane MP-CORE, net/MP_CONTRACT.md section 1): one player's hero, as values.
## Sim mirrors the ACTING player's hero in its compat fields (sim.hero_x, sim.pack, ...). Those fields do not write
## through: Sim copies them here (`put`, via Sim._flush_hero) when it switches away from the player, at phase
## boundaries, before shared phases and at the end of step(). So a Hero is current at phase boundaries and inside
## shared phases; during its player's own phase the live values are Sim's compat fields (net/MP_CONTRACT.md,
## changes 11). Write a hero only through Sim.
## Same names, meanings and units as the old Sim fields: x = hero_x, gather = hero_gather, hp = hero_hp, ...
const Defs = preload("res://sim/defs.gd")

var x: int = 0             # position, sub-tile units (Defs.SUB per tile)
var y: int = 0
var prev_x: int = 0        # position at the start of the last tick (render interpolation)
var prev_y: int = 0
var move_dx: int = 0       # movement intent, -1..1 per axis
var move_dy: int = 0
var gait := "walk"         # "walk" / "sprint" / "sneak"
var gather: int = -1       # tile key gathered by hand, -1 = none
var work: int = 0          # ticks spent on it
var dig: int = -1          # lane v021-qol2: tile the gather command said to dig out (a stump), -1 = none
var hp: int = Defs.HERO_HP
var down: int = 0          # ticks until the knocked-out hero respawns (0 = up)
var calm: int = 0          # ticks since the hero last took damage
var cold: int = 0          # seconds out in the night cold
var cd: int = 0            # ticks until the next swing
var swing: int = 0         # ticks left of the current swing (view)
var guard: int = 0         # ticks of respawn protection left
var stuck: int = 0         # ticks pushed without moving
var air: int = 0           # breath used swimming, 1/BREATH_REFILL_TICKS ticks (0 = full; HERO_BREATH_TICKS * REFILL = empty)
var attack_on: bool = false
var attack_id: int = 0
var pack := {}             # resource id -> count, only non-zero entries

func tile() -> Vector2i:
	return Vector2i(x / Defs.SUB, y / Defs.SUB)

## Sim._flush_hero: every value at once (one call, member stores; `pk` is stored as is, the same Dictionary object).
func put(px: int, py: int, ppx: int, ppy: int, mdx: int, mdy: int, g: String, gat: int, wk: int, php: int, dn: int,
		cl: int, co: int, c: int, sw: int, gd: int, st: int, aon: bool, aid: int, pk: Dictionary, ar: int) -> void:
	x = px
	y = py
	prev_x = ppx
	prev_y = ppy
	move_dx = mdx
	move_dy = mdy
	gait = g
	gather = gat
	work = wk
	hp = php
	down = dn
	calm = cl
	cold = co
	cd = c
	swing = sw
	guard = gd
	stuck = st
	attack_on = aon
	attack_id = aid
	pack = pk
	air = ar
