extends RefCounted
## Small multiplayer fixes after v0.3.0 (lane net-small): a respawned hero's protection in an old save.

const Defs := preload("res://sim/defs.gd")
const Sim := preload("res://sim/sim.gd")
const SaveSystem := preload("res://sim/save_system.gd")
const TL := preload("res://tests/test_letters.gd")

const GUARD := 6                         # hero_health[6]
var _keep: Array = []

func _load(d: Dictionary):
	var q = Sim.new()
	_keep.append(q)
	q.from_dict(JSON.parse_string(JSON.stringify(d)))
	return q

## `s` as a dictionary with both heroes' countdown at g; old = written before the calm time was part of the countdown.
func _with_guard(s, g: int, old: bool) -> Dictionary:
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	d.hero_health[GUARD] = g
	d.players[1].hero_health[GUARD] = g
	if old:
		d.erase("colony_weather")
	return d

func test_net_old_respawn_guard(t) -> void:
	var s = TL._duo(t, 4242)
	if s == null:
		return
	_keep.append(s)
	var calm: int = Defs.HERO_RESPAWN_CALM - Defs.HERO_RESPAWN_GUARD
	t.check(s.to_dict().has("colony_weather"), "a new save carries the mark")
	for g in [1, 100, Defs.HERO_RESPAWN_GUARD]:
		var q = _load(_with_guard(s, g, true))
		t.check(q.hero_guard == g + calm and q.players[1].hero.guard == g + calm,
			"old save, %d left: %d and %d, want %d" % [g, q.hero_guard, q.players[1].hero.guard, g + calm])
		t.check(Defs.hero_safe(q.hero_guard) and Defs.hero_safe(q.players[1].hero.guard), "old save, %d left: both safe" % g)
		var hp: int = q.hero_hp
		q.hurt_hero(5, "a test")
		t.check(q.hero_hp == hp, "old save, %d left: no damage" % g)
		var n = _load(_with_guard(s, g, false))
		t.check(n.hero_guard == g and n.players[1].hero.guard == g, "new save, %d left: stays" % g)
		t.check(not Defs.hero_safe(n.hero_guard), "new save, %d left: only the calm time" % g)
		var again = TL._copy(q)
		t.check(again != null and again.hero_guard == g + calm and again.state_hash() == q.state_hash(),
			"saved again, %d left: added once" % g)
	for old in [true, false]:
		for g in [0, Sim.ABOARD_GUARD]:
			var q = _load(_with_guard(s, g, old))
			t.check(q.hero_guard == g and q.players[1].hero.guard == g, "%d stays (old %s)" % [g, old])
