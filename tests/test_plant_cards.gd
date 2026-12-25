extends RefCounted
## small-5: a plant's card names the other plant it cannot do without. An electronics plant runs on glass and is built with
## concrete, and only a glassworks and a cement works make those: its card said "from parts and glass" and no more.
## What it takes to build is the material, with who makes it: bricks in the store or from a trade do as well as a kiln.

const Defs = preload("res://sim/defs.gd")
const Tech = preload("res://sim/tech.gd")

## The plant whose only product is resource r ("" = more than one trade makes it, or it is dug or grown).
static func _maker(r: int) -> String:
	for kind: String in Defs.BUILDINGS_LEVELS:
		if int(Defs.BUILDINGS_LEVELS[kind].craft.out) == r:
			return String(Defs.BUILDINGS_LEVELS[kind].name).to_lower()
	return ""

## The plants that make what `kind` runs on or is built with, each once.
static func _needs(kind: String) -> Array:
	var row: Dictionary = Defs.BUILDINGS_LEVELS[kind]
	var out: Array = []
	for i in row.craft.ins:
		out.append(_maker(int(i[0])))
	for r in (row.cost as Array).size():
		if int(row.cost[r]) > 0:
			out.append(_maker(r))
	return out.filter(func(m): return m != "")

## The materials `kind` is built with that a plant makes.
static func _mats(kind: String) -> Array:
	var cost: Array = Defs.BUILDINGS_LEVELS[kind].cost
	return range(cost.size()).filter(func(r): return int(cost[r]) > 0 and _maker(r) != "").map(func(r): return String(Defs.RES_IDS[r]).replace("_", " "))

func test_plant_cards_say_the_material(t) -> void:
	t.check(_mats("cement_works") == ["bricks"] and _mats("electronics_plant") == ["concrete", "glass"], "setup: %s, %s" % [_mats("cement_works"), _mats("electronics_plant")])
	for kind: String in Defs.BUILDINGS_LEVELS:
		var texts: Array = [String(Defs.BUILDINGS_LEVELS[kind].desc)]
		for node in Tech.LEVELS_NODES:
			if (node.kinds as Array).has(kind):
				texts.append(String(node.desc))
		for s: String in texts:
			t.check(not s.contains(" to build."), "%s: a plant is no condition for building it: %s" % [kind, s])
			if _mats(kind).is_empty():
				continue
			var at := s.find("Building ")
			t.check(at >= 0, "%s: its card says what building it takes: %s" % [kind, s])
			for m: String in _mats(kind):
				t.check(at >= 0 and s.substr(at).contains(m + " ("), "%s is built with %s: %s" % [kind, m, s])

func test_plant_cards_name_what_they_need(t) -> void:
	t.check(_needs("electronics_plant").has("glassworks") and _needs("electronics_plant").has("cement works"), "setup: %s" % str(_needs("electronics_plant")))
	t.check(_needs("kiln").is_empty(), "setup: a kiln needs none of them")
	var n := 0
	for kind: String in Defs.BUILDINGS_LEVELS:
		var row: Dictionary = Defs.BUILDINGS_LEVELS[kind]
		var card := ""
		for node in Tech.LEVELS_NODES:
			if (node.kinds as Array).has(kind):
				card = String(node.desc)
		t.check(card != "", "%s has a research card" % kind)
		for m: String in _needs(kind):
			n += 1
			t.check(String(row.desc).to_lower().contains(m), "%s needs a %s; its card: %s" % [row.name, m, row.desc])
			t.check(card.to_lower().contains(m), "%s needs a %s; its research card: %s" % [row.name, m, card])
	t.check(n >= 6, "%d needs looked at" % n)
