extends SceneTree
## Lane sun-l6: the clock card with the sun and the weather off, for a base / head comparison (tools/qa/cloud_sun_hud.sh
## copies this file into the base tree, so it uses nothing the base lacks). Prints "SUNOFF <key> <card> <texts>" and
## saves the card's pixels to --out.

var main
var out := "off"

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run()

func _texts(n: Node, l: PackedStringArray) -> PackedStringArray:
	if n is Label and n.is_visible_in_tree():
		l.append(n.text)
	for ch in n.get_children():
		_texts(ch, l)
	return l

func _run() -> void:
	await create_timer(5.0).timeout
	var s = main.sim
	var hud = main.hud_survival
	hud.close_help()
	s.paused = true
	for st in [["day", 2000, 0], ["dusk", 9500, 0], ["night", 13000, 0], ["storm", 2000, 900]]:
		s.day_time = st[1]
		s.storm_t = st[2]
		await create_timer(1.0).timeout
		var r: Rect2 = hud.card_rect()
		print("SUNOFF %s %s %s" % [st[0], r, _texts(hud._card, PackedStringArray())])
		root.get_texture().get_image().get_region(Rect2i(r.grow(4))).save_png("%s_%s.png" % [out, st[0]])
	quit()
