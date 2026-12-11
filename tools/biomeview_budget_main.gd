extends SceneTree
## Entry for tools/biomeview_budget.gd (see there). Runs on the first frame, when the global classes are loaded.

var _done := false

func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	var tag := "lane"
	for a in OS.get_cmdline_user_args():
		tag = a
	load("res://tools/biomeview_budget.gd").new().run(tag)
	quit(0)
	return true
