extends "res://tools/qa/owner_panel_qa.gd"
## Lane firm-grow: the building panel of real companies of the running town that do not grow now, one picture per
## reason (sim/econ/entry.gd why_not), opened with the real level badge. Checks that the words on the screen are
## the ones the rule gives. Cloud: tools/qa/cloud_firm_grow_shots.sh. Judge by the OWNERQA SUMMARY line, then LOOK.

const LevPanel = preload("res://ui/levels_panel.gd")
const Growth = preload("res://sim/levels_growth.gd")
const DAYS := 12
const WANT := 5

func _words(n: Node) -> String:
	var r := ""
	if n is CanvasItem and not (n as CanvasItem).is_visible_in_tree():
		return r
	if n is RichTextLabel:
		r = (n as RichTextLabel).get_parsed_text() + "\n"
	elif n is Label:
		r = (n as Label).text + "\n"
	for k in n.get_children():
		r += _words(k)
	return r

func _run() -> void:
	await _frames(30)
	HostColony.jobs_new_worlds = true
	s = T._town(T.SEED)
	HostColony.jobs_new_worlds = false
	var c = s.colony
	c.tech.unlock_all()
	if not Charter.hall_done(c):
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hall: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hall != 0:
			c.debug_complete(hall)
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main._set_zoom(1.0)
	main.mouse_override = Vector2(4, 4)
	s.paused = true
	await ff(Defs.DAY_TICKS / 4)
	await sign_charter()
	if c.econ == null:
		quit(1)
		return
	await ff(posmod(Defs.DAY_TICKS / 2 - int(s.tick) % Defs.DAY_TICKS, Defs.DAY_TICKS))     # daylight
	var seen := {}
	for day in DAYS:
		await ff(Defs.DAY_TICKS)
		for b in c.buildings:
			if seen.size() >= WANT:
				break
			var fid: int = Growth.company_of(c.econ, b)
			if fid < 0 or not b.done or b.has("up"):
				continue
			var why := String(c.econ.entry.why_not(c.econ, fid, c))
			var d: Dictionary = Growth.desirability(c, b)
			if String(d.block) != "":
				why = "block_" + String(d.block).validate_filename().replace(" ", "_").left(24)
			if why == "" or seen.has(why):
				continue
			seen[why] = true
			await _picture(c, b, why, day + 1)
	check(seen.size() >= 2, "reasons seen", "2 or more", str(seen.keys()))
	print("OWNERQA SUMMARY res=%s pass=%d fail=%d skip=%d errors=%d shots=%d" % [tag, counts.PASS, counts.FAIL,
		counts.SKIP, errs.count, nshot])
	quit(0 if counts.FAIL == 0 and errs.count == 0 else 1)

func _picture(c, b: Dictionary, why: String, day: int) -> void:
	case_id = "grow"
	_look(b, 1.0)
	main.select_building(int(b.id))
	await settle()
	var lv = main.hud_colony.levels
	if not _words(lv).contains("Held back"):
		press(lv.badge)
		await settle()
	var d: Dictionary = Growth.desirability(c, b)
	var text: String = LevPanel.held_text(c, b, d) if String(d.block) != "" else LevPanel.company_wait(c, b, d)
	var got := _words(main.hud_colony.panel)
	await shot("d%d_%s_%s" % [day, b.kind, why])
	check(text != "" and got.contains("Held back: " + text), "%s %s" % [b.kind, why], "Held back: " + text, got.right(500))
	main.hud_colony._mid_box.scroll_vertical = 100000
	await settle()
	if main.hud_colony._mid_box.scroll_vertical > 0:
		await shot("d%d_%s_%s_low" % [day, b.kind, why])
	main.deselect()
	await settle()
