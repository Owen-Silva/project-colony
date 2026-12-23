extends RefCounted
## The quarter's entry work (sim/econ/entry.gd) after a join: a game loaded from a save has none of the last quarter's
## working numbers, so the running game must not write them into its checksum either.

const CW = preload("res://tests/test_crew_wage.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const LS = preload("res://net/lockstep.gd")

## A chartered town that has done a whole quarter's entry work and rests: [sim, hours it took], or [sim, -1].
static func _after_a_quarter() -> Array:
	var s = CW._town(43, true)
	var e = s.colony.econ
	for h in 400:
		if e.entry.last_q >= 0 and int(e.entry._st) == 0:
			return [s, h]
		e.hour(s)
	return [s, -1]

static func _loaded(s, t):
	var s2 = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), s2)
	t.check(err == "", "the save loads: '%s'" % err)
	return s2 if err == "" else null

## Steps every economy `hours` on; the hours (with the stage) in which one's checksum is not the first one's.
static func _apart(sims: Array, hours: int) -> Array:
	var out: Array = []
	for i in hours + 1:
		var h0: int = LS.slice_hash(sims[0], "c0:econ")
		for k in range(1, sims.size()):
			if LS.slice_hash(sims[k], "c0:econ") != h0:
				out.append("hour %d game %d stage %d / %d" % [i, k, sims[0].colony.econ.entry._st, sims[k].colony.econ.entry._st])
		for s in sims:
			s.colony.econ.hour(s)
	return out

func test_entry_join_same_checksum_every_hour(t) -> void:
	var r := _after_a_quarter()
	var s = r[0]
	t.check(r[1] >= 0, "a quarter's work is done after %d hours" % r[1])
	t.check(not s.colony.econ.entry._left.is_empty(), "its numbers are still there")
	var s2 = _loaded(s, t)
	if s2 == null:
		return
	var q: int = s.colony.econ.entry.last_q
	var bad := _apart([s, s2], 24 * 8)
	t.check(int(s.colony.econ.entry.last_q) >= q + 2, "two more quarters went by: %d, then %d" % [q, s.colony.econ.entry.last_q])
	t.check(bad.is_empty(), "host and joiner the same every hour: %s" % str(bad.slice(0, 6)))

## The hour between the quarter's end and its scan: a save made there, and one made there by an older version (it has the
## last quarter's numbers), both load and go on as the running game does.
func test_entry_join_in_the_hour_before_the_scan(t) -> void:
	var r := _after_a_quarter()
	var s = r[0]
	var e = s.colony.econ
	var old: Dictionary = {}                 # the last quarter's numbers, as an older version wrote them
	e.entry._st = 2
	old = e.entry.to_dict().run
	e.entry._st = 0
	for h in 24 * 4:
		if int(e.entry._st) == 1:
			break
		e.hour(s)
	t.check(int(e.entry._st) == 1, "the scan is due")
	var s2 = _loaded(s, t)
	var s3 = _loaded(s, t)
	if s2 == null or s3 == null:
		return
	old.st = 1
	t.check(old.left.size() > 0 and old.wtp.size() > 0, "an old save's numbers: %d, %d" % [old.left.size(), old.wtp.size()])
	var d: Dictionary = e.entry.to_dict()
	d.run = old
	s3.colony.econ.entry.from_dict(JSON.parse_string(JSON.stringify(d)))
	t.check(int(s3.colony.econ.entry._st) == 1, "the old save's scan is due too")
	var bad := _apart([s, s2, s3], 48)
	t.check(int(e.entry._st) != 1, "the scan ran")
	t.check(bad.is_empty(), "all three the same every hour: %s" % str(bad.slice(0, 6)))
