extends RefCounted
## fix13 (rc-review-player #2, #4): a mid-game join's spread landing search is part of the lockstep state hash while
## a colony is on its way (two peers whose searches drifted must not hash equal), and the landing pick's last-resort
## scan (Player._land_scan's any-biome pass) is work-budgeted like the rest of JOINSPREAD: it stops between tiles,
## carries on next step (also after a save), and lands on the same tile as one unbudgeted call.

const Sim = preload("res://sim/sim.gd")
const Player = preload("res://sim/player.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")

const CAP := 200000   # steps: a search that never answers fails instead of hanging the suite

func _game(sd: int):
	var s = Sim.new()
	s.new_game(sd, -1, -1, 2)
	return s

## #2: two peers on the same tick whose spread searches stand at different points (different step budgets) must not
## hash equal; any change to the queued search (its work count) changes the hash; the hash with nobody joining is the
## plain one (no "joining" canonical).
func test_join_hash_covers_joining(t) -> void:
	var was_b: int = Player.spread_budget
	var was_w: bool = Player.land_water_on
	Player.land_water_on = true
	var a = _game(3)
	var b = _game(3)
	for i in 20:
		a.step()
		b.step()
	var h_none: bool = a.state_hash() == b.state_hash() and a.joining.is_empty()
	a.enqueue_net(Commands.player_join(a.tick, 1, "Guest", "Free Folk", 1, true))
	b.enqueue_net(Commands.player_join(b.tick, 1, "Guest", "Free Folk", 1, true))
	for i in 3:
		Player.spread_budget = 300
		a.step()
		Player.spread_budget = 200
		b.step()
	Player.spread_budget = was_b
	var queued: bool = a.joining.size() == 1 and b.joining.size() == 1 and a.tick == b.tick
	var ua: int = int(a.joining[0]["ls"]["units"]) if queued else -1
	var ub: int = int(b.joining[0]["ls"]["units"]) if queued else -1
	var drift: bool = queued and a.state_hash() != b.state_hash()
	var bump := false
	if queued:
		var h0: int = a.state_hash()
		a.joining[0]["ls"]["units"] = ua + 1
		var h1: int = a.state_hash()
		a.joining[0]["ls"]["units"] = ua
		bump = h1 != h0 and a.state_hash() == h0
	Player.land_water_on = was_w
	print("  join_fix13 hash: queued=%s units %d vs %d drift_differs=%s bump_differs=%s none_equal=%s" % [
			queued, ua, ub, drift, bump, h_none])
	t.check(queued and ua != ub, "both peers still searching on the same tick, at different work counts")
	t.check(drift, "peers whose spread searches drifted hash differently (the joining queue is in the state hash)")
	t.check(bump, "a change to the queued search's state changes the hash, and undoing it restores it")
	t.check(h_none, "nobody joining: the two worlds hash equal (no joining canonical)")
