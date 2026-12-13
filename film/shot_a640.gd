extends "res://film/shot_a.gd"
## Film only. Comparison render: Shot A at the old 640x360 internal resolution, starting at t=4.5 so its frame 30
## is the same moment (t=5.5) as frame 165 of the 960x540 render (still A_2).

func _init() -> void:
	px = 3
	lw = 640
	lh = 360
	t0 = 4.5
	dur = 1.5
