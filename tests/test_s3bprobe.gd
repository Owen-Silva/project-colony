extends RefCounted
## TEMPORARY probe (lane s3bflake): runs the real s3b scene-test bodies over many world seeds (the seeds that
## failed in past suites first). Each failing check prints under the probe's name; a "PROBE seed" line
## before each body names the world. Removed before the lane lands.

const Sim = preload("res://sim/sim.gd")
const S3B = preload("res://tests/test_s3b_chunks.gd")

static func _seeds() -> Array:
	var out := [511624598, 1822907911, 1117860461, 1431382115, 1507110001, 450620775, 676472432, 1239927203, 817729077, 395530951]
	for i in 300:
		out.append((i * 2654435761 + 12345) & 0x7fffffff)
	return out

func _main(t):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir := "user://test_tmp/s3bprobe_%d/" % OS.get_process_id()
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	return m

func _sweep(t, body: String) -> void:
	var m = _main(t)
	var s3b = S3B.new()
	for sd in _seeds():
		var s = Sim.new()
		s.new_game(sd)
		m._attach(s)
		m.chunks._find_colony()
		var was: bool = t._test_failed
		t._test_failed = false
		s3b.call(body, t, m)
		if t._test_failed:
			print("PROBE %s FAILED on seed %d" % [body, sd])
		t._test_failed = was or t._test_failed
	print("PROBE %s swept %d seeds" % [body, _seeds().size()])
	m.queue_free()

func scene_test_probe_spent(t) -> void:
	_sweep(t, "spent_deposit_on")

func scene_test_probe_road(t) -> void:
	_sweep(t, "road_layer_on")

func scene_test_probe_idle(t) -> void:
	_sweep(t, "idle_on")
