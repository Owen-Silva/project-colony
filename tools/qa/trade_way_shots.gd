extends SceneTree
## Lane reach-3: By land / By ship / By plane on a civ's card of the Trade screen, in the real game (main.tscn) with
## real clicks at one window size (--size=WxH). Pictures: grey (no harbour, no airport), land, ship, plane.
## Prints "TW <shot> | <words of the card>", "TW FAIL ..." for a press that did nothing, and ends with
## "TW DONE <size> shots=N fail=N". Run: tools/qa/cloud_trade_way_shots.sh

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Transport = preload("res://sim/transport/transport.gd")
const TradeWay = preload("res://ui/transport/trade_way.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const Prewarm = preload("res://game/prewarm.gd")
const LandingCover = preload("res://game/landing_cover.gd")
const Reach = preload("res://tests/test_reach3.gd")
const SEEDS := [4242, 77, 6330]
const BID := 9001

var main
var qa
var out := "shots"
var size := Vector2i(1280, 720)
var fails := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			size = Vector2i(int(p[0]), int(p[1]))
	_run.call_deferred()

func _fail(what: String) -> void:
	fails += 1
	print("TW FAIL %s" % what)

## Is one of the two "Loading world..." covers still up?
func _covered() -> bool:
	for n in main.find_children("*", "Node", true, false):
		if n.get_script() == LandingCover:
			return true
	for n in main.get_children():
		if n.get_script() == Prewarm and n.cover != null and is_instance_valid(n.cover):
			return true
	return false

func _part(cid: int) -> Dictionary:
	for p in main.trade_screen._parts:
		if int(p.id) == cid:
			return p
	return {}

## Scrolls the card's three buttons and the words under them into view (_show), prints them, takes the picture.
func _card(name: String, cid: int) -> void:
	var p := _part(cid)
	await _show(p)
	var bs: Array = []
	for m in p.ways:
		var b: Button = p.ways[m]
		bs.append("[%s%s%s]" % ["*" if b.button_pressed else "", b.text, " grey" if b.disabled else ""])
	print("TW %s %dx%d | %s | %s | %s | %s" % [name, size.x, size.y, p.name.text, " ".join(bs), p.times.text, p.note.text])
	await qa.shot("trade_%s_%dx%d" % [name, size.x, size.y])

func _show(p: Dictionary) -> void:
	for c in [p.name, p.note, p.wrow_ways]:
		var n: Node = c
		while n != null:
			if n is ScrollContainer:
				(n as ScrollContainer).ensure_control_visible(c)
				await qa.wait(0.1)
			n = n.get_parent()
	await qa.wait(0.4)

func _press(cid: int, m: int) -> void:
	await _show(_part(cid))
	var b: Button = _part(cid).ways[m]
	if b.disabled:
		return _fail("%s is grey: %s" % [b.text, _part(cid).note.text])
	await qa.click(b)
	await qa.until(func(): return int(main.sim.trade.mode_for(main.sim, cid)) == m, 5.0)
	if int(main.sim.trade.mode_for(main.sim, cid)) != m:
		_fail("pressed %s, the sim still has way %d" % [b.text, main.sim.trade.mode_for(main.sim, cid)])
	await qa.wait(0.5)

## Is the search for the ship's way over? The runner draws few frames a second, so it gets many steps a frame here.
func _found(cid: int, port: int) -> bool:
	var ways = main.trade_screen.ways
	for i in 60:
		if int(ways.way(main.sim, main.sim.trade, cid, DT.M_SHIP, port).st) != TradeWay.FINDING:
			return true
		ways.step()
	return false

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(1.0)
	var berth := Vector2i(-1, -1)
	for sd in SEEDS:
		var meta: Dictionary = main.world_store.create_world("Trade", sd, Defs.Difficulty.CHILL, "")
		meta["world_type"] = "sandbox"
		meta["sandbox_start"] = "empty"
		main.world_store.save_meta(meta)
		main._land_new_world(String(meta.id))
		if main.title != null:
			main.title.visible = false
		await qa.wait(4.0)
		await qa.until(func(): return not _covered(), 90.0)
		if _covered():
			_fail("the loading cover is still up")
		berth = Reach._berth(main.sim.world, main.sim.colony.home)
		print("TW seed %d berth %s" % [sd, berth])
		if berth.x >= 0:
			break
	await qa.wait(1.0)
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	if main.hud_survival.help.visible:
		await qa.click(main.hud_survival.help_close)
	var s = main.sim
	var tr = s.trade
	# the civs nearest to me, met
	var ids: Array = s.civs.civ_ids().filter(func(c): return s.civs.life.civ[c].alive and tr.dist_of(c) >= 0)
	ids.sort_custom(func(a, b): return tr.dist_of(a) < tr.dist_of(b) or (tr.dist_of(a) == tr.dist_of(b) and a < b))
	ids = ids.slice(0, 12)
	for c in ids:
		tr.meet(s, c, "explored")
	main.trade_screen.open(s)
	await qa.wait(1.0)
	await _card("grey", ids[0])
	if s.transport == null:   # the game makes it with the first real port
		s.transport = Transport.new()
	var harbour: int = s.transport.add_port(s, tr.pid, DT.P_HARBOUR, BID, berth, s.colony.home)
	s.transport.add_port(s, tr.pid, DT.P_AIRPORT, BID + 1, s.colony.home, s.colony.home)
	# the first of them a ship can reach
	var cid := -1
	var ways = main.trade_screen.ways
	for c in ids:
		await qa.until(_found.bind(c, harbour), 60.0)
		var w: Dictionary = ways.way(s, tr, c, DT.M_SHIP, harbour)
		print("TW civ %d ship st=%d rc=%d points=%d" % [c, w.st, w.rc, w.rec.pts.size()])
		if int(w.st) == TradeWay.OK:
			cid = c
			break
	if cid < 0:
		_fail("no civ a ship can reach")
	else:
		await qa.wait(1.5)   # the cards are filled again about once a second
		await _card("land", cid)
		await _press(cid, DT.M_SHIP)
		await _card("ship", cid)
		await _press(ids[0], DT.M_PLANE)   # the nearest: a plane's range is short
		await _card("plane", ids[0])
	print("TW DONE %dx%d shots=%d fail=%d" % [size.x, size.y, qa.shots.size(), fails])
	quit()
