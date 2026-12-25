extends RefCounted
## Lane fs-fix-ui (play-1216b R6, HIGH): on Chill the hero was knocked out by night stalkers every night, even from
## full health (run1b g=98.74 hp 100). Chill stalkers still stalk and bite, but a bite never takes the hero below
## half health, so a full-health hero lives through a whole Chill night among them. Hard still knocks out.
## Plus the HUD's dusk warning a game minute before dark.

const Defs = preload("res://sim/defs.gd")
const Skies = preload("res://tests/sky.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Creatures = preload("res://sim/creatures.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")

const SEED := 424242

func _sim(diff: int):
	var s = Sim.new()
	s.new_game(SEED)
	s.enqueue(Commands.set_difficulty(0, diff))
	s.step()
	return s

## The hero on open ground ~20 tiles from home, out of every campfire's light, at nightfall, full health, with
## four stalkers right on him (no cooldown). Returns false if no such spot.
func _night_among_stalkers(t, s) -> bool:
	var h: Vector2i = s.colony.home
	var spot := Vector2i(-1, -1)
	for r in [20, 24, 16, 28]:
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var q: Vector2i = s.find_landing(posmod(h.x + d.x * r, Defs.WORLD_W), h.y + d.y * r)
			if q.x >= 0 and not s.creatures.lit(q) and Defs.tile_dist(q, h) >= 12:
				spot = q
				break
		if spot.x >= 0:
			break
	t.check(spot.x >= 0, "no dark open spot near home")
	if spot.x < 0:
		return false
	s.hero_x = spot.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = spot.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	s.hero_hp = Defs.HERO_HP
	s.hero_guard = 0
	Skies.clock(s, Defs.NIGHT_START, spot.x)           # night where the hero stands
	Skies.calm(s, Defs.DAY_TICKS)                      # the stalkers alone, no storm
	for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
		var c: Dictionary = s.creatures.spawn(Defs.Creature.STALKER, spot + o)
		c.cd = 0
	return true

## Run from nightfall to sunrise; returns [knock-outs, lowest hp, stalker bites that landed (hp drops while not cold)].
func _run_night(s) -> Array:
	var kos := 0
	var low: int = s.hero_hp
	var was_down := false
	for i in Defs.DAY_TICKS - Defs.NIGHT_START:
		s.step()
		var down: bool = s.hero_down > 0
		if down and not was_down:
			kos += 1
		was_down = down
		if not down:
			low = mini(low, s.hero_hp)
	return [kos, low]

func test_chill_full_health_hero_survives_the_night(t) -> void:
	Skies.both(func(_live): _chill_full_health_hero_survives_the_night(t))

func _chill_full_health_hero_survives_the_night(t) -> void:
	var s = _sim(Defs.Difficulty.CHILL)
	if not _night_among_stalkers(t, s):
		return
	var r := _run_night(s)
	t.check(int(r[0]) == 0, "Chill: hero knocked out %d time(s) in one night from full health" % int(r[0]))
	t.check(int(r[1]) < Defs.HERO_HP, "Chill: the stalkers never bit (lowest hp %d): they must still scare" % int(r[1]))
	t.check(int(r[1]) >= mini(Creatures.CHILL_BITE_FLOOR, int(Defs.HERO_COLD_FLOOR[Defs.Difficulty.CHILL])),
		"Chill: hp fell to %d" % int(r[1]))
	t.check(Skies.hour(s, s.hero_tile().x) < Defs.NIGHT_START, "the run did not reach sunrise (hour %d)" % Skies.hour(s, s.hero_tile().x))

func test_hard_night_stalkers_still_knock_out(t) -> void:
	Skies.both(func(_live): _hard_night_stalkers_still_knock_out(t))

func _hard_night_stalkers_still_knock_out(t) -> void:
	var s = _sim(Defs.Difficulty.HARD)
	if not _night_among_stalkers(t, s):
		return
	var r := _run_night(s)
	t.check(int(r[0]) >= 1, "Hard: four stalkers on the hero all night never knocked him out")

## The floor itself: a Chill bite from full health hurts, one at the floor does nothing; Hard bites through it.
func test_chill_bite_floor(t) -> void:
	var s = _sim(Defs.Difficulty.CHILL)
	s.hero_guard = 0
	s.hero_hp = Defs.HERO_HP
	Creatures.bite_hero(s, 8)
	t.check(s.hero_hp == Defs.HERO_HP - 8, "Chill bite from full: hp %d" % s.hero_hp)
	s.hero_hp = Creatures.CHILL_BITE_FLOOR + 3
	Creatures.bite_hero(s, 8)
	t.check(s.hero_hp == Creatures.CHILL_BITE_FLOOR, "Chill bite near the floor: hp %d (want %d)" % [s.hero_hp, Creatures.CHILL_BITE_FLOOR])
	Creatures.bite_hero(s, 8)
	t.check(s.hero_hp == Creatures.CHILL_BITE_FLOOR and s.hero_down == 0, "Chill bite at the floor hurt: hp %d" % s.hero_hp)
	var h = _sim(Defs.Difficulty.HARD)
	h.hero_guard = 0
	h.hero_hp = 10
	Creatures.bite_hero(h, 12)
	t.check(h.hero_down > 0, "Hard bite at 10 hp did not knock out")

func test_dusk_warning_text(t) -> void:
	var chill := Defs.Difficulty.CHILL
	t.check(SurvivalHud.dusk_text(Defs.NIGHT_START - Defs.NIGHT_WARN, chill).begins_with("Night soon"), "no warning a minute before dark")
	t.check(SurvivalHud.dusk_text(Defs.NIGHT_START - 30, chill) != "", "no warning just before dark")
	t.check(SurvivalHud.dusk_text(Defs.NIGHT_START - Defs.NIGHT_WARN - 1, chill) == "", "warning too early")
	t.check(SurvivalHud.dusk_text(Defs.NIGHT_START, chill) == "", "warning still up at night")
	t.check(SurvivalHud.dusk_text(Defs.NIGHT_START - 30, Defs.Difficulty.PEACEFUL) == "", "warning on Peaceful (no stalkers)")

## One knock-out countdown (the HUD's), none in the news line.
func test_ko_one_countdown(t) -> void:
	t.check(SurvivalHud.ko_text(0) == "", "countdown while up")
	t.check(SurvivalHud.ko_text(Defs.HERO_RESPAWN_TICKS) == "Knocked out: back at base in %d s" % (Defs.HERO_RESPAWN_TICKS / Defs.TICK_RATE), "countdown text")
	var s = _sim(Defs.Difficulty.CHILL)
	s.hero_guard = 0
	s.events.clear()
	s.hurt_hero(1000, "a test")
	var said := ""
	for e in s.events:
		if String(e).contains("knocked out"):
			said = String(e)
	t.check(said != "" and not said.contains(" s."), "the news line says a countdown too: '%s'" % said)
