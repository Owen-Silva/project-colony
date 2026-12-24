extends RefCounted
## Lane v030-clicks, item 14: the admin's card for what another player asks. The request comes from his PC, so it may hold
## anything: the card shows it short and never fails on it.

const WorldRequests = preload("res://ui/world_requests.gd")
const Rig = preload("res://tests/clicks_rig.gd")

class FakeNet extends Node:
	signal world_note(why: String)
	var asks: Array = []
	var names: Array = []
	var said: Array = []
	func is_admin() -> bool: return true
	func world_requests() -> Array: return asks
	func players_info() -> Array: return names
	func grant(cmd: Dictionary, pid: int) -> String:
		said.append(["grant", cmd, pid])
		asks = []
		return ""
	func deny(cmd: Dictionary, pid: int) -> String:
		said.append(["deny", cmd, pid])
		asks = []
		return ""

class FakeMain extends Node:
	var net = null

## Red before: every argument was joined on ("a\nb 0 1 2 ... 49"), line break and all.
func test_words_are_short_and_on_one_line(t) -> void:
	var w := WorldRequests.words({"type": "cheat", "name": "a\nb", "args": range(50)})
	t.check(w == "use the cheat \"a b 0 1 2 3 ...\"", "50 arguments: four and dots (%s)" % w)
	w = WorldRequests.words({"type": "cheat", "name": "say", "args": ["x".repeat(5000), "tab\there"]})
	t.check(w.length() < 110 and w.ends_with("...\""), "a long argument is cut (%d letters)" % w.length())
	w = WorldRequests.words({"type": "y".repeat(3000)})
	t.check(w.length() < 60, "a long type is cut (%d letters)" % w.length())
	w = WorldRequests.words({"type": "cheat", "name": "say", "args": ["one\r\ntwo\tthree"]})
	t.check(not w.contains("\n") and not w.contains("\r") and not w.contains("\t"), "no breaks or tabs (%s)" % w)

## Red before: int([]), bool([]) and String([]) stop the script, so the row never appeared.
func test_a_wrong_type_is_a_question_mark(t) -> void:
	t.check(WorldRequests.words({"type": "speed", "value": []}) == "set the world speed to ?", "speed")
	t.check(WorldRequests.words({"type": "pause", "on": []}) == "pause or resume the world (?)", "pause")
	t.check(WorldRequests.words({"type": "difficulty", "value": {}}) == "set the difficulty to ?", "difficulty")
	t.check(WorldRequests.words({"type": "cheat", "name": []}) == "use the cheat \"?\"", "cheat name")
	t.check(WorldRequests.words({"type": "cheat", "name": "give", "args": [null, [1], {"a": 1}]}) == "use the cheat \"give ? ? ?\"", "arguments")
	t.check(WorldRequests.words({"type": 7.5, "on": 1}) == "change the world (7.5)", "a type that is a number")
	t.check(WorldRequests.words({"type": []}) == "change the world (?)", "a type that is a list")

func test_the_normal_requests_read_as_before(t) -> void:
	t.check(WorldRequests.words({"type": "pause", "on": true}) == "pause the world", "pause")
	t.check(WorldRequests.words({"type": "pause", "on": false}) == "resume the world", "resume")
	t.check(WorldRequests.words({"type": "speed", "value": 4.0}) == "set the world speed to 4x", "speed")
	t.check(WorldRequests.words({"type": "difficulty", "value": 99}) == "set the difficulty to 99", "an unknown difficulty")
	t.check(WorldRequests.words({"type": "cheat", "name": "give", "args": ["logs", 50.0]}) == "use the cheat \"give logs 50\"", "give")
	t.check(WorldRequests.words({"type": "cheat", "name": "fps"}) == "use the cheat \"fps\"", "no arguments")
	t.check(WorldRequests.words({"type": "army_spawn"}) == "spawn an army", "army")

func _card(t, asks: Array) -> Array:
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	sv.gui_disable_input = false
	t.root.add_child(sv)
	var m := FakeMain.new()
	var net := FakeNet.new()
	net.asks = asks
	net.names = [{"pid": 0, "name": "Ann"}, {"pid": 1, "name": "Sam\nasks to\nwin " + "z".repeat(400)}, {"pid": 2, "name": []}]
	sv.add_child(m)
	m.add_child(net)
	m.net = net
	var w = WorldRequests.attach(m)
	w.refresh()
	for i in 2:
		for sc in w.find_children("ThemeScaler", "", true, false):
			sc._check()
		Rig._sort(w)
		w._place()
	return [sv, w, net]

func scene_test_the_card_names_the_colony_and_answers(t) -> void:
	var c := _card(t, [
		{"id": "a", "pid": 1, "cmd": {"type": "cheat", "name": "give", "args": ["logs", 50.0]}},
		{"id": "b", "pid": 1, "cmd": {"type": "cheat", "name": "give", "args": ["logs", 50.0], "pid": 1.0}},
		{"id": "c", "pid": 2, "cmd": {"type": "speed", "value": []}}])
	var w = c[1]
	t.check(w.list.get_child_count() == 3, "three rows")
	var texts: Array = []
	for row in w.list.get_children():
		texts.append(row.get_child(0).text)
	t.check(String(texts[0]).replace("\n", " ").ends_with("for Ann's colony"), "for another colony: says whose (%s)" % texts[0])
	t.check(not String(texts[1]).contains("colony"), "for his own: nothing to say (%s)" % texts[1])
	t.check(texts[2] == "Colony 2 asks to set the world speed to ?", "a name that is not text: the colony's number (%s)" % texts[2])
	for s in texts:
		for line in String(s).split("\n"):
			t.check(line.length() <= WorldRequests.FOLD, "a line fits the card (%d)" % line.length())
	t.check(w.panel.get_viewport_rect().encloses(w.panel.get_global_rect()), "the card is on the screen %s" % w.panel.get_global_rect())
	var yes: Button = w.list.get_child(1).get_child(1)
	Rig.click_at(c[0], yes.get_global_rect().get_center())
	t.check(c[2].said.size() == 1 and c[2].said[0][0] == "grant" and c[2].said[0][1].get("pid") == 1.0, "a press on Allow answers that row (%s)" % [c[2].said])
	c[0].queue_free()
