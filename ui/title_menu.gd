extends CanvasLayer
## Title screen: Continue (latest save), New Game (seed + difficulty), Load (pick a save), Quit.
## Shown over a live view of a random world. Emits signals; main.gd starts/loads the game.

signal new_game(seed: int, difficulty: int)
signal load_path(path: String)
signal quit_pressed

const Defs = preload("res://sim/defs.gd")

const DIFF_TEXT := [
	"No night creatures. Cold nights and storms only slow people down.",
	"Night creatures and the cold can knock colonists down, but they always recover. You can't lose.",
	"The cold, storms and night creatures kill. Lose every colonist and the colony is lost.",
]

var saves_fn: Callable           # () -> Array of {path, label}, newest first (set by main)
var seed_hint := ""              # --seed from the command line pre-fills the seed box

var _pages := {}
var _continue: Button
var _seed_edit: LineEdit
var _diff_buttons: Array = []
var _diff_label: Label
var _difficulty := Defs.Difficulty.CHILL
var _load_list: VBoxContainer

func _ready() -> void:
	layer = 20
	var bg := ColorRect.new()
	bg.color = Color(0.03, 0.04, 0.07, 0.62)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	_pages["main"] = _page_main()
	_pages["new"] = _page_new()
	_pages["load"] = _page_load()
	show_page("main")

func _panel() -> VBoxContainer:
	var p := PanelContainer.new()
	add_child(p)
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 22)
	p.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	v.custom_minimum_size = Vector2(420, 0)
	m.add_child(v)
	p.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.grow_vertical = Control.GROW_DIRECTION_BOTH
	return v

func _label(parent: Node, text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	parent.add_child(l)
	return l

func _button(parent: Node, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 16)
	b.custom_minimum_size = Vector2(0, 34)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func _page_main() -> Control:
	var v := _panel()
	_label(v, "PROJECT COLONY", 34)
	_label(v, "Land. Survive the nights. Build.", 14).modulate = Color(1, 1, 1, 0.75)
	_continue = _button(v, "Continue", _on_continue)
	_continue.name = "Continue"
	_button(v, "New Game", func(): show_page("new")).name = "NewGame"
	_button(v, "Load", func(): show_page("load")).name = "Load"
	_button(v, "Quit", func(): quit_pressed.emit())
	return v.get_parent().get_parent()

func _page_new() -> Control:
	var v := _panel()
	_label(v, "New game", 24)
	var row := HBoxContainer.new()
	v.add_child(row)
	var l := Label.new()
	l.text = "Seed  "
	row.add_child(l)
	_seed_edit = LineEdit.new()
	_seed_edit.placeholder_text = "random"
	_seed_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_edit.name = "Seed"
	row.add_child(_seed_edit)
	var rb := Button.new()
	rb.text = "Random"
	rb.pressed.connect(func(): _seed_edit.text = str(_random_seed()))
	row.add_child(rb)
	_label(v, "Difficulty", 14)
	var drow := HBoxContainer.new()
	drow.alignment = BoxContainer.ALIGNMENT_CENTER
	drow.add_theme_constant_override("separation", 8)
	v.add_child(drow)
	var group := ButtonGroup.new()
	for i in Defs.DIFFICULTY_NAMES.size():
		var b := Button.new()
		b.text = Defs.DIFFICULTY_NAMES[i]
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(110, 32)
		b.name = "Diff_" + Defs.DIFFICULTY_NAMES[i]
		var idx := i
		b.pressed.connect(func(): set_difficulty(idx))
		drow.add_child(b)
		_diff_buttons.append(b)
	_diff_label = _label(v, "", 13)
	_diff_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_diff_label.custom_minimum_size = Vector2(420, 40)
	set_difficulty(Defs.Difficulty.CHILL)
	_button(v, "Land", start).name = "Start"
	_button(v, "Back", func(): show_page("main"))
	return v.get_parent().get_parent()

func _page_load() -> Control:
	var v := _panel()
	_label(v, "Load", 24)
	_load_list = VBoxContainer.new()
	_load_list.add_theme_constant_override("separation", 6)
	v.add_child(_load_list)
	_button(v, "Back", func(): show_page("main"))
	return v.get_parent().get_parent()

func set_difficulty(i: int) -> void:
	_difficulty = i
	for j in _diff_buttons.size():
		_diff_buttons[j].set_pressed_no_signal(j == i)
	_diff_label.text = DIFF_TEXT[i]

func show_page(name: String) -> void:
	for k in _pages:
		_pages[k].visible = k == name
	var saves: Array = saves_fn.call() if saves_fn.is_valid() else []
	if name == "main":
		_continue.disabled = saves.is_empty()
		_continue.text = "Continue" if saves.is_empty() else "Continue  (%s)" % saves[0].label
	elif name == "new":
		if _seed_edit.text == "" and seed_hint != "":
			_seed_edit.text = seed_hint
	elif name == "load":
		for ch in _load_list.get_children():
			ch.queue_free()
		if saves.is_empty():
			_label(_load_list, "No saves yet.", 14)
		for e in saves:
			var p: String = e.path
			_button(_load_list, e.label, func(): load_path.emit(p))

func current_page() -> String:
	for k in _pages:
		if _pages[k].visible:
			return k
	return ""

## Esc: sub-page -> main page.
func back() -> void:
	if current_page() != "main":
		show_page("main")

func open() -> void:
	visible = true
	show_page("main")

func start() -> void:
	new_game.emit(seed_from_text(_seed_edit.text), _difficulty)

func _on_continue() -> void:
	var saves: Array = saves_fn.call() if saves_fn.is_valid() else []
	if not saves.is_empty():
		load_path.emit(saves[0].path)

static func _random_seed() -> int:
	var r := RandomNumberGenerator.new()
	r.randomize()
	return r.randi() & 0x7fffffff

## Digits = that seed; any other text = FNV-1a of it (stable across engine versions); empty = random.
static func seed_from_text(t: String) -> int:
	t = t.strip_edges()
	if t == "":
		return _random_seed()
	if t.is_valid_int():
		return t.to_int() & 0x7fffffff
	var h := 2166136261
	for b in t.to_utf8_buffer():
		h = ((h ^ b) * 16777619) & 0xffffffff
	return h & 0x7fffffff
