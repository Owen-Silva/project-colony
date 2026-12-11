extends SceneTree
## Lane econland: screenshots of the Economy window's four layer tabs (Business, Contracts, Exchange, Officials) on the
## sandbox Developed town after --days game days, built from the live facade (the window Owen opens with menu slot 6).
## Needs a real renderer (cloud: xvfb + opengl3). Prints one "ETS shot" line per tab and "ETS END".
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/econ_tabs_shot.gd -- --seed=7 --days=20
## Output: suite_out/econ_tabs/<nn>_<tab>.png (+ 00_overview.png).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const EconScreen = preload("res://ui/econ/econ_screen.gd")
const DevCity = preload("res://sim/dev_city.gd")

const OUT := "suite_out/econ_tabs"

var cfg := {"seed": 7, "days": 20, "city": 0, "econ_only": 0, "toast": 0}   # --city=1: the dev-only Developed city (sim/dev_city.gd) instead

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=")
		if kv.size() == 2 and cfg.has(kv[0]):
			cfg[kv[0]] = int(kv[1])
	_run.call_deferred()

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	var s = Sim.new()
	if int(cfg.city) != 0:
		Sim.citizens_new_worlds = true
	s.new_game(int(cfg.seed) & 0x7fffffff)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	if int(cfg.city) != 0:
		DevCity.setup_new(s)
	else:
		Sandbox.setup_new(s, "town", true)
	var e = s.colony.econ
	if e == null or not e.chartered():
		print("ETS END fail=no_charter")
		quit(1)
		return
	for d in int(cfg.days):
		if int(cfg.econ_only) != 0:     # --econ_only=1: econ hours only (24 a day), like tools/econ_pay_probe.gd --case=dev;
			for _h in 24:              # real ticks on the Developed city take far too long for a cloud job
				e.hour(s)
			continue
		for i in Defs.DAY_TICKS:
			s.step()
	var scr = EconScreen.new()
	root.add_child(scr)
	scr.open(s)
	var n := 0
	var bad := 0
	var toast_bad := 0
	for id in ["overview", "business", "contracts", "exchange", "officials"]:
		if not scr.pages.has(id):
			print("ETS missing page %s" % id)
			continue
		scr.show_page(id)
		if int(cfg.toast) != 0:        # --toast=1 (v0.2.1): a long big-news toast on every tab, its rect checked
			scr.show_toast(TOAST_TEXT)
		for f in 6:
			await process_frame
		if int(cfg.toast) != 0:
			toast_bad += _toast_overlap(scr, id)
		var run: bool = scr.source.layer_running(id)
		var state := "data" if run and scr.pages[id].visible and not scr.idle_box.visible else "IDLE"
		if id != "overview" and state != "data":
			bad += 1
		var path := "%s/%02d_%s.png" % [OUT, n, id]
		var img: Image = root.get_texture().get_image()
		var err := img.save_png(path)
		print("ETS shot %s state=%s path=%s err=%d size=%dx%d" % [id, state, path, err, img.get_width(), img.get_height()])
		n += 1
	var tail := (" toast_overlap=%d" % toast_bad) if int(cfg.toast) != 0 else ""
	print("ETS END day=%d shots=%d idle_tabs=%d inv_fail=%d%s" % [int(cfg.days), n, bad, int(e.inv_fail), tail])
	quit(0 if bad == 0 and toast_bad == 0 else 1)

const TOAST_TEXT := "Ironworks Company went bankrupt: 40 workers out of a job, its loans written off"

## The open window's toast must not cover any visible button (tabs, footer, page controls) or the status line.
## Prints "ETS toast <tab> overlap=N rect=... hits=[...]"; returns N.
func _toast_overlap(scr, id: String) -> int:
	var tr := Rect2(scr.toast.global_position, scr.toast.size)
	var hits: Array = []
	var targets: Array = scr.root.find_children("*", "Button", true, false)
	targets.append(scr.status_label)
	for o in targets:
		var c := o as Control
		if c != null and c.is_visible_in_tree() and c.size.x > 0.0 and tr.intersects(c.get_global_rect()):
			hits.append(String(c.name))
	print("ETS toast %s overlap=%d visible=%s rect=%s hits=%s" % [id, hits.size(), scr.toast.visible, tr, hits])
	return hits.size() + (0 if scr.toast.visible else 1)
