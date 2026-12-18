# Army contract (stage 5, lane A1) - binding for lanes A2-A7

Owner: lane A1 (army core). Changes go through the lead, with matching jobs on both sides. Model:
`research/army-model.md` (lead's design); Owen's confirmed defaults: DESIGN.md row "Army defaults (stage 5)".
Everything here is integer and deterministic: no floats, no RNG, no Dictionary iteration in rules, ids ascending,
ties to the lower id. Units: hp in milli-hp (1000 = 1 hp), rates in basis points (10000 = 100 %), positions in
SUB (256 per tile), ranges in SUB (tables: tenths of a tile), time in ticks (30 per second).

## 1. Ownership and hooks

| Thing | Where | Notes |
|---|---|---|
| `sim.army` | `sim/army/army.gd` | created in `Sim._reset_survival()`, `army.attach(sim)` |
| tick | `Sim.step()`: `army.tick(self)` after `creatures.step`, before `colony.step` | returns at once when `live == 0` |
| commands | `Sim._apply`: `"army_order", "army_focus", "squad_set", "army_spawn"` (navy-n5: also `"ship_order", "unload_at", "return_to_base", "air_order"`) -> `army.apply_command(cmd)` | refusal reason -> `sim.event` |
| save | `Sim.to_dict()["army"]` OPTIONAL (only when the army has rows/squads); absent = no army | NO version bump (lead bumps once at stage integration) |
| hash | `Sim.state_array()` appends `army.canonical()` only when the army is non-empty | games without an army hash as before |

The view never writes army state. It may READ the unit arrays (below) and `army.fx` directly, read-only.

## 2. One object, layered files

`army.gd` extends `morale.gd` extends `combat.gd` extends `units.gd`: one object owns the rows, so hot loops read
them as members (a cross-object array read costs ~0.3 us in GDScript, a call ~0.6 us). Separate objects:
`army.squads` (`squads.gd`), `army.spatial` (`spatial.gd`, 8-tile cells, wrap-aware), `army.los` (`los.gd`,
terrain reads, one-tick chunk cache). Tunables and tables: `army_defs.gd` (`AD`), never `sim/defs.gd`.

## 3. Signatures (binding)

```
army.gd   tick(sim)                                   # sim may be null (arena): own clock
          attach(sim) ; attach_world(world) ; set_walls(walls_or_null)
          spawn(kind, faction, x_sub, y_sub, squad = -1) -> u     # kind: AD.UNITS index or id string
          kill(u)                                     # remove now, no casualty effects (discharge, garrison)
          damage(u, milli, by = -1)                   # external damage (hero, traps); same no-one-shot cap
          hero_target(x_sub, y_sub, reach_sub) -> u   # nearest unit hostile to the player, -1 none
          power(faction, rect_tiles) -> int           # (sum isqrt(hp x dps10))^2 / 10000
          why(squad) -> Array[{cause, bp, evidence}]  # ambush, rout, leader, down, dead
          snapshot() -> Dictionary                    # {live, hot, warm, squads:[{id, faction, n, up, morale, lod, op, leader}], fx_head}
          apply_command(cmd) -> String                # "" or the refusal reason
          set_order(squad, AD.Op.*, tile_x, tile_y, target_u = -1)
          to_dict() / from_dict(d) / canonical() -> PackedInt32Array
          side_dps(att, def, night_hit) -> milli-hp/s (static)   # A4 cold battles, see section 7
          var focus (PackedInt32Array SUB pairs), lod_force, orders (A2 hook), profile
          spawn_ship(kind, faction, tile_x, tile_y, squad = -1) -> u   # navy-n2: mover SHIP rows only, nearest sailable tile <= 8
          sail(squad, pts[Vector2i|[x, y]], beach = (-1, -1)) -> String  # navy-n2: "" or the refusal (WaterRoute.reason_text)
          board(craft_u, squad) -> int                # navy-n2: foot soldiers within 2 tiles ride a landing craft
          var ships (ship.gd: route{u: record}, cargo{craft: riders}, riding{rider: craft} derived)
units.gd  alloc / free_row / is_live(u) / alive_in_rect(rect_tiles) -> PackedInt32Array / wound(u) -> 0|1|2
combat.gd static damage_q(dmg_milli, hit_bp, counter_pct, armour_eff, mult_permille, target_hpmax) -> 1/1024 milli
          strike(u, v, d2, fallback) ; strike_wall(u, tx, ty) ; strike_hero(u) ; reach_of(u, target_elev)
morale.gd morale_tick(u, secs) ; air_morale(u, ticks) ; rout(u) ; release_target(u)
squads.gd create(faction) -> sq ; destroy(sq) ; add(sq, u) ; remove(sq, u) ; size(sq) ; add_shock(sq, bp)
los.gd    tile(tx, ty) ; walkable(tx, ty, faction) ; elev(tx, ty) ; conceal(tx, ty) ; cover(sx, sy, vx, vy) -> bp
          line(ax, ay, bx, by, raised) -> bool ; first_block(ax, ay, bx, by, faction) -> tile key or -1
commands_army.gd  army_order(t, squads, op, x, y, x2, y2, target) ; army_focus(t, points) ;
          squad_set(t, sq, key, value) ; army_spawn(t, kind, faction, x, y, n, squad) ; validate(cmd) -> String
          navy-n5: ship_order(t, sq, pts) ; unload_at(t, sq, x, y, pts = []) ; return_to_base(t, sq, pts = []) ;
          air_order(t, sq, op, x, y) (navy-n3: live) ; pts_of(raw) -> Array[Vector2i] ; pts_json(pts) -> [[x, y], ...]
army.gd   navy-n5: unload_at(sq, beach, pts) -> String ; return_to_base(sq, pts) -> String ; navy_base(sq) -> Dictionary
```

Commands (tiles; ints may arrive as JSON floats, `apply_command` casts):
`army_order{squads[], op: idle|move|engage|hold|attack|retreat|stop, x, y, x2, y2, target}`,
`army_focus{points: [[x, y], ...] <= 4}`, `squad_set{sq, key: formation|stance|rally, value}`,
`army_spawn{kind, faction, x, y, n, squad}` (dev/test; A5 replaces it with `recruit`). A2-A5 add `recruit, discharge,
wall, wall_remove, gate_lock, set_wage, alert, set_make` the same way (constructor + validate + an apply branch).
Navy (lane navy-n5, PROTO 7; TYPES appended, never reordered): `ship_order{sq, pts: [[x, y], ...] 2..1024}` (Army.sail:
WaterRoute ship rule, no land or bridge-deck leg), `unload_at{sq, x, y, pts?}` (landing craft beach on dry (x, y), troops
ashore), `return_to_base{sq, pts?}` (nearest own finished dock / harbour, `navy_base`; in port within `NAVY_HOME_R` 10
tiles of the berth the squad is home for supply and `Supply.top_up_units` refuels it), `air_order{sq, op, x, y}`
(navy-n3, same shape, PROTO unchanged; `sim/army/air.gd`): op `go` (fly to (x, y) and hold there; fighters attack enemy
planes within COVER_R 10), `strike` (hit soldiers, vehicles and ships within STRIKE_R 6 of the point, bombs as splash
shells, then home), `scout` (fly over the point, then home), `home` (back to its base), `base` (re-base: (x, y) within
PORT_R 3 of an own finished airport's berth; it flies there and that port becomes its base), `patrol` (navy-n10: fly out
to the point and back over its home field without landing, round and round, until bingo fuel, a shaken crew or a
new order; the point is kept in the plane squad's `squads.ox/oy`; a watch beat, it fires on nothing). validate refuses an
unknown op (E_AIR_OP) or a missing point (E_AIR_POINT); Air.order refuses (as "Can't order that: <reason>") a squad
with no based planes, a plane without the fuel for the way out and back plus RESERVE 24 tiles, a transport on strike,
a base point with no own airport, a plane whose home is gone, a base or recruit with no free berth (navy-n11: an airport's DT.PORT_BERTHS hold its freight planes and military planes together, `transport.berths_taken`; a full field refuses either side, a divert from a lost home may still land over capacity; warships are never based, so dock and harbour berths hold freight vessels only). Planes: `base` column = home port id (0 = unbased, N1
rules); based planes are flown by air.gd only (army._planes, never think / act). Fuel burns BURN_AIR per tile of flight
time, also while holding; bingo at RESERVE above the way home (news line); a lost home diverts to the nearest own airport
in reach (lower port id on ties), none = it flies on until the tank is dry and crashes. Parked on the berth: not
F_AIRBORNE, holds its tile in occ (a ground target), refuels and re-arms on the supply cadence (no refuel in the air).
Airborne: not in occ, hit only by F_AA rows and other planes. A plane that dies (shot down, dry tank) leaves a wreck;
its crew bail out on land, swim to dry land within Ships.SINK_WADE_R, or are lost farther out (never left on water).

## 4. Unit fields (`Units.FIELDS`, PackedInt32Array per field, indexed by unit id)

Identity/stats (copied from `AD.UNITS` at spawn; A5 gear may change them per unit): `kind faction squad cls flags dom
hpmax arm dmg cdmax rng pen hitb spd sps slots sight threat strc ammomax`. Position: `x y` (SUB), `gx gy` (move goal),
`face` (octant 0 = east, clockwise, y down), `tk` (tile key), `elev`, `conc`. State: `state` (AD.St: FREE IDLE MOVE
FIGHT ROUT DOWNED GARRISON), `target` (-1 none, -2 hero), `ready` (tick of next hit), `hp hpf` (milli + 1/1024
remainder), `morale supp ammo xp rank loyalty fat mvt aware fired flank_t down_t slot mmask stuck los_ok los_a los_b
run lod wait_t brk spe stand`. All saved and hashed. Derived, never saved: spatial hash, `occ` (tile -> standing
units), LOD lists, faction counts, the terrain chunk cache. Ids are reused lowest-first (free list = pure function
of which rows are live), so save/load resumes bit-identically.

**Wounds (Owen's health rule 4, decision):** wounds DO lower effectiveness, gently: `wound(u)` 1 (< 50 % hp):
-500 bp hit, 90 % speed, -500 morale; 2 (< 25 % hp): -1500 bp hit, 75 % speed, -1500 morale. A6 draws health bars
from `hp / hpmax` and the wound level.

## 5. Fight rules (exact maths)

One attack of u on v: `hit = clamp(hitb + rank*500 + situational, HIT_MIN 2000, HIT_MAX 9500)`; situational =
ranged: -150 bp per tile beyond half range, -cover (own tile or the tile next to v toward the shooter: terrain,
building 5000, wall piece; none within 2 tiles), -1000 if v moved this second, +1000 per elevation level above v,
-night 1000 / storm 1500, + v's formation def_hit; melee: +500 per level above v, x0.85 damage per level below;
both: -2000 if u suppressed, +1500 from v's rear arc, -fatigue (up to 2000), -wound, + u's formation att_hit,
+2000 and x1.5 damage if v had not seen u (ambush; shock 2500 to v's squad), cavalry x1.5 after a 4-tile run
(charge) unless spears stand braced in front (-1500 for the rider, +1500 for the spear). Then
`damage_q(dmg_milli, hit, counter(cls_u, cls_v), arm_v - pen_u, mult, hpmax_v)` (order of ops in combat.gd):
counters bounded 60..180 %, the whole multiplier never under MULT_FLOOR (35 %), one hit at most HIT_CAP_PCT (30 %)
of the target's max hp: **no one-shots, and the weaker side always does real damage**. Ranged units in melee reach
(or out of ammo) strike at 30 %. Melee needs a slot on the target (4, big units 6-8) whose tile is walkable and
reachable in a straight line: chokepoints limit who fights; the rest wait. A target with no reachable slot at all
(walled in) makes the attacker break the first wall piece on the line.
Concealment (forest, bush, crops): seen only within 3 tiles unless it fired in the last 5 s. Night x60 %, storm
x70 % sight and ranged reach. Fatigue rises 300/s moving, 150/s fighting, falls 400/s resting. Morale: model 4.5
(casualties, shock, flank, outnumbered, suppression, ammo, hunger, fatigue, wounds; < 4000 waver, < 2000 rout with
contagion, rally > 4500 with no enemy near). F_NO_ROUT units never rout. Player soldiers at 0 hp go DOWNED (Owen
default 3: knocked out); finishers only on Hard; a downed soldier left 180 s with no friend within 12 tiles dies
(never on Peaceful). Everyone else dies at 0 hp.

## 6. Walls hook (lane A3 implements; `army.set_walls(w)`)

`piece_at(tx,ty) -> int` (-1 none) ; `blocks_move(tx,ty,faction) -> bool` (gates pass their owner) ;
`blocks_los(tx,ty) -> bool` ; `cover_at(tx,ty) -> bp` ; `elev_at(tx,ty) -> int` (towers 2) ;
`armour_at(tx,ty) -> int` ; `hpmax_at(tx,ty) -> milli` ; `damage(tx,ty,milli)` (removes the piece at 0, bumps
nav_version). Stats per piece kind: `AD.STRUCTS` (palisade, stone_wall, gate, tower: hp, arm, cover, los, elev).
Walls block LOS except right next to either end (shooting over a parapet). Turrets/towers with weapons are unit
rows with `F_FIXED` (gun_turret, arc_turret in `AD.UNITS`), so every military thing has hp + armour.

## 7. Level of detail (LOD switch; Owen: no army cap, scale gracefully)

`squads.lod[sq]` / `units.lod[u]`: **HOT** = every tick (think every 8th tick by `u & 7`); **WARM** = the SAME
code with `dt = AD.WARM_K` (15) ticks, spread by `u % 15` (moves `spe*dt` tile by tile, strikes every hit whose
cooldown falls in the window, morale every 2nd step), so counters, terrain, walls, flanks, ambush, fatigue, ammo,
supply and morale all hold in far fights; **COLD** = no unit rows (lane A4: marching `Force`s and abstract battles).
Re-classified once a second (`_classify`): squads within `HOT_RADIUS` (48 tiles) of a focus point (hero, colony
home, `army_focus` points from the camera / a watched fight; focus is sim state, so lockstep-safe) are HOT, nearest
first, until `HOT_MAX_UNITS` (600); the rest WARM. `lod_force` overrides (tests, arena). The view interpolates
WARM units over `WARM_K` ticks. A4 cold battles: each side's per-second damage = `Army.side_dps(att, def, night)`
over `{kind: count}` plus `elev, cover, rear, ambush, ammo_pct, fatigue` (same `damage_q`, counters and caps as a
hot strike); `materialize` turns a Force into rows via `spawn` in id order.

## 8. Extension points (who fills what)

A2 orders/nav: `army.orders` object with `squad_second(army, sq)` (called once a second per squad), formations
slot layout (replaces `_order_goal`), stances' leash, patrol/defend/follow/garrison ops (append to `AD.Op`), flow
fields; uses `set_order`. A3: walls layer (section 6), emplacements as `F_FIXED` rows, garrison (`St.GARRISON`).
A4: sources/raids/forces (COLD), supply sets `squads.hungry` / `food` and refills `ammo` (`ammomax`), news from
`why()`. A5: recruit/discharge via `spawn`/`kill`, gear changes per-unit stats, wages/loyalty (`loyalty` field).
A6: reads rows + `fx` ring (`[tick, attacker, target, milli] x 256`, head `fx_head`) + `snapshot()`; cosmetic
misses from `AD.ihash(AD.NS_FX, tick, u, v) % 10000 < hit`. Hostility: `AD.hostile(a, b)` (stage 6 diplomacy).

Raids (A4, `sim/army/raids.gd`): PINNED (coordinator decision 2, army wave 1): raids stay dormant until the first army event; while dormant they are neither hashed nor saved and camps are rebuilt on load. Deviation: a dormant raids state that cannot be rebuilt is SAVED but still NOT hashed.

Couriers (lane letters, v0.2.0; net/MP_CONTRACT.md "Letters and couriers"): a courier is a colonist of the sender
walking a letter (and up to 20 goods) along a stored tile path in `sim.letters.couriers`; it is NOT an army unit and
has no row in `Units`. With PvP on, `sim/letters.gd` checks every 15 ticks while couriers are on the road: a standing
hostile player soldier (`AD.hostile`) within 1.5 tiles stops it (hard: the colonist dies; chill,
`relations.may_kill` false: knocked out) and the letter and goods are lost; the courier walks home. The army never
targets couriers on its own and gains nothing from one; the check reads unit rows only (no army state written), so
army hashes are unchanged when no letters exist.

Ships (navy-n2, `sim/army/ship.gd`): a `mover` SHIP row (patrol_boat, destroyer, landing_craft) floats (never `wet`)
and enters only water inside an all-water 2x2 square (`Ship.sail_ok`, the WaterRoute ship rule; a bridge deck is
gravel, so it blocks), never slipping diagonally past a tile it may not enter. `sail()` validates the polyline with
`WaterRoute.validate(world, pts, true, SHIP_RANGE)` and stores a record `[beach key, n, waypoint keys...]` per ship;
a ship on a record follows it waypoint by waypoint (no path search: vehicles.gd never queues a route ship) on its
`SHIP_K` phase only, `SHIP_K` ticks' worth (army_view's STEP_MAX draws the gap smoothly). Blocked `STUCK_DROP`
ticks it drops the route; arrived, the route ends (navy-n5b: no finished route is kept; afterwards the ship keeps its
squad slot by the normal vehicle steering). Every tile changed burns `Vehicles.BURN_SHIP` fuel; an empty tank stops it. Only an
`F_LANDING` row runs from water straight onto its record's beach (dry, walkable, not a deck, 4-next to the last
waypoint) and unloads there: riders on the beach and its dry 8-neighbours, each squad that came off whole ordered
to ENGAGE there. Riders (`board`) are off the map: GARRISON, no hash cell, no occupancy, out of the lists, not drawn;
their x / y / tk follow the craft. A rider struck down lands first. A ship that sinks within `Ships.SINK_WADE_R` (2) tiles of dry
land (navy-n5b) puts its riders and its crew's bail-out on the nearest dry tile (`Ships.dry_near`: ring by ring, x
wraps, ties in row order); farther out they are lost and counted dead the normal way (riders die "drowned", the crew's
bail-out record carries 0 crew). `kill()` (removed) never loses riders. No row is ever left standing on water. Any new order for the squad ends its routes.
Saved as `ships` {r, c} and hashed as section -8000 ONLY when a route or a rider exists, so worlds without them keep
their old saves and hashes. Ship combat chase (N4), commands `army_sail` / `army_board` (N5) and refuelling
(supply) are other lanes'.

## 9. Not in A1 (stated plainly)

Creature adapter (stalkers/grazers as targets): not wired; A2/A4 add proxy rows or read `creatures` into the hash.
Hero swings at army units: `hero_target` + `damage` exist, `Sim._tick_hero_attack` does not call them yet.
Cover-based suppression halving, medics/rescue, healing, ammo refill and food use: A4/A5. No save version bump.
