extends RefCounted
## Multiplayer stage 2 (lane MP-CORE, net/MP_CONTRACT.md section 1): one player's hero, as values.
## Sim mirrors the ACTING player's hero in its compat fields (sim.hero_x, sim.pack, ...), and every write to those
## fields writes through to this object, so reading a Hero is always current. Write a hero only through Sim.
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
var hp: int = Defs.HERO_HP
var down: int = 0          # ticks until the knocked-out hero respawns (0 = up)
var calm: int = 0          # ticks since the hero last took damage
var cold: int = 0          # seconds out in the night cold
var cd: int = 0            # ticks until the next swing
var swing: int = 0         # ticks left of the current swing (view)
var guard: int = 0         # ticks of respawn protection left
var stuck: int = 0         # ticks pushed without moving
var attack_on: bool = false
var attack_id: int = 0
var pack := {}             # resource id -> count, only non-zero entries

func tile() -> Vector2i:
	return Vector2i(x / Defs.SUB, y / Defs.SUB)
