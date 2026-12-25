# sim/transport API (v0.2.2 transport core, lane v022-tr-core)

Frozen call list other lanes code against. Owner: lane v022-tr-core (sim/transport/transport.gd, lines.gd, cargo.gd,
vessel.gd, air_route.gd, defs_transport.gd). The water route file (water_route.gd) is owned by lane v022-tr-water;
its seam is copied verbatim at the bottom. Changes to this file only with matching jobs on both sides.

All sim state lives in ONE object, `sim.transport` (sim/transport/transport.gd), null until the first port is added.
Integers only in the sim; floats only in the view helpers (`pos_of`). Port, line and vessel ids are ints from one
counter (`next_id`, starts at 1; 0 = none).

## 1. The letters-pattern hooks (lane D puts these in sim/sim.gd)

```
const Transport = preload("res://sim/transport/transport.gd")
var transport = null                                  # null = no port ever = unsaved, unhashed, never ticked
# reset: transport = null
# step (both step paths, after colony / letters):
if transport != null and tick >= transport.next_due: transport.step(self)
# then, same tick, ALWAYS drain (never leave sim events across a save):
if transport != null: for e in transport.take_sim_events(): <apply e, see section 5>
# state_array / hash:
if transport != null and transport.has_state(): a.append(transport.canonical())
# save:
if transport != null and transport.has_state(): d["transport"] = transport.to_dict()
# load (after every colony):
if typeof(d.get("transport")) == TYPE_DICTIONARY: transport = Transport.new(); transport.from_dict(self, d["transport"])
```

Transport reads from `sim`: `sim.tick`, `sim.world` (terrain_peek and `World.is_deck(x, y)`, the bridges lane's one deck predicate) and
`sim.players[pid].colony` (stock, stock_reserved, room_for, deposit_goods, withdraw). It never generates chunks,
never pathfinds, never touches the hero, the RNG or any other module.

## 2. Ports (lane D: Colony building complete / destroyed; placement)

- `func add_port(sim, pid: int, kind: int, bid: int, berth: Vector2i, land: Vector2i, owner := 0, stock_side := true) -> int`
  Make the object first if null (`if transport == null: transport = Transport.new()`). `kind` = DT.P_DOCK / P_HARBOUR /
  P_AIRPORT. `berth` = the tile vessels stop at (a water tile beside a dock or harbour; the runway end of an airport).
  `land` = a walkable tile by the building (heroes and migrants appear here). `owner` = 0 public, else a family id.
  `stock_side` = true when the port is joined to colony storage (loading withdraws from stock, unloading deposits into
  stock); false = an outpost port (loading takes from its buffer, unloading fills its buffer). Returns the port id.
- `func remove_port(sim, bid: int) -> void` building destroyed or deconstructed (plan 2.8): its buffer goes back to
  stock (what does not fit is counted in `lost`), its lines are deleted, every vessel docked at it or underway on one
  of its lines is lost (hold back to stock; a hero aboard lands, sim event `hero_land`), vessels idle at the far end are
  removed with their hold unloaded at that end.
- `func set_port_owner(port_id: int, owner: int) -> void` (charter / firm lane).
- `func set_port_stock_side(port_id: int, on: bool) -> void` (lane D when storage reach changes).
- `func port(port_id: int) -> Dictionary` ({} if none), `func port_of_building(bid: int) -> int`, `func ports_of(pid: int) -> Array`.
- `static func touches_deck(world, pos: Vector2i, size: Vector2i) -> bool` placement helper: true when any tile in or
  edge-adjacent to the footprint is a bridge deck (`World.is_deck`).

Port record (Dictionary, read-only for other lanes): `id, pid, kind, bid, berth (Vector2i), land (Vector2i), owner,
side (1 stock-side / 0 outpost), buf (Array RES_COUNT ints, outpost buffer), cap (buffer cap), berths`.
Optional key `ob` (v0.2.3): the outpost building id when this is a claim port (below); absent for every other port.

### 2a. Outpost-side ports in a claim (v0.2.3, lane v023-outport; design research/outposts-design.md rule 6)

- A dock, harbour or airport whose footprint lies in the builder's own outpost claim is a CLAIM PORT. `add_port`
  decides it once from the finished building (`bid`): any footprint tile in the home square (tile_dist <=
  Defs.COLONY_RADIUS) = an ordinary port, exactly as before; else the first footprint tile (row order) with
  `Outposts.outpost_at(col, t) > 0` names the outpost, stored as `ob`. The `stock_side` argument is then ignored:
  a claim port is always side 0, and `set_port_stock_side` leaves it so (no store is needed near it).
- Feed: every `DT.OUTPOST_FEED_T` (120) ticks, on tick multiples, inside `step`, every claim port (port id order) takes
  from its outpost store (`Outposts.store_take`) up to `DT.OUTPOST_FEED_N` (20) units of each good (good id order)
  that a live line (state OK, loading at this port) carries, while its buffer has room (cap = PORT_BUF). Goods no
  line loads stay in the store (porters may walk them home). Docked sleepers on its lines wake when goods came.
  Barge, ship and plane lines then carry the buffer to the far port as today (stock-side end = colony stock).
- `haul_target` never picks a claim port (colonists do not walk goods into it).
- Goods a vessel unloads at a claim port go into its buffer (side 0, as for any outpost port).
- Fuel: a plane taking off from a claim airport burns fuel from the owner's home colony stock, as everywhere (fuel is
  shipped from home; the outpost store never holds or pays fuel).
- Removal: the claim port's building goes -> its buffer back into the outpost store first (`store_add`), the rest
  to stock as for any port (else `lost`). The outpost goes first (only possible without rule 8, e.g. old saves):
  the buffer stays with the port and the feed finds an empty store.
- `func outpost_of_port(port_id: int) -> int` the `ob` of a port, 0 = an ordinary port.
- Saving / hashing: `ob` is saved and hashed only when present, so worlds without claim ports keep their save and
  hash. The feed tick (`feed_at`) is derived (the first OUTPOST_FEED_T multiple after the last tick run, so a port
  made on a feed tick is fed by that tick's own `step`) and never saved or hashed; `next_due` counts it while claim ports exist.

## 3. Commands (lane D: sim/commands.gd SCOPE PLAYER, dispatch in sim.gd `_apply`)

Every apply_* validates fully and changes nothing on refusal. Each returns a reason code (0 = done) and sets
`last_reason`. Text: `Lines.reason_text(code, kind)`.

- `"line"` -> `func apply_line(sim, p: int, cmd: Dictionary) -> int`
  cmd `{"a": port id, "b": port id, "v": vessel kind (DT.V_BARGE / V_SHIP / V_CARGO_PLANE / V_PASSENGER_PLANE),
  "res": [res ids] ([] = all bulk; planes: all light goods), "dir": 0 a->b | 1 b->a | 2 both, "pts": [[x, y], ...]
  (water vessels: the client-planned WaterRoute.result, first = a.berth, last = b.berth; planes: ignored), "n": vessels
  to build (1..berths free, default 1), "op": operator (0 public / a firm id, default 0)}`. Pays each vessel's cost
  from the colony stock (withdraw). Refusals: R_NO_PORT, R_NOT_YOURS, R_SAME, R_KIND, R_LINES, R_BERTHS, R_COST,
  R_LIGHT (plane filter names a heavy good), water codes 1-5, R_AIR_FAR.
- `"line_del"` -> `func apply_line_del(sim, p: int, cmd: Dictionary) -> int` cmd `{"line": id}`. Docked vessels unload
  their hold at their port (stock or buffer) and are removed; underway vessels finish the leg, unload, then are removed.
- `"vessel"` -> `func apply_vessel(sim, p: int, cmd: Dictionary) -> int` cmd `{"line": id}` builds one more vessel on a line.
- `"vessel_del"` -> `func apply_vessel_del(sim, p: int, cmd: Dictionary) -> int` cmd `{"line": id}` takes one vessel off a
  line: a docked one first, else the one that gets home first. It goes as with `line_del` (cargo unloaded, nothing of
  its price back). Refusals: R_NO_LINE, R_NOT_YOURS, R_LAST (`vessel_del_code(p, line id)` asks without doing it).
- `"board"` -> `func apply_board(sim, p: int, cmd: Dictionary, hero_tile: Vector2i) -> int` cmd `{"port": id, "to": port id}`.
  `hero_tile` = the acting hero's tile (sim passes `Vector2i(hero_x / SUB, hero_y / SUB)`). Needs the hero within
  BOARD_R (4) tiles of the port's land or berth tile and a vessel of p's line port -> to docked at port. The vessel
  departs as soon as it may (a hero counts as cargo). Sim event `hero_board` (hide the hero; `hero_aboard(pid)` != 0
  means it cannot be hurt). Refusals: R_NO_PORT, R_NOT_YOURS, R_HERO_FAR, R_NO_VESSEL, R_ABOARD.
- Letters by vessel (lane F): `func apply_ship_letter(sim, p: int, cmd: Dictionary) -> Dictionary` STATELESS: checks a
  letter cmd that carries `"mode"` 1 barge / 2 ship / 3 plane plus `"to"`, `"n"` and (water) `"pts"` and returns
  `{"ok": bool, "reason": int, "from_port": id, "to_port": id, "ticks": travel ticks, "cap": gift cap}`. Lane F keeps the
  courier state in sim/letters.gd (MAX_OUT etc.). `func ship_letter_ok(sim, from: int, to: int, mode: int, n: int, pts: Array) -> int`
  is the same check returning only the code. Gift caps: DT.GIFT_CAP = {1: 40, 2: 80, 3: 40}. Sender needs a port for
  the mode (barge: dock or harbour; ship: harbour; plane: airport) and so does the recipient (R_THEIR_PORT, lane F
  falls back to foot). Speeds: DT.LETTER_TPT = {1: 8, 2: 6, 3: 2} ticks per tile.
  `static func letter_ticks(mode: int, pts: Array) -> int`.

## 4. Queries

- `func line_check(sim, line_id: int) -> int` re-validates a line now (validator + port existence + range); 0 = ok.
- `func line(line_id: int) -> Dictionary` record: `id, pid, a, b, v, res, dir, pts (Array of Vector2i), len, state
  (0 ok / 1 blocked), reason, op, rate`. `func lines_of(pid: int) -> Array`.
- `func vessel(id: int) -> Dictionary`, `func vessels_of(pid: int) -> Array`. Vessel record: `id, pid, kind, line,
  home (port id), at (port id when docked, 0 at sea), to (port id of the leg), st (Vessel.ST_LOADING / ST_SAILING /
  ST_UNLOADING / ST_SLEEPING), t0, t1, pts (leg polyline), tpt, hold (Array RES_COUNT), hero (pid + 1 or 0), wait
  (reason code of a wait, 0 none), w0 (tick the vessel started waiting)`. Only while it is at sea after its line was
  deleted: `fp` (the port it left; saved and hashed when there). A vessel turned back at sea (wait != 0) may have a
  `pts` that turns between two waypoints, or a t0 before the tick it left: read its place only through Vessel.
- `static Vessel.pos_of(v: Dictionary, tick: float) -> Vector2` view position in tiles (x wrapped to [0, WORLD_W)),
  analytic, exact after a load. `Vessel.heading_of(v, tick) -> Vector2` unit direction. `Vessel.sub_of(v, tick: int)
  -> Vector2i` integer SUB position (sim use). Docked vessels sit on their port's berth.
- `func buffer_of(port_id: int) -> Array` ("waiting at dock" in the line panel), `func hold_units(v) -> int`.
- `func hero_aboard(pid: int) -> int` vessel id or 0.
- `func freight_quote(line_id: int, units: int) -> int` coin for carrying `units` on a line: DT.PORT_FEE (2) per 20
  units (rounded up) for each private end (owner != 0) plus `line.rate` per 20 units (set by the firm lane with
  `set_line_rate(line_id, rate)`, default 0). Public ports and public lines are free.
- `var freight: Array` append-only delivered-freight log, one entry per unloaded load:
  `{"seq", "line", "op", "pid", "units", "fee", "tick"}` (fee = freight_quote at delivery). The firm lane bills from it,
  keeps its own cursor (`seq`) and calls `func freight_trim(upto_seq: int)` to drop billed entries (saved + hashed).
  No coin moves in transport.
- `var version: int` +1 on every visible change (views redraw on change).

## 5. Events

- Sim events (`take_sim_events() -> Array`, sim.gd applies them in the same tick, in order):
  `{"k": "hero_board", "pid", "v"}` hide the hero;
  `{"k": "hero_land", "pid", "tile": Vector2i}` put the hero on `tile` (a land tile: the port's land tile, or the
  nearest walkable tile within 12 of a lost vessel, else its home port's land tile);
  `{"k": "migrants", "pid", "n", "tile": Vector2i, "nc", "ne"}` n new colonists arrive at the harbour, nc of them
  children and ne elders (see `migrant_ship`; Colony.ship_migrants ages them as a walking group).
- View events (`take_view_events() -> Array`, not saved, not hashed, capped at 256, drained by lane H):
  `{"k": "enter"|"leave", "v": vessel id, "port": port id, "tick"}` (leave = departs a port, enter = docks at one),
  `{"k": "lost", "v", "tick"}`, `{"k": "arrival", "id", "port", "tick"}` (migrant ship coming in).
- Migrants (lane D, colony migration): `func migrant_ship(sim, pid: int, n: int, nc := 0, ne := 0) -> bool` true when
  pid has a harbour (nc / ne: how many of the n are children / elders; an arrival keeps them only when not both 0):
  an arrival is queued (ARRIVE_TICKS 600 later the `migrants` sim event fires at the harbour's land tile; the view draws
  a ship coming in). False: spawn the normal way. `arrivals` are saved and hashed.
- Fuel: `burned` counts every unit of fuel burned: cargo planes at takeoff, plane letters at send
  (Letters.apply_letter, v023-simfix) and, once the owner town is chartered (v023-freight3), barges and ships at each
  departure (`DT.trip_fuel(kind, line len)`, from the owner town's stock; none = the vessel waits R_NO_FUEL and retries
  every DT.RETRY). Conservation: colony stock + port buffers + holds + lost + burned.

## 6. Hauling hook (lane D: Colony._nearest_storage / sim/hauling.gd)

- `func haul_target(sim, pid: int, tile: Vector2i, res: int, storage_dist: int) -> int` port id or 0. Plan 2.4: a pile
  goes to an outpost port (stock_side false, not a claim port, 2a) within HAUL_R (64) tiles with buffer room and a live line that carries
  `res` away from it, when `storage_dist` < 0 (no storage reachable) or storage_dist > 3 x the port distance. 0 = use
  storage as today.
- `func buffer_add(sim, port_id: int, res: int, n: int) -> int` a hauler drops goods at the port; returns what went in
  (cap; "Dock full" = R_PORT_FULL when 0). Wakes that port's sleeping vessels.
- `func port_take(port_id: int, res: int, n: int) -> int` outpost supplies (goods a reverse line brought) taken by the
  colony there; returns what came out.

## 7. Firms seam (lane L, sim/econ)

port.owner (0 public, else family id), line.op (0 public/player, else firm id), `set_line_operator(line_id, op)`,
`set_line_rate(line_id, rate)`, `freight_quote(line, units)`, the `freight` log and `freight_trim`. Nothing else.

## 8. Data (sim/transport/defs_transport.gd, `const DT = preload(...)`)

`BUILDINGS_TRANSPORT` (rows dock / harbour / airport, same shape as Defs.BUILDINGS_S3; lane D adds the bdef fallback),
`TECH_TRANSPORT` (boatbuilding / seafaring / aviation node rows for sim/tech.gd), `VESSELS` (kind -> name, tpt, cap,
people, range, deep, air, light_only, cost, port kinds, crew, fuel_tiles), `LIGHT` (light resource ids),
`PORT_OF_BUILDING`. Freight helpers (lane v023-freight1, data only this round): `DT.slot_cap(kind)` (cap / LOAD_UNIT:
barge 6, ship 20, cargo plane 2), `DT.crew_of(kind)` (barge 1, ship 3, plane 2), `DT.trip_fuel(kind, tiles)` (1 per
fuel_tiles rounded up: barge 60, ship 30, plane 40 = today's FUEL_TILES; boats burn only in chartered towns).

Trip manifest (lane v023-freight1; width 4 since v023-freight3): `v.mf` = flat [payer_acct, res, crates, booking]
entries (`Vessel.MF_W`; booking = the econ booking id, -1 none; `Vessel.manifest_bookings(v)`) of booked slots, ABSENT when
empty (a vessel that never carried freight saves and hashes as before; canonical appends -2, size, triples only when
present). `Vessel.manifest(v)`, `Vessel.slots_for(crates)`, `Vessel.manifest_slots(v)`, `Vessel.slots_free(v)`,
`Vessel.book(v, payer, res, crates, bk = -1) -> bool` (refused at sea, light-only planes, or no room),
`Vessel.manifest_clear(v)` (called at the trip end in `_after_unload`; a turned-back trip keeps it). Nothing books
yet; round 2 wires payment, refunds and booking. A lost vessel takes its manifest with it (round 2 refunds).

Freight money (lane v023-freight2, sim/econ/freight.gd; transport code unchanged this round). The econ side owns the
money: `econ.freight.add_line(co, kind, trips, tiles, pub, ext)` links an econ line to transport line `ext`;
`econ.freight.book(buyer_acct, slots, cat) -> int` pays into escrow and returns slots booked (keep the booking id,
`econ.freight.next_bk - 1` after each booked line); `load(id)` when the goods go on board, `deliver(id)` at the
unload (pays the carrier), `refund(id)` when a trip never starts or the vessel is lost before loading. Round 3 (sim.gd
wiring, not in this lane's fence) calls these from `Vessel.book` / `_after_unload` / vessel loss and maps transport
line ids to `ext`. Until then every econ line is unlinked (ext -1) and settles at the econ day close.

Freight wiring (lane v023-freight3, transport.gd `_fr_*`). A vessel of a chartered town (`colony.econ` chartered) is
linked at its first departure: `v.fl` = its econ freight line (a town line, pub, ext = transport line id; legs/day from
the round trip), ABSENT when unlinked (canonical appends -4, fl only when present; unchartered worlds unchanged). Each
departure with goods: the town (ACC_GOV, CAT_GOV) books the trip, `econ.freight.book_line(buyer, ln, slots, cat)` ->
booking id, `-1 - WHY_*` (the vessel waits R_FREIGHT_CAP / COST / COVER) or `BOOK_NO_CASH` (R_FREIGHT_UNPAID; the
town's own town line sails unbilled). Then fuel, `sailed(ln)` (the day close bills exactly the legs sailed), `load`,
`Vessel.book(..., bk)`. Unload: `deliver`. Lost vessel: `cancel` (refund) + `retire_line`. Turned back home: `cancel`,
the next departure books again (the fuel burned stays burned).

## 9. Reason codes (sim/transport/lines.gd, `Lines.R_*`; texts by `Lines.reason_text(code, vessel_kind)`)

0 R_OK; 1 R_NO_WATER "No water between these docks"; 2 R_FAR "Water route too long for a barge (limit 400): try a
harbour or a land route" (ship: limit 3000); 3 R_BLOCKED "Route blocked (a bridge crosses the river here)";
4 R_NODRAFT; 5 R_TAMPERED; 10 R_NO_PORT; 11 R_SAME; 12 R_KIND; 13 R_NO_FUEL "No fuel"; 14 R_PORT_FULL "Dock full";
15 R_DEST_FULL "Destination dock full" (stock-side: "Waiting to unload: storage is full"); 16 R_NOT_YOURS;
17 R_AIR_FAR; 18 R_LINES; 19 R_BERTHS; 20 R_COST; 21 R_NO_VESSEL; 22 R_HERO_FAR; 23 R_NO_LINE; 24 R_GIFT;
25 R_THEIR_PORT; 26 R_LIGHT; 27 R_ABOARD; 28 R_MODE; 30 R_FREIGHT_CAP; 31 R_FREIGHT_COST; 32 R_FREIGHT_COVER;
33 R_FREIGHT_UNPAID (v023-freight3). 13 R_NO_FUEL reads "No fuel in the town store: a refinery makes it". Full texts
live in lines.gd.

## WaterRoute seam (verbatim from the brief; owned by lane/v022-tr-water)

File sim/transport/water_route.gd (owned by lane/v022-tr-water), used through `const WaterRoute = preload("res://sim/transport/water_route.gd")`:
- Reason codes: R_NONE = 0, R_NO_WATER = 1 (no water connection), R_FAR = 2 (longer than max_len), R_BLOCKED = 3 (a leg crosses land or a bridge deck), R_NODRAFT = 4 (deep water needed but not allowed, or a leg too shallow for a ship), R_TAMPERED = 5 (waypoints malformed).
- static func validate(world, pts: Array, deep_ok: bool, max_len: int) -> int : checks a client-planned polyline (Array of Vector2i, first = origin berth tile, last = destination berth tile) with terrain_peek only (no chunk generation), x-wrap aware.
- static func length_of(world, pts: Array) -> int : route length in tiles, x-wrap aware.
- static func component_of(world, tile: Vector2i) -> int : water body id (-1 = not water); two ports can be joined only if equal.
- static func reason_text(code: int, deep_ok: bool, max_len: int) -> String : player-facing text in the courier_route style.
- Client planner: WaterRoute.new(world, from: Vector2i, to: Vector2i, deep_ok: bool, max_len: int); func step(budget: int) -> bool (true when finished); fields .result (Array of Vector2i, empty on failure) and .reason.

How transport calls it: `transport.water` holds the validator object. At `_init` it is `load("res://sim/transport/water_route.gd")`
when that file exists (static calls on the script), else `Lines.LegWater.new()` (a built-in fallback that samples
every leg tile with terrain_peek: water = Defs.Terrain.WATER, deep never refused). Tests replace `transport.water`
with any object that has `validate(world, pts, deep_ok, max_len) -> int` and `length_of(world, pts) -> int`.
Transport only calls validate and length_of; component_of and the planner are for the client (lane J).
