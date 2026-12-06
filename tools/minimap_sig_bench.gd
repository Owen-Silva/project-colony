extends SceneTree
## Minimap "anything changed?" cost (lane mapfog). Headless:
##   <console exe> --headless --path . -s tools/minimap_sig_bench.gd [-- --pop=60 --seed=77 --old=res://path/old_minimap.gd]
## --old: also time another minimap script (e.g. the previous version) on the same sim, same ticks.
## Prints us per minimap._signature() call: (a) same tick (game frames between sim ticks, paused),
## (b) right after a sim tick (what a frame pays when the sim moved).

const Sim = preload("res://sim/sim.gd")
const Minimap = preload("res://game/minimap.gd")

func _initialize() -> void:
	var pop := 60
	var seed := 77
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--pop="):
			pop = int(a.substr(6))
		elif a.begins_with("--seed="):
			seed = int(a.substr(7))
	var old := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--old="):
			old = a.substr(6)
	_scripts = {"new": Minimap}
	if old != "":
		_scripts["old"] = load(old)
	_seed = seed
	_pop = pop

var _scripts := {}
var _seed := 77
var _pop := 60

## The root enters the tree after _initialize(): the minimaps are made on the first frame (their _ready).
func _process(_delta: float) -> bool:
	for label in _scripts:
		_run(label, _scripts[label], _seed, _pop)
	return true

func _run(label: String, script, seed: int, pop: int) -> void:
	var s = Sim.new()
	s.new_game(seed)
	s.colony.add_colonists(maxi(0, pop - s.colony.agents.size()))
	for i in 3000:
		s.step()
	var mm = script.new()
	root.add_child(mm)
	mm.setup(s, null)
	mm._process(0.016)
	var n := 4000
	var t0 := Time.get_ticks_usec()
	for i in n:
		mm._signature()
	var same := (Time.get_ticks_usec() - t0) / float(n)
	var ticks := 900
	var spent := 0
	for i in ticks:
		s.step()
		var t1 := Time.get_ticks_usec()
		mm._signature()
		spent += Time.get_ticks_usec() - t1
	var moved := spent / float(ticks)
	print("MINIMAP_SIG %s pop=%d creatures=%d buildings=%d same_tick_us=%.2f after_tick_us=%.2f" % [
		label, s.colony.agents.size(), s.creatures.list.size(), s.colony.buildings.size(), same, moved])
	mm.free()
