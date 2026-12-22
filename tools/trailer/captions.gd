extends SceneTree
## Lane trailer: the captions as transparent 1920x1080 PNGs in the game's own pixel font and colours (render.sh captions).
##   godot --headless --path . -s tools/trailer/captions.gd -- --out=trailer_out/captions
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const Palette = preload("res://game/art/palette.gd")
const LINES := {
	"nothing": "Start with nothing.",
	"colony": "Build a colony.",
	"laws": "Write the laws. Run the money.",
	"trade": "Trade across the sea.",
	"friends": "Play with friends.",
	"defend": "Defend it.",
}
const SCALE := 6                 # whole screen pixels per font pixel
const BASE := 930                # the text's foot on the 1080 high picture

func _initialize() -> void:
	var out := "trailer_out/captions"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	for k in LINES:
		var img := _line(String(LINES[k]))
		img.save_png(out.path_join(k + ".png"))
		print("CAPTION %s %s" % [k, img.get_used_rect()])
	quit(0)

func _line(text: String) -> Image:
	var gs: Array = []
	var w := 0
	var h := 0
	for i in text.length():
		var g = PixelFont.glyph(text[i])
		var o: Image = PixelFont.outlined_glyph(g, Palette.INK)
		gs.append(o)
		w += o.get_width() - 1
		h = maxi(h, o.get_height())
	var strip := Image.create_empty(w + 2, h, false, Image.FORMAT_RGBA8)
	var x := 0
	for o: Image in gs:
		strip.blend_rect(o, Rect2i(Vector2i.ZERO, o.get_size()), Vector2i(x, 0))
		x += o.get_width() - 1
	strip.resize(strip.get_width() * SCALE, strip.get_height() * SCALE, Image.INTERPOLATE_NEAREST)
	var img := Image.create_empty(1920, 1080, false, Image.FORMAT_RGBA8)
	img.blit_rect(strip, Rect2i(Vector2i.ZERO, strip.get_size()), Vector2i((1920 - strip.get_width()) / 2, BASE - strip.get_height()))
	return img
