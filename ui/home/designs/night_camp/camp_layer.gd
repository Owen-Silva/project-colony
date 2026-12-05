extends Node2D
## One custom-drawn layer of the Night Camp scene. The design root does the drawing in
## `_draw_<kind>(layer)` so all timing lives in one place.

var host: Node
var kind := ""

func _draw() -> void:
	if host and kind != "":
		host.call("_draw_" + kind, self)
