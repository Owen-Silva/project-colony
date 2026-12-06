extends RefCounted
## Lane perf5 (QA run 2 S2-1, the dawn burst): Colony._find_gather and _check_exhausted's count read only the cached
## gatherable ring positions (`_gather_cands`, kept until a tile in range is edited). Pinned against the full scan it replaced, in the sandbox
## Developed town while its workers fell trees and pick rock (terrain edits in range) and the dawn comes.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Sandbox = preload("res://sim/sandbox.gd")

func test_perf5_gather_cands_match_full_scan(t) -> void:
	var s = Sim.new()
	s.new_game(7)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, "town", true)
	var c = s.colony
	var checked := 0
	var found := 0
	var bad: Array = []
	var edits0: int = c.world.edit_ver.size()
	for i in 30 * 60 * 4:
		s.step()
		if i % 120 != 0:
			continue
		for b in c.buildings:
			var d: Dictionary = c.def(b.kind)
			if not b.done or not d.has("gather"):
				continue
			var r := int(d.radius)
			var got: int = c._find_gather(b, d.gather, r)
			var want := _scan(c, b, d.gather, r)
			checked += 1
			found += int(want >= 0)
			if got != want and bad.size() < 5:
				bad.append([s.tick, b.kind, got, want])
			# A stand-in dictionary with no id (test_civs builds one): same answer, nothing kept for it.
			var stand: Dictionary = b.duplicate(true)
			stand.erase("id")
			var nk: int = c._gcand.size()
			var got2: int = c._find_gather(stand, d.gather, r)
			if (got2 != want or c._gcand.size() != nk or c._gcand.has(null)) and bad.size() < 5:
				bad.append([s.tick, b.kind, "no id", got2, want])
			var n_at: int = c._gather_tiles_at(b)          # _check_exhausted's count from the cached positions
			var n_scan: int = c.gather_tiles(b.kind, b.x, b.y)
			if n_at != n_scan and bad.size() < 5:
				bad.append([s.tick, b.kind, "count", n_at, n_scan])
	t.check(checked > 20 and found > 0, "gatherers checked %d, with a tile %d" % [checked, found])
	t.check(c.world.edit_ver.size() > edits0, "no terrain edits in the run (the cache was never invalidated)")
	t.check(bad.is_empty(), "cached candidates differ from the full scan: %s" % [bad])

## The ring scan _find_gather ran before perf5 (same skip / reach / reserved / civ tests).
static func _scan(c, b: Dictionary, types: Array, radius: int) -> int:
	var cc: Vector2i = c.center(b)
	var skip := {}
	var mark: int = -c.world_mark()
	for e in b.skip:
		if e[1] > c.tick or e[1] == mark:
			skip[e[0]] = true
	var reach: PackedByteArray = c._gather_reach(b.kind, b.x, b.y, radius)
	var w2 := 2 * radius + 1
	for off: Vector2i in c._rings(radius):
		if reach[(off.y + radius) * w2 + off.x + radius] == 0:
			continue
		var x := cc.x + off.x
		var y := cc.y + off.y
		if not types.has(c.world.tile(x, y)):
			continue
		var tk := Defs.tkey(x, y)
		if c.reserved.has(tk) or skip.has(tk) or c.world.blocked.has(tk):
			continue
		if c.civs == null or c.civs.owner_at(x, y) < 0:
			return tk
	return -1
