extends RefCounted
## Ending a war with a civilization (lane war-l3): the time left on a paper, the words of the desk's news, the price of
## peace, offers from a tired civ, surrender and the days of peace after it. Worlds come from tests/test_civ_war.gd.

const Commands = preload("res://sim/commands.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const TW = preload("res://tests/test_civ_war.gd")

func test_peace_left(t) -> void:
	var open := {"state": "offered", "at": 500, "until": Diplo.FAR}
	t.check(Diplo.left(open, 200) == 300 and Diplo.left(open, 900) == 0, "an open paper: ticks to the answer")
	open.state = "waiting"
	t.check(Diplo.left(open, 200) == 300, "my own offer: ticks to their answer")
	t.check(Diplo.left({"state": "signed", "at": 500, "until": 900}, 600) == 300, "a signed paper: ticks to its end")
	t.check(Diplo.left({"state": "signed", "at": 500, "until": Diplo.FAR}, 600) == -1, "a signed paper with no end date")
