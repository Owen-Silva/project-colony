extends "res://tools/trailer/town_shot.gd"
## Shot 5: the real screens. --part=charter: the Town Hall's panel, the charter is signed (small towns see the confirm
## step first). --part=money: the Economy window's exchange page of the game's own Developed city, a company picked.

var _at: Vector2
var _part := "charter"

func keep_free() -> Array:
	return [Rect2i(home + Vector2i(0, 5), Vector2i(13, 5))]      # the village green: the words lie over it

func setup() -> void:
	_part = arg("part", "charter")
	hold = false
	frames = int(arg("frames", 120))
	if _part == "charter":
		crew = 1
		grow(int(arg("people", 0)), 1200)
		_live(int(arg("days", 4)))
		_stores()
		at_day(float(arg("day", 0.3)))
		var hall := 0
		for b in col.buildings:
			if String(b.kind) == "town_hall":
				hall = int(b.id)
				_at = Vector2(b.x, b.y) + Vector2(col.def("town_hall").size) * 0.5
		note("hall %d at %s" % [hall, _at])
		_at += Vector2(float(arg("dx", 0)), float(arg("dy", 0)))
		plain_ground(_at, float(arg("zoom", 2)), 480.0)
		look(_at, float(arg("zoom", 2)))
		main.hud_hidden = false
		_clean()
		main.select_building(hall)
	else:
		land(int(arg("seed", 4242)), {"dev_start": "city"})
		for b in col.buildings:
			if String(b.kind) == "town_hall":
				_at = Vector2(b.x, b.y) + Vector2(1, 1)
		hero_to(_at + Vector2(0, 40))
		reveal(Vector2i(_at), 60)
		_live(int(arg("days", 5)))
		sim.day_time = int(Defs.DAY_TICKS * 0.3)
		run(60)
		look(_at, 2.0)
		main.hud_hidden = false
		_clean()
		main.press_menu(main.menus.slot_of("economy"))

## The town really lives through its first days: the date, the news and the charts on the screens are its own.
func _live(days: int) -> void:
	var to: int = sim.day + days
	while sim.day < to:
		sim.storm_t = 0
		sim.storm_next = sim.tick + 30 * 3600
		run(600)
	if town != null:
		town.staff()
	note("day %d people %d buildings %d" % [sim.day, col.population(), col.buildings.size()])

## The survival rules again, and the stock of a town that has been working for a while instead of a sandbox's ten thousands.
func _stores() -> void:
	cheat("sandbox", ["off"])
	run(1)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for r in col.stock.size():
		var want := int({"logs": 320, "stone": 280, "food": 260, "planks": 180, "wheat": 160, "bread": 140}.get(
			String(Defs.RES_IDS[r]), rng.randi_range(18, 80)))
		if int(col.stock[r]) > want:
			col.withdraw(r, int(col.stock[r]) - want)
	run(30)

func _clean() -> void:
	sim.hero_hp = Defs.HERO_HP                 # he slept at home
	sim.hero_cold = 0
	no_cards()
	main.hud.toast_box.modulate.a = 0.0        # no pop-up messages in the picture
	if main.wp_markers != null:
		main.wp_markers.visible = false
	sim.events.clear()

func settle(n := 24) -> void:
	await super.settle(n)
	if _part == "money":
		if main.cit_ui != null and main.cit_ui.gov != null:
			main.cit_ui.gov.show_tab("economy")
			await wait(20)
			if main.cit_ui.gov.econ_open_button != null:
				main.cit_ui.gov.econ_open_button.pressed.emit()
				await wait(20)
		if main.econ_screen != null:
			main.econ_screen.show_page("exchange")
			await wait(30)
	note("ui gov=%s econ=%s" % [main.cit_ui != null, main.econ_screen != null])

func frame(i: int) -> void:
	sim.events.clear()
	no_cards()
	if _part == "charter":
		if i == int(arg("sign", 30)):
			main.hud_colony.charter.press_sign()
		elif i == int(arg("confirm", 60)):
			main.hud_colony.charter.press_confirm()
	else:
		var pg = main.econ_screen.pages.get("exchange") if main.econ_screen != null else null
		var stocks: Array = col.econ.exchange.snapshot_part().get("stocks", []) if col.econ != null else []
		for k in 3:
			if pg != null and i == 10 + k * 35 and stocks.size() > k:
				pg._select(int(stocks[k].fid))
