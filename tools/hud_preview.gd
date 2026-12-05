extends Node
## HUD skin preview (art lane). Renders tools/art_sample_hud.gd over a busy stand-in backdrop in
## an offscreen SubViewport of the requested size, saves a PNG and quits.
##   <godot> --path . res://tools/hud_preview.tscn -- --mode=hud|home --shot=<abs png> --size=1280x720
## Without --shot it stays open (the window shows the SubViewport scaled to fit).
## Prints font / theme / icon build timings.

const GameTheme = preload("res://ui/theme/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const Art = preload("res://game/art/art.gd")
const P = preload("res://game/art/palette.gd")

func _ready() -> void:
	var mode := "hud"
	var shot := ""
	var vs := Vector2i(1280, 720)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--mode="): mode = a.substr(7)
		elif a.begins_with("--shot="): shot = a.substr(7)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			vs = Vector2i(int(p[0]), int(p[1]))
	if shot != "":
		get_tree().create_timer(30.0).timeout.connect(get_tree().quit)  # safety net for shot runs
	var t0 := Time.get_ticks_usec()
	PixelFont.get_font()
	PixelFont.get_font_outlined()
	var t1 := Time.get_ticks_usec()
	GameTheme.get_theme(GameTheme.scale_for(Vector2(vs)))
	var t2 := Time.get_ticks_usec()
	var s = Art.get_set()
	var t3 := Time.get_ticks_usec()
	print("HUD build ms: fonts=%.1f theme=%.1f icons_recipe=%s (whole art set %.1f)" % [
		(t1 - t0) / 1000.0, (t2 - t1) / 1000.0, str(s.ms.get("icons", "n/a")), (t3 - t2) / 1000.0])

	var sv := SubViewport.new()
	sv.size = vs
	sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	sv.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	add_child(sv)
	_backdrop(sv, vs, s)
	var hud = load("res://tools/art_sample_hud.gd").new()
	hud.size = Vector2(vs)
	sv.add_child(hud)
	hud.set_mode(mode)

	var view := TextureRect.new()
	view.texture = sv.get_texture()
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	view.size = Vector2(get_window().size)
	add_child(view)

	if shot == "":
		return
	for i in 6:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := sv.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(shot.get_base_dir())
	var err := img.save_png(shot)
	print("HUD shot ", shot, " ", vs, " err=", err)
	get_tree().quit()

## Grass with big coloured blocks and scattered sprites, to judge contrast over a busy world.
func _backdrop(sv: SubViewport, vs: Vector2i, s) -> void:
	var bg := ColorRect.new()
	bg.color = P.GRASS[2]
	bg.size = Vector2(vs)
	sv.add_child(bg)
	var u := vs.y / 360.0
	var blocks := [
		[P.WATER[2], Rect2(0, 230, 170, 130)], [P.SAND[2], Rect2(150, 250, 60, 110)],
		[P.ROOF[2], Rect2(470, 40, 90, 70)], [P.STONE[2], Rect2(520, 250, 120, 110)],
		[P.FOREST_FLOOR[1], Rect2(0, 0, 220, 90)], [P.WHEAT[2], Rect2(250, 300, 140, 60)],
		[P.GRASS[4], Rect2(300, 120, 80, 60)], [P.DIRT[1], Rect2(560, 0, 80, 60)],
		[P.MOUNTAIN[1], Rect2(400, 170, 90, 90)],
	]
	for b in blocks:
		var r := ColorRect.new()
		r.color = b[0]
		var rr: Rect2 = b[1]
		r.position = rr.position * u
		r.size = rr.size * u
		sv.add_child(r)
	if s == null:
		return
	var names := ["tree/0", "tree/1", "bush/berries", "boulder/0", "building/sawmill", "building/shelter", "colonist/idle", "sheep/idle"]
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var k := int(u)
	for i in 40:
		var n: String = names[i % names.size()]
		if not s.has(n):
			continue
		var sp: Sprite2D = s.make_sprite(n)
		sp.position = Vector2(rng.randi_range(0, vs.x), rng.randi_range(0, vs.y))
		sp.scale = Vector2(k, k)
		sv.add_child(sp)
