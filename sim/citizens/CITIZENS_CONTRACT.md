# CITIZENS_CONTRACT: self-running citizens (phase 0)

Plan: `~/.claude/engineering/project-colony/research/self-running-citizens.md` (sections 0-3, 5, 7, 8). DESIGN row
"People run themselves; Owen is the government". This contract is the seam between `sim/citizens/**` and the colony.
Phase 0 builds the module against `host_stub.gd` only; the game does not change. Phase 1 (CIT-HOOK) implements the
**host interface** (section 3) on `sim/colony.gd` and calls the **facade** (section 2) behind a flag that defaults OFF.

## 1. Rules (all files in sim/citizens)

1. **Integer only.** No `float`, float literals, `randf/randi/RandomNumberGenerator`, `Time`, `OS`, `sqrt/pow/sin/...`,
   `Vector2` (Vector2i is fine). `tests/test_citizens_core.gd` scans the folder (strings and comments stripped).
2. **No shared RNG.** A roll is `DefsCit.hash3(seed ^ salt, id, tick)`; nothing draws from the sim's RNG.
3. **Ascending ids.** Households, agents and buildings are visited in ascending id. Ties break to the lower index,
   then the lower id. No iteration over a Dictionary keyed by id in a decision (packed arrays indexed by id).
4. **No per-tick allocation** on the hot path (`step`): preallocated scratch, packed arrays.
5. **No preload of `sim/colony.gd`, `sim/sim.gd`, `sim/orders.gd`**: the module sees the colony only through `host`.
   It may preload `sim/defs.gd`, `sim/civs/life_constants.gd` and its own files.
6. **Every decision has a reason**: a short plain-English string stored with it (review log, project, site, swap).

## 2. Facade: `sim/citizens/citizens.gd` (what the game calls)

```
setup(host, seed: int, difficulty: int, saved: Dictionary = {}) -> void
form_landing(groups: Array) -> void        # [[aid, ...], ...] one Array per family, from the host's landing spawn
step(tick: int) -> void                    # once per sim tick, after colony.step (phase 1: Sim.step)
apply_command(cmd: Dictionary) -> String   # "cit_*" commands; "" = applied, else the refusal text
# ledger hooks: the colony calls these whenever goods enter or leave `stock` (section 4)
deposit(owner: int, r: int, n: int) -> void      # goods entered stock; owner = building/pile owner hid, 0 = public
take(owner: int, r: int, n: int) -> int          # owner wants n out of stock: debits and returns what it may take
held(owner: int, r: int) -> int                  # owner's share of stock[r] (0 = public)
take_meal(aid: int) -> int                       # a person eats one meal: debits and returns the Res eaten, -1 = none
lose(r: int, n: int) -> void                     # goods left stock with no owner (fire, cheat, trade caravan)
# events (the colony calls them as they happen)
on_agent_added(aid: int, parent_aid: int, arrival := false) -> void   # birth (parent's household) or arrival (parent 0:
                                                    # new household; parent > 0 + arrival: joins its migrant group's family)
on_agent_removed(aid: int) -> void
on_building_done(bid: int) -> void                  # a site finished
on_building_removed(bid: int) -> void               # deconstructed / burnt
walked(x: int, y: int) -> void                      # an agent entered tile (x, y) (trails; cheap)
# reads (view, tests, harness)
household_ids() -> PackedInt32Array
card(hid: int) -> Dictionary     # {hid, crest, adults, children, elders, home, sat[6], claims{res_id:n}, job_counts,
                                 #  plan {kind, state, site, reason}, approval, petition, reasons[]}
reasons(hid: int) -> Array       # the last REASONS_KEPT decision lines of that household, newest last
town_log(n: int) -> Array        # last n town-log lines ("Day 2 12:30 Family 3 built a shelter by the path")
shortage() -> Array              # last market day's shortage list [[r, wanted, offered], ...]
approval() -> int                # 0..100, population-weighted mean
public_stock(r: int) -> int
check_ledger() -> String         # "" when stock[r] == public[r] + sum claims[r] for every r and no balance < 0
stats() -> Dictionary            # counters: reviews, job_changes, projects_started/done, market_days, swaps, ...
to_save() -> Dictionary          # optional colony key "citizens" (no save version bump)
from_save(d: Dictionary) -> void
canonical() -> Array             # ints/strings for Sim.state_hash once the flag is on
```

**Commands** (dicts through `sim.enqueue`, routed by the `cit_` prefix like econ's `econ_`):
`{"type": "cit_law", "tick", "name": <law>, "value": <v>}` with laws `rations` ("off" / "hungry" / "equal"),
`levy` (0..5000 bp), `shelter_grant` (0/1), `work_day` ("short" / "normal" / "long"), `night_work` ("home" / "fires");
`{"type": "cit_crew", "tick", "slots": n, "pay": meals_per_day}`; `{"type": "cit_zone", "tick", "x0","y0","x1","y1",
"zone": "open"|"homes"|"farms"|"workshops"|"reserve"}`. Refusals are plain strings ("Levy is 0 to 50 %").
`{"type": "cit_post", "tick", "aid": crew member, "bid": public building}` (lane crew-work, the crew roster's Move):
the person leaves their old job (its place opens) and any order and works at `bid`, pinned: no automatic staffing
(the auto fill, the busiest-gives-one-back, set_workers' -) moves them until Owen does, they leave the crew (fired
or quit), the building goes or Owen's own - empties it. `bid` 0 = back to auto (the pin and any order go; a job they
hold stays until the auto fill needs them). Refused with why: not crew, a child, hurt, building gone, unfinished,
a family's, full. Pins are saved as host "pins" {aid: bid} (older saves: none) and hashed (tagged) only when set.
`{"type": "cit_petition", "tick", "hid": household, "answer": "grant"|"decline"}` (lane gov-laws): Owen answers a
family's open petition. Grant: the asked-for public work is placed as a public site (a campfire by the family's home,
else its first member, else the town centre; a storage by the town centre), found by a deterministic ring search (rings
2..`PETITION_SPOT_RINGS` clockwise from the top-left, footprint plus a one-tile walkway clear, then the host's full
check, at most `PETITION_SPOT_CHECKS` of them) and `cit_place(kind, x, y, 0)`; an unfinished public site of that kind
already placed (any depot kind for a depot) is taken as the promise instead. Approval + `GRANT_GAIN` (5) and
`hh.pet_granted[hid]` = the game day; while granted the open petition does not cost its -5 at the approval update.
Met (the need is gone) = + 10 as before. Not met within `DC.PROMISE_DAYS` (2) days: - `PROMISE_BROKEN` (15) once, the
grant lapses (pet_granted 0), the petition stays open and can be granted again. Decline: - `DECLINE_HIT` (10), the
petition closes and `hh.pet_quiet[hid]` = day + `DECLINE_QUIET_DAYS` (3): no new petition before that day. Refused with
why: not grant/decline, no such family, no open petition, already granted, no room near the anchor.
`{"type": "cit_bounty", "tick", "op": "post", "res": FOOD|LOGS|STONE, "units": 10..500 in tens, "reward": 1..50}`
(meals per 10 delivered) and `{"type": "cit_bounty", "tick", "op": "cancel", "id": n}` (lane gov-laws). At most
`DC.BOUNTY_MAX` (3) open, in `gov.bounties` ([{id, res, units, reward, done, paid}], ascending id; next id
`gov.bounty_next_id`, from 1). Families weigh each open bounty as a job (`Job.BOUNTY`, `jt` = bounty id): what one
person gathers by hand a day (the commons rate, age and the work day) up to what is left, times reward / 10 meals,
capped by the public food, at a meal's worth (max(v[FOOD], BASE_VP[FOOD])), with the usual switching friction. The
taker gathers by hand like COMMONS; the load's owner is `-(id * BOUNTY_CO + hid)`, so `deposit` puts it in the PUBLIC
stock and the bounty counts it (up to what it still asks; the wrong good or a closed bounty: public, unpaid) and pays
the family from the public food (FOOD_EAT_ORDER) so that the total paid is reward * done / 10 rounded down; short
food pays what is there, logs once, and the arrears are paid from later deliveries. Filled or cancelled = closed and
logged; its takers go back to NONE and their families choose again. Refused with why: bad op, good, units, reward,
4th bounty, unknown id. Read: `cit.bounty_rows()` = `gov.bounty_rows(cit)` -> [{id, res, units, done, reward, paid,
takers}] ascending id (takers = colonists on it now). Bounties and answered petitions are saved as optional keys
(`gov` "bounties"/"bounty_next_id", `hh` "pet_granted"/"pet_quiet") and hashed in one tagged `["gl", ...]` block on
`citizens.canonical()` only when there are any (older saves load with none; default hashes unchanged).
`cit_grant` and `cit_stall` are still to come (phase 3).

## 3. Host interface (what the colony must provide; `host_stub.gd` implements all of it)

All coordinates are tiles; `x` wraps east-west (`Defs.wrap_x`), the host handles it. Ids are ints > 0, 0 = none.
```
cit_day_time() -> int            # 0..Defs.DAY_TICKS-1, 0 = sunrise (Sim.day_time)
cit_day() -> int                 # 1 on landing day
cit_stage() -> int               # colony stage 1.. (phase 0 stub: settable; phase 1: 1 until stage gates exist)
cit_center() -> Vector2i         # town centre: the crate (later the town hall)
cit_radius() -> int              # build radius (Defs.COLONY_RADIUS)
cit_stock(r: int) -> int         # colony-wide stock[r]
cit_agent_ids() -> PackedInt32Array      # living colonists, ascending
cit_agent(aid: int) -> Dictionary        # read only. Keys used: id, hh, gov, ls (0 adult 1 child 2 elder), b, sh,
                                         # job, jt (job target), x, y (tile), hunger (missed meals, 0 = fed)
cit_building_ids() -> PackedInt32Array   # every building and site, ascending
cit_building(bid: int) -> Dictionary     # read only. Keys used: id, kind, x, y (top-left), own, done (bool),
                                         # need (units of cost still undelivered), left (build ticks still
                                         # to do, 0 when done), beds (0 if none), workers (int), cap (int),
                                         # lv (building level), up (level it is upgrading to, 0 = none)
cit_desirability(bid: int) -> Dictionary # v0.2.4 LV-CIT: LevelsGrowth.desirability {score, need, block, parts}
                                         # ({} = none; the stub returns a record's "desir"). Reviews only.
cit_upgrade(bid: int, hid: int, tick: int) -> String   # household hid starts bid's step one level up from its
                                         # claims (Levels.apply_upgrade, by = hid); "" = started, else why not
cit_upgrades_running() -> int            # households' upgrades under way (up_by > 0): the colony-wide cap
cit_next_able(mem, list, i) -> int       # first household from list[i] on whose first person has life stage 0
cit_next_grown(mem, list, i) -> int      # first household from list[i] on with three or more grown-ups (Weddings: at most 60 a day)
cit_full_home(bid, h, n) -> int          # level of bid when it is h's own, finished, not growing, full with n; else -1
cit_savings() -> [money, colonists]      # after the charter: what the working classes hold above their kept days
cit_growth_offer() -> [steps, spare]     # {level: [price, [[good, n]]]} a home can take today, {good: n to spare}
cit_grow_home(bid, hid, price, tick) -> String   # the step starts and the family pays the treasury ("" = done)
cit_terrain(x: int, y: int) -> int       # Defs.Terrain
cit_road(x: int, y: int) -> int          # 0 none, 1 path, 2 road
cit_building_pos(bid: int) -> Dictionary   # cit_building's kind, x, y, done only ({} = none)
cit_road_cross(x0: int, y0: int, half: int) -> int   # max cit_road over (x0+i, y0+half-1), (x0+half-1, y0+i), i < VALUE_CELL
cit_tile3(x: int, y: int) -> int   # cit_terrain * 4096 + 2 * cit_road + (1 if cit_blocked != 0 else 0)
cit_blocked(x: int, y: int) -> int       # building id whose footprint covers the tile, else 0
cit_placement_error(kind: String, x: int, y: int) -> String   # "" = can place (the full, expensive check)
cit_warm(kind: String, x: int, y: int, part: int) -> bool    # lane cit-perf: do part `part` (0..WARM_PARTS-1) of
                                         # the full check's work ahead of it (fill the host's own memos); true =
                                         # it did heavy work this call, false = nothing to do (the stub: always
                                         # false). Never changes an answer: cit_placement_error gives the same
                                         # result warmed or not. Colony: 0 = cut-off flood, 1 = enclosed flood,
                                         # 2 = gather tiles (gatherer kinds only).
cit_depots() -> PackedInt32Array         # finished crate/storage/warehouse ids, ascending
cit_set_job(aid: int, job: int, target: int) -> void   # DefsCit.Job: NONE / BUILDING (target bid) / COMMONS
                                         # (target Res) / SITE (target site bid) / CREW (target 0). Children: refused.
cit_set_gov(aid: int, on: bool) -> void  # works crew flag (a.gov)
cit_set_home(aid: int, bid: int) -> void # a.sh (0 = none)
cit_set_hh(aid: int, hid: int) -> void   # a.hh (the facade owns household membership; the host never sets it)
cit_par(aid: int) -> int                 # births-fix: a person's two parents in one number (a.par, citizens._set_parents);
                                         # 0 = unknown. Also answers for people who are away
cit_set_par(aid: int, n: int) -> void    # once, at birth
cit_place(kind: String, x: int, y: int, owner: int) -> int   # place a site owned by `owner`; returns its id, 0 = refused
cit_set_owner(bid: int, owner: int) -> void
cit_news(text: String) -> void           # a toast / news line (view only, never hashed)
cit_set_staff(bid: int, n: int) -> String  # lane cit-crew2: Owen's + / - on a public building (command cit_staff
                                         # {id, n}); "" = done, else why not. Colony: the count is his from then on
                                         # (cap = back to auto); free crew staff the rest on their own (host_colony
                                         # _staff_step). The stub refuses.
cit_set_post(aid: int, bid: int) -> String  # lane crew-work: command cit_post {aid, bid}; "" = done, else why
                                         # not. Colony: pins the crew member there (host_colony.pins). Stub refuses.
                                         # v0.2.1 jobs on: refused with HostColony.qual_why(kind) unless aid
                                         # qualifies for the kind (cit.jobs_qualifies).
cit_take_worked(aid: int) -> int         # v0.2.1 jobs (optional; jobs.take_worked falls back to elapsed ticks):
                                         # the ticks aid worked (Colony._work) or sat at school since the last take;
                                         # resets to 0. 0 for a gone agent. Colony: kept on the agent as a.wk.
cit_set_skill_pct(aid: int, pct: int) -> void   # v0.2.1 jobs (optional): aid's output pct (100 = the old output);
                                         # jobs.credit calls it when the pct changes. Colony: a.sk.
```
The host runs the people: walking, hauling, the job itself, building a site, eating on its own clock, night. It
reports every stock change through the ledger hooks. Commons work (`Job.COMMONS`) = gathering that good by hand
near home at `DefsCit.COMMONS_PCT` of the matching building's rate; its deposits are credited to the worker's
household. Crew (`Job.CREW`) = public work: build public sites, else gather logs for the public.

**Stub production model (host_stub.gd; also the rates choices.gd expects, `DefsCit.UNITS_DAY`):** a worker adds
`units_day x work_pct` to an accumulator per working tick (day only, unless the night law lets them work by a fire);
every `DefsCit.DAY_WORK_TICKS` gives one unit, deposited to the building's owner (commons: the worker's household).
Recipe buildings take their input from the owner's claims (`take`) first. A farm yields nothing for
`Defs.CROP_GROW_TICKS` after it is finished. Forager output is also capped by bushes in its radius. A site pulls its
cost from its owner's claims (`take`) when its builders arrive and grows by one work tick per builder tick
(`Defs.BUILDINGS[kind].build`). Eating: each person eats every `Defs.EAT_INTERVAL` (children every second time),
spread by id, through `take_meal(aid)`; a missed meal raises `hunger` (work_pct falls by `Defs.HUNGER_STEP`).
The facade also exposes `law(name: String) -> Variant` (current value) for the host's work-day and night rules.

**Stub-only API (tests and tools build on it; not part of the phase 1 host):**
```
HostStub.new(seed := 1, difficulty := 1, opts := {})   # opts: "half" (map half-size, default 48), "stage" (1),
                                         # "families" ([[a, c, e], ...] overrides the party), "campfire" (bool),
                                         # "path" (bool: lay a path from the crate 20 tiles east and 14 south)
attach(cit) -> void                      # the facade whose hooks the stub calls
landing_groups() -> Array                # [[aid, ...], ...] for cit.form_landing
step(tick: int) -> void                  # one colony tick (call before cit.step(tick))
tick: int; stock: Array; seed: int; difficulty: int
place_public(kind, x, y) -> int          # Owen's public work: a public site (crew builds it)
place_done(kind, x, y, owner) -> int     # a finished building at once (fixtures); calls cit.on_building_done
add_path(x0, y0, x1, y1) -> void         # a straight path (fixtures)
add_agent(ls: int, parent_aid: int) -> int   # a birth (parent > 0) or arrival; calls cit.on_agent_added
free_spot(kind, near: Vector2i) -> Vector2i  # nearest placeable spot (fixtures; slow, never in cit.step)
ascii(cx: int, cy: int, half: int) -> String # map rows: . grass  T forest  ^ rock  o bush  ~ water  , soil/farmland
                                         # = path  # road  C crate  * campfire  D depot  H home  F farm  G forager
                                         # W woodcutter  Q quarry  S workshop  P other public  (lowercase = a site)
report() -> Dictionary                   # meals, missed, rations, hungry_now, homeless_now, housed, homes, sites,
                                         # pop, built {kind: n}, stock_total, capacity
```

## 4. The ledger

- `public[r]` and `claims[hid * RES + r]` (int). **Invariant, checked every tick in tests:**
  `stock[r] == public[r] + sum over live households of claims[hid][r]` for every r, and every balance >= 0.
- `deposit(owner, r, n)`: owner 0 -> public. Owner hid -> the levy share goes public: `owed = n * levy_bp + carry`,
  `pub = owed / BP`, carry kept per (hid, r), so nothing is lost to rounding over a day.
  A family that owes the town store pays out of the rest first (section 5, the credit).
- `take(owner, r, n)`: returns `min(n, balance)` and debits it. The colony must then remove exactly that many.
- `take_meal(aid)`: own claims first in `Defs.FOOD_EAT_ORDER`; else public food if the rations law allows
  (`hungry`: only people whose household holds no food; `equal`: anyone) and counts a ration; else -1.
- `lose(r, n)`: public first, then households by largest remainder of their share (ties to the lower hid).
- Grants, crew pay and market swaps move value between owners only (stock unchanged).
- A household that dissolves passes its claims and buildings to its heir (the household sharing its home, else
  the lowest-id household with a member born in it), else to the public.

### 4.4 The charter handover (lane charter-handover)

Signing the charter in a citizens world calls `cit.handover()` right after `colony.econ` is chartered (Sandbox.charter):
- Every claim, every market escrow and every levy carry folds into `pub`; the market is cleared (`_mk_state = 0`), open
  bounties are cancelled (`bounty_closed`), siting and the event queue are cleared, `chartered = true`.
  The families are paid for those goods in money by the econ (ECON_CONTRACT 3.1a). The ledger invariant still holds
  (`stock == pub`, all claims 0).
- After that `deposit`/`redeposit`/`take`/`held`/`transfer` all use `pub`; `take_meal` eats public food.
- `step()` runs only crew pay and land; the money economy owns rations, the levy and bounties. `apply_command` refuses
  `cit_law` rations, `levy`, `shelter_grant`, `cit_bounty` (not cancel) and `cit_petition` with a pointer to the econ
  command that replaces it (`set_benefit`, `set_tax`, `set_subsidy`).
- The host (`host_colony._firm_sync`) keeps each handover firm's building staffed with
  `min(cap, ceil(econ workers / ECON_SCALE))` colonists: the owner family's idle members first, then any idle adult;
  when the firm sheds workers the highest agent ids leave first.
- Save: `{"chartered": 1}` is merged into the citizens save only when true; `canonical()` appends `["chartered"]` only
  when true, so unchartered hashes are byte-identical.

## 5. Internal module APIs (CIT-LAND builds these; citizens.gd calls them)

**`planner.gd`** (site search, sliced):
```
setup(host, land) -> void
request(hid: int, kind: String, home: Vector2i, tick: int) -> void   # queue a search (one per hid; FIFO by request)
cancel(hid: int) -> void
step(tick: int) -> void          # <= PLAN_CHEAP_PER_TICK cheap checks a tick; <= 1 cit_placement_error per
                                 # PLAN_FULL_EVERY ticks and none when tick % ECON_SLOT_TICKS <= ECON_SLOT_GUARD
                                 # lane cit-perf: before each candidate's full check, host.cit_warm(kind, x, y,
                                 # part) for part 0..WARM_PARTS-1 (3), one part a tick on earlier ticks (a part
                                 # that returns false costs no tick); at most one heavy host call a tick (a warm
                                 # part or the full check), none on econ slot ticks. Saved: _scalars() gained
                                 # `_warm` (34 values; a 33-value save loads with _warm = 0).
result(hid: int) -> Dictionary   # {} = pending/none; else {"ok": bool, "kind", "x", "y", "score", "reason"}; clears it
pending() -> int
to_save() -> Dictionary; from_save(d) -> void; canonical() -> Array
```
Siting per plan 2.2: frontage on path/road/worn trail first, else rings round the anchor (homes: centre and other
homes; farm: soil near home; forager/woodcutter/quarry: densest gatherable patch within 24 tiles; workshops: between
input source and the nearest depot); never on a path/road, in a Reserve, closing a 1-tile lane or outside the radius;
1-tile gap to any building. Integer score as plan 2.2; ties to the lower tile key `y * 65536 + wrap_x(x)`. Reason
example: "home: fronts the path, 6 tiles from the fire".

**`land.gd`** (land use, trails, land value):
```
setup(host) -> void
zone_at(x: int, y: int) -> int          # DefsCit.Zone
paint(x0: int, y0: int, x1: int, y1: int, zone: int) -> void
walked(x: int, y: int) -> void          # trail wear +1 (capped); called often, must be O(1)
trail(x: int, y: int) -> int            # wear 0..TRAIL_MAX; >= TRAIL_WORN reads as a trail for frontage
value_at(x: int, y: int) -> int         # 0..100 land value of the 8x8 cell
step(tick: int) -> void                 # sliced decay (TRAIL_DECAY_PER_TICK tiles) and value refresh (16 cells)
to_save() -> Dictionary; from_save(d) -> void; canonical() -> Array
```

**`barter.gd`** (market day clearing, sliced one good per step):
```
begin(day: int, ids: PackedInt32Array, offer: PackedInt64Array, want: PackedInt64Array, value: PackedInt64Array) -> void
    # n = ids.size() participants (id 0 = the public stall); offer/want/value are n * RES, row-major by participant
step() -> bool                  # one good (or pass) per call; true when the day is cleared
busy() -> bool
delta() -> PackedInt64Array     # n * RES: + received, - given
market_vp() -> PackedInt64Array # RES clearing values (vp per unit)
shortage() -> Array             # [[r, wanted, offered], ...] wanted > offered, largest deficit first, ties lower r
news() -> String                # "Wood short: wanted 80, offered 30."
to_save() -> Dictionary; from_save(d) -> void; canonical() -> Array
```
Guarantees (tested): per good, the deltas sum to 0; nobody gives more than it offered or gets more than it wanted;
per participant |value received - value given| <= the largest market_vp of a good it traded (one unit).

**The town store's sale** (lane store-sells; `citizens._store_sale`, the end of a market day, before the charter
only): a family with an unfinished site of its own buys what the site still lacks (held and on the way counted) from the
public stock and pays with goods it offered that morning and no family took, never with what the site itself needs. Base values (`BASE_VP`) both ways, rounded
up for the store by less than one unit of the last good paid. The store never sells food, and never goes below
`DC.store_base(r)` + what open public sites and level ups need, within reach or not (`host.cit_public_need`) + the first woodcutter's logs +
the shelter grants still owed. The families' own prices and the shortage list do not see the sale. `stats.store_sold`
counts the units. Order: household id, then good.
At most `DC.STORE_SALES_PER_TICK` sites and loans a tick (lane store-fix): with fewer, the sale is over in the tick that
clears the market; else `_mk_state` stays 3 and the next ticks go on. Goods are back with the families by then and the
market is no longer in escrow, but its news, its stats and the numbers of families that ended wait for the sale's end. In
a later tick a family pays only with what it still holds, the spare is never more than the store has over its floor then,
and a loan needs a family that still builds and owes nothing. The running sale is saved (`mk_sale`) and hashed (`sale`)
only while it waits for a next tick.

**The town store's credit** (lane store-sells; `citizens._store_loan`, after every buyer was served, before the charter
only): what a workshop or shop site (`DC.is_business`, never a home) still lacks goes to its family out of the same
spare, and the family owes its base value: one integer, `hh.debt[hid]`. No new loan while it is above 0.
- Paid by loads brought home only (`deposit`, after the levy): never the family's food for the day, never what its own
  site still lacks (a load somebody is only walking to storage for counts once, as held), whole units, rounded up by
  less than one. `redeposit`, `transfer`, wages, rent and swaps never pay.
- A wedding adds the two debts. A family that ends pays with its goods as far as they go and the rest is written off
  (goods it had in the market pay once they are back, `_mk_debt` below). A site given up keeps the debt.
- A family's site that is cancelled (`Colony.cancel`, only possible with wage jobs off): the delivered goods go back into
  the family's claim (`redeposit`), never to the town. What storage has no room for is lost, but pays the debt first
  (`site_lost`), at base value like a load.
- The charter lets off what is left, with one news line when there was any.
- Saved (`hh.debt`) and hashed (row `debt`) only while somebody owes; an old save loads with none. `stats.store_lent`,
  `store_repaid`, `store_written_off`, `store_let_off` count value, not units.

## 6. Save, hash, CPU

- Save: colony optional key `"citizens"` = `to_save()` (`{"v": 1, households, public, laws, crew, log, planner, land,
  barter, ...}`); agents gain optional `hh`, `gov`; buildings optional `own` (missing = 0). No version bump.
- `canonical()`: households (ascending), public stock, laws, plan states; appended to the sim's state array only
  while the flag is on, so a flag-off game hashes exactly as before.
- **CPU budget (plan 1.7):** the citizens layer averages <= 0.10 ms per sim tick and never exceeds 0.40 ms in one
  tick at 200 agents, 60 households, 150 buildings. Reviews are an accumulator (each household every
  `REVIEW_TICKS`, at most one review a tick plus `EVENT_REVIEWS_PER_TICK` event reviews); the planner and the market
  day are sliced as above. `tools/citizens_sim.gd` measures avg and worst ms of `citizens.step` alone.

## 7. Phase 1 needs (CIT-HOOK)

`sim/colony.gd`: agent `hh`, `gov`; building `own`; `place_for(kind, x, y, owner)`; the host interface above;
ledger hooks at every stock change (deposit, withdraw for supply / recipe input, eating, losses); site permission
filter (`site.own == a.hh`, or `site.own == 0 and a.gov == 1`); landing party from `DefsCit.party(difficulty)`.
`sim/orders.gd`: `can_order` = `a.gov == 1` while the flag is on. `sim/sim.gd`: the flag, `cit_` routing,
`citizens.step(tick)` after `colony.step`, the `"citizens"` save key, `canonical()` in the state array when on.
`sim/defs.gd`: nothing required (party and supplies stay in `defs_cit.gd`).

## 8. Phase 1 as built (lane cit1)

- Host = `sim/citizens/host_colony.gd` (not colony.gd itself: the colony keeps only small hooks). Turned on by
  `Sim.citizens_new_worlds` (console `/citizens on|off`, default off) at `new_game`, or by a save's `"citizens"` key
  (which also carries `"host"`: landed, crate, eat cursor). An Empty sandbox world switches it back off before landing. The sandbox
  Developed town (lane cit-sbx, `sim/sandbox.gd`) keeps it: it spawns its own families and calls the host's
  `land_town(groups)` (landed = true + `form_landing`, no party supplies), owns its private buildings through `own`
  before `on_building_done`, and starts pre-charter.
- The landing party arrives on the first step (the difficulty command is in by then). Player placement stays allowed
  for every kind and is public (Owen: "state-owned"). `sim/defs.gd` is unchanged (party and supplies in defs_cit.gd).
- Carried goods hold an owner (`a.co`): set at every pickup (stock: the destination's owner pays via `take`; a building
  basket or a ground pile: its building's `own`; a b-0 gather: the task's `co`), credited by `deposit` in storage. When a
  household ends, `a.co` and the task's `co` go to its heir (`cit_heir`; 0 = the public, never a dead number), and so do its
  goods in a running market (`_mk_to`: [family, heir] pairs, saved and hashed only when there are any).
- A family that ends (lane estate-fix, `_dissolve`): a bounty's load (`co` < 0) names the heir too (0 = it counts, nobody is
  paid). Its rental houses, leases and storages change hands before its number is free (`on_family_end` in housing.gd and
  storage.gd): an heir lets the houses on, tenant and price as they were, up to `MAX_SPARE`. An heir without a building plan takes the unfinished one over (`_plan_over`); with one of its own it keeps
  that, and what the inherited site needs never pays a debt (`_sites_need`). A debt goes along at a wedding; else the family's
  goods pay it before the heir gets them, also those in the market once they are back (`_mk_debt`: [family, value owed, places
  in `_mk_ids` ...] rows, saved and hashed only when there are any).
- A dead carrier's load that came out of the family's goods (`cl` 1) goes back to them, or to the ground when storage is full
  (`Colony._load_left`). What it had only just gathered is lost, as before.
- Goods lying in the market are out of a raid's reach: `Colony.stock_take` takes at most the stock less `in_market(r)`.
- The town store asks again when it charges what a family can spend: never its food for `DC.RESERVE_FOOD_DAYS`.
- Levy once (lane cit1b): a load also holds `a.cl` (1 = it came out of its owner's claim at a stock pickup, 0 = new
  goods). Storage credits it through `colony._credit_load`: `cl` 1 -> `redeposit(owner, r, n)` (no levy), else
  `deposit`. A delivery released when its building goes (`_release_all_for`) is credited to the owner the same way.
  `capacity()` adds the party's crate and the home pantries in its one walk over the buildings.
- Jobs: BUILDING = `a.b`; COMMONS = a b-0 gather task near the family's home (`cm`: COMMONS_PCT speed); CREW = idle with
  `gov`, plus public logs when no public site is open; SITE/NONE = idle under the site permission filter.
- Eating: one person per meal tick in ascending id (children every second turn) through `take_meal`; the colony-wide
  `hunger` still moves by one per meal or miss. Not wired yet: `walked` (trails).
- Laws (lane gov-laws): `work_pct()` (85 / 100 / 115 from `work_day`) scales `Colony._work`'s output for every
  citizen (normal = unchanged). `works_late(a)`: with `night_work` "fires", at the dusk call a colonist whose `a.b` is a
  finished building within `Defs.WARM_RADIUS` of a finished campfire keeps working; never in a storm or its warning,
  never the downed, children or someone already sheltering; hauling out of the light meets the usual cold. Both are
  derived from the laws (gov.wpct / gov.fires, set by the law command and on load) and never saved. The colony's hot
  paths read plain copies, `Colony.cit_wpct` (100) and `Colony.cit_fires` (false), which the host sets through
  `cit_laws_changed()` on attach (new game and load) and after every accepted `cit_law`; a default or citizens-off
  world pays one int / bool test per call, never a host call. The stub host's `cit_laws_changed()` does nothing.

## 9. Coordinated entry and food as a business (lane cit-herd)

Owen: "every family won't have a farm"; families buy from each other's businesses. A household's project choice
(`choices._choose_project`, only while its plan is NONE) follows these rules:
- Business kinds = `DC.BUSINESS_KINDS` (farm, forager, woodcutter, quarry, sawmill, mill, bakery, weaver, mason).
  Pipeline of a kind = `own_kind_count(kind)` (household-owned, finished + under construction; a site is indexed when
  placed) + other households' SITING plans of it. Public buildings never count: the market is households only, and a
  public building stocks the public store (one public sawmill once blocked every family sawmill while planks stayed
  short at market every day). Open plans of a kind = other households' plans of it in any state before done.
- Coordinated entry (`_entry_open(kind, out)`): a business kind opens only when (a) no other household's plan of that
  kind is open, (b) its good `out` was short `SHORT_DAYS_FOR_BUILD` market days running, and (c) the last market's gap
  (`short_gap(out)` = wanted - offered) is more than the pipeline of every business kind making `out` can make in
  `ENTRY_COVER_DAYS` at `ENTRY_HANDS` workers each (`UNITS_DAY`). So a second family opens a kind only after the first
  is built and the gap still outgrows what is built. Invariant: never two open plans of one business kind.
- Tie-break: reviews run one household at a time on the ascending-id cursor, so among families that qualify the first
  reviewed takes the kind; within one family's choice the best score (gain x PAYBACK_DAYS - cost) wins, ties keep the
  earlier kind in list order. No global ranking pass (it would need every household's values at once).
- Town-wide failure memory (`_pn_fail`): a kind whose siting failed for any household lately (its saved `fail_kind` /
  `fail_until`) is closed to every household until that `fail_until`, so one unsitable kind is tried once per
  `REVIEW_TICKS` x 2 town-wide, not once per family (seed 11 had 447 sawmill plans that never found a site).
- Food is a business: no family builds a farm or forager to feed itself. It gathers by hand, joins the crew or buys
  at market. A farm or forager opens under food entry (`_food_entry_open`): coordinated entry for the food gap, or,
  food short `SHORT_DAYS_FOR_BUILD` market days running and no open plan or recent failure of that kind, while the
  pipeline's food cover (`_cover(FOOD)`, ENTRY_HANDS each for ENTRY_COVER_DAYS) is under `FOOD_ENTRY_PCT` % of what
  the town eats in ENTRY_COVER_DAYS (`need_day` of every member). The market gap alone counts only missing stock, not
  the daily eating a food business must keep up with. Forager first while fewer than `FORAGERS_MAX` exist; when the
  forager's entry is closed a farm may open instead. Food entry runs ahead of the project limit (food is tier 1);
  a family that already owns a food business opens no second one. Starvation guard: while food is short (the
  family's tier-1 food under 100 %, or food short at the last market) and no family owns a farm or forager at all
  (built, being built or sited; public ones do not count), the family opens one at once. Only one can: the next
  family sees it in the pipeline.
- Food first: a family whose tier-1 food is under `FLOOR_FOOD_BP` skips the project floor for any non-food project
  (it feeds itself by hand or at market before carrying logs to its sawmill site).
- Sale stock (`sell_cap`): a household's finished businesses keep a day of their output (`UNITS_DAY` x cap) for sale;
  a food business keeps `FOOD_SELL_DAYS` days (the town eats every day, so one day of output sold out before the next
  market). A good it holds below max(SURPLUS_KEEP, sell_cap) keeps its surplus value while the market is short of it.
  Food follows the same rule past the family's keep (`need_2d`): while food was short at the last market day, food
  held below need_2d + max(SURPLUS_KEEP, sell_cap[FOOD]) meals keeps its surplus value (by hand, or a food business's
  output); otherwise food past the keep is worth nothing and idle hands rest.
- Scarce food price (`_bld_value`, the work pass only): while food is short at market, working a farm or forager
  values its output at least `BASE_VP[FOOD]` x `MARKET_MAX_BP` (the capped clearing price), not the 30 % surplus value,
  so the owners work it instead of gathering logs by hand. Gathering by hand keeps the plain value.
- Food's value in a project's payback (`_gain_day`) includes the market food shortage (`BP + short_bp[FOOD]`).
- Nothing new is saved: every input is already saved (plans, `short_days`, the shortage list `short`, `fail_kind` /
  `fail_until`) or derived (`own_kind_count`, rebuilt with the building index on load; `_pn_fail` each review); `canonical()` carries `short_days`, the plans and the
  barter state the list comes from.

## 10. Wage jobs on the colony host (v0.2.1, lane v021-J2)

The J1 core (`citizens.jobs_on`, `sim/citizens/jobs.gd`, `skills.gd`) runs on the real host as follows. Jobs off
(the default) changes nothing: no save key, no hash row, no agent key; every hook below is one bool test.

**The setting (per world, default off; stored like the citizens setting).** `ui_prefs.jobs` (cfg `game` /
`jobs_new_worlds`), set by `/jobs on|off` (main keeps the cheat out of the sim: a setting, never a command). A new
world: `main.new_sim(seed, difficulty, citizens, gen, jobs)` sets the static `HostColony.jobs_new_worlds` around
`new_game` (restored after; -1 = leave it, off for tools and tests); `attach` latches it for a world landing new and
`_land` / `land_town` call `jobs_switch_on(false)` BEFORE `cit.form_landing`. A disk load (main.load_game,
main.play_world, server_main): `HostColony.jobs_after_load(sim, prefs.jobs)` after the load; switches a world with
no "jobs" state on with `cit.jobs_switch_on(true)` (skills seeded from the work being done); nothing when off,
already on or chartered. Never on the lockstep re-load (SaveSystem / Sim.from_dict): every machine loads the state
the host sent.

**Host functions (host_colony.gd).**
```
static var jobs_new_worlds := false      # the new-world setting (main.new_sim sets / restores it)
jobs_switch_on(seed_old: bool) -> void   # cit.jobs_switch_on + colony.cit_jobs = cit.jobs_on (idempotent)
static jobs_after_load(sim, on: bool) -> void   # the disk-load switch above
may_staff(a, b) -> bool                  # now an instance func: crew at public buildings; jobs on: + qualifies
static qual_why(kind) -> String          # "X needs Crafting 40 or School credentials." (cit_set_post refusal)
work_jobs(a, t, prod) -> int             # Colony._work's hook while colony.cit_jobs: a.wk += 1; prod x a.sk / 100;
                                         # a DC.LEAD_ENG_KINDS factory (not while building it) with no CRED_ENG hand
                                         # at a.b this tick: x DC.LEAD_MISSING_PCT / 100
cit_take_worked(aid) / cit_set_skill_pct(aid, pct)   # section 3
```
`colony.cit_jobs` (derived, never saved) mirrors `cit.jobs_on`; set at attach (loads) and after every switch-on;
sim/army/arms.gd reads it.

**Job.HIRED** is staffed like `Job.BUILDING` (target = the employer's bid): `cit_set_job` puts the hire on the
building (`a.b`, workers + 1), both hosts count and walk them the same way (host_stub: `_set_rate`, `_count_worker`,
the production branch, `_workers_on`, `_job_tile`). Output goes to the building's owner as for family work.

**Job.STUDY** (target = the school's bid; the host never names a school kind): in work hours the student walks to
the building (a wander task to its lowest free ring tile) and sits there `HostColony.STUDY_SIT` ticks at a time,
each sit counted into a.wk as `STUDY_SIT / DC.WORK_DAY_DIV` (attended ticks on the work-day scale below,
`cit_take_worked`). Not the building's worker (`a.b` = 0, no output). A missing or unfinished school, or target 0:
the student stays home (nothing counted). Lane v021-hooks: a CHILD takes `Job.STUDY` / `Job.NONE` too (job and jt
only, never a building; any other job is still refused) and `Colony._think` sends a studying child to `_study`
before the children's play think, so seated children attend under the colony host as well.

**The work-day unit (lane v021-hooks).** Skill growth (`skills.gain`, `skills.days`) and school attendance
(`schools.days_done`, graduation) count one design day per `DC.WORK_DAY` worked ticks (3150 =
`DAY_WORK_TICKS / WORK_DAY_DIV`, `WORK_DAY_DIV` = 4). Source: the colony host counts a worked tick only while
hands are on the job (`Colony._work` -> `work_jobs`; walking, hauling and meals are not work), and over one whole
game day the working adults of a jobs-on town logged 2841-4630 such ticks, median 3625 (tests/test_citizens_jobs_host.gd
`test_jobs_host_work_day_unit`, which prints CITWORKDAY and keeps the median within WORK_DAY / 3 .. 3 x WORK_DAY).
Lane v021-jobsbal probe 4's 540-770 "a day" was one household review (`REVIEW_TICKS` 3600; `jobs.credit` takes the
counter at every review). Every other source of worked ticks is put on that scale: a school sit counts
`STUDY_SIT / WORK_DAY_DIV` (15; a whole working day at school = 3150) and a host without `cit_take_worked`
(host_stub) counts elapsed ticks x `WORK_DAY / Defs.DAY_TICKS` (a whole game day = 3150). So a full-time worker or
student gains about one design day a game day on either host.
`DAY_WORK_TICKS` itself is unchanged (production units, the stub's UNIT, prices).

**Qualifications (jobs on).** `may_staff`, `cit_set_post` and `_staff_step` (a free crew member must qualify for
the kind) use `cit.jobs_qualifies(aid, kind)` (`DC.QUAL_OF_KIND`). A new jobs world has nobody with a credential
until schools give them, so kinds that need one (research_hut, the factories) stay unstaffed by crew. Lane
v021-hooks: school, university and clinic posts (`HostColony.OPEN_POST_KINDS`) are open to any crew member: a degree
needs a lecturer and a lecturer a degree, so gating them would lock the university for good.

**Other jobs-on hooks (lane v021-hooks).** `Colony.hurt` on Hard, before the kill: `families.clinic_save` (a clinic's
`clinic_save_pct` chance; hp 1, down) and `cit.count_stat("clinic_saves")`; never called with jobs off.
`cit_agent` carries `"born"` (school age; the true tick, without `families.rest_left`). A load with jobs on turns the tech jobs block on in `attach` (citizens'
own load also asks through `host.c`). `citizens.on_building_done`: a housebuilder's finished house goes on the
housing market (`housing.on_home_done`) and the family keeps its old home (its review still queued).

**Government jobs laws (gov.gd; plan 6.3, minimal levers).** `study_grant` and `post_bonus`, 0..`JOBS_LAW_MAX` (10)
meals a day, `/law` like any law; refused with jobs off. At the daily crew pay (`pay_crew`, before its early return)
the public food pays `study_grant` to each STUDY agent's household (agents in list order) and `post_bonus` to the
household of each crew member posted at a kind with a qualification row (crew order). Saved (`study_grant` /
`post_bonus`) and hashed (`["jobs_laws", grant, bonus]`) only when nonzero. Plan 6.4 unchanged: the government
alone makes military goods.
