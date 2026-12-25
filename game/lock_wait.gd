extends RefCounted
## Lane small-7: the wait for another program that stands at a world's guard (game/world_lock.gd: up to 2 x guard_ms when
## it has stalled) happens in a thread, so the window goes on drawing. WorldLock.take decides as ever who wins; a lock got
## here is let go at once, and whoever asked takes the world the ordinary way right after, now that nobody is at the guard.

const WorldLock = preload("res://game/world_lock.gd")

var _dir: String
var _th: Thread

## Somebody is at the guard of this folder: a take may have to wait.
static func needed(dir: String) -> bool:
	return dir != "" and DirAccess.dir_exists_absolute(dir.path_join(WorldLock.GUARD))

func _init(dir: String) -> void:
	_dir = dir
	_th = Thread.new()
	if _th.start(_look) != OK:
		_th = null                 # (no thread to be had: the ordinary take waits itself, as before)

func _look() -> void:
	var mine := int(WorldLock.read(_dir).get("pid", 0)) == WorldLock.me()
	if WorldLock.take(_dir, "game").is_empty() and not mine:
		WorldLock.release(_dir, "game")

func done() -> bool:
	return _th == null or not _th.is_alive()

## Always once: a thread has to be joined.
func finish() -> void:
	if _th != null:
		_th.wait_to_finish()
	_th = null

## A plain full-screen card over everything (it stops the mouse too).
static func card(parent: Node, text: String) -> CanvasLayer:
	var layer := CanvasLayer.new()
	layer.name = "BusyCard"
	layer.layer = 120
	var bg := ColorRect.new()
	bg.color = Color(0.07, 0.08, 0.1, 0.92)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(bg)
	var lbl := Label.new()
	lbl.text = text
	lbl.set_anchors_preset(Control.PRESET_FULL_RECT)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 26)
	layer.add_child(lbl)
	parent.add_child(layer)
	return layer
