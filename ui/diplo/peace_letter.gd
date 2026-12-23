extends RefCounted
## The Diplomacy desk's offer form for one civilization, filled in with peace and nothing else (the Raids tab's
## "Make peace" button). The player still reads it, can change it, and presses Send himself.

const Diplo = preload("res://sim/civs/diplo.gd")
const CW = preload("res://ui/diplo/civ_words.gd")

## `desk` (ui/diplo_screen.gd) is open at civilization `cid`. True when the form is up. If they wait for my answer to
## an offer of theirs, this is the other terms I send back (the sim takes one open offer between us at a time).
static func open(desk, cid: int) -> bool:
	if desk == null or not desk.is_open() or desk.civs == null or int(desk.civs.cid) != cid:
		return false
	var view = desk.civs
	var o: Dictionary = CW.engine(view.sim).open_paper(cid, view.me)
	view.open_form(int(o.id) if String(o.get("state", "")) == "offered" else 0)
	var form = view.form
	if not form.is_open():
		return false
	form.terms = [form._fresh(Diplo.PEACE, 0)]
	form.days = Diplo.PEACE_DAYS
	form.renew.set_pressed_no_signal(false)
	form._build()
	return true
