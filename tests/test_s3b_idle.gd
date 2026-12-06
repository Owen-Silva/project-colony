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
	t.check(ColonyHud.status_text(c).contains("(%d idle)" % before), "HUD idle = orders.idle_count before the order")
	var p := Vector2i(c.home.x + 6, c.home.y + 6)
	s.enqueue(Commands.order(s.tick, "target", [who], p.x, p.y))
	for i in 3:
		s.step()
	var after := int(c.orders.idle_count(c))
	t.check(after == before - 1, "a walking order makes one colonist busy (%d -> %d)" % [before, after])
	t.check(ColonyHud.status_text(c).contains("(%d idle)" % after), "HUD idle text follows orders.idle_count")
	m.overview.refresh(s)
	t.check(after <= int(c.idle_count()), "jobless count stays the automation's count")
	m.queue_free()
