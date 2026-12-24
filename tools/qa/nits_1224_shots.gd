extends SceneTree
## Lane nits-1224: what this lane changed, in the real game (main.tscn, a town with citizens), at one window size.
## Uses no name that is new in the lane, so the same file runs on the base commit: the "before" pictures.
## Prints "NT SHOT ..." facts and ends with "NT DONE <WxH> shots=N". Run: tools/qa/cloud_nits_1224_shots.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const Commands = preload("res://sim/commands.gd")
const LettersButton = preload("res://ui/letters/letters_button.gd")
const LONG := "The town charter is signed. The town's money is the crown. Your families can now earn, spend and save it, and the Economy screen shows where it goes."

var main
var qa
var out := "shots"
var size := Vector2i(1280, 720)

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			size = Vector2i(int(p[0]), int(p[1]))
	DirAccess.make_dir_recursive_absolute(out)
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
	_run.call_deferred()

func _shot(name: String) -> void:
	await qa.wait(0.5)
	await qa.shot("%s_%d" % [name, size.x])

func _wp(at: Vector2i, nm: String) -> void:
	main.sim.enqueue(Commands.waypoint_add(main.sim.tick, posmod(at.x, Defs.WORLD_W), at.y, nm, 2))
	main.sim.step()

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(4.0)
	for i in 6:
		for j in 1200:
			main.sim.step()
		await qa.frames(1)
	main.cit_ui.sync()
	main.sim.paused = true
	if main.hud_survival.help.visible:
		main.hud_survival.help_close.pressed.emit()
	await qa.wait(1.0)
	for i in 3:
		await _shot("goods_%d" % i)
		await qa.wait(1.3)
	main.cit_ui.gov.open()
	main.cit_ui.gov.show_tab("crew")
	await _shot("crew")
	main.cit_ui.gov.close()
	main.inventory.open(main.sim)
	await _shot("picker")
	main.inventory.scroll.scroll_vertical = 100000
	await _shot("picker_end")
	main.inventory.close()
	await _build()
	await _pins()
	await _news()
	print("NT DONE %dx%d shots=%d" % [size.x, size.y, qa.shots.size()])
	quit()

func _build() -> void:
	main.build_mode.enter()
	await qa.wait(0.5)
	var sc: ScrollContainer = main.build_mode.dock.scroll
	for at: int in [0, 45, 100000]:
		sc.scroll_vertical = at
		await _shot("build_%d" % at)
	sc.scroll_vertical = 0
	main.set_hand("campfire")
	var h: Vector2i = main.sim.hero_tile()
	for r in range(3, 9):
		for dy in range(-r, r + 1):
			var q := Vector2i(posmod(h.x + r, Defs.WORLD_W), h.y + dy)
			if main.my_placement_error("campfire", q.x, q.y, -1) != "":
				continue
			_wp(q + Vector2i(3, 1), "Bandits")
			main.mouse_override = main.tile_to_screen(q)
			await qa.wait(0.5)
			await _shot("ghost")
			var ok: bool = main.try_place()
			main.sim.step()
			await qa.wait(0.6)
			print("NT placed %s at %s: tip '%s' %s, marks %s, land note '%s'" % [ok, q, main.hud_colony.tip.text.replace("\n", " / "),
				main.hud_colony._tip_box.get_global_rect(), main.wp_markers.mark_rects(), main.border_layer.hover_text()])
			await _shot("placed")
			main.set_hand("")
			main.mouse_override = null
			main.build_mode.leave(true)
			return
	print("NT no free tile by the hero")

func _pins() -> void:
	var gc = main.get_node_or_null("GoalCards")
	var h: Vector2i = main.sim.hero_tile()
	for dy in [0, -40, -80, 40]:
		_wp(Vector2i(h.x - 80, h.y + dy), "Capital")
	await qa.wait(1.0)
	print("NT pins: cards %s, marks %s" % [gc.placed if gc != null else "none", main.wp_markers.mark_rects()])
	await _shot("pins")

func _news() -> void:
	var hud = main.hud
	hud.set_letters_button(LettersButton.new())
	hud.players_chip.show_roster([{"pid": 0, "name": "Ann", "online": true, "color": 0}, {"pid": 1, "name": "Mia", "online": true, "color": 1}])
	hud.players_chip.visible = true
	hud.letters_button.visible = true
	hud._place_chip()
	main.open_diplomacy()
	await qa.wait(1.0)
	hud.toast(LONG)
	await qa.wait(0.5)
	print("NT news %s, letters %s, chip %s, desk %s" % [hud.toast_box.get_global_rect(), hud.letters_button.get_global_rect(),
		hud.players_chip.get_global_rect(), main.civ_desk.panel.get_global_rect()])
	await _shot("news")
