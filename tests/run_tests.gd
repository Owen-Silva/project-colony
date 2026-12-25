extends SceneTree
## Headless test runner. Usage: godot --headless --path . -s tests/run_tests.gd
## Prints one summary line "N passed, M failed" and right after it "script errors: N" (every engine/script error
## logged over the WHOLE run: inside tests, between them, on the frames after the scene tests, and up to exit; the
## first distinct messages follow as "  error x<count>: file:line: text"). Exits 1 on any failed test OR any error.
## Single file: COLONY_TEST_ONLY=<substring of a tests/test_*.gd file name> (e.g. COLONY_TEST_ONLY=test_stage2) runs
## only the matching lane file(s), skipping the built-in tests and built-in scene tests; the summary counts those only.
## Part of the suite: COLONY_TEST_SHARD=<i>/<n> (i from 0) runs one of n parts that can run side by side, each with its
## own XDG_DATA_HOME; COLONY_TEST_SHARD=alone runs the files with a time budget, meant to run with nothing beside them.
## Parts 0..n-1 plus "alone" run every test exactly once (tools/cloud_suite.sh checks that). See tests/shard_times.txt.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const World = preload("res://sim/world.gd")
const Skies = preload("res://tests/sky.gd")
const Sim = preload("res://sim/sim.gd")
const SimClock = preload("res://sim/sim_clock.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Ambient = preload("res://game/art/ambient.gd")

const SEED := 424242

## Counts engine/script errors so a test that crashes (and silently stops) counts as FAILED, and so any error
## anywhere in the run (outside a test window too) fails the run ("script errors: N"). May be called from any thread.
class ErrorCounter extends Logger:
	var count := 0
	var messages: Array[String] = []  # every counted error, "file:line: text" (shown for LOAD failures)
	var _mx := Mutex.new()
	func _log_error(_function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_ERROR or error_type == ERROR_TYPE_SCRIPT:
			var msg := "%s:%d: %s" % [file, line, rationale if rationale != "" else code]
			_mx.lock()
			count += 1
			messages.append(msg)
			_mx.unlock()

var _errs := ErrorCounter.new()
var passed := 0
var failed := 0
var _cur := ""
var _test_failed := false

# --- Isolation across worktrees -------------------------------------------------------------------------------------
# Every worktree of this project shares ONE user:// folder (same project name), so suites running at the same time
# collided on each other's test files (QA-1 flake: test_controls_home failed 2 runs in 4). Two rules:
#  1. The suite holds an exclusive lock for its whole run: LOCK_DIR, created atomically (mkdir fails if it exists).
#     The owner rewrites a heartbeat (pid, unix time, project path) before every test. A lock whose heartbeat is older
#     than LOCK_STALE_S (crashed or killed run) is broken. Godot's OS.is_process_running only knows child processes,
#     hence the heartbeat. COLONY_TEST_LOCK=0 skips the lock (used once to prove rule 2 alone).
#  2. Tests write files only under `t.tmp_dir` (user://test_tmp/<pid>/), removed at the end; leftovers of other PIDs
#     are swept while the lock is held (only lock holders use test_tmp, so they are dead runs).
const LOCK_DIR := "user://test_suite.lock"
const LOCK_FILE := "user://test_suite.lock/owner.txt"
const LOCK_STALE_S := 120      # the slowest single test is ~10 s even under load
const TMP_ROOT := "user://test_tmp/"
var tmp_dir := ""
var _lock_held := false

func _take_lock() -> void:
	if OS.get_environment("COLONY_TEST_LOCK") == "0":
		print("test lock: skipped (COLONY_TEST_LOCK=0)")
		return
	var t0 := Time.get_ticks_msec()
	var said := false
	var no_owner_since := -1
	DirAccess.make_dir_recursive_absolute(TMP_ROOT)
	while true:
		if DirAccess.make_dir_absolute(LOCK_DIR) == OK:
			_lock_held = true
			_beat()
			if said:
				print("test lock: acquired after %.1f s" % ((Time.get_ticks_msec() - t0) / 1000.0))
			return
		var owner := FileAccess.get_file_as_string(LOCK_FILE).split("\n")
		var now := int(Time.get_unix_time_from_system())
		var stale := false
		if owner.size() < 2 or owner[1] == "":
			# Just created (owner file not written yet) or a crash between the two steps.
			if no_owner_since < 0:
				no_owner_since = now
			stale = now - no_owner_since > 10
		else:
			no_owner_since = -1
			stale = now - owner[1].to_int() > LOCK_STALE_S
		if stale:
			print("test lock: breaking a stale lock (%s)" % " ".join(owner).strip_edges())
			# Rename first (atomic): of two waiters that both saw it stale, only one moves it.
			var gone := "user://test_suite.lock.stale.%d" % OS.get_process_id()
			if DirAccess.rename_absolute(LOCK_DIR, gone) == OK:
				_rm_tree(gone)
			continue
		if not said:
			said = true
			print("test lock: waiting for pid %s (%s)" % [owner[0], owner[2] if owner.size() > 2 else "?"])
		OS.delay_msec(250)

## Heartbeat: "<pid>\n<unix time>\n<project path>". Called before every test.
func _beat() -> void:
	if not _lock_held:
		return
	var f := FileAccess.open(LOCK_FILE, FileAccess.WRITE)
	if f != null:
		f.store_string("%d\n%d\n%s\n" % [OS.get_process_id(), int(Time.get_unix_time_from_system()),
				ProjectSettings.globalize_path("res://")])
		f.close()

func _release_lock() -> void:
	if tmp_dir != "":
		_rm_tree(tmp_dir)
	if _lock_held:
		_lock_held = false
		_rm_tree(LOCK_DIR)

func _sweep_tmp() -> void:
	if not _lock_held:
		return
	for d in DirAccess.get_directories_at(TMP_ROOT):
		if d != str(OS.get_process_id()):
			_rm_tree(TMP_ROOT + d + "/")

static func _rm_tree(dir: String) -> void:
	dir = dir if dir.ends_with("/") else dir + "/"
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir + f)
	for d in DirAccess.get_directories_at(dir):
		_rm_tree(dir + d)
	DirAccess.remove_absolute(dir)

func _finalize() -> void:
	_release_lock()
	# Errors logged after the summary (quit() lets the frame finish; nodes and the tree are torn down after it)
	# still fail the run. quit() here only sets the exit code; the process is already on its way out.
	if _summary_errs >= 0 and _errs.count > _summary_errs:
		print("script errors after the summary: %d" % (_errs.count - _summary_errs))
		_print_errors(_summary_errs)
		quit(1)

func _init() -> void:
	_take_lock()
	_sweep_tmp()
	tmp_dir = TMP_ROOT + "%d/" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(tmp_dir)
	OS.add_logger(_errs)
	_only = OS.get_environment("COLONY_TEST_ONLY")
	if _only != "":
		print("test filter: COLONY_TEST_ONLY=%s (built-in tests skipped)" % _only)
	else:
		_shard = OS.get_environment("COLONY_TEST_SHARD")
	if not _shard_ok():
		failed += 1
		_scene_done = true  # nothing runs; the summary says 1 failed
		print("FAIL COLONY_TEST_SHARD=%s is neither <i>/<n> with i < n nor alone" % _shard)
		return
	if _shard != "":
		print("test shard: %s files: %d built-in: %d" % [_shard, _test_files().size(), int(_built_in())])
	for t in ([] if not _built_in() else [
		"test_determinism_same_seed", "test_different_seeds_differ",
		"test_seam_noise_continuous", "test_seam_tiles_continuous",
		"test_poles_are_ice", "test_framerate_independence",
		"test_save_load_roundtrip", "test_save_rejects_future_version",
		"test_collision_directed", "test_collision_random_walk",
		"test_hero_crosses_seam",
		"test_colony_landing", "test_colony_determinism", "test_chain_runs_unattended",
		"test_construction_and_cancel", "test_worker_caps", "test_food_and_hunger",
		"test_colony_across_seam", "test_hero_gathers", "test_save_v2_roundtrip", "test_save_v1_migrates",
		"test_landing_to_sawmill_playthrough",
		"test_daynight_cycle_determinism", "test_cold_shelter_campfire_difficulty",
		"test_stalkers_night_only_avoid_light_leave_at_dawn", "test_hunting_grazer",
		"test_hero_death_and_respawn", "test_game_over_only_on_hard",
		"test_save_v3_roundtrip", "test_save_v2_migrates_to_v3",
	]):
		_cur = t
		_beat()
		_test_failed = false
		var e0 := _errs.count
		var t0 := Time.get_ticks_msec()
		call(t)
		if _errs.count > e0:
			check(false, "%d engine/script error(s) during the test" % (_errs.count - e0))
		if _test_failed:
			failed += 1
		else:
			passed += 1
		print(("FAIL " if _test_failed else "PASS ") + t + "  (%d ms)" % (Time.get_ticks_msec() - t0))
	_run_files("test_")
	if _only != "" and _file_objs.is_empty():
		failed += 1
		print("FAIL COLONY_TEST_ONLY=%s matched no tests/test_*.gd file" % _only)
	# Scene-level tests need the tree running; they run on the first frame (_process below).

var _scene_done := false
var _scene_files: Array = []  # lane files whose scene_test_* methods are still to run, one file per frame
var _scene_next := -1         # index into _scene_files; -1 = the built-in scene tests have not run yet
var _only := ""             # COLONY_TEST_ONLY filter ("" = everything)
var _shard := ""            # COLONY_TEST_SHARD ("" = everything)
var _settle := 0            # frames run after the scene tests, before the summary
const SETTLE_FRAMES := 10   # lets nodes the scene tests left in the tree run; their errors count too
var _summary_errs := -1     # _errs.count when the summary printed (-1 = not yet)

func _process(_delta: float) -> bool:
	if _scene_done:
		_settle += 1
		if _settle == SETTLE_FRAMES:
			_summary()
		return false
	if _scene_next >= 0:
		# One lane file per frame: the frame end flushes the engine's message queue (deferred calls, redraws, the
		# Scaler's first _check) and deletes what the file queue_free'd. All files in one frame overflowed the
		# 32 MB queue in v0.1.8 (crash in test_music after 865 tests).
		if _scene_next < _scene_files.size():
			_run_file(_scene_files[_scene_next], "scene_test_")
			_scene_next += 1
			return false
		_scene_done = true
		return false
	for t in ([] if not _built_in() else ["test_main_input_wiring", "test_render_crosses_seam_smoothly",
			"test_mouse_picking_near_seam", "test_build_mode_places_via_command", "test_map_view_picks_building",
			"test_title_new_game_continue_game_over"]):
		_cur = t
		_beat()
		_test_failed = false
		var e0 := _errs.count
		call(t)
		if _errs.count > e0:
			check(false, "%d engine/script error(s) during the test" % (_errs.count - e0))
		if _test_failed:
			failed += 1
		else:
			passed += 1
		print(("FAIL " if _test_failed else "PASS ") + t)
	_scene_files = _test_files()
	_scene_next = 0
	return false

## The summary: "N passed, M failed" (format fixed, other tools grep it), then "script errors: N" for the whole run
## so far; any error fails the run even if every test passed.
func _summary() -> void:
	var n := _errs.count
	_summary_errs = n
	for f in _file_ms:
		print("file ms: %s %d" % [f, _file_ms[f]])
	print("%d passed, %d failed" % [passed, failed])
	print("script errors: %d" % n)
	_print_errors(0)
	quit(1 if failed > 0 or n > 0 else 0)

## Prints the first few distinct error messages logged since index `from` with their counts.
func _print_errors(from: int) -> void:
	var counts := {}
	for i in range(from, _errs.messages.size()):
		var msg: String = _errs.messages[i]
		counts[msg] = int(counts.get(msg, 0)) + 1
	var shown := 0
	for msg in counts:
		if shown == 8:
			print("  error ... %d more distinct message(s)" % (counts.size() - shown))
			break
		print("  error x%d: %s" % [counts[msg], msg])
		shown += 1

## Lane test files: every res://tests/test_*.gd (sorted by name) is loaded once; each method whose
## name starts with `prefix` is called with this runner as its only argument (use t.check(cond, msg),
## t.root for scene tests). "test_" methods run in _init (pure), "scene_test_" ones from the first frame on, one file per frame.
## A file that fails to parse/load/instantiate counts as ONE failure "<file>:LOAD" (with the errors
## shown); a file with no test_*/scene_test_* methods counts as one failure "<file>:EMPTY". Either way
## the remaining files still run. Script errors inside a test are caught by the ErrorCounter.
var _file_objs := {}
var _file_ms := {}  # test file -> ms spent loading it and in all its tests ("file ms:" lines before the summary)
func _run_files(prefix: String) -> void:
	for f in _test_files():
		_run_file(f, prefix)

## The built-in tests of this file run with no filter, or in part 0 of the parts.
func _built_in() -> bool:
	return _only == "" and (_shard == "" or _shard.begins_with("0/"))

func _shard_ok() -> bool:
	if _shard == "" or _shard == "alone":
		return true
	var p := _shard.split("/")
	return p.size() == 2 and p[0].is_valid_int() and p[1].is_valid_int() and p[0].to_int() >= 0 \
			and p[0].to_int() < p[1].to_int() and p[0] == str(p[0].to_int())

## The files of this part, sorted by name. Every process works out the same split from the same list: the slowest file
## first, each to the part with the least work so far. The whole list is dealt out, also files that are gone, and files
## missing from it come last: so adding or removing a test file never moves another one to a different part (what runs
## before a test only changes when the list does). A file missing from tests/shard_times.txt counts as an average one,
## and runs alone if it reads a clock (it may hold a time budget).
const SHARD_TIMES := "res://tests/shard_times.txt"
func _shard_pick(files: Array) -> Array:
	var ms := {}
	var alone := {}
	var total := 0
	for line in FileAccess.get_file_as_string(SHARD_TIMES).split("\n"):
		var w := line.strip_edges().split(" ", false)
		if w.size() < 2 or w[0].begins_with("#"):
			continue
		ms[w[1]] = w[0].to_int()
		total += w[0].to_int()
		if w.size() > 2 and w[2] == "alone":
			alone[w[1]] = true
	var usual := total / maxi(ms.size(), 1)
	var built_in := int(ms.get("built-in", 0))
	ms.erase("built-in")
	var order: Array = ms.keys()
	order.sort_custom(func(a, b): return ms[a] > ms[b] or (ms[a] == ms[b] and a < b))
	for f in files:
		if not ms.has(f):
			ms[f] = usual
			order.append(f)
			if FileAccess.get_file_as_string("res://tests/" + f).contains("get_ticks_"):
				alone[f] = true
	var picked: Array = []
	var sums: Array[int] = []
	sums.resize(1 if _shard == "alone" else _shard.get_slice("/", 1).to_int())
	sums[0] = built_in
	for f in order:
		var here := _shard == "alone"
		if not alone.has(f):
			var to := sums.find(sums.min())
			sums[to] += int(ms[f])
			here = not here and to == _shard.get_slice("/", 0).to_int()
		if here and files.has(f):
			picked.append(f)
	picked.sort()
	return picked

## Every res://tests/test_*.gd (filtered by COLONY_TEST_ONLY or COLONY_TEST_SHARD), sorted by name.
var _files_memo: Array = []
func _test_files() -> Array:
	if not _files_memo.is_empty():
		return _files_memo
	var files: Array = []
	for f in DirAccess.get_files_at("res://tests"):
		if f.begins_with("test_") and f.ends_with(".gd") and (_only == "" or f.contains(_only)):
			files.append(f)
	files.sort()
	_files_memo = files if _shard == "" else _shard_pick(files)
	return _files_memo

## Runs the `prefix` methods of one lane file (loaded once, on first use).
func _run_file(f: String, prefix: String) -> void:
	var f0 := Time.get_ticks_msec()
	Ambient.view_biome = 0  # static: a file that draws a map leaves its biome's weather on for the files after it
	if not _file_objs.has(f):
		_file_objs[f] = _load_file(f)
		_file_ms[f] = Time.get_ticks_msec() - f0
	var obj = _file_objs[f]
	if obj == null:
		return  # already counted once as <file>:LOAD or <file>:EMPTY
	for m in obj.get_script().get_script_method_list():
		var name: String = m.name
		if not name.begins_with(prefix):
			continue
		_cur = f + ":" + name
		_beat()
		_test_failed = false
		var e0 := _errs.count
		var t0 := Time.get_ticks_msec()
		obj.call(name, self)
		var ms := Time.get_ticks_msec() - t0
		_file_ms[f] += ms
		if _errs.count > e0:
			check(false, "%d engine/script error(s) during the test" % (_errs.count - e0))
		if _test_failed:
			failed += 1
		else:
			passed += 1
		print(("FAIL " if _test_failed else "PASS ") + _cur + "  (%d ms)" % ms)

## Loads and instantiates one lane file. Never calls into an invalid script (an invalid call there
## would abort _run_files and silently drop every later file). Returns null after counting a failure.
func _load_file(f: String) -> Object:
	var path := "res://tests/" + f
	var e0 := _errs.count
	var scr = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE)
	var obj: Object = null
	var why := ""
	if scr == null:
		why = "load() returned null"
	elif not (scr is Script):
		why = "not a script resource"
	elif not scr.can_instantiate():
		why = "script does not compile (parse/compile error)"
	else:
		obj = scr.new()
		if obj == null:
			why = "could not create an instance"
		elif _errs.count > e0:
			why = "engine/script error(s) while loading or creating the instance"
	if why != "":
		_fail_file(f + ":LOAD", why, e0)
		return null
	var n := 0
	for m in obj.get_script().get_script_method_list():
		var mname: String = m.name
		if mname.begins_with("test_") or mname.begins_with("scene_test_"):
			n += 1
	if n == 0:
		_fail_file(f + ":EMPTY", "no test_* or scene_test_* methods found (empty lane file hides nothing)", e0)
		return null
	return obj

func _fail_file(name: String, why: String, e0: int) -> void:
	_cur = name
	_test_failed = false
	check(false, why)
	for i in range(e0, _errs.messages.size()):
		check(false, _errs.messages[i])
	failed += 1
	print("FAIL " + name)

## Each test counts once; any failed check inside marks it failed (and logs why).
func check(cond: bool, msg: String) -> void:
	if not cond:
		printerr("  [%s] %s" % [_cur, msg])
		_test_failed = true

# --- World generation ---------------------------------------------------------

const SAMPLE_CHUNKS := [[0, 160], [639, 160], [1, 100], [320, 200], [77, 5], [500, 314]]

func test_determinism_same_seed() -> void:
	var a = WorldGen.new(SEED)
	var b = WorldGen.new(SEED)
	for c in SAMPLE_CHUNKS:
		check(a.generate_chunk(c[0], c[1]) == b.generate_chunk(c[0], c[1]), "chunk %s differs for same seed" % [c])
	# Wrapped chunk index means the same chunk.
	check(a.generate_chunk(-1, 160) == a.generate_chunk(Defs.WORLD_WIDTH_CHUNKS - 1, 160), "cx=-1 != cx=W-1")
	# Single-tile path agrees with the chunk path.
	var ch: PackedByteArray = a.generate_chunk(320, 200)
	for i in [0, 31, 500, 1023]:
		var x: int = 320 * 32 + i % 32
		var y: int = 200 * 32 + i / 32
		check(a.terrain_at(x, y) == ch[i], "terrain_at disagrees with chunk at %d" % i)

func test_different_seeds_differ() -> void:
	var a = WorldGen.new(SEED)
	var b = WorldGen.new(SEED + 1)
	var diff := 0
	for c in SAMPLE_CHUNKS:
		if a.generate_chunk(c[0], c[1]) != b.generate_chunk(c[0], c[1]):
			diff += 1
	check(diff >= SAMPLE_CHUNKS.size() - 1, "only %d/%d chunks differ between seeds" % [diff, SAMPLE_CHUNKS.size()])

func test_seam_noise_continuous() -> void:
	var g = WorldGen.new(SEED)
	var worst_seam := 0.0
	var worst_inner := 0.0
	for y in range(3000, 7000, 37):
		# x = W is the same point as x = 0 (cylinder), so x = -1 is x = W-1.
		check(absf(g.elevation_at_raw(-1.0, y) - g.elevation_at(Defs.WORLD_W - 1, y)) < 1e-4, "x=-1 != x=W-1 at y=%d" % y)
		worst_seam = maxf(worst_seam, absf(g.elevation_at(Defs.WORLD_W - 1, y) - g.elevation_at(0, y)))
		worst_inner = maxf(worst_inner, absf(g.elevation_at(5000, y) - g.elevation_at(5001, y)))
	check(worst_seam <= worst_inner * 1.5 + 0.005, "seam step %.4f vs interior step %.4f" % [worst_seam, worst_inner])

func test_seam_tiles_continuous() -> void:
	var w = World.new(SEED)
	var seam_mismatch := 0
	var inner_mismatch := 0
	var rows := 0
	for y in range(Defs.POLAR_BAND + 60, Defs.WORLD_H - Defs.POLAR_BAND - 60, 7):
		rows += 1
		if w.tile(Defs.WORLD_W - 1, y) != w.tile(0, y): seam_mismatch += 1
		if w.tile(9000, y) != w.tile(9001, y): inner_mismatch += 1
		check(w.tile(-1, y) == w.tile(Defs.WORLD_W - 1, y), "tile(-1) wrap broken at y=%d" % y)
	# Neighbouring columns differ at roughly the same rate across the seam as anywhere else.
	var limit := int(inner_mismatch * 2.0) + rows / 50 + 5
	check(seam_mismatch <= limit, "seam mismatches %d > %d (interior %d of %d rows)" % [seam_mismatch, limit, inner_mismatch, rows])

func test_poles_are_ice() -> void:
	var w = World.new(SEED)
	for x in range(0, Defs.WORLD_W, 997):
		check(w.tile(x, 0) == Defs.Terrain.ICE and w.tile(x, Defs.POLAR_BAND - 50) == Defs.Terrain.ICE, "north not ice at x=%d" % x)
		check(w.tile(x, Defs.WORLD_H - 1) == Defs.Terrain.ICE, "south not ice at x=%d" % x)

# --- Sim / clock ----------------------------------------------------------------

## A fixed command script keyed by tick (like recorded input).
func _script() -> Array:
	return [
		Commands.move(0, 1, 0), Commands.move(40, 1, 1), Commands.set_speed(60, 3),
		Commands.move(90, 0, -1), Commands.set_paused(120, true),
		Commands.move(150, -1, 0), Commands.set_speed(200, 2), Commands.move(260, -1, 1),
		Commands.move(330, 0, 0),
	]

func _run_with_deltas(deltas_fn: Callable, end_tick: int) -> int:
	var s = Sim.new()
	s.new_game(SEED)
	for c in _script():
		s.enqueue(c.duplicate())
	var clock = SimClock.new(s)
	var frame := 0
	var paused_frames := 0
	while s.tick < end_tick and frame < 200000:
		if s.paused:
			paused_frames += 1
			if paused_frames == 7:   # "player" unpauses after a few frames, whatever their length
				s.enqueue(Commands.set_paused(s.tick, false))
		clock.advance(deltas_fn.call(frame), end_tick)
		frame += 1
	return s.state_hash() if s.tick == end_tick else -1

func test_framerate_independence() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 99
	var jitter := []
	for i in 200000:
		jitter.append(r.randf_range(0.001, 0.09))
	var h240 := _run_with_deltas(func(_f): return 1.0 / 240.0, 400)
	var h40 := _run_with_deltas(func(_f): return 1.0 / 40.0, 400)
	var hj := _run_with_deltas(func(f): return jitter[f], 400)
	check(h240 != -1, "240 fps run did not reach tick 400")
	check(h240 == h40, "240 fps and 40 fps runs differ")
	check(h240 == hj, "240 fps and jittery-frame runs differ")
	# Sanity: the script actually moved the hero.
	var s = Sim.new(); s.new_game(SEED)
	var start := Vector2i(s.hero_x, s.hero_y)
	for c in _script(): s.enqueue(c.duplicate())
	for i in 100: s.step()
	check(Vector2i(s.hero_x, s.hero_y) != start, "hero never moved")

func test_save_load_roundtrip() -> void:
	var a = Sim.new()
	a.new_game(SEED)
	a.rng.randi()   # advance the RNG so its state matters
	for c in _script(): a.enqueue(c.duplicate())
	for i in 100: a.step()
	var path := tmp_dir + "test_save.json"
	check(SaveSystem.save_file(path, a, 1) == "", "save failed")
	var b = Sim.new()
	var err := SaveSystem.load_file(path, b)
	check(err == "", "load failed: " + err)
	check(a.state_array() == b.state_array(), "state differs after load: %s vs %s" % [a.state_array(), b.state_array()])
	for i in 100:
		a.step(); b.step()
	check(a.state_hash() == b.state_hash(), "states diverge after continuing")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func test_save_rejects_future_version() -> void:
	Skies.both(func(live): _save_rejects_future_version(live))

func _save_rejects_future_version(live: bool) -> void:
	var s = Sim.new(); s.new_game(SEED)
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	check(int(d["version"]) == Skies.save_version(live), "save version %d" % int(d["version"]))
	d["version"] = SaveSystem.WEATHER_SAVE_VERSION + 1      # newer than every version this build writes
	check(SaveSystem.from_json(JSON.stringify(d), Sim.new()) != "", "future version accepted")
	if not live:      # a world without sun and weather in it is never a version 8 or 9 one
		for v in [SaveSystem.SUN_SAVE_VERSION, SaveSystem.WEATHER_SAVE_VERSION]:
			d["version"] = v
			check(SaveSystem.from_json(JSON.stringify(d), Sim.new()) != "", "version %d without its sky accepted" % v)
	check(SaveSystem.from_json("{}", Sim.new()) != "", "empty object accepted")

# --- Collision ------------------------------------------------------------------

## Find a passable tile whose east neighbour is the given terrain.
func _find_east_of(s, terrain: int) -> Vector2i:
	var t0: Vector2i = s.hero_tile()
	for r in range(0, 600):
		for y in [t0.y - r, t0.y + r]:
			for x in range(t0.x - 600, t0.x + 600):
				if s.world.tile(x + 1, y) == terrain and s._clear3(x - 1, y):
					return Vector2i(x, y)
	return Vector2i(-1, -1)

func test_collision_directed() -> void:
	for terrain in [Defs.Terrain.WATER, Defs.Terrain.MOUNTAIN]:
		var s = Sim.new(); s.new_game(SEED)
		var p := _find_east_of(s, terrain)
		check(p.x != -1, "no %s found near spawn" % Defs.TERRAIN_NAMES[terrain])
		if p.x == -1: continue
		s.hero_x = posmod(p.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
		s.hero_y = p.y * Defs.SUB + Defs.SUB / 2
		s.enqueue(Commands.move(s.tick, 1, 0))
		for i in 60:
			s.step()
		var wall := posmod(p.x + 1, Defs.WORLD_W) * Defs.SUB
		var right_edge: int = s.hero_x + Defs.HERO_HALF
		if terrain == Defs.Terrain.WATER:   # swim lane: the hero swims into plain water (bridge decks, v0.2.3, are not water here)
			check(right_edge > wall, "hero did not wade into water: right edge %d vs bank %d" % [right_edge, wall])
			continue
		check(right_edge <= wall, "hero entered %s: right edge %d > wall %d" % [Defs.TERRAIN_NAMES[terrain], right_edge, wall])
		check(right_edge >= wall - 2, "hero stopped short of %s: %d vs %d" % [Defs.TERRAIN_NAMES[terrain], right_edge, wall])

func test_collision_random_walk() -> void:
	var s = Sim.new(); s.new_game(SEED + 7)
	var r := RandomNumberGenerator.new(); r.seed = 5
	var bad := 0
	for i in 4000:
		if i % 25 == 0:
			s.enqueue(Commands.move(s.tick, r.randi_range(-1, 1), r.randi_range(-1, 1)))
		s.step()
		if not s.hero_swim_free(s.hero_x, s.hero_y):   # (open water is free: the hero swims)
			bad += 1
	check(bad == 0, "hero overlapped impassable tiles on %d ticks" % bad)

func test_hero_crosses_seam() -> void:
	var s = Sim.new(); s.new_game(SEED, Defs.WORLD_W - 3)
	# Place the hero just west of the seam on a clear row, then walk east across it.
	var spot: Vector2i = s.find_landing(Defs.WORLD_W - 2, s.hero_tile().y)
	s.hero_x = spot.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = spot.y * Defs.SUB + Defs.SUB / 2
	var start_x: int = s.hero_x
	s.enqueue(Commands.move(s.tick, 1, 0))
	var travelled := 0
	for i in 20:
		var before: int = s.hero_x
		s.step()
		travelled += Defs.wrap_delta_sub(s.hero_x, before)
	check(travelled > 0 and s.hero_x >= 0 and s.hero_x < Defs.WORLD_W_SUB, "bad x after walking: %d" % s.hero_x)
	if spot.x >= Defs.WORLD_W - 3 and travelled >= 20 * Defs.HERO_SPEED:
		check(s.hero_x < start_x, "hero did not wrap past x=0 (x=%d)" % s.hero_x)

# --- Scene-level (main.gd wiring) --------------------------------------------------

func _key_event(k: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = true
	return e

func _new_main():
	var m = load("res://game/main.gd").new()
	m.show_title = false                   # straight into a game, like --no-title
	m.save_dir = tmp_dir + "test_saves/"
	root.add_child(m)
	m.quick_path = tmp_dir + "test_quick.json"
	return m

func test_main_input_wiring() -> void:
	var m = _new_main()
	# Controls lane (Minecraft-like keys): P pauses, - / = change speed, Ctrl+wheel zooms (plain wheel = hotbar),
	# F5/F9 quick-save/load keys are gone (Save & Quit + autosave), so the save round trip calls quick_save/quick_load.
	m._unhandled_input(_key_event(KEY_P))
	m._process(0.05)   # commands land at the next tick boundary (one tick = 33 ms)
	check(m.sim.paused, "P did not pause")
	m._unhandled_input(_key_event(KEY_EQUAL))
	m._unhandled_input(_key_event(KEY_EQUAL))
	m._process(0.016)
	check(m.sim.speed == 3, "= = did not set speed 3 (got %d)" % m.sim.speed)
	m._unhandled_input(_key_event(KEY_P))
	m._process(0.016)
	check(not m.sim.paused, "P did not unpause")
	m._unhandled_input(_key_event(KEY_MINUS))
	m._unhandled_input(_key_event(KEY_MINUS))
	# Save, walk away, load -> back where we saved.
	m.quick_save()
	var saved := Vector2i(m.sim.hero_x, m.sim.hero_y)
	var saved_tick: int = m.sim.tick
	m.move_override = Vector2i(1, 1)
	for i in 60:
		m._process(1.0 / 60.0)
	m.move_override = Vector2i.ZERO
	m._process(1.0 / 60.0)
	check(Vector2i(m.sim.hero_x, m.sim.hero_y) != saved or m.sim.tick != saved_tick, "nothing changed after walking")
	m.quick_load()
	check(Vector2i(m.sim.hero_x, m.sim.hero_y) == saved and m.sim.tick == saved_tick, "quick_load did not restore the quick_save state")
	# Zoom (Ctrl+wheel), pause menu, debug overlay.
	var z: int = m.zoom
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel.ctrl_pressed = true
	wheel.pressed = true
	m._unhandled_input(wheel)
	check(m.zoom == z - 1, "Ctrl+wheel down did not zoom out")
	for i in 10:
		m._unhandled_input(wheel)
	check(m.zoom == m.ZOOM_MIN, "zoom-out cap not enforced")
	m._unhandled_input(_key_event(KEY_ESCAPE))
	check(m.hud.panel.visible, "Esc did not open settings")
	m._unhandled_input(_key_event(KEY_ESCAPE))
	check(not m.hud.panel.visible, "Esc did not close settings")
	m._unhandled_input(_key_event(KEY_F3))
	check(m.hud.debug_label.visible, "F3 did not show the overlay")
	m.queue_free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_dir + "test_quick.json"))

func test_render_crosses_seam_smoothly() -> void:
	var m = _new_main()
	var s = Sim.new()
	s.new_game(SEED, Defs.WORLD_W - 3)
	# A row with a clear 3-tile-high corridor from x = W-4 to x = 4, so the walk really crosses.
	var spot := Vector2i(-1, -1)
	for y in range(Defs.WORLD_H / 2, Defs.WORLD_H / 2 + 3000):
		var clear := true
		for x in range(Defs.WORLD_W - 4, Defs.WORLD_W + 5):
			if not s._clear3(x, y):
				clear = false
				break
		if clear:
			spot = Vector2i(Defs.WORLD_W - 3, y)
			break
	check(spot.x != -1, "no clear corridor across the seam found")
	if spot.x == -1:
		return
	s.hero_x = spot.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = spot.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	m.sim = s
	m.clock.sim = s
	m.chunks.setup(s.world)
	m._reset_view()
	m.move_override = Vector2i(1, 0)
	var last_x: float = INF
	var worst_jump := 0.0
	var start_tile := spot.x
	for i in 240:
		m._process(1.0 / 120.0)
		var x: float = m.render_px.x
		if last_x != INF:
			worst_jump = maxf(worst_jump, absf(x - last_x))
		last_x = x
	# 7.5 tiles/s * 16 px at 120 fps = 1 px per frame; anything near a world width = a teleport.
	check(worst_jump < 8.0, "render x jumped %.1f px in one frame" % worst_jump)
	check(s.hero_tile().x < start_tile, "hero did not wrap to the east side (tile x %d)" % s.hero_tile().x)
	check(m.laps == 1 and m.render_px.x > Defs.WORLD_W * Defs.TILE_PX, "render x did not continue past W (laps %d, x %.1f)" % [m.laps, m.render_px.x])
	# Chunks on both sides of the seam are drawn (unwrapped keys W-1 and W).
	var keys: Array = m.chunks._live.keys()
	var cy: int = spot.y / Defs.CHUNK_SIZE
	check(keys.has(Vector2i(Defs.WORLD_WIDTH_CHUNKS - 1, cy)) and keys.has(Vector2i(Defs.WORLD_WIDTH_CHUNKS, cy)), "chunks either side of the seam not loaded")
	m.queue_free()

# --- Colony ---------------------------------------------------------------------

## A valid spot for a building near `near`, with a free walkway ring around it.
func _spot(s, kind: String, near: Vector2i, min_r: int = 2) -> Vector2i:
	var sz: Vector2i = Defs.BUILDINGS[kind].size
	for r in range(min_r, 40):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var x := posmod(near.x + ox, Defs.WORLD_W)
				var y := near.y + oy
				if s.placement_error(kind, x, y) != "":
					continue
				var ok := true
				for ry in range(-1, sz.y + 1):
					for rx in range(-1, sz.x + 1):
						if s.world.blocked.has(Defs.tkey(x + rx, y + ry)) or not s.world.passable(x + rx, y + ry):
							ok = false
				if ok:
					return Vector2i(x, y)
	return Vector2i(-1, -1)

## Place a building through a command and (optionally) finish it instantly. Returns its id.
func _build(s, kind: String, near: Vector2i, finish: bool) -> int:
	var p := _spot(s, kind, near)
	check(p.x != -1, "no spot for %s" % kind)
	var before: int = s.colony.next_id
	s.enqueue(Commands.place(s.tick, kind, p.x, p.y))
	s.step()
	var b = s.colony.building(before)
	check(b != null and b.kind == kind, "%s was not placed at %s" % [kind, p])
	if b == null:
		return 0
	if finish:
		s.colony.debug_complete(b.id)
	return b.id

## Nearest tile of a terrain to `from` (square rings), or `from` if none within max_r.
func _nearest(s, terrain: int, from: Vector2i, max_r: int) -> Vector2i:
	for r in max_r:
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) == r and s.world.tile(from.x + ox, from.y + oy) == terrain:
					return Vector2i(posmod(from.x + ox, Defs.WORLD_W), from.y + oy)
	return from

func _steps(s, n: int) -> void:
	for i in n:
		s.step()

func test_colony_landing() -> void:
	var s = Sim.new(); s.new_game(SEED)
	var c = s.colony
	check(c.population() == Defs.START_COLONISTS, "population %d" % c.population())
	check(c.idle_count() == Defs.START_COLONISTS, "not all idle at landing")
	check(c.buildings.size() == 1 and c.buildings[0].kind == "crate" and c.buildings[0].done, "no finished supply crate")
	check(c.stock == Defs.START_STOCK, "crate stock %s" % [c.stock])
	check(Defs.tile_dist(c.home, s.hero_tile()) <= 6, "crate far from hero")
	for a in c.agents:
		check(s.world.passable(a.x / Defs.SUB, a.y / Defs.SUB), "colonist %d on a blocked tile" % a.id)
	check(s.hero_free(s.hero_x, s.hero_y), "hero blocked at landing")
	# Generated features exist: berry bushes and boulders appear in grass/forest.
	var bushes := 0
	var boulders := 0
	var h: Vector2i = s.hero_tile()
	for y in range(h.y - 60, h.y + 60):
		for x in range(h.x - 60, h.x + 60):
			var t: int = s.world.tile(x, y)
			bushes += int(t == Defs.Terrain.BUSH)
			boulders += int(t == Defs.Terrain.BOULDER)
	check(bushes > 20 and boulders > 20, "few features near landing: %d bushes, %d boulders" % [bushes, boulders])

func _colony_script(s) -> void:
	var h: Vector2i = s.colony.home
	var p1 := _spot(s, "storage", h)
	var p2 := _spot(s, "woodcutter", h, 5)
	s.enqueue(Commands.place(5, "storage", p1.x, p1.y))
	s.enqueue(Commands.place(20, "woodcutter", p2.x, p2.y))
	s.enqueue(Commands.set_speed(100, 3))
	s.enqueue(Commands.move(200, 1, 0))
	s.enqueue(Commands.move(260, 0, 0))

func test_colony_determinism() -> void:
	var hashes: Array = []
	var done := 0
	for run in 2:
		var s = Sim.new(); s.new_game(SEED)
		_colony_script(s)
		_steps(s, 4000)
		# Staff the woodcutter once it exists (same tick in both runs).
		for b in s.colony.buildings:
			if b.kind == "woodcutter":
				s.enqueue(Commands.set_workers(s.tick, b.id, 2))
		_steps(s, 2000)
		hashes.append(s.state_hash())
		for b in s.colony.buildings:
			done += int(b.done)
	check(hashes[0] == hashes[1], "same seed + commands gave different colony states")
	check(done >= 4, "the scripted buildings were not built (%d done over both runs)" % done)

func test_chain_runs_unattended() -> void:
	var s = Sim.new(); s.new_game(SEED)
	var h: Vector2i = s.colony.home
	var wc := _build(s, "woodcutter", _nearest(s, Defs.Terrain.FOREST, h, 50), true)
	var mill := _build(s, "sawmill", h, true)
	s.enqueue(Commands.set_workers(s.tick, wc, 2))
	s.enqueue(Commands.set_workers(s.tick, mill, 2))
	_steps(s, 1800)
	var p1: int = s.colony.stock[Defs.Res.PLANKS]
	_steps(s, 1800)
	var p2: int = s.colony.stock[Defs.Res.PLANKS]
	_steps(s, 1800)
	var p3: int = s.colony.stock[Defs.Res.PLANKS]
	check(p1 > 0 and p2 > p1 and p3 > p2, "planks in storage did not keep rising: %d -> %d -> %d" % [p1, p2, p3])
	check(s.colony.produced[Defs.Res.LOGS] > 0, "the woodcutter cut no logs")
	check(s.colony.idle_count() == 1, "expected 1 idle hauler, got %d" % s.colony.idle_count())

func test_construction_and_cancel() -> void:
	var s = Sim.new(); s.new_game(SEED)
	var c = s.colony
	var logs0: int = c.stock[Defs.Res.LOGS]
	var id := _build(s, "storage", c.home, false)
	var cap0: int = c.capacity()
	var done_at := -1
	for i in 4000:
		s.step()
		if c.building(id).done:
			done_at = s.tick
			break
	check(done_at > 0, "storage never finished")
	# The cost is charged (balance 12-05: storage 15 -> 40 logs; the number lives in Defs, not here).
	var st_logs := int(Defs.BUILDINGS.storage.cost[Defs.Res.LOGS])
	check(c.stock[Defs.Res.LOGS] == logs0 - st_logs, "logs %d, expected %d" % [c.stock[Defs.Res.LOGS], logs0 - st_logs])
	check(c.capacity() == cap0 + 300, "capacity did not grow")
	# Cancel a half-supplied site: everything comes back. Balance 12-05: the storage now takes all the landing logs,
	# so top the stock up with the sawmill's cost (this tests the refund, not the economy).
	for r in [Defs.Res.LOGS, Defs.Res.STONE]:
		c.stock[r] += int(Defs.BUILDINGS.sawmill.cost[r])
	var before: Array = c.stock.duplicate()
	var id2 := _build(s, "sawmill", c.home, false)
	var hauled := false
	for i in 1500:
		s.step()
		var b = c.building(id2)
		if b.delivered[Defs.Res.LOGS] > 0 and b.incoming[Defs.Res.LOGS] + b.incoming[Defs.Res.STONE] > 0:
			hauled = true
			break
	check(hauled, "no materials delivered to the sawmill site")
	s.enqueue(Commands.cancel(s.tick, id2))
	s.step()
	check(c.building(id2) == null, "site not removed")
	check(c.stock[Defs.Res.LOGS] == before[Defs.Res.LOGS] and c.stock[Defs.Res.STONE] == before[Defs.Res.STONE],
		"refund wrong: logs %d/%d stone %d/%d" % [c.stock[0], before[0], c.stock[1], before[1]])
	check(c.stock_reserved == Defs.zeros(), "reservations leaked: %s" % [c.stock_reserved])   # stage 2: RES_COUNT long
	for a in c.agents:
		check(a.carry == -1 or a.task.get("to", -1) == 0, "colonist %d still carries for the cancelled site" % a.id)

func test_worker_caps() -> void:
	var s = Sim.new(); s.new_game(SEED)
	var c = s.colony
	var a := _build(s, "woodcutter", c.home, true)
	var b := _build(s, "quarry", c.home, true)
	var f := _build(s, "forager", c.home, true)
	var site := _build(s, "sawmill", c.home, false)
	s.enqueue(Commands.set_workers(s.tick, a, 5)); s.step()
	check(c.building(a).workers == 2 and c.idle_count() == 3, "cap: %d workers, %d idle" % [c.building(a).workers, c.idle_count()])
	s.enqueue(Commands.set_workers(s.tick, b, 2)); s.step()
	s.enqueue(Commands.set_workers(s.tick, f, 2)); s.step()
	check(c.building(f).workers == 1 and c.idle_count() == 0, "ran out of colonists wrong: %d workers, %d idle" % [c.building(f).workers, c.idle_count()])
	s.enqueue(Commands.set_workers(s.tick, site, 2)); s.step()
	check(c.building(site).workers == 0, "a construction site accepted workers")
	s.enqueue(Commands.set_workers(s.tick, a, 0)); s.step()
	check(c.building(a).workers == 0 and c.idle_count() == 2, "unassign: %d idle" % c.idle_count())
	var assigned := 0
	for ag in c.agents:
		if ag.b != 0:
			assigned += 1
	check(assigned == 3 and assigned + c.idle_count() == c.population(), "assigned %d" % assigned)
	_steps(s, 600)
	check(c.building(b).workers <= 2 and c.building(f).workers <= 2, "caps drifted")

func test_food_and_hunger() -> void:
	var s = Sim.new(); s.new_game(SEED)
	var c = s.colony
	var food0: int = c.stock[Defs.Res.FOOD]
	_steps(s, Defs.EAT_INTERVAL)
	check(c.stock[Defs.Res.FOOD] == food0 - Defs.START_COLONISTS, "ate %d, expected %d" % [food0 - c.stock[Defs.Res.FOOD], Defs.START_COLONISTS])
	check(c.productivity() == 100, "fed colony below 100%%")
	c.stock[Defs.Res.FOOD] = 0
	_steps(s, Defs.EAT_INTERVAL)
	var chill: int = c.productivity()
	check(c.hunger == Defs.START_COLONISTS and chill < 100, "no penalty without food (hunger %d, prod %d)" % [c.hunger, chill])
	c.difficulty = Defs.Difficulty.PEACEFUL
	var peaceful: int = c.productivity()
	c.difficulty = Defs.Difficulty.HARD
	var hard: int = c.productivity()
	check(peaceful > chill and chill > hard, "difficulty does not scale the penalty: %d %d %d" % [peaceful, chill, hard])
	c.hunger = 1000
	check(c.productivity() == Defs.HUNGER_FLOOR[Defs.Difficulty.HARD], "floor not applied")
	# Hunger slows real work: the same site builds slower when starving.
	var progress: Array = []
	for starving in [false, true]:
		var t = Sim.new(); t.new_game(SEED)
		var id := _build(t, "shelter", t.colony.home, false)
		var b = t.colony.building(id)
		b.delivered = Defs.BUILDINGS["shelter"].cost.duplicate()
		if starving:
			t.colony.hunger = 4 * Defs.START_COLONISTS
		_steps(t, 150)
		progress.append(b.progress)
	check(progress[1] < progress[0] and progress[1] > 0, "starving builders not slower: %s" % [progress])
	# Eating food restores productivity.
	c.difficulty = Defs.Difficulty.CHILL
	c.hunger = 3
	c.stock[Defs.Res.FOOD] = 50
	_steps(s, Defs.EAT_INTERVAL)
	check(c.hunger == 0, "hunger did not recover (%d)" % c.hunger)

## A clear 2x2-able spot whose footprint straddles x = W-1 | 0, near the seam landing.
func test_colony_across_seam() -> void:
	var s = Sim.new(); s.new_game(SEED, Defs.WORLD_W - 3, Sim.seam_row(World.new(SEED)))
	var c = s.colony
	check(absi(Defs.wrap_dx(c.home.x, 0)) < 12, "landing not at the seam (home x %d)" % c.home.x)
	var spot := Vector2i(-1, -1)
	for dy in range(-50, 51):
		var y: int = c.home.y + dy
		if s.placement_error("storage", Defs.WORLD_W - 1, y) == "":
			spot = Vector2i(Defs.WORLD_W - 1, y)
			break
	check(spot.x != -1, "no straddling storage spot near the seam")
	if spot.x == -1:
		return
	s.enqueue(Commands.place(s.tick, "storage", spot.x, spot.y))
	s.step()
	var id: int = c.next_id - 1
	check(c.building(id) != null and s.world.blocked.has(Defs.tkey(0, spot.y)) and s.world.blocked.has(Defs.tkey(Defs.WORLD_W - 1, spot.y)),
		"footprint not on both sides of the seam")
	# Hauled and built across the seam.
	for i in 5000:
		s.step()
		if c.building(id).done:
			break
	check(c.building(id).done, "storage across the seam was never built (delivered %s)" % [c.building(id).delivered])
	for ag in c.agents:
		check(ag.x >= 0 and ag.x < Defs.WORLD_W_SUB, "colonist %d x %d outside the wrapped range" % [ag.id, ag.x])
	# A path between both sides goes through the seam (short), not around the planet.
	var west := Vector2i(Defs.WORLD_W - 6, spot.y + 3)
	var east := Vector2i(5, spot.y + 3)
	var goals := {Defs.tkey(east.x, east.y): true}
	if s.world.passable(west.x, west.y) and s.world.passable(east.x, east.y):
		var path = Pathfind.find(s.world, west, goals, east)
		check(path != null and path.size() <= 25, "seam path missing or long: %s" % [null if path == null else path.size()])
		if path != null:
			var xs := {}
			for k in path:
				xs[Defs.key_tile(k).x] = true
			check(xs.has(0) and xs.has(Defs.WORLD_W - 1), "path did not cross the seam")
	# Same path search twice = same result (deterministic).
	var a = Pathfind.find(s.world, Vector2i(Defs.WORLD_W - 4, spot.y - 2), {Defs.tkey(3, spot.y + 4): true}, Vector2i(3, spot.y + 4))
	var b = Pathfind.find(s.world, Vector2i(Defs.WORLD_W - 4, spot.y - 2), {Defs.tkey(3, spot.y + 4): true}, Vector2i(3, spot.y + 4))
	check(a == b, "path search not deterministic")
	# Paths route around buildings: none of the steps is a footprint tile.
	if a != null:
		for k in a:
			check(not s.world.blocked.has(k), "path goes through a building")

func test_hero_gathers() -> void:
	var s = Sim.new(); s.new_game(SEED)
	var target := Vector2i(-1, -1)
	var stand := Vector2i(-1, -1)
	var h: Vector2i = s.hero_tile()
	for r in range(1, 80):
		for y in range(h.y - r, h.y + r + 1):
			for x in range(h.x - r, h.x + r + 1):
				if target.x == -1 and s.world.tile(x, y) == Defs.Terrain.FOREST and s._clear3(x - 1, y) and s.world.tile(x - 1, y) != Defs.Terrain.FOREST:
					target = Vector2i(posmod(x, Defs.WORLD_W), y)
					stand = Vector2i(posmod(x - 1, Defs.WORLD_W), y)
		if target.x != -1:
			break
	check(target.x != -1, "no tree near the hero")
	if target.x == -1:
		return
	s.hero_x = stand.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = stand.y * Defs.SUB + Defs.SUB / 2
	# Stage 2 (DESIGN "Hero carrying"): hand-gathered goods go into the hero's pack, not storage.
	var logs0: int = s.pack_count(Defs.Res.LOGS)
	var stock0: int = s.colony.stock[Defs.Res.LOGS]
	s.enqueue(Commands.gather(s.tick, target.x, target.y))
	_steps(s, Defs.HERO_WORK_TICKS + 2)
	check(s.pack_count(Defs.Res.LOGS) == logs0 + 3, "pack logs %d, expected %d" % [s.pack_count(Defs.Res.LOGS), logs0 + 3])
	check(s.colony.stock[Defs.Res.LOGS] == stock0, "hand-gathered logs went into storage")
	check(s.world.tile(target.x, target.y) == Defs.Terrain.STUMP, "tree did not become a stump")
	check(s.world.diff_count() >= 1 and s.hero_gather == -1, "diff not recorded / gather not finished")
	# Out of reach: nothing happens.
	s.enqueue(Commands.gather(s.tick, target.x + 9, target.y))
	_steps(s, Defs.HERO_WORK_TICKS + 2)
	check(s.pack_count(Defs.Res.LOGS) == logs0 + 3, "gathered out of reach")

func test_save_v2_roundtrip() -> void:
	var a = Sim.new(); a.new_game(SEED)
	_colony_script(a)
	_steps(a, 3000)
	for b in a.colony.buildings:
		if b.kind == "woodcutter":
			a.enqueue(Commands.set_workers(a.tick, b.id, 2))
	var p := _spot(a, "forager", a.colony.home)
	a.enqueue(Commands.place(a.tick + 50, "forager", p.x, p.y))   # still queued when saved
	_steps(a, 700)
	var moving := 0
	for ag in a.colony.agents:
		moving += int(not ag.path.is_empty())
	var path := tmp_dir + "test_save_v2.json"
	check(SaveSystem.save_file(path, a, 1) == "", "save failed")
	var b = Sim.new()
	var err := SaveSystem.load_file(path, b)
	check(err == "", "load failed: " + err)
	check(a.state_array() == b.state_array(), "state differs right after load")
	check(a.world.diff_count() > 0 and b.world.diff_count() == a.world.diff_count(), "diffs lost (%d vs %d)" % [a.world.diff_count(), b.world.diff_count()])
	for i in 3000:
		a.step(); b.step()
	check(a.state_hash() == b.state_hash(), "colony diverged after load (moving at save: %d)" % moving)
	check(a.colony.buildings.size() == b.colony.buildings.size() and a.colony.buildings.size() >= 4, "buildings: %d" % a.colony.buildings.size())
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func test_save_v1_migrates() -> void:
	var s = Sim.new(); s.new_game(SEED)
	for c in _script(): s.enqueue(c.duplicate())
	_steps(s, 90)
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	d["version"] = 1
	for k in ["colony", "diffs", "difficulty", "hero_gather", "hero_work"]:
		d["sim"].erase(k)
	var b = Sim.new()
	var err := SaveSystem.from_json(JSON.stringify(d), b)
	check(err == "", "v1 save rejected: " + err)
	if err != "":
		return
	check(b.hero_x == s.hero_x and b.hero_y == s.hero_y and b.tick == s.tick, "hero/tick not kept")
	check(b.colony.population() == Defs.START_COLONISTS and b.colony.buildings.size() == 1, "no fresh landing")
	check(Defs.tile_dist(b.colony.home, b.hero_tile()) <= 6, "landing not at the saved hero position")
	_steps(b, 300)
	check(b.tick == s.tick + 300, "migrated sim does not run")

# --- Scene: mouse picking + build mode ------------------------------------------------

func test_mouse_picking_near_seam() -> void:
	var m = _new_main()
	var s = Sim.new()
	var row: int = Sim.seam_row(World.new(SEED))
	s.new_game(SEED, Defs.WORLD_W - 3, row)
	var spot := Vector2i(Defs.WORLD_W - 2, row)    # 2 tiles west of the seam: offsets +2.. cross it
	s.hero_x = spot.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = spot.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	m.sim = s
	m.clock.sim = s
	m.chunks.setup(s.world)
	m._reset_view()
	for origin_case in 4:
		if origin_case == 1:
			m.chunks.set_origin(m.render_px.x - 7000.0, m.render_px.y + 3000.0)   # far-shifted floating origin
		if origin_case == 2:
			m.chunks.set_origin(snappedf(m.render_px.x + 512.0 * 40, 512.0), m.chunks.origin_y)
		if origin_case == 3:
			m._ux += Defs.WORLD_W_SUB     # one lap later: unwrapped coords a world-width east
			m._seen_x = s.hero_x
		for z in [1, 3, 6]:
			m._set_zoom(z)
			m._process(0.0)
			var c: Vector2 = m.screen_center()
			for dx in [-5, -2, -1, 0, 1, 2, 3, 6]:
				for dy in [-2, 0, 3]:
					# Aim at the middle of the tile dx, dy away from the hero's tile.
					var sp: Vector2 = c + Vector2(dx * Defs.TILE_PX, dy * Defs.TILE_PX) * z
					var want := Vector2i(posmod(spot.x + dx, Defs.WORLD_W), spot.y + dy)
					var got: Vector2i = m.screen_to_tile(sp)
					check(got == want, "origin case %d zoom %d offset %d,%d: got %s want %s" % [origin_case, z, dx, dy, got, want])
					check(m.tile_to_screen(want).distance_to(sp) < 0.01 * z + 0.001, "tile_to_screen mismatch at %s" % [want])
	m.queue_free()

func test_build_mode_places_via_command() -> void:
	var m = _new_main()
	var s = m.sim
	var kind := "storage"
	var p := _spot(s, kind, s.colony.home)
	m.begin_build(kind)
	check(m.build_kind == kind, "build mode not entered")
	m.ghost_tile = p
	var before: int = s.colony.buildings.size()
	m.try_place()
	m._process(0.05)
	check(s.colony.buildings.size() == before + 1, "click did not place a site")
	var id: int = s.colony.next_id - 1
	m.select_building(id)
	check(m.selected_id == id, "building not selected")
	m.request_cancel_selected()
	m._process(0.05)
	check(s.colony.building(id) == null, "cancel button did not cancel")
	m._unhandled_input(_key_event(KEY_Q))   # menu bar: Q empties the hand; the recent strip keeps the building
	check(m.build_kind == "" and m.recent.has(kind), "Q did not empty the hand (or the recent strip lost it)")
	m.queue_free()

## "Done when" in the sim: from landing, with commands only (no instant builds), a scripted
## player gets woodcutter, storage, forager, quarry and a staffed sawmill within 20 game
## minutes, and planks keep piling up on their own afterwards.
## simfix2: own seed. The plan has no shelter or campfire, so a first night that downs everyone at the crate
## stalls it (seeds 1 and 5 do); SEED's landing moved 13 tiles when landings started needing forest nearby, onto
## ground with no rock for the quarry (the sawmill's 30 stone never came). Seeds 2, 3, 4 and 424243 pass.
const PLAYTHROUGH_SEED := 3
func test_landing_to_sawmill_playthrough() -> void:
	var s = Sim.new(); s.new_game(PLAYTHROUGH_SEED)
	var c = s.colony
	var h: Vector2i = c.home
	var plan := [["woodcutter", [Defs.Terrain.FOREST], 2], ["forager", [Defs.Terrain.BUSH], 1],
		["storage", [], 0], ["quarry", [Defs.Terrain.ROCK, Defs.Terrain.BOULDER], 1], ["sawmill", [], 1]]
	var ids := {}
	var staffed := {}
	var done_tick := -1
	for checkpoint in 120:                 # 120 x 300 ticks = 20 min at 1x
		for e in plan:
			var kind: String = e[0]
			if not ids.has(kind):
				var cost: Array = Defs.BUILDINGS[kind].cost
				var owed := [0, 0, 0, 0]       # what open sites still need
				for b in c.buildings:
					if not b.done:
						for r in 4:
							owed[r] += Defs.BUILDINGS[b.kind].cost[r] - b.delivered[r]
				var ok := true
				for r in 4:
					ok = ok and c.stock[r] - owed[r] >= cost[r]
				if ok:
					var near: Vector2i = h if e[1].is_empty() else _nearest(s, e[1][0], h, 40)
					if e[1].size() > 1 and near == h:
						near = _nearest(s, e[1][1], h, 40)
					var p := _spot(s, kind, near)
					if p.x >= 0:
						ids[kind] = c.next_id
						s.enqueue(Commands.place(s.tick, kind, p.x, p.y))
				break                          # one new site at a time, in plan order
		for e in plan:
			var b = c.building(ids.get(e[0], 0))
			if b != null and b.done and not staffed.has(e[0]) and e[2] > 0:
				staffed[e[0]] = true
				s.enqueue(Commands.set_workers(s.tick, b.id, e[2]))
		_steps(s, 300)
		var all := ids.size() == plan.size()
		for k in ids:
			all = all and c.building(ids[k]) != null and c.building(ids[k]).done
		if all and staffed.has("sawmill"):
			done_tick = s.tick
			break
	check(done_tick > 0, "not all five buildings done + sawmill staffed in 20 min (placed %s)" % [ids.keys()])
	var p0: int = c.stock[Defs.Res.PLANKS]
	_steps(s, 30 * 300)                    # 5 more minutes, no input (before storage fills up)
	check(c.stock[Defs.Res.PLANKS] > p0 + 10, "planks did not pile up unattended: %d -> %d" % [p0, c.stock[Defs.Res.PLANKS]])
	print("  playthrough: all built + staffed at %.1f game min; planks %d -> %d; food %d, hunger %d" % [
		done_tick / 1800.0, p0, c.stock[Defs.Res.PLANKS], c.stock[Defs.Res.FOOD], c.hunger])

# --- Stage 1B: day/night, cold, storms, creatures, hero combat, saves v3 ------------------

const GRAZER := Defs.Creature.GRAZER
const STALKER := Defs.Creature.STALKER

## A fresh game on a difficulty (set through the command, like the new-game menu does).
func _sim_on(diff: int):
	var s = Sim.new(); s.new_game(SEED)
	s.enqueue(Commands.set_difficulty(0, diff))
	s.step()
	return s

func _cycle_run(live: bool) -> Array:
	var s = _sim_on(Defs.Difficulty.HARD)
	var h: Vector2i = s.colony.home
	_build(s, "shelter", h, true)
	_build(s, "campfire", h, true)
	Skies.clock(s, Defs.NIGHT_START - 1500)     # late afternoon: dusk, a whole night, then dawn
	s.storm_next = s.tick + 600               # and a storm (its length comes from the seeded RNG)
	s.enqueue(Commands.move(s.tick + 100, 1, 0))
	s.enqueue(Commands.move(s.tick + 400, 0, 0))
	s.enqueue(Commands.attack(s.tick + 2000, true))
	var seen := {"night": false, "storm": false, "grazer": false, "stalker": false, "dawn": false}
	var day0 := Skies.day(s)
	for i in 8400:
		if live and i == 600:
			Skies.storm(s, 1800)
		s.step()
		seen.night = seen.night or s.is_night()
		seen.storm = seen.storm or Skies.stormy(s)
		seen.grazer = seen.grazer or s.creatures.count(GRAZER) > 0
		seen.stalker = seen.stalker or s.creatures.count(STALKER) > 0
		seen.dawn = seen.dawn or (seen.night and not s.is_night())
	return [s.state_hash(), seen, s.creatures.count(STALKER), Skies.day(s) - day0]

func test_daynight_cycle_determinism() -> void:
	Skies.both(func(live): _daynight_cycle_determinism(live))

func _daynight_cycle_determinism(live: bool) -> void:
	var a := _cycle_run(live)
	var b := _cycle_run(live)
	check(a[0] == b[0], "same seed + commands gave different state after a day/night cycle")
	for k in a[1]:
		check(a[1][k], "the run never had: %s" % k)
	check(a[2] == 0, "night stalkers still around after dawn: %d" % a[2])
	check(a[3] == 1, "day counter did not roll over once (%d)" % a[3])

## A colony at dusk with `shelters` shelters, `fires` campfires and 7 colonists.
func _night_colony(diff: int, shelters: int, fires: int):
	var s = _sim_on(diff)
	var h: Vector2i = s.colony.home
	for i in shelters:
		_build(s, "shelter", h, true)
	for i in fires:
		_build(s, "campfire", h, true)
	s.colony.add_colonists(7 - s.colony.population())
	Skies.clock(s, Defs.NIGHT_START - Defs.DUSK_CALL - 30)
	Skies.calm(s, Defs.DAY_TICKS)                   # the night's cold alone, no storm
	return s

## Steps without creatures, so only the cold acts.
func _cold_steps(s, n: int) -> void:
	for i in n:
		s.creatures.list.clear()
		s.step()

func test_cold_shelter_campfire_difficulty() -> void:
	Skies.both(func(_live): _cold_shelter_campfire_difficulty())

func _cold_shelter_campfire_difficulty() -> void:
	var into_night := Defs.DUSK_CALL + 30 + 30 * 100      # 100 s after nightfall
	# Chill, one shelter (4 places) and no fire: 4 sleep warm, 3 out in the cold get downed, nobody dies.
	var s = _night_colony(Defs.Difficulty.CHILL, 1, 0)
	_cold_steps(s, into_night)
	var inside := 0
	for a in s.colony.agents:
		if a.inside:
			inside += 1
			check(a.cold == 0 and a.hp == Defs.COLONIST_HP, "sheltered colonist got cold (cold %d, hp %d)" % [a.cold, a.hp])
		else:
			check(a.cold > 0 and a.down, "Chill: colonist outside shelter not cold+downed (cold %d, hp %d, down %s)" % [a.cold, a.hp, a.down])
	check(inside == int(Defs.bdef("shelter")["beds"]), "shelter holds %d, want %d" % [inside, int(Defs.bdef("shelter")["beds"])])
	_cold_steps(s, Defs.DAY_TICKS - Defs.NIGHT_START + 30 * 30)   # rest of the night + 30 s of morning
	check(s.colony.population() == 7, "Chill: a colonist died (%d left)" % s.colony.population())
	# Chill, a campfire and no shelter: everyone huddles by the fire and stays warm.
	s = _night_colony(Defs.Difficulty.CHILL, 0, 1)
	_cold_steps(s, into_night)
	for a in s.colony.agents:
		check(a.cold == 0 and not a.down, "colonist by the campfire got cold (cold %d, hp %d)" % [a.cold, a.hp])
	# Peaceful: outside the shelter they get cold (slow) but are never hurt.
	s = _night_colony(Defs.Difficulty.PEACEFUL, 1, 0)
	_cold_steps(s, into_night)
	var cold := 0
	for a in s.colony.agents:
		cold += int(a.cold > 0)
		check(a.hp == Defs.COLONIST_HP and not a.down, "Peaceful: cold hurt a colonist (hp %d)" % a.hp)
	check(cold == 7 - int(Defs.bdef("shelter")["beds"]), "Peaceful: %d cold colonists, want %d" % [cold, 7 - int(Defs.bdef("shelter")["beds"])])
	# Hard: the ones left outside die; the sheltered ones live. Balance 12-05: Hard gives ~2 min before real danger
	# (COLD_GRACE 90 s), so the deadline is grace + the time cold needs to take 100 hp + 10 s, not a fixed 100 s.
	s = _night_colony(Defs.Difficulty.HARD, 1, 0)
	var hard_kill_s: int = int(Defs.COLD_GRACE[Defs.Difficulty.HARD]) + ceili(float(Defs.COLONIST_HP) / Defs.COLD_DMG[Defs.Difficulty.HARD]) + 10
	_cold_steps(s, Defs.DUSK_CALL + 30 + 30 * hard_kill_s)
	check(s.colony.population() == int(Defs.bdef("shelter")["beds"]), "Hard: %d alive, want %d" % [s.colony.population(), int(Defs.bdef("shelter")["beds"])])

func test_stalkers_night_only_avoid_light_leave_at_dawn() -> void:
	Skies.both(func(_live): _stalkers_night_only_avoid_light_leave_at_dawn())

func _stalkers_night_only_avoid_light_leave_at_dawn() -> void:
	var s = _sim_on(Defs.Difficulty.HARD)
	var h: Vector2i = s.colony.home
	var fid := _build(s, "campfire", h, true)
	var f = s.colony.building(fid)
	var ft := Vector2i(f.x, f.y)
	# The hero stands next to the fire (in its light), the colonists huddle there at night.
	var spot := ft
	for k in s.colony._ring_goals(f):
		spot = Defs.key_tile(k)
		break
	s.hero_x = spot.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = spot.y * Defs.SUB + Defs.SUB / 2
	Skies.calm(s, Defs.DAY_TICKS)
	Skies.clock(s, 30 * 60)
	for i in 1500:
		s.step()
		check(s.creatures.count(STALKER) == 0, "a night stalker in daylight")
		if s.creatures.count(STALKER) > 0:
			return
	Skies.clock(s, Defs.NIGHT_START - 30)
	var seen := {}
	var closest := 1 << 30
	var bad := 0
	# Balance 12-05: Hard's first stalker comes 100 s after nightfall (was 75): watch until 60 s after it.
	for i in int(Defs.STALKER_FIRST_SPAWN[Defs.Difficulty.HARD]) + 30 * 60:
		s.step()
		for c in s.creatures.list:
			if c.k != STALKER:
				continue
			var t: Vector2i = s.creatures.tile_of(c)
			if not seen.has(c.id):
				seen[c.id] = true
				if Defs.tile_dist(t, h) <= Defs.SAFE_RADIUS - 1 or Defs.tile_dist(t, ft) <= Defs.LIGHT_RADIUS:
					check(false, "stalker %d spawned at %s: inside the safe radius or the light" % [c.id, t])
			var d := Defs.tile_dist(t, ft)
			closest = mini(closest, d)
			if d <= Defs.LIGHT_RADIUS:
				bad += 1
	check(seen.size() > 0, "no night stalker spawned on Hard at night")
	check(bad == 0, "stalkers stood in campfire light %d times" % bad)
	check(closest <= Defs.LIGHT_RADIUS + 3, "stalkers never came near the lit hero (closest %d tiles)" % closest)
	check(s.hero_hp == Defs.HERO_HP and s.hero_down == 0, "hero hurt while standing in the light (hp %d)" % s.hero_hp)
	Skies.clock(s, Defs.DAY_TICKS - 60)
	# A stalker leaves at ITS dawn: under the real sun day comes later to one that stands west of the home (18000 ticks
	# round the world). So each is measured from the tick it stands in daylight, and a little later none is left.
	var late := 0
	var dawn := {}                               # stalker id -> its first tick in daylight
	for i in 60 + Defs.DAWN_LEAVE_TICKS + 5 + 120:
		s.step()
		for c in s.creatures.list:
			if c.k == STALKER and s.local_time_at(c.x / Defs.SUB) < Defs.NIGHT_START and not dawn.has(c.id):
				dawn[c.id] = s.tick
			late += int(dawn.has(c.id) and s.tick - dawn[c.id] >= Defs.DAWN_LEAVE_TICKS + 5)
	check(not dawn.is_empty(), "no stalker was there at dawn")
	check(late == 0, "stalkers still here after their dawn (%d times)" % late)
	check(s.creatures.count(STALKER) == 0, "%d stalkers still here after dawn" % s.creatures.count(STALKER))
	# Peaceful: never any.
	var p = _sim_on(Defs.Difficulty.PEACEFUL)
	Skies.clock(p, Defs.NIGHT_START - 30)
	for i in 3000:
		p.step()
		if p.creatures.count(STALKER) > 0:
			check(false, "a night stalker on Peaceful")
			return
	check(p.creatures.count(GRAZER) > 0, "Peaceful has no grazers either")

func test_hunting_grazer() -> void:
	var s = _sim_on(Defs.Difficulty.CHILL)
	s.creatures.list.clear()
	var ht: Vector2i = s.hero_tile()
	var g: Dictionary = s.creatures.spawn(GRAZER, Vector2i(ht.x + 1, ht.y))
	g.t = 1000                                   # standing still, grazing
	var food0: int = s.colony.produced[Defs.Res.MEAT]   # stage 2: a kill = meat in the hero's pack
	s.enqueue(Commands.attack(s.tick, true, g.id))
	s.step()
	check(g.hp == Defs.GRAZER_HP - Defs.HERO_DMG and g.s == "flee", "hit grazer: hp %d state %s" % [g.hp, g.s])
	s.enqueue(Commands.attack(s.tick, false))
	var d0: int = s.creatures._sub_dist(g.x, g.y, s.hero_x, s.hero_y)
	_steps(s, 30)
	var d1: int = s.creatures._sub_dist(g.x, g.y, s.hero_x, s.hero_y)
	check(d1 > d0 + Defs.SUB, "grazer did not flee (%d -> %d SUB)" % [d0, d1])
	# Catch up with it and finish it.
	s.hero_x = g.x; s.hero_y = g.y; s.prev_x = g.x; s.prev_y = g.y
	s.enqueue(Commands.attack(s.tick, true))
	_steps(s, Defs.HERO_ATTACK_TICKS + 2)
	check(s.creatures.by_id(g.id) == null, "grazer survived two hits (hp %d)" % g.hp)
	check(s.colony.produced[Defs.Res.MEAT] - food0 == Defs.GRAZER_MEAT and s.pack_count(Defs.Res.MEAT) == Defs.GRAZER_MEAT,
		"hunting gave %d meat, pack %d" % [s.colony.produced[Defs.Res.MEAT] - food0, s.pack_count(Defs.Res.MEAT)])

func test_hero_death_and_respawn() -> void:
	var s = _sim_on(Defs.Difficulty.CHILL)
	var sid := _build(s, "shelter", s.colony.home, true)
	s.enqueue(Commands.move(s.tick, 1, 0))
	s.step()
	s.hurt_hero(1000, "a test")
	check(s.hero_down == Defs.HERO_RESPAWN_TICKS and s.hero_hp == 0, "hero not knocked out")
	var hx: int = s.hero_x
	var ctick: int = s.colony.tick
	var moved := false
	var pos0: Array = []
	for a in s.colony.agents:
		pos0.append(Vector2i(a.x, a.y))
	_steps(s, Defs.HERO_RESPAWN_TICKS - 1)
	for i in s.colony.agents.size():
		moved = moved or Vector2i(s.colony.agents[i].x, s.colony.agents[i].y) != pos0[i]
	check(s.hero_x == hx, "a knocked-out hero walked")
	check(s.colony.tick == ctick + Defs.HERO_RESPAWN_TICKS - 1 and moved, "the colony stopped while the hero was down")
	s.step()
	check(s.hero_down == 0 and s.hero_hp == Defs.HERO_HP, "no respawn (down %d, hp %d)" % [s.hero_down, s.hero_hp])
	var sh = s.colony.building(sid)
	check(Defs.tile_dist(s.hero_tile(), s.colony.center(sh)) <= 2, "respawned at %s, not by the shelter" % [s.hero_tile()])

func test_game_over_only_on_hard() -> void:
	for diff in [Defs.Difficulty.PEACEFUL, Defs.Difficulty.CHILL, Defs.Difficulty.HARD]:
		var s = _sim_on(diff)
		for a in s.colony.agents.duplicate():
			s.colony.hurt(a, 1000, "a test")
		_steps(s, 3)
		check(not s.game_over, "%s: game over while the hero is still up" % Defs.DIFFICULTY_NAMES[diff])
		s.hurt_hero(1000, "a test")
		_steps(s, 3)
		if diff == Defs.Difficulty.HARD:
			check(s.colony.population() == 0 and s.game_over, "Hard: no game over (pop %d)" % s.colony.population())
		else:
			check(s.colony.population() == Defs.START_COLONISTS and s.colony.downed_count() == Defs.START_COLONISTS,
				"%s: colonists died (pop %d)" % [Defs.DIFFICULTY_NAMES[diff], s.colony.population()])
			check(not s.game_over, "%s: game over" % Defs.DIFFICULTY_NAMES[diff])

func test_save_v3_roundtrip() -> void:
	Skies.both(func(live): _save_v3_roundtrip(live))

func _save_v3_roundtrip(live: bool) -> void:
	var a = _sim_on(Defs.Difficulty.HARD)
	var h: Vector2i = a.colony.home
	_build(a, "shelter", h, true)
	_build(a, "campfire", h, true)
	Skies.clock(a, Defs.NIGHT_START - 300)
	if live:
		Skies.storm(a, 2000)                         # over the load, ends in the run after it
	else:
		a.storm_next = a.tick + 200
	_steps(a, 900)                                 # night, a storm, creatures about
	a.hurt_hero(30, "a test")
	a.enqueue(Commands.attack(a.tick + 20, true))
	a.enqueue(Commands.move(a.tick + 40, -1, 0))   # still queued when saved
	check(Skies.stormy(a) and a.is_night() and a.creatures.list.size() > 0, "setup: storm %d night %s creatures %d" % [a.storm_t, a.is_night(), a.creatures.list.size()])
	var path := tmp_dir + "test_save_v3.json"
	check(SaveSystem.save_file(path, a, 1) == "", "save failed")
	var text := FileAccess.get_file_as_string(path)
	check(text.strip_edges().right(48).replace("\n", "").replace("\t", "").replace(" ", "").ends_with("\"version\":%d}" % Skies.save_version(live)), "not a current-version save")   # stage 2: v4 (the last key; pretty or compact JSON)
	var b = Sim.new()
	var err := SaveSystem.load_file(path, b)
	check(err == "", "load failed: " + err)
	check(a.state_array() == b.state_array(), "state differs right after load")
	for i in 2400:
		a.step(); b.step()
	check(a.state_hash() == b.state_hash(), "diverged after a v3 load")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func test_save_v2_migrates_to_v3() -> void:
	var s = _sim_on(Defs.Difficulty.CHILL)
	_colony_script(s)
	_steps(s, 600)
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	d["version"] = 2
	for k in ["day_time", "day", "weather", "hero_health", "attack", "game_over", "creatures", "explored"]:
		d["sim"].erase(k)
	for ag in d["sim"]["colony"]["agents"]:
		for k in ["hp", "cold", "down", "sh", "inside"]:
			ag.erase(k)
	var b = Sim.new()
	var err := SaveSystem.from_json(JSON.stringify(d), b)
	check(err == "", "v2 save rejected: " + err)
	if err != "":
		return
	check(b.tick == s.tick and b.colony.stock == s.colony.stock and b.colony.buildings.size() == s.colony.buildings.size(), "colony not kept")
	check(b.day_time == Defs.START_DAY_TIME and b.hero_hp == Defs.HERO_HP and b.storm_t == 0, "v3 defaults not applied")
	check(b.storm_next == b.tick + Defs.STORM_FIRST, "first storm not scheduled from the save's tick")
	for ag in b.colony.agents:
		check(ag.hp == Defs.COLONIST_HP and not ag.down and not ag.inside, "colonist fields not filled in")
	check(b.explored.size() > 0, "no explored area after migration")
	_steps(b, 600)
	check(b.tick == s.tick + 600, "migrated sim does not run")

# --- Stage 1B scene tests: map view, title menu, saves, game-over screen --------------------

func _click(m, sp: Vector2) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.position = sp
	e.pressed = true
	m._unhandled_input(e)
	var r := InputEventMouseButton.new()
	r.button_index = MOUSE_BUTTON_LEFT
	r.position = sp
	r.pressed = false
	m._unhandled_input(r)

func _wheel(m, sp: Vector2, up: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
	e.position = sp
	e.pressed = true
	m._unhandled_input(e)

func test_map_view_picks_building() -> void:
	var m = _new_main()
	var s = m.sim
	var sid := _build(s, "storage", s.colony.home, true)
	var wid := _build(s, "woodcutter", s.colony.home, true)
	m._process(0.016)
	m._unhandled_input(_key_event(KEY_M))
	check(m.map_view.visible, "M did not open the map")
	m._process(0.016)
	var mv = m.map_view
	check(mv.chunks_built > 0, "map built no terrain")
	var b = s.colony.building(sid)
	_click(m, mv.tile_pos_to_screen(b.x + 1.0, b.y + 1.0))     # middle of the 2x2 storage
	check(m.selected_id == sid and m.hud_colony.panel.visible, "clicking the storage on the map selected %d" % m.selected_id)
	check(m.hud_colony._title.text.begins_with("Storage"), "panel shows '%s'" % m.hud_colony._title.text)
	# Zoomed out (1 px per tile) the woodcutter is a small icon: clicking it still opens it.
	var c: Vector2 = mv.size * 0.5
	_wheel(m, c, false)
	_wheel(m, c, false)
	check(mv.ppt == 1.0, "wheel did not zoom the map (ppt %s)" % mv.ppt)
	var w = s.colony.building(wid)
	_click(m, mv.tile_pos_to_screen(w.x + 1.0, w.y + 1.0))
	check(m.selected_id == wid, "icon click selected %d, want the woodcutter %d" % [m.selected_id, wid])
	m.hud_colony.workers_delta.emit(1)                          # the panel's + button, from the map
	m._process(0.05)
	check(w.workers == 1, "+ worker from the map view did nothing (%d)" % w.workers)
	# A drag pans instead of clicking.
	var mc0: float = mv.mcx
	var pe := InputEventMouseButton.new()
	pe.button_index = MOUSE_BUTTON_LEFT; pe.position = c; pe.pressed = true
	m._unhandled_input(pe)
	var mo := InputEventMouseMotion.new()
	mo.position = c + Vector2(40, 0); mo.relative = Vector2(40, 0); mo.button_mask = MOUSE_BUTTON_MASK_LEFT
	m._unhandled_input(mo)
	var re := InputEventMouseButton.new()
	re.button_index = MOUSE_BUTTON_LEFT; re.position = c + Vector2(40, 0); re.pressed = false
	m._unhandled_input(re)
	check(mv.mcx < mc0 and m.selected_id == wid, "drag did not pan (or it clicked)")
	m._unhandled_input(_key_event(KEY_ESCAPE))
	check(m.selected_id == 0, "Esc did not close the panel first")
	m._unhandled_input(_key_event(KEY_ESCAPE))
	check(not mv.visible, "Esc did not close the map")
	# Click a creature in the world view: it becomes the attack target.
	m._process(0.016)
	var ht: Vector2i = s.hero_tile()
	var cr: Dictionary = s.creatures.spawn(Defs.Creature.GRAZER, Vector2i(ht.x + 2, ht.y))
	check(m.creature_at(m.sub_to_screen(cr.x, cr.y) + Vector2(0, -4) * m.zoom) == cr.id, "creature not under its sprite")
	m.queue_free()

func test_title_new_game_continue_game_over() -> void:
	# Controls lane: the title is now home screen -> world list -> Create New World / Play (one folder per world).
	var m = load("res://game/main.gd").new()
	m.save_dir = tmp_dir + "test_saves/"
	m.worlds_dir = tmp_dir + "test_worlds_title/"
	m.quick_path = tmp_dir + "test_saves/quick.json"
	root.add_child(m)
	check(m.title.visible and not m.playing, "no title screen")
	var t0: int = m.sim.tick
	m._process(0.2)
	check(m.sim.tick == t0, "the backdrop world ran behind the title")
	m.prefs.citizens = true   # lane cit-bal: new worlds land with citizens (the default), so the Landing laws card opens
	var id: String = m.title.create_from_form("Title Test", "12345", Defs.Difficulty.HARD, "Veyra Prime")
	check(m.playing and not m.title.visible and m.sim.seed == 12345, "Create New World did not start seed 12345")
	check(m.sim.colony.cit != null and m.landing_laws.is_open(), "a new world did not land with citizens and the Landing laws card")
	var tl: int = m.sim.tick
	m._process(0.05)
	check(m.sim.tick == tl, "the world ran under the Landing laws card")
	m.landing_laws.close()   # Esc = Balanced; the world runs and the difficulty command lands
	m._process(0.05)
	check(m.sim.difficulty == Defs.Difficulty.HARD and m.sim.colony.difficulty == Defs.Difficulty.HARD, "difficulty not set by command")
	check(m.planet_name == "Veyra Prime" and m.world_id == id, "world/planet not entered (%s, %s)" % [m.world_id, m.planet_name])
	_steps(m.sim, 30)
	m.quit_to_title()
	check(m.title.visible and m.world_store.has_save(id), "quit to title did not save the world")
	var worlds: Array = m.world_store.list_worlds()
	check(worlds.size() == 1 and worlds[0].name == "Title Test" and int(worlds[0].difficulty) == Defs.Difficulty.HARD, "world list: %s" % [worlds])
	m.title.show_page("worlds")             # Singleplayer -> world list
	m.title.select_world(id)
	m.title.play_selected()
	check(m.playing and m.sim.seed == 12345 and m.sim.difficulty == Defs.Difficulty.HARD and m.sim.tick >= 30, "Play did not load the world")
	m.sim.game_over = true
	m._update_hud()
	check(m.hud_survival.game_over_panel.visible, "no game-over screen")
	var tk: int = m.sim.tick
	m._process(0.2)
	check(m.sim.tick == tk, "the sim kept running under the game-over screen")
	m.load_latest()
	check(not m.sim.game_over and m.playing, "Load last save did not restore a running game")
	m.playing = false
	m.queue_free()
	m.world_store.delete_world(id)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_dir + "test_worlds_title/"))
