extends RefCounted
## Rough cut ("The Last Ship"): shared helpers for film/rough_space.gd, rough_wreck.gd, rough_land.gd.
## The segment table lives in res://film/rough_cut.txt (the one place for timing); a run gets its segment id from the
## command line: godot ... res://film/rough_<kind>.tscn -- seg=<id>

const P = preload("res://game/art/palette.gd")
const PF = preload("res://ui/theme/pixel_font.gd")
const TABLE := "res://film/rough_cut.txt"

## The segment id passed after "--" (seg=s4a); "" if none.
static func seg_id(fallback: String) -> String:
	for a in OS.get_cmdline_user_args():
		var s := String(a)
		if s.begins_with("seg="):
			return s.substr(4)
	return fallback

## All rows: id -> {"kind", "scene", "start", "len"}.
static func table() -> Dictionary:
	var out := {}
	var f := FileAccess.open(TABLE, FileAccess.READ)
	if f == null:
		push_error("rough: cannot open %s" % TABLE)
		return out
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line == "" or line.begins_with("#"):
			continue
		var parts := line.split(" ", false)
		var cols: Array = []
		for p in parts:
			if String(p).strip_edges() != "":
				cols.append(String(p).strip_edges())
		if cols.size() < 5:
			continue
		out[cols[0]] = {"kind": cols[1], "scene": cols[2], "start": float(cols[3]), "len": float(cols[4])}
	return out

static func row(id: String) -> Dictionary:
	var t := table()
	if not t.has(id):
		push_error("rough: no row %s in %s" % [id, TABLE])
		return {"kind": "", "scene": "0", "start": 0.0, "len": 5.0}
	return t[id]

## Frames this segment renders (30 fps).
static func frames(id: String) -> int:
	return int(round(float(row(id)["len"]) * 30.0))

## The old leader's narration: white pixel-font caption at the bottom (the same look as Shot A's captions).
static func caption(parent: Node, text: String, t_in: float, t_out: float, caps: Array) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", PF.get_font_outlined())
	l.add_theme_font_size_override("font_size", 54)
	l.add_theme_color_override("font_color", P.WHITE)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.position = Vector2(0, 921)
	l.size = Vector2(1920, 72)
	l.modulate.a = 0.0
	parent.add_child(l)
	caps.append([l, t_in, t_out])
	return l

static func update_caps(caps: Array, t: float) -> void:
	for c in caps:
		var a := clampf((t - float(c[1])) / 0.25, 0.0, 1.0) * clampf((float(c[2]) - t) / 0.25, 0.0, 1.0)
		c[0].modulate.a = a

## The title card: PROJECT COLONY, big, centred.
static func title(parent: Node) -> Label:
	var l := Label.new()
	l.text = "PROJECT COLONY"
	l.add_theme_font_override("font", PF.get_font_outlined())
	l.add_theme_font_size_override("font_size", 144)
	l.add_theme_color_override("font_color", P.WHITE)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.position = Vector2(0, 0)
	l.size = Vector2(1920, 1080)
	l.modulate.a = 0.0
	parent.add_child(l)
	return l
