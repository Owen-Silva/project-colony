extends RefCounted
## Lane sun-l6: the clock, the weather chip, the drought line, the console and the helper read the real sun and the
## regional weather from the sim's own helpers; with both flags off every text is the one players had before.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sun = preload("res://sim/sun.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const TradeScreen = preload("res://ui/trade_screen.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const SEED := 424242

func _world(sun := false, wx := false):
	var s = Sim.new()
	s.new_game(SEED)
	s.sun_on = sun
	s.weather_on = wx
	s.step()
	return s

# --- 1. Clock ----------------------------------------------------------------------------------------------------------

func test_clock_off_is_the_shared_clock(t) -> void:
	var s = _world()
	for x in [0, 777, Defs.WORLD_W / 2, Defs.WORLD_W - 1]:
		t.check(SurvivalHud.clock_at(s, x) == "Day %d  %s" % [s.day, DC.clock_text(s.day_time)], "sun off, x %d: %s" % [x, SurvivalHud.clock_at(s, x)])
	t.check(TradeScreen.when_text(s, s.tick) == SurvivalHud.clock_text(s.day, s.day_time), "sun off: a deal now has the shared stamp")
	for cid in s.civs.civ_ids().slice(0, 3):
		t.check(TradeScreen.there_text(s, cid) == "", "sun off: no local time on civ cards")

func test_clock_on_is_the_sims_local_time(t) -> void:
	var s = _world(true)
	for d in [[1, 0], [3, 4000], [5, Defs.DAY_TICKS - 1]]:
		s.day = d[0]
		s.day_time = d[1]
		for i in 8:
			var x: int = Defs.WORLD_W * i / 8 + 3
			var want := "Day %d  %s" % [Sun.local_day(s.day, s.day_time, x), DC.clock_text(s.local_time_at(x))]
			t.check(SurvivalHud.clock_at(s, x) == want, "x %d: %s, want %s" % [x, SurvivalHud.clock_at(s, x), want])
			var lt: int = s.local_time_at(x)
			t.check((SurvivalHud.part_at(lt) == "Night") == s.is_night_at(x), "x %d: %s vs the sim's night %s" % [x, SurvivalHud.part_at(lt), s.is_night_at(x)])
	t.check(SurvivalHud.part_at(0) == "Dawn" and SurvivalHud.part_at(Defs.DUSK_CALL) == "Day"
		and SurvivalHud.part_at(Defs.NIGHT_START - 1) == "Dusk" and SurvivalHud.part_at(Defs.NIGHT_START) == "Night", "the four parts change where the sim says")
	var hx: int = s.colony.home.x
	t.check(TradeScreen.when_text(s, s.tick) == SurvivalHud.clock_at(s, hx), "a deal now = my home's clock: %s" % TradeScreen.when_text(s, s.tick))
	for cid in s.civs.civ_ids().slice(0, 3):
		var cx: int = s.civs.settlement(s.civs.civ(cid).capital).x
		t.check(TradeScreen.there_text(s, cid) == " There it is %s." % SurvivalHud.clock_at(s, cx), "civ %d: %s" % [cid, TradeScreen.there_text(s, cid)])
