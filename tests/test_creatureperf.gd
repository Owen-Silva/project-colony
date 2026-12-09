extends RefCounted
## Lane creature-perf: the herd-spot reach check (Creatures._reaches_colony) gives the plain bounded search's answer
## whether the home herd area is cold (the landing tick: search first) or readied by Creatures._warm_home (component
## check first), and once readied a check generates no terrain and labels nothing.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Creatures = preload("res://sim/creatures.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const T = Defs.Terrain

const SEEDS := [2, 3, 424242]

func _sim(sd: int):
	var s = Sim.new()
	s.new_game(sd)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	s.step()
	return s

## Grass spots 16-40 tiles from home on a fixed grid (what _find_spot can pick), plus one walled pocket.
func _spots(s) -> Array:
	var h: Vector2i = s.colony.home
	var out: Array = []
	for dy in range(-40, 41, 8):
		for dx in range(-40, 41, 8):
			if maxi(absi(dx), absi(dy)) < Creatures.HERD_R_MIN:
				continue
			var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			if s.world.passable(p.x, p.y) and s.world.tile(p.x, p.y) == T.GRASS:
				out.append(p)
	return out

func _wall(s) -> Vector2i:
	var h: Vector2i = s.colony.home
	var pk := Vector2i(h.x + 21, h.y + 21)
	for oy in range(-3, 4):
		for ox in range(-3, 4):
			s.world.set_tile(pk.x + ox, pk.y + oy, T.WATER if maxi(absi(ox), absi(oy)) >= 2 else T.GRASS)
	return pk

func _plain(s, p: Vector2i) -> bool:
	var col = s.colony
	var crate: Dictionary = col.buildings[0]
	return Pathfind.find(s.world, p, col._ring_goals(crate), col.center(crate), Defs.GRAZER_REACH_EXPAND,
		false, false) != null

func test_creatureperf_reach_same_cold_and_warm(t) -> void:
	var n := 0
	var no := 0
	for sd: int in SEEDS:
		# Cold: a fresh world (Pathfind's caches belong to the old one), the plain search's answers first.
		var s = _sim(sd)
		var pk := _wall(s)
		var spots := _spots(s)
		spots.append(pk)
		var want: Array = []
		for p: Vector2i in spots:
			want.append(_plain(s, p))
		var s2 = _sim(sd)
		_wall(s2)
		var cold0: int = Creatures.reach_cold
		for i in spots.size():
			var got: bool = s2.creatures._reaches_colony(s2, spots[i])
			t.check(got == bool(want[i]), "seed %d spot %s cold: %s, plain search %s" % [sd, spots[i], got, want[i]])
		t.check(Creatures.reach_cold > cold0, "seed %d: no check took the cold order" % sd)
		# Warm: ready the whole home herd area, then every check is a flood over cached labels (no terrain, no labels).
		var s3 = _sim(sd)
		_wall(s3)
		s3.creatures.list.clear()          # _warm_home works only while a home herd may be needed
		var w0: int = Creatures.warm_calls
		for i in 400:
			var before: int = Creatures.warm_calls
			s3.creatures._warm_home(s3)
			if Creatures.warm_calls == before:
				break
		t.check(Creatures.warm_calls > w0, "seed %d: the warm-up did nothing" % sd)
		var gen0: int = s3.world.gen_count
		var rl0: int = Pathfind.relabels
		for i in spots.size():
			var got: bool = s3.creatures._reaches_colony(s3, spots[i])
			t.check(got == bool(want[i]), "seed %d spot %s warm: %s, plain search %s" % [sd, spots[i], got, want[i]])
			n += 1
			no += int(not got)
		t.check(s3.world.gen_count == gen0, "seed %d: warm checks generated %d chunks" % [sd, s3.world.gen_count - gen0])
		t.check(Pathfind.relabels == rl0, "seed %d: warm checks relabelled %d chunks" % [sd, Pathfind.relabels - rl0])
	t.check(no >= 3, "too few unreachable spots to mean anything (%d)" % no)
	print("  creatureperf: %d spots, %d unreachable, same answer cold and warm" % [n, no])
