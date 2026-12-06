## Stage 3 contract (lane s3sim, 2026-12-05; the S3-VIEW lane builds against this)
Same text as the "Stage 3 contract" section of the engineer notebook (NOTES.md). Changes after the first commit are listed at the end.

**Resources** (appended to `Defs.Res`; `RES_COUNT` 11 → 15): `COAL` 11 `coal`, `IRON_ORE` 12 `iron_ore` ("iron ore"), `IRON` 13 `iron`,
`PARTS` 14 `parts`. None is food. Stage 1-2 cost arrays stay 11 long in the source; `Defs._static_init` pads them, so every reader sees
RES_COUNT. `Defs.BUILDINGS` is now a `static var` (padded), otherwise unchanged. Needs 4 new icons (`icon/coal`, `icon/iron ore`,
`icon/iron`, `icon/parts`): until S3-VIEW draws them, test_art2 / test_art2_ui report them missing.

**Building kinds** live in `Defs.BUILDINGS_S3` (NOT in `Defs.BUILDINGS`, so stage 1-2 art tests and `Defs.catalog()` don't see them
before they are drawn). **Read any kind with `Defs.bdef(kind)`** (works for every kind, before and after a future fold); `Defs.has_kind`,
`Defs.is_s3_kind`. Build menu: `Defs.catalog_s3()` (order `BUILD_ORDER_S3`) = catalog() entries + `"tech"` (unlocking node, "" = always);
filter with `colony.tech.kind_unlocked(id)`. Costs as [res: n]:

| kind | size | cost | workers | tech | notes |
|---|---|---|---|---|---|
| research_hut | 2x2 | 10 logs, 6 stone, 15 planks | 2 | (always) | 2 planks + 1 cloth -> 5 points / 30 s / worker; wooden |
| mine | 2x2 | 12 logs, 8 planks | 3 | mining | must touch a deposit tile; 1 ore or coal / 6 s / worker; wooden |
| smelter | 2x2 | 6 logs, 20 stone, 6 cut stone | 2 | smelting | 1 iron ore + 1 coal -> 1 iron / 5 s |
| machine_shop | 3x3 | 20 planks, 10 cut stone, 10 iron | 2 | machining | 2 iron -> 1 part / 8 s; uses 6 power; wears |
| coal_generator | 2x2 | 15 stone, 6 planks, 8 iron | 1 | power | stoker: 1 coal = 45 s of fuel (max 180 s); 10 power; wears |
| wind_turbine | 1x1 | 12 planks, 6 iron | 0 | wind_power | 4 power x wind 50..150 %, x2 in storms; wears |
| power_pole | 1x1 | 2 logs, 1 iron | 0 | power | links poles within 8 tiles, buildings within 5; wooden |
| well | 1x1 | 2 logs, 8 stone | 0 | fire_safety | +40 % douse chance within 12 tiles |

Fields on a building dict (all optional, read with `.get(key, default)`; saved with the building): `target` (0 = off), `restock` (0 =
default), `prio` (0 low / 1 normal / 2 high; default 1), `ore` (mine: res index it digs, -1 none), `dep` (mine: deposit id, -1 none),
`fuel` (generator: seconds of fuel left), `wear` (0..100), `fire` (seconds burning; 0 / absent = not burning). Wooden = `Defs.burns(kind)`
(stage 1-2: all but crate, campfire, stone house, warehouse, bakery).

**Deposits** (a layer over the terrain; terrain ids and old seeds' terrain are unchanged): `Defs.Deposit` {NONE 0, IRON 1, COAL 2},
`Defs.DEPOSIT_NAMES`, `Defs.DEPOSIT_RES` (kind -> res a mine makes). One possible deposit per 16x16 cell (`Defs.DEPOSIT_CELL`), mostly
on rock and near mountains, 8..37 tiles each. Queries on `sim.world` (pure, cached, wrap-safe; x wraps):
`deposit_at(x, y) -> int` kind; `deposit_id_at(x, y) -> int` (-1 none); `deposit(id) -> Dictionary` {id, kind, cx, cy (centre tile),
tiles: Array[Vector2i] (wrapped), amount} ({} if none); `deposits_in_rect(x, y, w, h) -> Array` of those dicts (for chunks / map /
minimap). Depletion lives on the colony: `colony.deposit_left(id) -> int` (amount minus mined; 0 = used up).

**Power** (`colony.power`, derived, recomputed every second and after a load; never saved): `networks` Array of {id (lowest member id),
members: Array[int] building ids, poles: Array[int], supply, demand, ratio (0..100)}; `links` Array of [id_a, id_b] (wires to draw:
pole-pole and pole-building); `net_of(id) -> int` (0 = not connected); `ratio_of(b) -> int` (percent a consumer runs at: 100 full,
1..99 brownout, 0 no power; 100 for non-consumers); `output_of(b) -> int` (a generator's output now); `is_consumer(b)`, `is_generator(b)`,
`wind_pct() -> int`. Ranges: `Defs.POLE_LINK`, `Defs.POLE_REACH` (x `Defs.LONG_WIRES_PCT`/100 once `long_wires` is researched:
`power.link_range()`, `power.reach_range()`). Supply = sum of generator outputs on the network (fuel > 0 for coal); demand = power_use of
its staffed, finished, not burning consumers that are below their target. Brownout: ratio = supply * 100 / demand, every consumer on the
network works that much slower; nothing breaks.

**Tech** (`colony.tech`, sim/tech.gd; `Tech.NODES` = ordered Array of {id, name, cost (points), req: Array[id], kinds: Array[kind],
rule ("" / "work_orders" / "logistics" / "roads"), effect ("" / "tools" / "deep_mining" / "blast_furnace" / "long_wires" / "maintenance"
/ "big_storage"), desc, col, row (layout grid for the tree screen)}). 15 nodes: mining, fire_safety, work_orders, smelting, better_tools,
roads, power, logistics, machining, wind_power, deep_mining, blast_furnace, long_wires, maintenance, big_storage. API: `unlocked(id)`,
`available(id)` (prereqs unlocked, not yet unlocked), `node(id)`, `cost(id)`, `progress(id)` (points banked, kept when you switch),
`current` (String, "" = none), `queue` (Array of ids), `kind_unlocked(kind)`, `rule_unlocked(rule)`, `bonus_pct(effect)` (100 or the
bonus). Finishing a node pops the queue (first entry whose prereqs are met). Stage 1-2 content is never locked.

**Automation** (sim/automation.gd; rules need tech: target + priority = `work_orders`, restock + auto-assign = `logistics`):
- target: workers stop while storage holds >= target of the building's output (`Automation.output_res(colony, b)`; -1 = none: research
  hut, generator, housing...). Status "target reached".
- restock: haulers keep this many of each input in the building's buffer (default = the recipe's 8), staffed or not.
- priority: idle haulers serve high-priority buildings' outputs and inputs first and low last; auto-assign fills high first.
- `colony.auto_assign` (bool): every 5 s idle colonists (keeping 1 per 8 idle for hauling) fill buildings by priority, then id; workers
  of a building at its target are freed; a high-priority opening may take a worker from a low-priority building.
- `Automation.input_list(colony, b) -> Array` of [res, n per cycle] for the panel.

**Commands** (sim/commands.gd; all through `sim.enqueue`, refused with a `sim.events` line when locked/invalid):
- `research_set(t, node)` -> `{"type":"research_set","tick":t,"node":id}` ("" = stop)
- `research_queue(t, node, op)` -> `{"type":"research_queue","tick":t,"node":id,"op":"add"|"remove"|"clear"}` (add also queues missing prereqs first)
- `set_target(t, id, n)` -> `{"type":"set_target","tick":t,"id":id,"n":n}` (0 = off)
- `set_restock(t, id, n)` -> `{"type":"set_restock","tick":t,"id":id,"n":n}` (0 = default)
- `set_priority(t, id, value)` -> `{"type":"set_priority","tick":t,"id":id,"value":0|1|2}`
- `auto_assign(t, on)` -> `{"type":"auto_assign","tick":t,"on":bool}`
- `road(t, x, y, x2 = x, y2 = y)` -> `{"type":"road","tick":t,"x","y","x2","y2"}`: an L-shaped run (along x first, then y), each new
  tile paid 1 stone (cut stone when out of stone) at once, within the colony radius, on passable ground with no building.
- `road_remove(t, x, y, x2 = x, y2 = y)` -> `{"type":"road_remove",...}`: same run, refunds.
Building placement is the usual `place` command; stage 3 kinds are refused with "locked: research <Name> first" / "must be placed on
an ore or coal deposit" (`sim.placement_error`).

**Roads**: `colony.roads` (tile key -> 1), `colony.is_road(x, y)`; anyone (hero and colonists) on a road moves at `Defs.ROAD_SPEED_PCT`
(150). A building placed over road tiles removes them (refunded). Road changes mark `world.dirty_chunks` and `world.map_dirty`.

**Hazards** (sim/hazards.gd; scaled by difficulty, OFF on Peaceful): fire = `b.fire` > 0 (seconds burning; lightning in storms, spreads
every 30 s by chance to one wooden neighbour within 1 tile; colonists douse it after the shelter call; Chill burns out after 240 s with
the buffers lost, Hard burns the building down after 180 s). Wear = `b.wear` 0..100 on generators and consumers while running; speed x
(100 - wear/2)%; at >= 40 a hauler brings 1 part and it resets to 0. View-only effect list **`sim.fx`** (= `colony.fx`; never saved or
hashed; the view drains it like `sim.events`): dicts `{"k": kind, "id": building id, "x": tile x, "y": tile y}`, k in `lightning`,
`fire_start`, `fire_spread`, `fire_out`, `fire_burnout`, `fire_destroyed`, `repaired`. Statuses added to `colony.building_status(b)`:
"on fire", "no power", "low power", "no fuel", "target reached", "deposit used up", "no research set", "worn".

**Cheats** (`cheat` command): `give [res, n]` (now takes coal / iron_ore / iron / parts), `unlock_tech [id|all]`, `research [n]` (points
into the current project), `start_fire [id?]` (that building, or the wooden one nearest the hero), `wear [id, pct]`.

**Saves**: v5. Colony dict adds `tech`, `roads`, `mined` ([deposit id, n] pairs), `auto_assign`. v4 -> v5: nothing researched, no roads,
nothing mined, auto-assign off.

**Changes after the first contract commit (a0bee40), as built:**
- Deposits: 8..37 tiles each (fewer than 8 = no deposit). Per-cell chance: 45 % on rock, 30 % at a hill edge, 15 % on plain ground (raised from 10 % so 20/20 seeds have iron and coal within 48 tiles of the crate). By count, most deposits sit on plain ground (grass dominates); per cell, rock is 3x as likely. `deposit()` / `deposits_in_rect()` return the cached dicts: read-only.
- Tech: the researched set is the var `done` (id -> true); read it through `unlocked(id)`. Points added with no current project are lost.
- Power: the sim reads only `b.pw` (consumers: the percent they run at; generators: output now), written once a second and SAVED with the building, so a loaded game runs on exactly like an unbroken one. `networks` / `links` stay derived (rebuilt after a load). Also `b.wear_t` (seconds toward the next 1 % of wear).
- Hazards only run once any tech node is researched (stage 1-2 play and the balance numbers are unchanged until stage 3 starts), and never on Peaceful. Chance rolls hash the tick and the crate tile (no draws from the sim RNG).
- A refused `place` of a locked kind adds no `sim.events` line (same as stage 1-2); the reason comes from `sim.placement_error()` for the ghost.
