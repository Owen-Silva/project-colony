extends SceneTree
## Lane owen-recs (Owen 12-16: "Add crew always takes any idle adult"): the building panel's REAL Add crew button in a
## case that used to refuse. A citizens town before the charter (tests/test_citizens_charter._town), the works crew
## emptied and its Pay at 0 meals: before this lane Add crew greyed with "No crew yet, and nobody joins at 0 meals a
## day"; now it is enabled, a press sends one idle grown-up (cit_post "any"), the toast says they join the crew, and
## the sim puts them at the building. Shots before and after the press.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/owen_recs_crew_qa.gd --no-title -- --out=shots --tag=1280x720
## Output: "RECS ROW PASS|FAIL | what | got", "RECS SHOT", "RECS SUMMARY res=<tag> pass=N fail=M errors=E shots=S".

const DC = preload("res://sim/citizens/defs_cit.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const BldgCrew = preload("res://ui/bldg_crew.gd")
const T = preload("res://tests/test_citizens_charter.gd")

const SETTLE_S := 0.6

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("RECS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var out := "shots"
var tag := "x"
var errs := Errs.new()
var counts := {"PASS": 0, "FAIL": 0}
var nshot := 0
var toasts: Array = []

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func settle() -> void:
	await _frames(2)
	await create_timer(SETTLE_S).timeout
	await _frames(2)

func ok(what: String, cond: bool, got: String) -> bool:
	var v := "PASS" if cond else "FAIL"
	counts[v] = int(counts[v]) + 1
	print("RECS ROW %s | %s | %s" % [v, what, got.replace("\n", " / ")])
	return cond

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("recs_%02d_%s_%s.png" % [nshot, name, tag])
	img.save_png(p)
	print("RECS SHOT %s %s" % [p, img.get_size()])

func _run() -> void:
	await _frames(30)
	HostColony.jobs_new_worlds = true
	s = T._town(T.SEED)
	HostColony.jobs_new_worlds = false
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main._set_zoom(0.75)
	main.mouse_override = Vector2(4, 4)
	s.paused = true
	main.hud_colony.crew_toast.connect(func(x: String): toasts.append(x))
	var c = s.colony
	var cit = c.cit
	# The case that used to refuse: no works crew, Pay 0 meals (old: "No crew yet, and nobody joins at 0 meals a day").
	cit.gov.crew_slots = 0
	for aid in Array(cit.crew_ids()):
		cit.set_job(int(aid), DC.Job.NONE, 0)
	cit.gov.crew_pay = 0
	var bid := 0
	for r in UiApi.pub_staff(s):
		if int(r.want) > 0 and int(r.staff) < int(r.cap):
			bid = int(r.id)
			break
	var idle: PackedInt32Array = c.cit_host.cit_idle_adults()
	print("RECS world tick=%d chartered=%s crew=%d pay=%d idle=%d building=%d" % [s.tick, str(cit.crew_money()),
		cit.crew_ids().size(), int(cit.gov.crew_pay), idle.size(), bid])
	if not ok("setup: a public building with room, no crew, idle grown-ups, before the charter",
			bid != 0 and cit.crew_ids().is_empty() and not idle.is_empty() and not cit.crew_money(),
			"building %d crew %d idle %d" % [bid, cit.crew_ids().size(), idle.size()]):
		_finish()
		return
	main.select_building(bid)
	await settle()
	var ab = main.hud_colony.find_child("CrewAdd", true, false)
	ok("Add crew shows and is enabled (it used to grey: no crew, 0 meals)", ab != null and ab.is_visible_in_tree()
		and not ab.disabled, "button %s disabled %s why '%s'" % [ab != null, ab.disabled if ab != null else "-",
		BldgCrew.add_refusal(s, bid)])
	await shot("add_crew_before")
	var w0 := int(c.building(bid).workers)
	if ab != null and ab.is_visible_in_tree() and not ab.disabled:
		ab.pressed.emit()
	await _frames(4)
	ok("the press toasts that an idle grown-up joins the crew (and the 0-pay warning)", toasts.size() == 1
		and String(toasts[0]) == BldgCrew.JOINS + BldgCrew.JOINS_NO_PAY, "toasts %s" % [toasts])
	await shot("add_crew_toast")
	s.paused = false
	for i in 4:
		s.step()
	s.paused = true
	await settle()
	var at: Array = []
	for a in c.agents:
		if int(a.b) == bid and int(a.get("gov", 0)) == 1:
			at.append(int(a.id))
	ok("the sim put them there: on the crew, at the building, kept", int(c.building(bid).workers) == w0 + 1
		and at.size() >= 1 and cit.crew_ids().size() == 1 and c.cit_host.pin_of(cit.crew_ids()[0]) == bid,
		"workers %d -> %d crew %s pinned %s" % [w0, int(c.building(bid).workers), cit.crew_ids(), at])
	await shot("add_crew_after")
	_finish()

func _finish() -> void:
	print("RECS SUMMARY res=%s pass=%d fail=%d errors=%d shots=%d" % [tag, int(counts.PASS), int(counts.FAIL), errs.count, nshot])
	quit(0 if int(counts.FAIL) == 0 and errs.count == 0 else 1)
