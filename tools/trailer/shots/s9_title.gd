extends "res://tools/trailer/shot_base.gd"
## Shot 9, last frames: the game's own title screen, as it opens when a player starts the game.

func _init() -> void:
	worlds = "user://trailer_title/"          # a first start: no world to continue

func setup() -> void:
	frames = int(arg("frames", 150))
	main.hud_hidden = false
	main.title.open()

func settle(n := 24) -> void:
	RenderingServer.render_loop_enabled = true
	await wait(n)

func frame(_i: int) -> void:
	pass
