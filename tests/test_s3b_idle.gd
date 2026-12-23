extends RefCounted
## Lane s3b (merge of lane orders2): the HUD's "(N idle)" and the overview's Idle/Working rows use
## colony.orders.idle_count(c), so a jobless colonist walking an order is not counted as idle.

const ColonyHud = preload("res://ui/colony_hud.gd")
const Commands = preload("res://sim/commands.gd")

func scene_test_s3b_ordered_people_are_not_idle(t) -> void:
	var m = t._new_main()
	var s = m.sim
	var c = s.colony
	var who := -1
	for a in c.agents:
		if int(a.b) == 0:
			who = int(a.id)
			break
	t.check(who != -1, "a jobless colonist at the landing")
	if who == -1:
		m.queue_free()
		return
	var before := int(c.orders.idle_count(c))
	# lane fix-screens: citizens off the HUD still says "(N idle)" = orders.idle_count; on, it splits those people
	# into unassigned / resting (ColonyHud.idle_parts) and leaves out the ones busy for their family
	var ip0 := ColonyHud.idle_parts(c)
	t.check(ColonyHud.status_text(c).contains(ColonyHud.colonists_text(c, ip0)), "HUD colonists part before the order")
	t.check((ip0.y < 0 and ip0.x == before) or (ip0.y >= 0 and ip0.x + ip0.y <= before),
		"HUD counts within orders.idle_count before (%s vs %d)" % [str(ip0), before])
	var p := Vector2i(c.home.x + 6, c.home.y + 6)
	s.enqueue(Commands.order(s.tick, "target", [who], p.x, p.y))
	for i in 3:
		s.step()
	var after := int(c.orders.idle_count(c))
	t.check(after == before - 1, "a walking order makes one colonist busy (%d -> %d)" % [before, after])
	var ip1 := ColonyHud.idle_parts(c)
	t.check(ColonyHud.status_text(c).contains(ColonyHud.colonists_text(c, ip1)), "HUD colonists part after the order")
	t.check((ip1.y < 0 and ip1.x == after) or (ip1.y >= 0 and ip1.x + ip1.y <= after),
		"HUD counts follow orders.idle_count (%s vs %d)" % [str(ip1), after])
	m.overview.refresh(s)
	# polish-b: the overview's rows use the HUD's split (Idle with citizens off; Unassigned + Resting on)
	var vals: Dictionary = m.overview.values
	var idle_v := vals["Idle"] as Label
	var key_l := idle_v.get_parent().get_child(0) as Label
	var rest_row := (vals["Resting"] as Label).get_parent() as Control
	t.check(idle_v.text == str(ip1.x), "overview Idle/Unassigned value = HUD's first part (%s vs %s)" % [idle_v.text, str(ip1)])
	t.check(key_l.text == ("Idle" if ip1.y < 0 else "Unassigned"), "overview row title follows citizens (%s)" % key_l.text)
	t.check(rest_row.visible == (ip1.y >= 0), "overview Resting row only with citizens on")
	var day := ColonyHud.day_parts(c)                       # playfix-1222: nor asleep, hurt or a child
	t.check((vals["Working"] as Label).text == str(int(c.population()) - ip1.x - maxi(ip1.y, 0) - day[2] - day[3] - day[4]),
		"overview Working = colonists - unassigned - resting - asleep - hurt - children")
	t.check(after <= int(c.idle_count()), "jobless count stays the automation's count")
	m.queue_free()

## Lane simp-a (review item 6): one people number. The top bar's line says "People N" and the Economy's People plaque
## reads the same count (EconUi.people_count), in the main game's real sim.
func scene_test_people_one_number(t) -> void:
	var EUI = load("res://ui/econ/econ_ui.gd")
	var m = t._new_main()
	var s = m.sim
	var c = s.colony
	var line := ColonyHud.colonists_text(c, ColonyHud.idle_parts(c))
	t.check(line.begins_with("People %d " % EUI.people_count(s)) and not line.contains("Colonists"),
		"HUD line and the Economy's count agree: '%s' vs %d" % [line, EUI.people_count(s)])
	m.queue_free()
