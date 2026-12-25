extends RefCounted
## MP-VIEW: how the view reads one player's things in a shared world (net/MP_CONTRACT.md sections 2 and 7).
##
## `me` is MY pid: `main.me` (0 in single player, `net.my_pid` in a multiplayer session), pushed by main into every
## view that has a `var me := 0` field (main._push_me) whenever a world is attached.
##
## Hero values: between steps `sim.acting == 0`, so the compat fields (`sim.hero_x`, ...) are player 0's LIVE values;
## with one player `players[0].hero` may lag them (contract, changes 11). Every other pid's values are in
## `sim.players[pid].hero`, flushed at the end of every step with two or more players. So pid 0 reads the compat
## fields and any other pid reads its Hero: at N=1 every read is exactly today's.
## Never write through here, never call sim internals: the view only reads (determinism).
## Hot paths: cache `sim.players[pid].hero` in a local once per frame rather than calling these per field.

const Player = preload("res://sim/player.gd")
const Defs = preload("res://sim/defs.gd")

## SPACE: the tile my camera looks at while my hero is not on the planet I see (game/planet_view.gd sets it); x < 0 =
## he is there. For "here" things that show me something: the clock, the weather, distances, the minimap's middle.
static var eye := Vector2i(-1, -1)

## My hero is not on the planet I see.
static func away() -> bool:
	return eye.x >= 0

static func is_mp(sim) -> bool:
	return sim.players.size() > 1

static func player(sim, pid: int):
	return sim.players[pid] if pid >= 0 and pid < sim.players.size() else sim.players[0]

static func colony(sim, pid: int):
	return player(sim, pid).colony

static func explore(sim, pid: int):
	return player(sim, pid).explore

static func orders(sim, pid: int):
	return player(sim, pid).orders

static func trade(sim, pid: int):
	return player(sim, pid).trade

static func families(sim, pid: int):
	return player(sim, pid).families

## Is this player's hero on the planet of `sim`? In a shared world it is the same question for player 0 as for the others:
## Sim.afar only knows who is in the game, and one who left it aboard a ship is on no planet all the same.
static func present(sim, pid: int) -> bool:
	return not sim.afar.has(0) if pid == 0 and not is_mp(sim) else bool(player(sim, pid).present)

static func color(sim, pid: int) -> Color:
	return Player.COLORS[posmod(int(player(sim, pid).color), Player.COLORS.size())]

## The label over a hero: username, else "Player N" (single player never shows one).
static func label(sim, pid: int) -> String:
	var n := String(player(sim, pid).name)
	return n if n != "" else "Player %d" % (pid + 1)

static func hero_x(sim, pid: int) -> int:
	return sim.hero_x if pid == 0 else int(sim.players[pid].hero.x)

static func hero_y(sim, pid: int) -> int:
	return sim.hero_y if pid == 0 else int(sim.players[pid].hero.y)

static func prev_x(sim, pid: int) -> int:
	return sim.prev_x if pid == 0 else int(sim.players[pid].hero.prev_x)

static func prev_y(sim, pid: int) -> int:
	return sim.prev_y if pid == 0 else int(sim.players[pid].hero.prev_y)

static func hero_down(sim, pid: int) -> int:
	return sim.hero_down if pid == 0 else int(sim.players[pid].hero.down)

static func hero_hp(sim, pid: int) -> int:
	return sim.hero_hp if pid == 0 else int(sim.players[pid].hero.hp)

static func hero_swing(sim, pid: int) -> int:
	return sim.hero_swing if pid == 0 else int(sim.players[pid].hero.swing)

static func hero_work(sim, pid: int) -> int:
	return sim.hero_work if pid == 0 else int(sim.players[pid].hero.work)

static func hero_gather(sim, pid: int) -> int:
	return sim.hero_gather if pid == 0 else int(sim.players[pid].hero.gather)

static func hero_cold(sim, pid: int) -> int:
	return sim.hero_cold if pid == 0 else int(sim.players[pid].hero.cold)

static func gait(sim, pid: int) -> String:
	return String(sim.gait) if pid == 0 else String(sim.players[pid].hero.gait)

static func attack_on(sim, pid: int) -> bool:
	return bool(sim.attack_on) if pid == 0 else bool(sim.players[pid].hero.attack_on)

static func attack_id(sim, pid: int) -> int:
	return int(sim.attack_id) if pid == 0 else int(sim.players[pid].hero.attack_id)

static func pack(sim, pid: int) -> Dictionary:
	return sim.pack if pid == 0 else sim.players[pid].hero.pack

## Tile and the other hero queries: the contract's `_for(pid)` helpers are acting-aware already.
static func hero_tile(sim, pid: int) -> Vector2i:
	return sim.hero_tile() if pid == 0 else sim.hero_tile_for(pid)

## small-9: why that player can lay nothing down now ("" = he can): the sim's own first refusal (Sim._run,
## SWIM_NO_BUILD), so an outline is red before the click, not only after it.
const E_SWIM := "You can't build while swimming."

static func swim_why(sim, pid: int) -> String:
	if sim.afar.has(pid):       # (SPACE: his hero is on another planet or aboard: the town takes his orders)
		return ""
	var h := hero_tile(sim, pid)
	return E_SWIM if sim.world.tile(h.x, h.y) == Defs.Terrain.WATER else ""

## Toasts (contract section 2 "Events"): entry i is mine when its recipient is everyone (-1) or me.
static func event_is_mine(sim, i: int, me: int) -> bool:
	if i < 0 or i >= sim.event_to.size():
		return true   # (a caller cleared only `events`: treat as everyone's, as today)
	var to := int(sim.event_to[i])
	return to == -1 or to == me

## PvP fog (lead decision 2026-12-09, PvP is on for the friends server). `ex` = MY explore (`explore(sim, me)`, read
## once per frame); call these only for ANOTHER player's things, only in MP (`is_mp`); my own things always draw.
## A rival's building (and anything that stays put on its tiles: roads, piles, fires, lights, building FX) draws only
## where I have explored (it looks as it is now: the last-seen look is fine). A rival's hero and colonists (anything
## that walks) draw only inside my LIVE vision. `ex == null` (a sim without exploration) sees everything, as the fog does.
## Tiles in tile units (fixed-point positions divide by Defs.SUB first). Allocation-free: two dictionary lookups at most.
static func sees_built(ex, tx: int, ty: int) -> bool:
	return ex == null or ex.is_explored(tx, ty)

static func sees_live(ex, tx: int, ty: int) -> bool:
	return ex == null or ex.is_live(tx, ty)
