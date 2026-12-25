# Economy contract (stage 4)

Owner: lane L1 (core). Model: `~/.claude/engineering/project-colony/research/economy-model.md` (sections in brackets below).
This file is binding: signatures, units, save keys, snapshot keys and the phase schedule only change with
matching jobs in both lanes, raised to the lead. Everything not listed here is private to the owning file.

## 0. Rules every econ file follows

- **No floats, no RNG, no wall clock** in `sim/econ/*` (enforced by a source-scan test in `tests/test_econ_core.gd`:
  float literals, `float`, `randf/randi/RandomNumberGenerator`, `Time`, `OS`, `sqrt/pow/exp/sin/cos/lerp`, `Vector2` are refused).
  Variation between firms comes from `F.hash3(world_seed, id, NS_*)` fixed at creation, never from time-varying noise.
- **No `class_name`**: `const X = preload("res://sim/econ/x.gd")`.
- **All money moves go through the ledger** (`e.ledger`). No module keeps its own copy of a balance: household deposits,
  firm cash, treasury, bank reserves and loan principal ARE ledger numbers (section 2 below).
- Every state array is a `PackedInt64Array` (or `PackedInt32Array` for small ids) indexed by id, iterated in ascending id order.
  Never iterate a Dictionary for logic; never key saved state by int (JSON makes keys strings).
- Proportional allocation = largest remainder, ties to the lower id (`F.alloc_largest_remainder`).
- Every price, wage, job, firm and share move calls `e.news.log(...)` with a cause **at the moment it happens**.
- Modules never hold a strong reference to the facade (that would be a RefCounted cycle): they extend
  `econ_module.gd` and reach the facade with `econ()` (a WeakRef). Cache it once per phase in hot loops.
- Player actions are Command dicts through `sim.enqueue` (section 5); UI only reads `Econ.snapshot()`.

## 1. Units [model 2]

| Quantity | Unit |
|---|---|
| money, balances, prices, wages | int **mills** (1 coin = 1000 mills). Every balance stays below `DE.MONEY_LIMIT` = 2^53 (JSON-safe). |
| price | mills per whole unit of a good; never below `DE.PRICE_MIN` (100) |
| wage | mills per worker per **day** |
| quantity | whole units; production carry in milli-units (`mu`, 1000 = 1 unit) |
| rates, taxes, shares, margins, satisfaction | basis points `bp` (10000 = 100 %) |
| indices (CPI, wage index, stock index) | int, base = 10000 |
| population, jobs, workers | whole citizens |
| time | econ hour `h` = 750 sim ticks; day = 24 h; quarter = 3 days; year = `DE.YEAR_DAYS` (12) days = 288 h |

`h` counts econ hours completed since the charter (saved). `day = h / 24`, `quarter = h / 72`, `year = h / 288`.
A day/quarter/year **closes** in the last hour of it: `day_end = (h + 1) % 24 == 0` (so payroll pays for a day worked).

## 2. Files and owners

| File | Lane | What |
|---|---|---|
| `fixed.gd` (`F`) | L1 | integer math: `mulbp`, `divr`, `muldiv`, `ema`, `step_toward`, `isqrt`, `clampi`, `hash3`, packs, largest remainder |
| `ledger.gd` | L1 | accounts, transfers, mint/burn, flows by tag, conservation check |
| `econ.gd` (`Econ`, facade) | L1 | schedule, charter, commands, save/load, hash, snapshot, invariants, shocks |
| `econ_module.gd` | L1 | base class of every module (WeakRef to the facade, default save/snapshot hooks) |
| `defs_econ.gd` (`DE`) | L1 | goods, needs, classes, sectors, zones, tags, causes, news kinds, indicators, every tunable |
| `commands_econ.gd` (`CE`) | L1 | Command constructors + shape validators + int recast |
| `host_stub.gd` | L1 | synthetic colony for the harness/tests (same host API L1b adds to colony.gd) |
| `market.gd`, `households.gd`, `labor.gd`, `stats.gd` | L2 | goods clearing, prices, consumption, labour match, indicators + `why()` |
| `firms.gd`, `bank.gd`, `entry.gd`, `zoning.gd`, `construction.gd` | L3 | firm lifecycle, loans + rate, entry/expansion, zones, building projects |
| `government.gd`, `contracts.gd`, `news.gd` | L4 | budget, taxes, payroll, state office, contracts, cause log + headlines |
| `exchange.gd`, `currency.gd`, `fx.gd` | L5 | stock exchange, currency name, FX (stage 6 plug) |
| `officials.gd` | L7 | optional named officials who run government levers; salaries, corruption, investigations (section 11) |
| `notables.gd` | notable | people who earned a name: who, why, their story (5.1); reads everything, changes nothing |
| `freight.gd` | v023-freight2 | carrier companies + family owners, freight lines, bookings + escrow, the freight cap and loss cover (last module) |
| `tools/econ_sim.gd`, `tests/test_econ_core.gd` | L1 | harness, core tests. Other lanes add `tests/test_econ_<lane>.gd`. |

Each L2-L5 file starts as an L1 stub with the binding signatures and trivial bodies; the owning lane replaces the bodies
and adds private code. A lane never edits another lane's file.

Shared `DE` entries other files lean on (one line each):
- `DE.U_NAT_BP` (500) / `DE.U_CUT_BP` (800): one pair for labour and migration: wages are flat at U_NAT and cut only above
  U_CUT; households migrate out only above U_CUT (pay is being cut) and saving, mobility and confidence measure from U_NAT.
- `DE.sector_wage_at(si, wages) -> int`: one sector-si worker's daily wage at per-class wages (cls_bp mix);
  `Market.sector_wage_now` delegates to it.
- `DE.Ind` (IND_COUNT 22): after POP come the model 6.1 extras VAC_BP, VELOCITY, CONFIDENCE, RENT, HOUSING_VAC_BP,
  CREDIT_GROWTH_BP, OUTPUT_GAP_BP (ids = the old stats `X_IDS` names; `stats.X_*` stay as aliases); they live in
  `stats.ind`, so `indicator`, `series`, the yearly history and the snapshot carry them. Old saves' "xind" loads into them.
- `DE.SLOTS` = 13: the labour match runs one working class per slot (6, 7, 8); later slots moved up by 2 (section 4).

## 3. Facade: `econ.gd` (instance lives at `colony.econ`)

```
const Econ = preload("res://sim/econ/econ.gd")
var econ = Econ.new()                         # unchartered; tick() is a no-op until charter()

econ.chartered() -> bool
econ.tick(sim, t: int) -> void                # call EVERY sim tick with the sim tick; runs slot (t % 750) when it is the
                                              # next due slot 0..12, else returns after one modulo (section 4)
econ.hour(sim) -> void                         # runs all 13 slots of one hour back to back (harness/tests; needs slot 0 due)
econ.run_next_slot(sim) -> int                 # runs only the next due slot (profilers); returns it
econ.charter(inp: Dictionary, t: int) -> String  # "" or a refusal reason; inp = charter input (section 3.1)
econ.apply_command(cmd: Dictionary, sim) -> String  # validates (CE.validate) and applies an econ_* command; "" or reason
econ.push_shock(kind: int, subject: int, mag_bp: int, days: int, cause: int) -> void   # from the colony (fire, storm, raid...)
econ.snapshot() -> Dictionary                  # read-only, rebuilt once per hour (section 6); never mutate it
econ.why(indicator_id: int) -> Array           # [{cause, pct_bp, evidence}], top 3 (delegates to stats.why)
econ.indicator(indicator_id: int) -> int       # current value of a DE.Ind (delegates to stats; U/treasury/rate are exact)
econ.to_dict() -> Dictionary                   # save (section 7)
econ.from_dict(d: Dictionary) -> void          # load; recasts ints itself; rebuilds derived caches + snapshot
econ.canonical() -> String                     # sorted-key JSON of to_dict()
econ.state_hash() -> int                       # hash(canonical())
econ.check_invariants() -> Array               # failure strings for I1-I3 (+ money limit); [] = OK
econ.debug_checks: bool                        # run check_invariants() every hour (tests/harness: true; game: false)
econ.inv_fail: int, econ.inv_first: String     # count + first failure since charter (not saved)

# Module instances (read their public API, never their private fields):
econ.ledger, econ.market, econ.households, econ.labor, econ.stats, econ.firms, econ.bank, econ.entry,
econ.zoning, econ.construction, econ.gov, econ.contracts, econ.news, econ.exchange, econ.currency, econ.fx, econ.officials
econ.apply_official(role: int, cmd: Dictionary) -> String   # an official issues a lever command (section 11)
econ.lever_owner(cmd: Dictionary) -> Dictionary # {} = the player holds this lever, else the role refusal dict (section 6)
econ.refusals: Array                           # view-only queue of role refusals for the UI (section 6)
# During a tick only: econ.sim (the Sim or the harness host; null otherwise) and econ.host() (= sim.colony).
econ.h: int, econ.world_seed: int, econ.difficulty: int, econ.charter_tick: int
```

### 3.1 Charter input (built by L1b's `Colony.econ_charter_input()`; harness: `host_stub.gd`)

```
{ "seed": int (world seed), "tick": int, "difficulty": int,
  "pop": int (citizens = colonists x SCALE), "beds": int (housing capacity),
  "stock": Array[int] (colony stock, Defs.RES_COUNT long), "reserve": Array[int] (keep-in-stock targets, RES_COUNT long),
  "buildings": Array of {"id": int, "kind": String, "workers": int, "cap": int, "done": bool} }
```

Before calling the modules the facade adds two derived keys to its copy: `"pub_jobs"`: Array of `[bldg_id, sector_index
(-1 = not in DE.SECTORS), lab, skl, pro]` (finished buildings with workers, id order; workers split by the sector's
`cls_bp`, largest remainder) and `"jobs_cls"`: `[lab, skl, pro]` totals.

Charter [model 11.1], in this order (all inside `charter()`; L1 code calls each module's `charter_init(inp)`):
1. Currency (`currency.generate(seed)`), prices (`market.charter_init`: `DE.base_prices()` = valued recipes, labour + materials + 20 %).
2. Households split pop into classes (OWN = 2 %), set `lf`, convert building workers into public jobs (`gov.charter_init`).
3. Mint (`ledger.charter_grant`, tag CHARTER): GOV = 60 days of public payroll; OWN = 40 days of tier 1-3 needs for the whole pop x 2;
   each working class = 5 days of subsistence for its members. Bank equity starts at 0. Reserve targets from `inp.reserve`.
4. `news.log(CHARTER, 0, CHARTER, 0)`; snapshot built; `phase_next = 0` (the first hour starts at the next `t % 750 == 0`).

### 3.1a Citizens charter: the handover (lane charter-handover)

In a citizens world (`colony.cit_host != null`) `econ_charter_input()` adds, and nowhere else:

```
"households": Array of {"hid": int, "members": int, "claims": Array[int] (RES_COUNT; claims + market escrow)},
"public_stock": Array[int] (citizens `pub`, RES_COUNT long),
"buildings"[i]."own": int (owning household id; 0 = public)
```

The facade's `_derive_jobs` then splits rows: `own > 0` rows go to `"firm_jobs"` (`[bid, si, lab, skl, pro, own]`),
the rest stay in `"pub_jobs"`/`"jobs_cls"`; `"jobs_all"` (both) is what households uses to size the labour force, so
nobody who had a job starts unemployed. After the normal charter steps 1-4, `_handover(x, t)`:
1. Values every household claim at `market.prices` (`DE.good_of_res`) and mints that value (`charter_grant`, CHARTER)
   to the HH classes by population share (largest remainder). Goods stay in the colony store; the citizens ledger
   folds every claim into `pub` (CITIZENS_CONTRACT 4.4), so value is conserved: goods to the town, money to the families.
2. Each `firm_jobs` row becomes a firm, as privatize does: `firms.create(kind, -1, ACC_HH + OWN)`, `activate(fid, lvl)`
   with the smallest level whose jobs cover the row, working capital `sector_wage x max(w, jobs) x PRIV_WORKING_DAYS`
   minted and booked with `note_capital`. Its workers move from the GOV pool to the firm (`em_work`/`workers_c`,
   capped by what GOV holds) at the class wage (`labor.wage(c)`, the 3.2 multiples).
3. Records `econ.cit_hand = {claims_value, capital, goods[RES], rows: [[bid, fid, owner_hid, serial]], tick}`.
   Reads: `econ.firm_of_building(bid) -> fid or -1`, `econ.handover_firms() -> [[bid, fid, owner_hid]]`
   (rows whose firm is dead or reused, by serial, are skipped).
4. (Lane econ-balance) Trims the state to the public posts its people fill (`_trim_public`): for each working class
   the GOV `em_want` drops to what GOV still employs after step 2, and the excess comes off `gov.pub_jobs` rows from
   the last row back, the camp crew (sector < 0) first, then the rest; a row trimmed to 0 stays (its building keeps
   its name on the page). Without it the camp crew kept its pre-handover posts (130 LAB wanted, 24 held in the seed-7
   town), and those permanent vacancies won the vacancy-weighted match every day, draining the family firms to the
   state. Later `set_jobs` commands and the pay freeze (`_pub_posts`) work on the trimmed rows as before.
5. (Lane econ-balance) From then on the state gives way to the family firms (`gov._cit_yield`, run by `_pub_posts`
   each day): when the firms' class-c posts still open after the day's match exceed the class's unemployed, GOV
   lowers its class-c `em_want` (laying off, cause POLICY) by that excess, at most `PUB_YIELD_BP` (10 %) of its
   headcount a day and at least 1, never below `PUB_KEEP_BP` (half) of its posts (`_pub_auth`, the trimmed rows).
   Public headcount never quits (`QUIT_BP` of a few dozen workers truncates to 0), so without it the skilled class
   stayed in the state (54 of 59 in the seed-7 town) and the mill and the bakery (half skilled) could not hire.
   `pub_jobs` rows are not changed, so a pay raise re-posts them (one day of re-hiring a quarter at most).

After the handover the state trading office (model 3.5, `gov._state_office`) never undercuts the families' firms
(3.5a): for a good that a producing firm makes (`firms.producers(si) > 0`: ACTIVE, DISTRESS or MOTHBALL), the office
keeps at most the demand the firms leave unmet on offer, `gov.cit_unmet(e, g)` = a day's demand (sum of
`market.dem_cat` over every category but GOV, or today's `dcat_d` so far when larger) less the firms' units on offer
and their planned output for a day (`firms.sector_rate_h(si) x 24`), and takes the rest of its offer back into colony
storage. The trim runs on every daily slice, whichever branch follows (refill to reserve, in the band, or selling), so an
offer left from an earlier day never stays above today's unmet demand. (The first cut, `mulbp(sales_ema, short_bp)`, starved the market: sales are capped by what is on offer, so
with the firms still unstaffed right after the charter it was 0 and nothing sold at all.) Sales split pro rata by units on offer, so the public stockpile (reserve 0 for every
non-meal good) took most of every sale and its cover sank the price: farms, the mill, woodcutters, the quarry, the
sawmill, the mason and the weaver mothballed. Goods no firm makes, shortages (bids, tenders) and every non-citizens
world (`econ.cit_hand` empty) keep the 3.5 office unchanged. Neither rule adds saved state.

Unchartered and non-citizens worlds never see these keys, so their saves and hashes are unchanged.

### 3.2 Host API (L1b adds these to `colony.gd`; `host_stub.gd` implements the same)

```
econ_charter_input() -> Dictionary             # section 3.1
econ_stock(r: int) -> int                      # colony stock of Defs resource r
econ_remove(r: int, n: int) -> int             # take up to n out of storage, returns taken
econ_add(r: int, n: int) -> int                # put up to n into storage (room permitting), returns added
```

v0.2.4 LV-C level hooks (optional: the econ reaches each through `has_method`; `kind` is a Levels / Defs kind,
`DE.level_kind(si)`, e.g. housing -> "house"; `cell` is a tile key, a 3x3 lot's NW tile once zones are painted):

```
econ_may_found(kind: String) -> bool           # may companies found this DE.SECTORS kind here (no hook: yes). The map says no
                                               # to electronics_plant and alloy_foundry outside a sandbox: the town builds them
econ_level_max(kind: String) -> int            # highest level research allows now (0 = even L1 locked; no ladder: 1)
econ_desirability(cell: int, kind := "house", lv := 1) -> Dictionary   # LevelsGrowth {score, need, block, parts} of
                                               # the building on cell, else lot_desirability(kind, lv) for an empty lot
econ_place(kind: String, cell: int, owner_acct: int, lvl := 1) -> int  # founding done: a finished building at lvl
                                               # (L1 at the lot's road-side corner; L2+ fills the lot); a vacant asset
                                               # already there is re-let (ab erased, owner changes). Returns the id (0 = none)
econ_upgrade_begin(cell: int, owner_acct: int, to: int) -> void   # expansion posted: scaffolding ("eup" = to)
econ_upgrade_end(cell: int, done: bool) -> bool                   # done: the building is level `to`; else unchanged; never lowers a level; false: done, but there was no room left for the bigger lot
econ_abandon(cell: int, cause: int) -> void    # firm closed / homes empty: dark, no workers, lot stays claimed ("ab")
econ_demolish(cell: int, cause: int) -> void   # decayed vacant asset: removed, no refund (no money moves)
econ_beds() -> int                             # beds of finished, not abandoned homes x ECON_SCALE (public + private)
econ_lot_free(cell: int) -> bool               # zoning: the nine tiles of the lot at cell are open, unbuilt ground
```

Building keys these write (saved with the building, colony.gd): `eo` (econ owner account; `own` stays the citizens
household), `eup` (expansion target level; never `up`, which colonists haul for), `ab` (econ day it was abandoned) and
`abandoned` (true; LevelsGrowth blocks on it). `set_workers` never staffs an `eo` building with colonists.

How the economy uses them (v0.2.4 LV-C):
- Costs: a sector with a level ladder (`DE.level_kind`) builds for `build_h x BUILD_H_MULT x work weight`, the work
  weight being `Levels.work(kind, L) / Levels.work(kind, 1)` to found at L or the sum of `Levels.step_work` for an
  upgrade; its materials (MAT_VALUE_BP of that labour value) split by `Levels.cost` / `Levels.upgrade_cost`, each
  resource weighted at its base price. Sectors without a ladder keep `DE.level_mult_bp` and their zone's MAT_SPLIT.
- Projects: optional `lv` (target level, when above 1) and `x` (1 = expansion of the standing building). Posting an
  expansion calls `econ_upgrade_begin`; finishing it `econ_upgrade_end(cell, true)`, cancelling it `(cell, false)`; a
  founding project's end calls `econ_place(level kind, cell, owner, lv)`.
- Growth: new firms start at most at `econ_level_max`; a firm on a real site expands to lv + 1 only if lv + 1 <=
  `econ_level_max` and `econ_desirability` has no block and score >= need. Held back by no road / no power / few
  services / low land value, it gets one FIRM_EXPAND story a quarter with a == b ("cannot grow past level"). A housing
  firm expands only when crowded (every bed let).
- Tenants (`firms.levels_day`, slot 10 before the households' close): the town's people fill the housing firms'
  beds first (`beds_at(L) = Levels.beds(house, L) x DE.BED_SCALE`), best lot first, the state's homes the rest
  (`firms.occ`: fid -> [tenants, days empty], saved when set). Firms with no map site add their beds to migration room
  (`households.beds_x`, saved when set). EMPTY_D (6) days with no tenants: bankrupt with cause VACANT.
- A built firm's bankruptcy calls `econ_abandon`; its vacant entry is `[si, cell, level, day empty]` (old 3-field
  entries count from the load). Entry buying it back calls `econ_place` (re-let). Not re-let in DECAY_D (60) days, or
  pushed out past VACANT_MAX, it is pulled down: `econ_demolish`, zoning released, a DEMOLISHED story (subject = cell,
  a = sector, b = level). No money moves on abandonment or demolition (the asset was written off at the bankruptcy).

## 4. Schedule [model 4.1]

`tick(sim, t)` runs slot `s = t % 750` when `s == phase_next` (0..`DE.SLOTS` - 1 = 0..12); after slot 12, `h += 1`. Flags for the hour being run:
`D` = day_end, `Q` = quarter_end, `Y` = year_end; `d = h / 24`, `q = h / 72`, `y = h / 288`. Calls run in exactly this order,
one slot per sim tick so the day-end work never lands on a single tick (budget: <= 1 ms per econ hour on average, <= 0.5 ms
in any one tick, 200 firms / 50k pop; `tests/test_econ_market.gd` times every slot):

| Slot (tick in hour) | Calls |
|---|---|
| 0 | `econ._drain_shocks()` (-> `firms.apply_shock`, `news.log`) ; `firms.refresh_capacity(h)` ; `freight.hour(h)` (offers slots at h % 24 == 0) |
| 1 | `firms.produce_hour(h)` |
| 2 | `market.clear_b2b_hour(h)` (firm inputs, construction, gov, export orders; raw -> final chain order) |
| 3 | `households.consume_hour(h)` (needs waterfall; clears consumer goods for all classes at once) |
| 4 | `construction.work_hour(h)` ; if D: `officials.day(d)` ; if Q: `officials.quarter(q)`, `bank.quarter_meeting(q)` |
| 5 | if D: `firms.pay_day(d)`, `gov.day_payroll_tax(d)` ; always `firms.daily_slice(h % 24)` ; if Q: `entry.quarter(q)` |
| 6, 7, 8 | if D: `labor.match_class(d, c)` for working class c = slot - 6 (classes in order; `labor.match_day(d)` = all three back to back) |
| 9 | if D: `freight.day_close(d)`, `market.update_prices_day(d)`, `freight.after_prices(d)` (v023-freight2) |
| 10 | if D: `households.day_close(d)`, `contracts.day(d)` ; if Q: `contracts.quarter(q)` |
| 11 | if D: `bank.day_close(d)`, `gov.day_close(d)`, `exchange.day(d)`, `fx.day(d)` ; if Q: `firms.quarter_close(q)`, `exchange.quarter(q)` ; if Y: `stats.year_close(y)` |
| 12 | always `stats.hour_close(h)`, `news.scan_hour(h)` ; if D: `notables.day(d)` (5.1) ; then L1: ledger flow roll (D/Q/Y), invariants (debug), snapshot rebuild, `h += 1` |

## 5. Module APIs (binding signatures; `e` = `econ()`)

Every module also has: `reset()`, `charter_init(inp: Dictionary)`, `to_dict() -> Dictionary`, `from_dict(d: Dictionary)`,
`snapshot_part() -> Dictionary`. Phase hooks above take the int shown and return nothing.

```
# ledger.gd (L1). acct ids (always use the DE constants): ACC_GOV 0, ACC_BANK 1, ACC_HH + cls (2..5), ACC_EXCH 6,
# ACC_FOREIGN 7, ACC_FX + k (8..15), ACC_OFFICIAL + role (16..47), ACC_FIRM + fid (48..)
ledger.bal(acct) -> int ; ledger.loan(acct) -> int ; ledger.firm_acct(fid) -> int
ledger.transfer(from, to, amt, tag, cause) -> int      # moves exactly amt >= 0 (balance may go negative), returns amt
ledger.settle(buyers, pay, sellers, recv, tag, cause, tags = [], causes = [])   # one cleared good: = transfer() pair by pair in account order (journal: one DE.ACC_BATCH entry)
ledger.pay_upto(from, to, amt, tag, cause) -> int      # moves min(amt, max(0, bal(from))), returns moved
ledger.lend(borrower, amt, cause) -> int               # MINT: bal += amt, loan += amt (tag LEND)
ledger.repay(borrower, amt, cause) -> int              # BURN: moves min(amt, loan, max(0,bal)); bal -= x, loan -= x (tag REPAY)
ledger.write_off(borrower, amt, cause) -> int          # loan -= x, bank loss += x; money stays where it is (tag WRITE_OFF)
ledger.charter_grant(to, amt, cause) -> int            # MINT, once at charter (tag CHARTER)
ledger.open_firm(fid) -> int ; ledger.close_firm(fid) -> bool   # close needs bal == 0 and loan == 0
ledger.flow(tag, period) -> int                        # period DE.PER_DAY/PER_PREV_DAY/PER_QUARTER/PER_PREV_QUARTER/PER_YEAR/PER_PREV_YEAR
ledger.money_supply() -> int ; ledger.loans_total() -> int ; ledger.charter_total ; ledger.written_off_total
ledger.check() -> Array                                 # I1 failures
# market.gd (L2)
market.price(g) -> int                                  # mills/unit
market.order(buyer_acct, g, qty, cat) -> int            # units bought now (cat DE.CAT_*); buyer pays seller(s) via ledger
market.supply_add(seller_acct, g, qty) -> void          # consign units: they stay on offer (seller's property) until sold or withdrawn
market.supply(g) -> int ; market.offered(seller_acct, g) -> int   # units on offer: all sellers / one seller
# Freight (lane v023-freight1, round 1: market side only, no money moves). DE.FREIGHT = 21, the 22nd good (service,
# chain 3): line slots of DE.FREIGHT_SLOT = 20 crates, never stock. order/bid/supply_add refuse it. One national daily
# price per player; ref_cost[FREIGHT] = crew slot + fuel/wear (or freight_cost) is a HARD floor (no GUARD_LO); the
# quote holds (no move, no news) while nobody has ever offered or wanted a slot. DE.good_shown(g): false for freight
# only while DE.FREIGHT_SHOWN is false; it is true since v023-freightui (the Freight page ships, every screen lists it).
market.freight_price() -> int                           # mills per slot (national)
Market.freight_slots(crates) -> int                     # static: whole slots, rounded up
Market.freight_crew_slot(w_lab) -> int                  # static: crew share of a slot at today's labour wage
market.freight_cost_set(mills)                          # the fleet's real cost per slot (round 2); 0 = the DE guess
market.freight_line_quote(unit_cost, margin_bp) -> int  # a line's own price: cost x (1 + margin), never above national
market.freight_offer(seller_acct, slots)                # today's free slots on offer (expire at the day close)
market.freight_want(slots, cat)                         # a real order wanted slots (demand; unbooked = unmet)
market.freight_book(seller_acct, slots, cat) -> int     # takes up to slots from that line's offer; caller moves money
# Freight round 2 (lane v023-freight2, `freight.gd`, money moves). Carrier companies are owned by named families (never
# listed on the exchange, Question E); lines are company lines or town lines (co -1). Every account is a reserved firm
# fid (firms.reserve_acct(): opened, never on the free list): the escrow, each company, each family wallet. A booking
# pays line quote x slots into escrow (Tag.MISC, a holding move); delivery pays the carrier (company or GOV) under
# the buyer category's sale tag (SALE_B2B / SALE_GOV / SALE_CONSUMER; town lines: STATE_SALE). Day close (before the price
# move): unlinked lines (ext -1) settle their bookings; every line in service pays crew (labour wage, Tag.WAGE to the
# labourers), fuel (town fuel scarcity, to GOV) and port dues when public; wear is non-cash (book value falls); companies
# book P&L, pay profit tax at the profit rate and dividends (dividend tax at the income rate) to their family; unpaid
# bills owe (crew first); FREIGHT_LATE_DAYS late days in a row = bankrupt: creditors first, open bookings refunded,
# loaded goods still delivered (paid to the town), lines become town lines at once (Question F), the rest to the family.
# Family heads age out; heir or (FREIGHT_NO_HEIR_BP) no heir = estate to the town. The cap (Transport minister lever)
# clamps the national price after each daily move; signed bookings keep their price. A town line under a binding cap
# pauses unless loss cover is on (Question D). One national price, lines may sell cheaper (Question A).
freight.found(kind, cause) -> int ; freight.add_line(co, kind, trips, tiles, pub, ext = -1) -> int ; freight.retire_line(ln)
freight.book(buyer_acct, slots, cat, cause) -> int      # slots booked across lines in service (cheapest first); paid to escrow
freight.load(id) -> bool ; freight.deliver(id) -> bool ; freight.refund(id) -> bool   # round 3: transport drives these for linked lines (ext >= 0)
freight.book_line(buyer, ln, slots, cat, cause = TRADE) -> int   # round 3: one trip on one line: booking id, -1 - WHY_*, or BOOK_NO_CASH (-100); own town line skips the price check
freight.cancel(id) -> bool ; freight.sailed(ln) ; freight.leg_fuel(ln) -> int   # cancel refunds SIGNED or LOADED (lost / turned back); sailed counts ln_legs (saved "ln_legs"), billed at the day close for linked lines
freight.quote(ln) / unit_cost(ln) / why(ln) (WHY_OK/CAP/COST/COVER/GONE) / ceiling() / cap_binding() / escrow_due() / fuel_price()
freight.set_cap(n, cause) -> String ; freight.set_cover(on, cause) -> String ; freight.value_of(co) -> int ; freight.buyout_price(co) -> int (pure: what nationalize pays now)
freight.nationalize(co, cause) -> String                # fair value + FREIGHT_NAT_PREMIUM_BP to the family; company cash to GOV
#   after owed crew wages (paid first). Refused unless the treasury + that net cash covers the price (never below zero).
freight.privatize(ln, cause) -> String                  # a new family company buys the town line at book value
#   (ln_value; a line bought with goods can be worth more than a new vessel). The owners' households must fund
#   max(DE.FV_VALUE, ln_value) + working capital, else "No family can afford ..." and nothing moves; no account < 0.
# v023-freight4 (families found companies where freight waits; transport calls these inside the sim tick):
freight.port_unmet(port, slots) ; freight.unmet_run(port) -> int   # slots that could not sail today; day closes in a row with some
freight.crew_set(ln, heads) ; freight.crew_of(ln) -> int           # hired crew on a linked line (-1 = abstract DE.FV_CREW is paid)
freight.found_ok(port, ln) -> bool                      # run >= FREIGHT_FOUND_RUN, under FREIGHT_FOUND_MAX / _GAP_DAYS, price pays the floor
freight.goods_price(res) / vessel_price(cost) -> int    # a vessel's Defs cost at the national prices (mills)
freight.found_need(kind, price) -> int                  # price + FREIGHT_FOUND_WAGE_DAYS of crew wages
freight.found_at(port, pkind, kind, need, cause) -> int # richest family wallet (else owners' households) pays need; company or -1
freight.pay_vessel(co, town_m, imp_m)                   # the company pays the goods (town store -> GOV, imports -> FOREIGN), up to its cash
freight.add_line(co, kind, trips, tiles, pub, ext, paid) # paid >= 0: the vessel is already paid for; ln_value = paid
freight.port_of(co) -> int                              # the port it was founded at (-1 = none)
freight.check() -> Array                                # F1 escrow == open bookings, F2 no company/family cash < 0
market.withdraw(seller_acct, g, qty) -> int             # take back up to qty unsold units; returns units taken back
market.bid(buyer_acct, g, qty, cat) -> void             # queue a B2B bid (inputs, construction, gov, export) for slot 2
market.take_filled(buyer_acct, g) -> int                # units delivered by cleared bids since the last call (clears the entry); what a site does not need goes back in for the work
market.consumer_price(g) -> int ; market.sales_tax_bp() -> int   # price x (1 + retail margin + sales tax) ; the tax rate
market.why_price(g) -> Array ; market.price_ago(g, days_ago) -> int   # top causes of g's last moves ; closing price days ago
market.clear_b2b_hour(h) ; market.update_prices_day(d)
# cat DE.CAT_CONSTRUCTION is tagged CAPEX (investment in GDP); a builder that bills CONSTRUCTION buys its materials as CAT_INPUT.
# DE.units_per_worker_day(si) scales recipe-derived output by DE.RECIPE_UPD_SCALE_BP (2500); DE.base_prices uses it (= charter prices).
# households.gd (L2): pop/lf/emp/unemp per class; deposits = ledger HH accounts
households.pop(c) -> int ; households.lf(c) -> int ; households.emp(c) -> int ; households.pop_total() -> int
households.consume_hour(h) ; households.day_close(d)
# labor.gd (L2)
labor.wage(c) -> int (mills/day market wage) ; labor.match_class(d, c) (slots 6-8) ; labor.match_day(d) (all classes)
labor.post(acct, c, want, wage, cause) -> void          # employer wants `want` class-c workers at `wage` (0 = market); fewer than employed lays off now under `cause`
labor.release(acct, cause) -> void                      # lay everyone at acct off (a firm closing)
labor.workers_at(acct, c) -> int ; labor.wanted_at(acct, c) -> int ; labor.offered_wage(acct, c) -> int ; labor.vacancies(c) -> int
# stats.gd (L2)
stats.indicator(id) -> int ; stats.why(id) -> Array ; stats.series(id) -> Array (yearly) ; stats.hour_close(h) ; stats.year_close(y)
# firms.gd (L3): SoA, fid = array index, free-list reuse; never a Dictionary keyed by fid
firms.create(kind: String, cell: int, owner_pool: int) -> int   # fid (or -1); opens the ledger account
firms.workers(fid, c) -> int ; firms.diagnose(fid) -> int (DE.Cause) ; firms.active_ids() -> PackedInt32Array
firms.count() -> int (alive) ; firms.status_of(fid) -> int (DE.FS_*)
firms.apply_shock(kind, subject, mag_bp, days, cause) ; firms.refresh_capacity(h) ; firms.produce_hour(h)
firms.daily_slice(slot) ; firms.pay_day(d) ; firms.quarter_close(q)
# Read-only SoA fields other files may read: n (high-water), status[], kind[] (DE.SECTORS index), level[],
# inv_out[], inv_in[] (flat fid * DE.MAX_INPUTS + k), workers_c[] (flat fid * 4 + c). Cash/debt: ledger.
# bank.gd (L3)
bank.rate_bp() -> int ; bank.set_rate(bp) ; bank.set_rate_auto(on) ; bank.lend_to(acct, amt, cause) -> int
bank.loans_firm() -> int ; bank.loans_gov() -> int ; bank.quarter_meeting(q) ; bank.day_close(d)
# entry.gd (L3)
entry.quarter(q)
# zoning.gd (L3)
zoning.paint(x, y, x2, y2, z) ; zoning.zone_at(x, y) -> int (DE.Z_*)
# construction.gd (L3)
construction.post(owner_acct, kind: String, cell: int, work_hours: int, materials: Array) -> int (pid)
construction.capacity_h() -> int ; construction.status(pid) -> Dictionary ; construction.approve(pid, yes) ; construction.work_hour(h)
# government.gd (L4)
gov.pay(to_acct, amt, tag, cause) -> int ; gov.collect(from_acct, amt, tag, cause) -> int ; gov.revenue(tag) -> int (this year)
gov.state_stock_sell(g, qty) -> int ; gov.state_stock_buy(g, qty) -> int
gov.set_tax(which: String, cls: int, bp) ; gov.set_benefit(n) ; gov.set_min_wage(n) ; gov.set_pub_wage(cls, n)
gov.set_jobs(bldg, n) ; gov.set_reserve(r, n) ; gov.auto_reserve(r) ; gov.set_subsidy(g, bp) ; gov.privatize(bldg) -> String ; gov.nationalize(fid) -> String
gov.day_payroll_tax(d) ; gov.day_close(d)
# contracts.gd (L4)
contracts.post(spec: Dictionary) -> int (cid) ; contracts.bids(cid) -> Array ; contracts.award(cid, fid) -> String
contracts.cancel(cid) ; contracts.set_auto_award(on, mode) ; contracts.day(d) ; contracts.quarter(q)
# news.gd (L4)
news.log(kind, subject, cause, mag_bp, a = 0, b = 0) -> void    # everyone, at the moment it happens
news.since(seq) -> Array ; news.seq() -> int ; news.headlines(n) -> Array ; news.scan_hour(h)
# exchange.gd (L5)
exchange.open() -> bool ; exchange.stock(fid) -> Dictionary ; exchange.explain_move(fid) -> Array
exchange.buy_shares(fid, n) -> String ; exchange.sell_shares(fid, n) -> String ; exchange.set_directive(fid, d) -> String
exchange.day(d) ; exchange.quarter(q)
# currency.gd (L5)
currency.generate(seed) ; currency.name() -> String ; currency.symbol() -> String ; currency.format(mills) -> String
# fx.gd (L5, stage 6)
fx.rate_bp(other: String) -> int ; fx.day(d)
# officials.gd (L7) - role = index into DE.ROLE_IDS
officials.owner_role(cmd) -> int (-1 = the player) ; officials.filled(role) -> bool ; officials.candidates(role) -> Array
officials.official_name(role) -> String ("" when vacant)
officials.hire(role, cand) -> String ; officials.fire(role) -> String ; officials.investigate(role) -> String
officials.day(d) ; officials.quarter(q)
# government.gd also gives L7: gov.public_payroll_day() -> int (mills/day of public jobs at pub_wage; used by the charter)
```

Section 14 changes made here (raised to the lead): `Econ.tick(sim, t)` takes the sim tick (not `h`) so the facade can
slice; `Gov.revenue(tag, amt)` became `gov.collect(from, amt, tag, cause)` (money moves need a payer) plus `gov.revenue(tag)` (read).

### 5.1 Notable people (`notables.gd`, lane notable)

Everyone starts unnamed; a colonist earns a name only through a cause in the sim. Runs once per econ day, last of the
day-end calls in slot 12. Recognition only: it moves no money, goods, jobs or ownership, and nothing reads it to decide
anything. State: `notables.recs`, one dictionary of ints per person, and `notables.big`, the 5 biggest companies' serials
and the day each run began, both saved and hashed; no RNG state, no dictionary order.

**Which companies count.** Private (government stake under 50 %), running or in distress. The 5 biggest by book equity,
then workers, then the lowest id, once the colony has at least 10 private companies, and only with 10 workers or more.
A company that was among them yesterday keeps its place until one more than 10 % bigger passes it (no daily swaps), and
it must stay among them for 6 days in a row (half a year) before its person earns a name: one good order is no big
figure. Any company listed on the exchange counts at once.

**Which person stands behind a company** (the owners' pool holds the money, so this is the whole link):
1. A company that began as a family's own workplace (`econ.cit_hand`, 3.1a): the family that owns that building today.
   They are called its owner, and the private share of its equity counts as theirs.
2. Any other company: on the day it first counts by the rule above, the wealthiest family that neither owns nor runs a
   company, has no living member who already lost one, and has a grown-up free for it, is asked to run it. Wealth = the
   family's property; ties go to the lowest household id. The words are
   "asked to run X for its owners", never "owner" or "founder", and nothing of it counts as their worth.

In that family: an adult (an elder only when there is no free adult, never a child) with the highest skill for the
company's trade, then the most days at it, then the lowest agent id. The choice is stored and never made again until they
die, the company ends, the state takes all of it, or (rule 1) the building passes to another family. After a death the
same family is asked first.

**Rich.** Families in order of worth that together fill 1 % of the citizens, only while that is at least 10 people (about
1,000 citizens), and strictly richer than the first family left out. They stay while inside the top 2 %. The family's
oldest grown-up is named. Worth = finished buildings at their material cost at today's prices + the private share of an
owned company's equity.

**After a fall** they keep the name: FORMER (lost the company, or no longer among the richest), RUINED (bankrupt with under
25 % of their peak worth left), DEAD (final). At most 12 on the live list: heads of the biggest companies, heroes and
leaders first, then by worth, then the lowest id. A full list only takes someone richer than its poorest. 72 records are
kept; the longest dead go first, then the longest fallen.

API: `live()`, `past()`, `of(aid)` ({} = not notable), `name_of(r)`, `title_of(r)`, `story(r)` = `[[econ day, sentence]]`,
`r.w` worth now, `r.pk` peak, `r.ws` one sample per quarter (mills). News: `NewsKind.NOTABLE`, words from `news_text(a, b)`.
Hooks: `recognise(aid, Ev.HERO | Ev.LEADER)` from inside a sim tick, `release(aid)` when they stand down.

**Next step, not built: notable people as official candidates.** `officials.gd` makes its shortlist from generated people.
To add notables: when a shortlist is drawn, offer at most one person from `live()` who holds no office, picked by the role's
trade against `r.sk` (then worth, then the lowest id), and take the candidate's name from `name_of(r)` and the skill from
the colonist's own level (`cit.sk.level(aid, skill)`), not from the roll. Save the agent id on the official, so a death or
an emptied household also ends the office. `Ev` needs one more value at its end for "was appointed".

Not covered: worlds without citizen households (nobody real to name) and freight companies' founding families.

## 6. Commands [model 14] (`commands_econ.gd`)

All `{"type": "econ_<name>", "tick": t, ...}`. `CE.<name>(t, ...)` builds one; `CE.validate(cmd) -> String` checks shape and
ranges ("" = OK); `CE.normalize(cmd)` recasts int fields after JSON (so L1b needs no cast-list edit). The facade's
`apply_command` validates, then calls the owning module; module-level refusals (unknown fid, no money) come back as a String.

| type | fields (units) | validator | handled by |
|---|---|---|---|
| `econ_charter` | - | not chartered | facade (`host.econ_charter_input()`) |
| `econ_set_tax` | `which` in income/profit/sales/land, `cls` -1 or 0..3, `bp` | 0..cap (6000/5000/3000/500) | `gov.set_tax` |
| `econ_set_rate` | `bp` | 0..5000 | `bank.set_rate` |
| `econ_set_rate_auto` | `on` bool | - | `bank.set_rate_auto` |
| `econ_set_benefit` | `n` mills/day per unemployed | 0..DE.MAX_DAILY_MONEY | `gov.set_benefit` |
| `econ_set_min_wage` | `n` mills/day (0 = off) | 0..DE.MAX_DAILY_MONEY | `gov.set_min_wage` |
| `econ_set_pub_wage` | `cls` 0..2, `n` mills/day | 0..DE.MAX_DAILY_MONEY | `gov.set_pub_wage` |
| `econ_set_jobs` | `bldg` id, `n` jobs | n >= 0 | `gov.set_jobs` |
| `econ_zone_paint` | `x, y, x2, y2` tiles, `z` DE.Z_* | z valid, area <= DE.ZONE_PAINT_MAX | `zoning.paint` |
| `econ_district_paint` | `x, y, x2, y2` tiles, `on` bool | area <= DE.ZONE_PAINT_MAX, painting needs level 6 and at most DE.DISTRICT_MAX tiles in total | `zoning.paint_district` |
| `econ_approve_project` | `pid`, `yes` bool | pid >= 0 | `construction.approve` |
| `econ_post_contract` | `spec` Dictionary (L4 defines keys; must have `kind`, `budget` mills) | spec is a Dictionary with both | `contracts.post` |
| `econ_award` | `cid`, `fid` | both >= 0 | `contracts.award` |
| `econ_auto_award` | `on` bool, `mode` "cheapest"/"best_value" | mode valid | `contracts.set_auto_award` |
| `econ_cancel_contract` | `cid` | >= 0 | `contracts.cancel` |
| `econ_privatize` | `bldg` | >= 0 | `gov.privatize` |
| `econ_nationalize` | `fid` | >= 0 | `gov.nationalize` |
| `econ_buy_shares` / `econ_sell_shares` | `fid`, `n` shares | n > 0 | `exchange.buy_shares` / `sell_shares` |
| `econ_set_directive` | `fid`, `d` Dictionary (L5 defines) | Dictionary | `exchange.set_directive` |
| `econ_set_reserve` | `good` Defs res id String, `n` units | known res, n >= 0; n -1 = automatic again | `gov.set_reserve`, `gov.auto_reserve` |
| `econ_set_subsidy` | `good` DE good id String, `bp` | known good, 0..5000 | `gov.set_subsidy` |
| `econ_hire_official` | `role` DE.ROLE_IDS id, `cand` candidate id | known role, cand >= 0 | `officials.hire` |
| `econ_fire_official` | `role` | known role | `officials.fire` (control returns to the player at once) |
| `econ_investigate` | `role` | known role | `officials.investigate` |
| `econ_set_freight_cap` | `n` mills/slot (0 = no cap) | 0..DE.FREIGHT_CAP_MAX | `freight.set_cap` (Transport minister's lever) |
| `econ_freight_cover` | `on` bool | bool | `freight.set_cover` (Transport role lever; the minister never pulls it) |
| `econ_freight_nationalize` | `co` company id | 0..2^30 | `freight.nationalize` (player only) |
| `econ_freight_privatize` | `line` town line id | 0..2^30 | `freight.privatize` (player only) |

**Lever ownership.** Before dispatch, `apply_command` asks `officials.owner_role(cmd)`. If a filled role owns the
command (DE.ROLES `cmds`, narrowed by `goods`) and the command does not carry `"by": <that role index>`, it is refused:
"The <role name> runs this. Fire them to take control back." Officials issue commands only through
`econ.apply_official(role, cmd)`, which sets `cmd.by = role` and takes the same validate + dispatch path, so every lever
has one code path whoever pulls it. The three officials commands themselves are always the player's.

**Refusals carry the role (never a dead end).** Owen can take control back any time, so a refusal is structured:
- `econ.lever_owner(cmd) -> Dictionary` (read-only, UI calls it BEFORE enqueuing): `{}` when the player holds the lever,
  else `{"role": int, "role_id": String, "role_name": String, "official": String (name), "reason": String}`.
  The UI shows "Run by <official>. Take back control?" and on yes enqueues `CE.fire_official(t, role_id)` and then the
  player's command at the same tick (the queue keeps order, so the fire lands first).
- If a role-owned command still arrives (queued before a hire), `apply_command` returns the reason String (for
  `sim.event`) AND appends the same dict plus `"cmd": cmd` to `econ.refusals` (view-only like `Sim.events`: not saved,
  not hashed, never read by sim logic; the UI drains it and offers the same one-click take-back).

## 7. Save [model 11.2]

`colony.to_dict()["econ"] = econ.to_dict()`; absent = unchartered. Shape (each module key belongs to its lane):

```
{ "v": 1, "chartered": bool, "h": int, "phase_next": int, "seed": int, "difficulty": int, "charter_tick": int,
  "shocks": [[kind, subject, mag_bp, days, cause], ...],
  "ledger": {...}, "market": {...}, "hh": {...}, "labor": {...}, "stats": {...}, "firms": {...}, "bank": {...},
  "entry": {...}, "zoning": {...}, "construction": {...}, "gov": {...}, "contracts": {...}, "news": {...},
  "exch": {...}, "cur": {...}, "fx": {...}, "officials": {...} }
```

Market key `"fc"` (lane v023-freight1): `market.freight_cost`, 0 when absent. Forward-only upgrade: a chartered save
whose market `price` has DE.G_V1 = 21 entries (from before freight) loads with every good-indexed array padded (old
ids keep their slots: goods are appended), the price ring `ph` re-laid from rows of 21 to rows of 22, and freight
opened at its base quote (1500 mills/slot, floor 1250) with that quote written into every recorded close. No old
trip is billed. Unchartered saves have no "econ" key and load unchanged.
Optional key `"cit"`: `econ.cit_hand` (3.1a), written only after a citizens charter; absent = `{}`.
Optional key `"freight"` (lane v023-freight2): `freight.to_dict()`, written only once freight is used (a company, a line,
a cap or cover); absent = pristine, so older saves and carrier-less worlds save, hash and load exactly as before.
Inside it: `cap, cover, esc, next_bk, fleet_cost` and every per-company / family / line / booking array (`_ARR`), plus
optional int->int maps saved as flat `[key, value, ...]` in ascending key order, each written only when non-empty:
`hand` (hired crew per line), `pu` / `ps` (unmet slots today / run per port), `cpt` / `cpk` (a company's founding port
and its kind), `fol` (each port's last founding day); `fon` (foundings so far) only when > 0.
Optional key `"notables"` (5.1): written only once somebody is recognised; absent = nobody yet, and the next day end applies
the rules, so older saves load and hash as before.
Forward-only (Question G): no old trip is ever billed.
Packed arrays are saved as plain Arrays (`F.unpack`) and rebuilt with `F.pack`. Rings are saved as arrays plus a head index.
No derived caches are saved (snapshot, indicators, why); I13 checks load -> hash == saved hash.
The state hash covers econ through `colony.canonical()` once L1b adds the key.

## 8. Snapshot for the UI (`econ.snapshot()`, rebuilt after slot 12 and after charter/load)

```
{ "chartered": bool, "h": int, "day": int, "quarter": int, "year": int, "hour_of_day": int,
  "currency": {"name": String, "symbol": String},
  "ind": {"gdp_y", "gdp_growth_bp", "cpi", "infl_bp", "u_bp", "rate_bp", "treasury", "gov_debt", "money",
          "firms", "bankrupt_y", "debt_gdp_bp", "stock_index", "wage_index", "pop", "vac_bp", "velocity_x100",
          "confidence", "rent", "housing_vac_bp", "credit_growth_bp", "output_gap_bp"} (ints, DE.IND_IDS order),
  "ledger": {"gov": int, "bank": int, "hh_dep": [4], "loans_firm": int, "loans_gov": int, "flows_prev_day": {tag_id: int}},
  "market": {...}, "hh": {...}, "labor": {...}, "stats": {...}, "firms": {...}, "bank": {...}, "construction": {...},
  "gov": {...}, "contracts": {...}, "news": {...}, "exch": {...}, "cur": {...}, "officials": {...} }
```

Module parts are each lane's `snapshot_part()`. Minimum keys the L1 stubs already provide (lanes may add, never remove):
`market {ids[], price[], short_bp[]}`, `hh {pop[4], lf[4], emp[4]}`, `labor {wage[4]}`,
`firms {fid[], kind[], status[], level[], cash[], debt[]}` (parallel arrays, SoA), `bank {rate_bp, auto}`,
`gov {tax {income, profit, sales, land, income_cls[4]}, benefit, min_wage, pub_wage[4]}`, `news {items[] of the 8.1 dict}`,
`contracts {items[]}`, `exch {open, stocks[]}`, `freight {shown}` (+ `cap, cover, binding, fleet_cost, fuel_price,
companies[], lines[], open_bookings` once used; shown, `DE.FREIGHT_SHOWN` is true since v023-freightui),
`officials {roles[] of {role, id, name, filled, official {name, skill, style, salary, hired_day, record[], why[]}},
candidates[] of {role, cand, name, skill, style, salary}}` (`official` is `{}` while vacant).

### 8.1 Cause / news log

`news.log(kind, subject, cause, mag_bp, a, b)` appends one fixed record to a saved ring (`DE.NEWS_RING` entries):
`[seq, h, kind, subject, cause, mag_bp, a, b]` (all int). `kind` = `DE.NewsKind`, `cause` = `DE.Cause`, `subject` = id in the
kind's namespace (good index for PRICE_MOVE, fid for FIRM_*, class for WAGE_MOVE, cid for CONTRACT_*, 0 for colony-wide),
`mag_bp` = signed size (e.g. price change), `a`/`b` = kind-specific ints (e.g. old/new price). As a dict (snapshot, `since`):
`{"seq", "h", "kind", "subject", "cause", "mag_bp", "a", "b", "text"}`; `text` is filled by L4's templates (stub: "").

## 9. Invariants checked by L1 (tests/test_econ_core.gd, harness every hour)

- I1 money: `ledger.money_supply() == charter_total + loans_total + written_off_total`, `loans_total == sum(loan[])`, no loan < 0.
  (The model's `bank.equity = deposits - loans` is replaced: L3 derives bank equity from `bal(BANK)`, loans and `written_off_total`.)
- I2 stock: `inv_out`, `inv_in`, host stock >= 0; firm cash < 0 only when `status == FS_DISTRESS`.
- I3 people: `0 <= emp[c] <= lf[c] <= pop[c]`.
- Money limit: every `|balance|`, loan and total < 2^53.
- I4 determinism and I13 idempotent load: tests (two runs, save/load in the middle, same hash at days 30/60/120).

## 10. L1b hook list (exact; nothing else in existing files needs to change for the core)

1. `sim/colony.gd`: `const Econ = preload("res://sim/econ/econ.gd")`; `var econ = Econ.new()` next to the other state vars.
2. `sim/colony.gd` `to_dict()`: add `"econ": econ.to_dict(),` to the returned dict.
3. `sim/colony.gd` `from_dict()`: after `meal_credit = ...`: `econ = Econ.new()` then
   `if typeof(d.get("econ")) == TYPE_DICTIONARY: econ.from_dict(d["econ"])` (v5 saves have no key -> unchartered).
4. `sim/colony.gd`: add the host API of section 3.2 (`econ_charter_input`, `econ_stock`, `econ_remove`, `econ_add`).
   In `econ_charter_input`, count every working colonist as a public job (assigned workers AND haulers/builders, i.e.
   all non-downed colonists x SCALE minus dependants), else the town starts at ~40 % unemployment: the charter's
   labour force is 55 % of pop and only `buildings[].workers` become jobs.
5. `sim/sim.gd` `step()`: after `colony.step(tick)` and before `tick += 1`: `colony.econ.tick(self, tick)`.
6. `sim/sim.gd` `_apply()`: before the `match`: `var ty := String(cmd.get("type", ""))` and
   `if ty.begins_with("econ_"): var why: String = colony.econ.apply_command(cmd, self); if why != "": event(why); return`.
7. `sim/save_system.gd`: `SAVE_VERSION` += 1 with a `_migrate` step that needs no data change (missing `econ` = unchartered).
8. Shocks: where the colony already detects them (storm start in `Sim._tick_weather`, fire/raid/depletion when they exist):
   `colony.econ.push_shock(DE.SHOCK_*, subject, mag_bp, days, DE.Cause.*)` (no-op before the charter).
9. Town Hall / charter trigger: the UI enqueues `CE.charter(t)` when the trigger is met (L1b decides the trigger).

## 11. Officials (optional; L7) [DESIGN "Officials (optional)"]

- `officials.gd` stub now; L7 builds it after L4 (it drives L4's government levers and L3's bank rate).
- Roles: `DE.ROLES` / `DE.ROLE_IDS` (16: governor, finance, works, labour, trade, planning, energy, industry, food,
  transport, fund, regulator, anticorruption, statistics, defence, foreign). Each lists the econ_* command types it owns.
  Roles with no commands yet (energy, transport, regulator, statistics, trade, defence, foreign) gain them when their
  systems land; adding a type to a role is a contract change.
- Decisions: `officials.day(d)` (slot 4, day end) and `officials.quarter(q)` (slot 4, quarter end, before the bank
  meeting) call `econ.apply_official(role, cmd)`. Same validators and module calls as the player; logged with
  `news.log(OFFICIAL_DECISION, role, cause, mag_bp, a, b)` where `cause` is the state that drove it (e.g. INFLATION ->
  `Cause.RATE`), so the "why they did that" log reads from the cause log like every other move.
- Money: salary GOV -> `ACC_OFFICIAL + role` (tag OFFICIAL_SALARY) daily; corruption = a CORRUPTION transfer into
  the official's account (from GOV, a contract payment or a favoured firm's bribe), cause `Cause.CORRUPTION`;
  caught = SEIZURE back to GOV + `news.log(OFFICIAL_CAUGHT, role, Cause.CORRUPTION, ...)`. All ordinary ledger transfers,
  so I1 conservation covers them with no new invariant. An official's account is never closed (it is a fixed account).
- No dice: skill, style and corruption are traits from `F.hash3(world_seed, role * 1000 + cand, DE.NS_OFFICIAL)`
  fixed when the candidate is generated; behaviour = rule (e.g. Taylor) + trait-driven bias/lag + game state.
- Save key `officials`; snapshot key `officials` (section 8). Commands in section 6.
