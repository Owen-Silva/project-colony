extends "res://tools/qa/play_driver.gd"
## Lane play-1224: is the longest frame of one version really longer than another's? The play driver makes the world by
## clicks and plays one game minute (--tour=1 --ff=0), then key 1 opens the first menu of its tour, closes it, opens it
## again. "AB frame" = every frame of 250 ms or more with its parts (process | draw | rest: input, physics, swap);
## "AB RESULT" = the longest frame per phase. Frames with a picture in them are left out, as in frame_watch.gd.

var phase := "title"
var longest := {}          # phase -> [ms, process, draw, rest]
var _pf := 0
var _pre := 0
var _post := 0
var _shots := 0
var _skip := 3

func _initialize() -> void:
	super()
	RenderingServer.frame_pre_draw.connect(func(): _pre = Time.get_ticks_usec())
	RenderingServer.frame_post_draw.connect(func(): _post = Time.get_ticks_usec())
	process_frame.connect(_ab_frame)

func _ab_frame() -> void:
	var now := Time.get_ticks_usec()
	var from := _pf
	_pf = now
	if qa == null:
		return
	if phase == "title" and main != null and main.playing:
		phase = "make"
	if qa.shots.size() != _shots:
		_shots = qa.shots.size()
		_skip = maxi(_skip, 2)
	if _skip > 0:
		_skip -= 1
		return
	var ms := (now - from) / 1000.0
	var parts := [ms, 0.0, 0.0, 0.0]
	if _pre >= from and _post >= _pre:
		parts = [ms, (_pre - from) / 1000.0, (_post - _pre) / 1000.0, (now - _post) / 1000.0]
	if not longest.has(phase) or ms > longest[phase][0]:
		longest[phase] = parts
	if ms >= 250.0:
		print("AB frame %s %d ms = process %d | draw %d | rest %d" % [phase, parts[0], parts[1], parts[2], parts[3]])

func _setup_view() -> void:
	phase = "play"
	await super()

func _tour() -> void:
	var reg = main.menus
	phase = "clear"
	await qa.release_all_keys()
	held_dir = Vector2i.ZERO
	await qa.esc_clear()
	await qa.wait(1.0)
	var opened := []
	for ph: String in ["open1", "close1", "open2"]:
		phase = ph
		await qa.tap(KEY_1)
		await qa.wait(1.5)
		opened.append(reg.is_open(0))
	phase = "end"
	await qa.shot("ab_menu")
	var row := ""
	for ph in ["make", "play", "clear", "open1", "close1", "open2"]:
		var l: Array = longest.get(ph, [-1.0, 0.0, 0.0, 0.0])
		row += " %s=%d(%d|%d|%d)" % [ph, l[0], l[1], l[2], l[3]]
	print("AB RESULT menu=%s open=%s game_min=%.2f%s" % [reg.entry(0).id, opened, qa.game_min(), row])
	quit(0)
	await create_timer(30.0).timeout
