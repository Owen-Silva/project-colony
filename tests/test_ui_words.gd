extends RefCounted
## Lane ui-words: screens that said the wrong thing (qa-1221-play findings). Every test presses the real control and
## compares the words on it with the sim.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Tech = preload("res://sim/tech.gd")
const B = preload("res://sim/army/barracks.gd")
const Commands = preload("res://sim/commands.gd")
const Walls = preload("res://sim/army/walls.gd")
const Contract = preload("res://ui/contract.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const OP = preload("res://tests/test_outposts_port.gd")

static func _army(t, s):
	var scr = ArmyScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	return scr

static func _press(scr, name: String) -> bool:
	var b = scr.root.find_child(name, true, false)
	if b == null or b.disabled:
		return false
	b.pressed.emit()
	return true

## Every text under n, one per line.
static func _all_text(n: Node) -> String:
	var out := ""
	if (n is Label or n is Button) and String(n.text) != "":
		out = String(n.text) + "\n"
	for k in n.get_children():
		out += _all_text(k)
	return out

## tech id -> the name on its card, from the Research window's own list.
static func _cards() -> Dictionary:
	var out := {}
	for d in Tech.NODES + Tech.JOBS_NODES + Tech.TRANSPORT_NODES + Tech.NAVY_NODES:
		out[String(d.id)] = String(d.name)
	return out

# --- 5: a lock names the research card, never its id ---------------------------------------------------------

func scene_test_ui_words_army_locks_name_the_card(t) -> void:
	var cards := _cards()
	t.check(cards["radar_aa"] == "Radar and AA" and cards["shipbuilding_heavy"] == "Heavy shipbuilding", "the cards' names")
	var d := OP.claim_docks()            # a finished home dock: the Ships rows show, no research done
	var s = d[0]
	var scr = _army(t, s)
	var seen := 0
	for row in B.CLASSES:
		var tech := String(row.get("tech", ""))
		if tech == "":
			continue
		var want := "" if s.colony.tech.unlocked(tech) else "Research %s first" % cards[tech]
		t.check(scr._locked(tech) == want, "%s: '%s' (want '%s')" % [row.id, scr._locked(tech), want])
		var b = scr.root.find_child("Cls_" + String(row.id), true, false)
		if b != null and want != "":
			seen += 1
			t.check(b.disabled and b.tooltip_text == want, "the %s button says '%s'" % [row.id, b.tooltip_text])
	t.check(seen >= 2, "locked ship buttons on the screen: %d" % seen)
	for era in [1, 2]:
		var line: String = ArmyScreen.era_lock(era)
		for id in (Tech.ERA_1_NODES if era == 1 else Tech.ERA_2_NODES):
			t.check(line.contains(cards[String(id)]), "era %d names %s: %s" % [era, cards[String(id)], line])
	scr.queue_free()
