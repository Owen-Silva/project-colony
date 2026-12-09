extends SceneTree
## MP-CORE switch-cost probe (lane mp-core5): what one acting-player switch (Sim._enter_player) costs and where.
## Seed 11, Chill, two colonies (add_player, as the n2cost case of tools/mp_core_ab.gd), WARM ticks stepped, then
## each part timed over REPS rounds with Time.get_ticks_usec() (best of 5 passes, per op in microseconds):
##   switch     _enter_player(p1) + _enter_player(p0)   / 2   (flush + repoint, the real thing)
##   flush      _flush_hero()                                (one Hero.put of the 20 compat values)
##   setters    the 7 repoint stores that run a setter (hero, colony, explore, orders, trade, families, game_over)
##   reads      the 20 Hero field reads of _enter_player (h.x ... h.pack) into locals
##   stores     the 20 plain compat stores (hero_x ... pack) from locals
##   empty      the bare loop (subtracted from nothing; shown for scale)
## Switching changes no state: the probe prints state_hash before and after (must be equal).
## Run: godot --headless --path . -s tools/mp_switch_probe.gd [-- --reps=20000 --warm=600]

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")

func _initialize() -> void:
	var reps := 20000
	var warm := 600
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--reps="):
			reps = int(a.substr(7))
		elif a.begins_with("--warm="):
			warm = int(a.substr(7))
	var s = Sim.new()
	s.new_game(11)
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	var extra = s.add_player("Bench", "Benchers", 1)
	if extra == null:
		print("SWITCHPROBE add_player=null")
		quit(1)
		return
	for i in warm:
		s.step()
	var h0: int = s.state_hash()
	var p0 = s.players[0]
	var p1 = s.players[1]
	var res := {}
	for name in ["empty", "switch", "flush", "setters", "reads", "stores"]:
		var best := 1 << 40
		for pass_i in 5:
			var t0 := Time.get_ticks_usec()
			match name:
				"empty":
					for i in reps:
						pass
				"switch":
					for i in reps:
						s._enter_player(p1)
						s._enter_player(p0)
				"flush":
					for i in reps:
						s._flush_hero()
				"setters":
					var h = p0.hero
					for i in reps:
						s.hero = h
						s.colony = p0.colony
						s.explore = p0.explore
						s.orders = p0.orders
						s.trade = p0.trade
						s.families = p0.families
						s.game_over = p0.defeated
				"reads":
					var h = p0.hero
					var acc := 0
					for i in reps:
						var a0 = h.x
						var a1 = h.y
						var a2 = h.prev_x
						var a3 = h.prev_y
						var a4 = h.move_dx
						var a5 = h.move_dy
						var a6 = h.gait
						var a7 = h.gather
						var a8 = h.work
						var a9 = h.hp
						var b0 = h.down
						var b1 = h.calm
						var b2 = h.cold
						var b3 = h.cd
						var b4 = h.swing
						var b5 = h.guard
						var b6 = h.stuck
						var b7 = h.attack_on
						var b8 = h.attack_id
						var b9 = h.pack
						acc += a0
				"stores":
					s._flush_hero()
					var h = p0.hero
					var v0 = h.x
					var v1 = h.y
					var v2 = h.prev_x
					var v3 = h.prev_y
					var v4 = h.move_dx
					var v5 = h.move_dy
					var v6 = h.gait
					var v7 = h.gather
					var v8 = h.work
					var v9 = h.hp
					var v10 = h.down
					var v11 = h.calm
					var v12 = h.cold
					var v13 = h.cd
					var v14 = h.swing
					var v15 = h.guard
					var v16 = h.stuck
					var v17 = h.attack_on
					var v18 = h.attack_id
					var v19 = h.pack
					for i in reps:
						s.hero_x = v0
						s.hero_y = v1
						s.prev_x = v2
						s.prev_y = v3
						s.move_dx = v4
						s.move_dy = v5
						s.gait = v6
						s.hero_gather = v7
						s.hero_work = v8
						s.hero_hp = v9
						s.hero_down = v10
						s.hero_calm = v11
						s.hero_cold = v12
						s.hero_cd = v13
						s.hero_swing = v14
						s.hero_guard = v15
						s.hero_stuck = v16
						s.attack_on = v17
						s.attack_id = v18
						s.pack = v19
			best = mini(best, Time.get_ticks_usec() - t0)
		res[name] = float(best) / reps
	# "stores" and "setters" above run from outside the class (get/set named on s), so they are upper bounds for the
	# in-class stores of _enter_player; "switch" is the real in-class cost.
	print("SWITCHPROBE reps=%d warm=%d switch %.3f us (per one switch), flush %.3f, setters(7, external) %.3f, reads(20) %.3f, stores(20, external) %.3f, empty %.3f" % [
		reps, warm, res.switch / 2.0, res.flush, res.setters, res.reads, res.stores, res.empty])
	# The stores above wrote p0's own (flushed) values back: no state change. A real round trip, then the check.
	s._enter_player(p1)
	s._enter_player(p0)
	print("SWITCHPROBE hash before %d after %d %s" % [h0, s.state_hash(), "equal" if h0 == s.state_hash() else "DIFFERENT"])
	quit(0)
