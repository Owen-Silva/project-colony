extends "res://tools/qa/play_driver.gd"
## Lane play-1224: is the longest frame of one version really longer than another's? The play driver makes the world by
## clicks and plays one game minute (--tour=1 --ff=0), then key 1 opens the first menu of its tour, closes it, opens it
## again. "AB frame" = every frame of 250 ms or more with its parts (process | draw | rest: input, physics, swap);
## "AB RESULT" = the longest frame per phase. Frames with a picture in them are left out, as in frame_watch.gd.


var ab_phase := "title"
var ab_longest := {}          # ab_phase -> [ms, process, draw, rest]
var ab_from := 0
var ab_pre := 0
var ab_post := 0
var ab_shots := 0
var ab_skip := 3

func _initialize() -> void:
	super()
	RenderingServer.frame_pre_draw.connect(func(): ab_pre = Time.get_ticks_usec())
	RenderingServer.frame_post_draw.connect(func(): ab_post = Time.get_ticks_usec())
	process_frame.connect(_ab_frame)

func _ab_frame() -> void:
	var now := Time.get_ticks_usec()
	var from := ab_from
	ab_from = now
	if qa == null:
		return
	if ab_phase == "title" and main != null and main.playing:
		ab_phase = "make"
	if qa.shots.size() != ab_shots:
		ab_shots = qa.shots.size()
		ab_skip = maxi(ab_skip, 2)
	if ab_skip > 0:
		ab_skip -= 1
		return
	var ms := (now - from) / 1000.0
	var parts := [ms, 0.0, 0.0, 0.0]
	if ab_pre >= from and ab_post >= ab_pre:
		parts = [ms, (ab_pre - from) / 1000.0, (ab_post - ab_pre) / 1000.0, (now - ab_post) / 1000.0]
	if not ab_longest.has(ab_phase) or ms > ab_longest[ab_phase][0]:
		ab_longest[ab_phase] = parts
	if ms >= 250.0:
		print("AB frame %s %d ms = process %d | draw %d | rest %d" % [ab_phase, parts[0], parts[1], parts[2], parts[3]])

func _setup_view() -> void:
	ab_phase = "play"
	await super()

func _tour() -> void:
	var reg = main.menus
	ab_phase = "clear"
	await qa.release_all_keys()
	held_dir = Vector2i.ZERO
	await qa.esc_clear()
	await qa.wait(1.0)
	var opened := []
	for ph: String in ["open1", "close1", "open2"]:
		ab_phase = ph
		await qa.tap(KEY_1)
		await qa.wait(1.5)
		opened.append(reg.is_open(0))
	ab_phase = "end"
	await qa.shot("ab_menu")
	var row := ""
	for ph in ["make", "play", "clear", "open1", "close1", "open2"]:
		var l: Array = ab_longest.get(ph, [-1.0, 0.0, 0.0, 0.0])
		row += " %s=%d(%d|%d|%d)" % [ph, l[0], l[1], l[2], l[3]]
	print("AB RESULT menu=%s open=%s game_min=%.2f%s" % [reg.entry(0).id, opened, qa.game_min(), row])
	quit(0)
	await create_timer(30.0).timeout
