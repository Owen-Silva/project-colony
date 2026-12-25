extends RefCounted
## Lane dawn (QA run 2 S2-1, the dawn stutter): when the shelter call drops, every sheltering colonist is released at
## once, and each jobless one used to search for work (Colony._think_idle, 3.5-4 ms late game) in that same tick.
## Now at most Colony.IDLE_THINKS_PER_TICK idle searches run per tick (a count, keyed to ticks and agent order),
## the rest on the next ticks. Built on the sandbox Developed town with every job emptied and 20 more colonists
## (about 56 jobless adults), taken through one night to the dawn.

const Defs = preload("res://sim/defs.gd")
const Skies = preload("res://tests/sky.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Colony = preload("res://sim/colony.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const SaveSystem = preload("res://sim/save_system.gd")

## A town of jobless colonists, stepped into the night until everyone holds the shelter task; returns the sim on
## the last tick before the call drops (the next step is the dawn).
static func _night_town(sd: int):
	var s = Sim.new()
	s.new_game(sd)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, "town", true)
	s.step()
	var c = s.colony
	c.add_colonists(20)
	for b in c.buildings:
		if int(b.workers) > 0:
			c.set_workers(int(b.id), 0)
	Skies.clock(s, Defs.NIGHT_START + 30)
	Skies.calm(s, Defs.DAY_TICKS * 4)                  # no storm in the test window
	for i in 600:
		s.step()
	Skies.clock(s, Defs.DAY_TICKS - 3)
	s.step()
	s.step()                                          # day_time = DAY_TICKS - 1: the call is still on
	return s

static func _jobless(c) -> Array:
	var out: Array = []
	for a in c.agents:
		if int(a.b) == 0 and int(a.get("ls", 0)) != 1 and not a.down and int(a.carry) < 0:
			out.append(a)
	return out

## Decided = has a task other than shelter, or a wait, or a path (it searched this tick or before).
static func _decided(a: Dictionary) -> bool:
	var k := String(a.task.get("k", ""))
	return (k != "" and k != "shelter") or int(a.wait) > 0 or not a.path.is_empty()

## The old behaviour fails here: every jobless colonist searched in the dawn tick (56 > 4).
func test_dawn_idle_searches_per_tick_capped(t) -> void:
	Skies.both(func(_live): _dawn_idle_searches_per_tick_capped(t))

func _dawn_idle_searches_per_tick_capped(t) -> void:
	var s = _night_town(7)
	var c = s.colony
	t.check(c.night_call, "still night before the dawn step")
	var jl := _jobless(c)
	var held := 0
	for a in jl:
		held += int(String(a.task.get("k", "")) == "shelter")
	t.check(jl.size() >= 40 and held >= jl.size() - 2, "a big jobless town sheltering at night (%d jobless, %d sheltering)" % [jl.size(), held])
	var before := 0
	for a in jl:
		before += int(_decided(a))
	s.step()                                          # the dawn: the call drops, everyone is released
	t.check(not c.night_call, "the call dropped")
	var worst := 0
	var all_at := -1
	var prev := 0
	for a in jl:
		prev += int(_decided(a))
	worst = prev
	for i in 60:
		if all_at < 0:
			var undecided := 0
			for a in jl:
				undecided += int(not _decided(a) and a.task.is_empty())
			if undecided == 0:
				all_at = i
		s.step()
	t.check(worst <= Colony.IDLE_THINKS_PER_TICK + 2, "dawn tick: at most %d jobless colonists searched (got %d, before %d)" % [
		Colony.IDLE_THINKS_PER_TICK, worst, before])
	var bound: int = (jl.size() + Colony.IDLE_THINKS_PER_TICK - 1) / Colony.IDLE_THINKS_PER_TICK + 1
	print("DAWN wake: %d jobless, %d searched in the dawn tick, all searched by +%d ticks (%.2f s game time; bound %d)" % [
		jl.size(), worst, all_at, all_at / float(Defs.TICK_RATE), bound])
	t.check(all_at >= 0 and all_at <= bound, "every jobless colonist had searched within %d ticks (%.2f s game time): at +%d" % [
		bound, bound / float(Defs.TICK_RATE), all_at])

## Per tick, never more than the budget of idle searches, through the whole dawn burst (counted by hand: the colonists
## whose task or wait was empty before the step and set after it).
func test_dawn_budget_every_tick(t) -> void:
	Skies.both(func(_live): _dawn_budget_every_tick(t))

func _dawn_budget_every_tick(t) -> void:
	var s = _night_town(11)
	var c = s.colony
	var jl := _jobless(c)
	var over := 0
	var most := 0
	for i in 40:
		var empty_ids := {}
		for a in jl:
			if a.task.is_empty() or String(a.task.get("k", "")) == "shelter":
				empty_ids[int(a.id)] = true
		var waits := {}
		for a in jl:
			waits[int(a.id)] = int(a.wait)
		s.step()
		var n := 0
		for a in jl:
			if empty_ids.has(int(a.id)) and int(waits[int(a.id)]) == 0 and _decided(a):
				n += 1
		most = maxi(most, n)
		if n > Colony.IDLE_THINKS_PER_TICK:
			over += 1
	t.check(over == 0, "no tick ran more than %d idle searches (most in one tick: %d)" % [Colony.IDLE_THINKS_PER_TICK, most])

## Same seed, same game; a save made in the middle of the dawn burst loads and plays on exactly like the unbroken
## run (the budget is derived per tick, nothing about it is saved).
func test_dawn_same_game_and_save_mid_burst(t) -> void:
	Skies.both(func(_live): _dawn_same_game_and_save_mid_burst(t))

func _dawn_same_game_and_save_mid_burst(t) -> void:
	var s1 = _night_town(5)
	var s2 = _night_town(5)
	for i in 4:
		s1.step()
		s2.step()
	t.check(s1.state_hash() == s2.state_hash(), "same seed, same state 4 ticks into the dawn")
	var s3 = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s1, 1), s3) == "", "a mid-burst save loads")
	for i in 120:
		s1.step()
		s2.step()
		s3.step()
	t.check(s1.state_hash() == s2.state_hash(), "same seed, same state 124 ticks after the dawn")
	t.check(s1.state_hash() == s3.state_hash(), "the loaded mid-burst save plays on like the unbroken run")

## Outside step() (tests, tools, the QA dawn probe) _think has no budget: a direct call always searches.
func test_think_outside_step_unbudgeted(t) -> void:
	var s = _night_town(3)
	var c = s.colony
	c.night_call = false
	var n := 0
	var tried := 0
	for a in _jobless(c):
		c._release(a)
		a.wait = 0
		c._think(a)
		tried += 1
		n += int(_decided(a))
	t.check(tried >= 20 and n == tried, "every direct _think searched (%d of %d)" % [n, tried])
