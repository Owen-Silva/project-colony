extends RefCounted
## Lane v023-smallfix: the lines window's title says what it lists (ui/transport/lines_panel.gd title_for / _retitle):
## planes only "Flight routes", boats only "Boat lines", both "Transport lines".

const DT = preload("res://sim/transport/defs_transport.gd")
const LinesPanel = preload("res://ui/transport/lines_panel.gd")

func test_smallfix_lines_title_for(t) -> void:
	t.check(LinesPanel.title_for([DT.V_CARGO_PLANE]) == "Flight routes", "cargo plane -> Flight routes")
	t.check(LinesPanel.title_for([DT.V_CARGO_PLANE, DT.V_PASSENGER_PLANE]) == "Flight routes", "planes -> Flight routes")
	t.check(LinesPanel.title_for([DT.V_BARGE, DT.V_SHIP]) == "Boat lines", "boats -> Boat lines")
	t.check(LinesPanel.title_for([DT.V_SHIP, DT.V_CARGO_PLANE]) == "Transport lines", "mixed -> Transport lines")
	t.check(LinesPanel.title_for([]) == "Boat lines", "nothing yet -> Boat lines")

func test_smallfix_lines_panel_retitles(t) -> void:
	var p = LinesPanel.new()
	t.check(p.title.text == "Boat lines", "built with the old title: '%s'" % p.title.text)
	p.vkinds = [DT.V_CARGO_PLANE, DT.V_PASSENGER_PLANE]   # an airport's From picker, no sim (no lines)
	p._retitle()
	t.check(p.title.text == "Flight routes", "airport form -> '%s'" % p.title.text)
	p.vkinds = [DT.V_BARGE]
	p._retitle()
	t.check(p.title.text == "Boat lines", "dock form -> '%s'" % p.title.text)
	p.free()
