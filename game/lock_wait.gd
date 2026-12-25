extends RefCounted
## Lane small-7: the wait for another program that stands at a world's guard (game/world_lock.gd: up to 2 x guard_ms when
## it has stalled) happens in a thread, so the window goes on drawing. WorldLock.take decides as ever who wins; a lock got
## here is let go at once, and whoever asked takes the world the ordinary way right after, now that nobody is at the guard.

const WorldLock = preload("res://game/world_lock.gd")

## small-9: so does the question to Windows whether the program that holds a world still runs (a world that is refused, or
## left by a crash), and asking() asks for a list of worlds without taking any. Quitting never waits for either.

var held := {}                     # asking(): folder -> its live holder ({} = free), once done
var _dir: String
var _dirs: Array
var _th: Thread

## Somebody is at the guard of this folder, or Windows must be asked about its lock: a take may have to wait.
static func needed(dir: String) -> bool:
	return dir != "" and (DirAccess.dir_exists_absolute(dir.path_join(WorldLock.GUARD)) or WorldLock.asks(dir))

static func asking(dirs: Array) -> RefCounted:
	return load("res://game/lock_wait.gd").new("", dirs)

func _init(dir: String, dirs: Array = []) -> void:
	_dir = dir
	_dirs = dirs.duplicate()
	_th = Thread.new()
	if _th.start(_look) != OK:
		_th = null                 # (no thread to be had: the ordinary take waits itself, as before)

func _look() -> void:
	for d: String in _dirs:
		held[d] = WorldLock.holder(d)
	if _dir == "":
		return
	var mine := int(WorldLock.read(_dir).get("pid", 0)) == WorldLock.me()
	if WorldLock.take(_dir, "game").is_empty() and not mine:
		WorldLock.release(_dir, "game")

func done() -> bool:
	return _th == null or not _th.is_alive()

## Always once: a thread has to be joined. quit: nobody wants its answer any more, so it ends at once.
func finish(quit: bool = false) -> void:
	if _th != null:
		WorldLock.stop = quit
		_th.wait_to_finish()
		WorldLock.stop = false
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
