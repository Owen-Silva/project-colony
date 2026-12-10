extends RefCounted
## Lane polish-b: the Why lines say a site's kind once (ui/cit_why.gd) and the automation toggle's wording
## (ui/automation_panel.gd). The overview's unassigned / resting rows are checked in tests/test_s3b_idle.gd.

const CitWhy = preload("res://ui/cit_why.gd")
const AutomationPanel = preload("res://ui/automation_panel.gd")
const Defs = preload("res://sim/defs.gd")

func test_polish_b_why_kind_once(t) -> void:
	t.check(Defs.has_kind("farm"), "farm is a building kind")
	var a := CitWhy.plain_reason("farm: on soil 4 tiles from home")
	t.check(a == "on soil 4 tiles from home", "site lead dropped: '%s'" % a)
	var b := CitWhy.plain_reason("home: in the ring round the hall, 3 tiles out")
	t.check(b == "in the ring round the hall, 3 tiles out", "home lead dropped: '%s'" % b)
	var c := CitWhy.plain_reason("grows 3 of the 12 meals a day it eats; farm: on soil 4 tiles from home")
	t.check(c == "short of food (grows 3 of 12 meals a day); on soil 4 tiles from home", "need; site: '%s'" % c)
	t.check(CitWhy.plain_reason("note: not a kind") == "note: not a kind", "a lead word that is no kind stays")
	t.check(CitWhy.plain_reason("something new") == "something new", "unknown passes through")
	var p := CitWhy.latest(["Day 1 09:40 plans a farm: farm: on soil 4 tiles from home"], {})
	t.check(p.begins_with("Plans a ") and p.ends_with(": on soil 4 tiles from home") and not p.contains("farm: farm"),
		"plans line says the kind once: '%s'" % p)
	var s := CitWhy.latest(["Day 1 09:41 sites its farm: farm: on soil 4 tiles from home"], {})
	t.check(s.begins_with("Sites its ") and s.ends_with(": on soil 4 tiles from home") and not s.contains("farm: farm"),
		"sites line says the kind once: '%s'" % s)

func test_polish_b_auto_assign_words(t) -> void:
	var tip: String = AutomationPanel.ASSIGN_TIP
	t.check(tip.contains("no job") and not tip.contains("idle"), "auto-assign tooltip in the HUD's words: '%s'" % tip)
	t.check(tip.contains("%d s" % (Defs.AUTO_ASSIGN_TICKS / Defs.TICK_RATE)), "tooltip names the period")
