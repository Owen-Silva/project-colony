extends SceneTree
## Lane v021-L20: screenshots of the arms market (ui/arms_market_panel.gd) in the real game (main.tscn).
## World setup (QA only, like the tests): stock, all research, 3 finished family smithies and the market seeded by
## tests/test_arms_market_ui.gd seed_market (2 offers, 1 request with 3 bids + the public row, 2 deals: one making,
## one late and waiting for payment). The sim is paused so the rows stay put. The Arms tab is shot at the market's
## top and scrolled further down, at 1280x720 and 1920x1080; then a private shop's building panel.
## Judge by the "ARMS SHOT" lines, "ARMS DONE" and no SCRIPT ERROR. Run: tools/qa/cloud_arms_market_ui.sh.

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]
const ArmyScreen = preload("res://ui/army_screen.gd")
const Arms = preload("res://sim/army/arms.gd")
const T = preload("res://tests/test_arms_market_ui.gd")

var main
var scr
var out := "shots"
var _q: Array = []
var _t := 0.0
var _shots := 0
var _seed: Dictionary = {}

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, func(): _boot()])
	_q.append([0.1, func(): _world()])
	for sz in SIZES:
		_size(sz)
		var tag := str(sz.y)
		_q.append([0.2, func(): main.deselect(); scr.open(main.sim); scr.show_tab(ArmyScreen.T_ARMS)])
		_q.append([0.4, func(): _to_market(0)])
		_q.append([0.4, func(): _shot("arms_market_top_%s" % tag)])
		_q.append([0.1, func(): _to_market(1)])
		_q.append([0.4, func(): _shot("arms_market_request_%s" % tag)])
		_q.append([0.1, func(): _to_market(2)])
		_q.append([0.4, func(): _shot("arms_market_deals_%s" % tag)])
		_q.append([0.1, func(): scr.close()])
		_q.append([0.2, func(): _shop_panel()])
		_q.append([0.5, func(): _shot("arms_shop_panel_%s" % tag)])
	_q.append([0.3, func(): print("ARMS SHOTS total %d" % _shots); print("ARMS DONE")])

func _size(sz: Vector2i) -> void:
	_q.append([0.2, func(): root.get_window().size = sz; Input.warp_mouse(Vector2(sz) - Vector2(4, 4))])
	_q.append([1.0, func(): print("ARMS window %s (asked %s)" % [root.get_window().size, sz])])

func _process(d: float) -> bool:
	_t += d
	if _q.is_empty():
		return true
	if _t >= float(_q[0][0]):
		var step: Callable = _q.pop_front()[1]
		_t = 0.0
		step.call()
	return _q.is_empty()

func _boot() -> void:
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()
	scr = ArmyScreen.new()
	scr.me = int(main.me)
	main.add_child(scr)
	scr.command.connect(func(c): print("ARMS CMD %s" % [c]))
	print("ARMS boot window %s me %d" % [root.get_window().size, int(main.me)])

func _world() -> void:
	var s = main.sim
	var c = s.players[int(main.me)].colony
	for i in c.stock.size():
		c.stock[i] = maxi(int(c.stock[i]), 500)
	if c.tech != null:
		c.tech.unlock_all(true)
	var A = Arms.Arms
	for row in [[A.SPEAR, 1, 12], [A.RIFLE, 1, 10], [A.CARTRIDGES, 0, 600]]:
		c.arms.add(int(row[0]), int(row[1]), int(row[2]))
	_seed = T.seed_market(c)
	s.paused = true   # QA only: keep the seeded rows (expiry, bids, deals) as they are while shooting
	print("ARMS seeded %s" % [_seed])
	if _seed.is_empty():
		print("ARMS SHOT FAIL: could not place the family smithies")

## 0 = the market's top (offers), 1 = the request block, 2 = the deliveries block.
func _to_market(part: int) -> void:
	var p = scr.market
	if p == null or not is_instance_valid(p):
		print("ARMS SHOT FAIL: no market panel")
		return
	var names := ["MarketIntro", "RequestForm", "NoDeals"]
	var target: Control = null
	if part == 2:
		for n in p.find_children("Deal_*", "", true, false):
			target = n
			break
	if target == null:
		var found: Array = p.find_children(names[part], "", true, false)
		if not found.is_empty():
			target = found[0]
	if target == null:
		target = p
	var y: float = target.global_position.y - scr.scroll.global_position.y + float(scr.scroll.scroll_vertical) - 60.0
	scr.scroll.scroll_vertical = maxi(0, int(y))
	print("ARMS scroll part %d -> %d (target %s)" % [part, scr.scroll.scroll_vertical, target.name])

func _shop_panel() -> void:
	var shops: Array = _seed.get("shops", [])
	if shops.size() < 3:
		print("ARMS SHOT FAIL: no shop to show")
		return
	main.select_building(int(shops[1]))   # shop 1 holds the late deal waiting for payment
	print("ARMS shop panel %d: %s" % [int(shops[1]), main.hud_colony._info.text.replace("\n", " | ")])

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var path := "%s/arms_%s.png" % [out, name]
	img.save_png(path)
	_shots += 1
	var inside := true
	if scr != null and scr.visible and scr.panel != null:
		var pr: Rect2 = scr.panel.get_global_rect()
		var vp := Vector2(root.get_window().size)
		inside = pr.position.x >= 0 and pr.position.y >= 0 and pr.end.x <= vp.x and pr.end.y <= vp.y
	print("ARMS SHOT %s %dx%d %s" % [name, img.get_width(), img.get_height(), "inside" if inside else "OFFSCREEN"])
