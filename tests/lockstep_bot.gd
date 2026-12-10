extends RefCounted
## Lane lockstep: a scripted multiplayer player for tests/test_lockstep.gd and tools/lockstep_duo.gd.
## act(sim, turn) makes ordinary player commands through sim.enqueue (so in a multiplayer world they travel like a
## real player's): walking, gathering, building near home, workers, roads, waypoints, research, speed, pause and
## unpause, gifts. It only reads the sim the way the UI does (placement_error, buildings), so it also exercises
## view-side queries on each machine. Different `slot`s act on different turns.
## MP-NET: Bot.new(slot, pid) acts for s.players[pid] through the per-pid APIs (placement_error_for, hero_tile_for,
## players[pid].colony) and gifts through cheat(..., pid). pid -1 (the default) = the acting player, exactly as before
## MP-NET (single player, tools/mp_core_ab.gd): same commands, same order. A guest's pause and speed-up are WORLD
## requests now (the host grants or not); a guest seat (pid > 0) also resumes 20 turns after its pause (resume runs at
## once). `asks` counts the WORLD commands a guest seat sent (they may never run unless the host grants them).

const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")

const KINDS := ["campfire", "shelter", "woodcutter", "storage", "forager", "house", "farm", "quarry", "sawmill"]

var slot := 0
var pid := -1                    # -1: the sim's acting player (single player); >= 0: that colony seat
var placed := 0
var log_cmds := 0
var asks := 0                    # guest seat: WORLD commands sent (pause, speed-up, gifts): requests to the host

func _init(p_slot: int, p_pid := -1) -> void:
	slot = p_slot
	pid = p_pid

func act(s, turn: int) -> void:
	if pid >= 0 and (pid >= s.players.size() or not bool(s.players[pid].present)):
		return                                        # my colony is not in this world yet, or my hero is away
	var k := turn + slot * 17
	var col = s.colony if pid < 0 else s.players[pid].colony
	var home: Vector2i = col.home
	if k % 40 == 0:                                   # walk a little (a new direction each time), then stop
		var dirs := [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, 1)]
		var d: Vector2i = dirs[(turn / 40 + slot) % dirs.size()]
		_send(s, Commands.move(s.tick, d.x, d.y, "sprint" if (turn / 40) % 3 == 0 else "walk"))
	elif k % 40 == 15:
		_send(s, Commands.move(s.tick, 0, 0))
	if k % 120 == 60:                                 # build the next kind near home
		var kind: String = KINDS[(placed + slot) % KINDS.size()]
		var spot := _spot(s, kind, home, placed * 3 + slot * 7)
		if spot.x >= 0:
			_send(s, Commands.place(s.tick, kind, spot.x, spot.y))
		placed += 1
	if k % 150 == 90:                                 # staff whatever exists
		for b in col.buildings:
			if bool(b.get("done", false)) and int(Defs.BUILDINGS.get(String(b.kind), {}).get("cap", 0)) > 0 and int(b.workers) == 0:
				_send(s, Commands.set_workers(s.tick, int(b.id), 2))
				break
	if k % 300 == 200:                                # gifts keep the colony building
		_send(s, Commands.cheat(s.tick, "give", ["logs", 40]) if pid < 0 else Commands.cheat(s.tick, "give", ["logs", 40], pid))
		_send(s, Commands.cheat(s.tick, "give", ["stone", 20]) if pid < 0 else Commands.cheat(s.tick, "give", ["stone", 20], pid))
	if k % 210 == 30:
		var hx: Vector2i = s.hero_tile() if pid < 0 else s.hero_tile_for(pid)
		_send(s, Commands.gather(s.tick, hx.x + 2, hx.y + 1))
	if k % 500 == 250:
		_send(s, Commands.waypoint_add(s.tick, home.x + 5 * slot, home.y - 4, "P%d mark %d" % [slot, turn], slot % 4))
	if k % 700 == 350:
		_send(s, Commands.road(s.tick, home.x - 3, home.y + 6 + slot, home.x + 6, home.y + 6 + slot))
	if k % 900 == 450:
		_send(s, Commands.research_set(s.tick, "mining"))
	if slot == 0 and turn == 30:
		_send(s, Commands.set_speed(s.tick, 3))
	if slot == 1 and k % 800 == 500:                  # the guest pauses; the host unpauses 40 turns later
		_send(s, Commands.set_paused(s.tick, true))
	if slot == 0 and (turn + 17) % 800 == 540:
		_send(s, Commands.set_paused(s.tick, false))
	if slot == 1 and k % 1100 == 700:
		_send(s, Commands.set_speed(s.tick, 2 + (turn / 1100) % 2))
	if pid > 0 and k % 800 == 520:                    # a guest seat resumes its own pause (runs at once, no grant)
		_send(s, Commands.set_paused(s.tick, false))

func _send(s, cmd: Dictionary) -> void:
	log_cmds += 1
	if pid > 0 and Commands.scope_of(String(cmd.get("type", ""))) == Commands.WORLD:
		asks += 1
	s.enqueue(cmd)

## A tile where `kind` fits, scanning rings round `near` from a varying start (the UI's ghost check).
func _spot(s, kind: String, near: Vector2i, salt: int) -> Vector2i:
	for r in range(3, 16):
		for i in 16:
			var a := (i + salt) % 16
			var p := near + Vector2i(roundi(r * [1, 1, 0, -1, -1, -1, 0, 1][a % 8]) + (a / 8), roundi(r * [0, 1, 1, 1, 0, -1, -1, -1][a % 8]))
			if (s.placement_error(kind, p.x, p.y) if pid < 0 else s.placement_error_for(kind, p.x, p.y, pid)) == "":
				return p
	return Vector2i(-1, -1)
