extends SceneTree
## App icon bake: the game's icon is the sprout-planet emblem the game draws itself
## (ui/theme/ui_art.gd _logo_emblem, 40x48), centred on a transparent square at whole-number
## nearest scales only. 16 and 32 px come from the website's hand-tuned favicons
## (tools/app_icon/src/favicon-16.png, favicon-32.png): the emblem cannot fit 16 or 32 at an
## integer scale, and a nearest downscale loses the outline (see the nearest_*.png previews).
##
##   <out>/icon.png    256x256, emblem x5          project.godot config/icon (window + taskbar + Dock)
##   <out>/icon.ico    16, 32 (favicons), 48 (x1), 256 (x5), PNG-compressed entries
##                     export_presets.cfg Windows application/icon + config/windows_native_icon
##   <out>/icon.icns   16, 32 (favicons), 64 (x1), 128 (x2), 256 (x5), 512 (x10), 1024 (x21)
##                     export_presets.cfg macOS application/icon + config/macos_native_icon
##   <prev>/           emblem-1x.png, every square size as a PNG, nearest_16/32 previews, and a
##                     byte + pixel compare of the baked 1x emblem against the website's copy
##
## Headless, e.g.
##   <godot> --headless --path . -s tools/app_icon/bake_icon.gd -- --out=res://icon --prev=icon_out/prev
##   <godot> --headless --path . -s tools/app_icon/bake_icon.gd -- --check   (fresh bake == res://icon/*)
## Prints "ICON ..." lines; "ICON CHECK OK" / "ICON CHECK DIFF <file>". Tools only; never shipped.

const UiArt = preload("res://ui/theme/ui_art.gd")
const SRC := "res://tools/app_icon/src/"
const EW := 40
const EH := 48

var out := "res://icon"
var prev := ""
var check := false

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.split("=", true, 1)
		var v := kv[1] if kv.size() > 1 else ""
		match kv[0]:
			"--out": out = v
			"--prev": prev = v
			"--check": check = true
	var code := _run()
	quit(code)

func _abs(p: String) -> String:
	return ProjectSettings.globalize_path(p) if p.begins_with("res://") or p.begins_with("user://") else p

func _src(name: String) -> Image:
	var im := Image.load_from_file(_abs(SRC + name))
	im.convert(Image.FORMAT_RGBA8)
	return im

## The emblem at nearest scale k, centred on a transparent n x n square.
func _square(em: Image, n: int, k: int) -> Image:
	var s := em.duplicate() as Image
	s.resize(EW * k, EH * k, Image.INTERPOLATE_NEAREST)
	var im := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	im.blit_rect(s, Rect2i(Vector2i.ZERO, s.get_size()), Vector2i((n - EW * k) / 2, (n - EH * k) / 2))
	return im

static func _be32(b: PackedByteArray, v: int) -> void:
	b.append((v >> 24) & 255); b.append((v >> 16) & 255); b.append((v >> 8) & 255); b.append(v & 255)

static func _le16(b: PackedByteArray, v: int) -> void:
	b.append(v & 255); b.append((v >> 8) & 255)

static func _le32(b: PackedByteArray, v: int) -> void:
	_le16(b, v & 0xffff); _le16(b, (v >> 16) & 0xffff)

## Windows .ico with PNG-compressed entries (Vista and later read PNG at every size).
static func _ico(images: Array) -> PackedByteArray:
	var b := PackedByteArray()
	_le16(b, 0); _le16(b, 1); _le16(b, images.size())
	var pngs: Array = []
	for im in images:
		pngs.append((im as Image).save_png_to_buffer())
	var off := 6 + 16 * images.size()
	for i in images.size():
		var im: Image = images[i]
		b.append(im.get_width() & 255); b.append(im.get_height() & 255)   # 256 is written as 0
		b.append(0); b.append(0)          # colour count, reserved
		_le16(b, 1); _le16(b, 32)         # planes, bits per pixel
		_le32(b, (pngs[i] as PackedByteArray).size()); _le32(b, off)
		off += (pngs[i] as PackedByteArray).size()
	for p in pngs:
		b.append_array(p)
	return b

## Apple .icns, PNG entries only. `entries` = [[type, Image], ...].
static func _icns(entries: Array) -> PackedByteArray:
	var body := PackedByteArray()
	for e in entries:
		var png: PackedByteArray = (e[1] as Image).save_png_to_buffer()
		body.append_array((e[0] as String).to_ascii_buffer())
		_be32(body, png.size() + 8)
		body.append_array(png)
	var b := "icns".to_ascii_buffer()
	_be32(b, body.size() + 8)
	b.append_array(body)
	return b

func _same_pixels(a: Image, b: Image) -> int:   # -1 = size differs, else number of differing pixels
	if a.get_size() != b.get_size():
		return -1
	var n := 0
	for y in a.get_height():
		for x in a.get_width():
			if a.get_pixel(x, y) != b.get_pixel(x, y):
				n += 1
	return n

func _run() -> int:
	var em: Image = UiArt._logo_emblem()
	em.convert(Image.FORMAT_RGBA8)
	if em.get_width() != EW or em.get_height() != EH:
		print("ICON FAIL emblem is %dx%d, expected %dx%d" % [em.get_width(), em.get_height(), EW, EH])
		return 1
	var f16 := _src("favicon-16.png")
	var f32 := _src("favicon-32.png")
	var sq := {16: f16, 32: f32, 48: _square(em, 48, 1), 64: _square(em, 64, 1), 128: _square(em, 128, 2),
		256: _square(em, 256, 5), 512: _square(em, 512, 10), 1024: _square(em, 1024, 21)}
	var files := {
		"icon.png": (sq[256] as Image).save_png_to_buffer(),
		"icon.ico": _ico([sq[16], sq[32], sq[48], sq[256]]),
		"icon.icns": _icns([["icp4", sq[16]], ["icp5", sq[32]], ["icp6", sq[64]], ["ic07", sq[128]],
			["ic08", sq[256]], ["ic09", sq[512]], ["ic10", sq[1024]], ["ic11", sq[32]], ["ic12", sq[64]],
			["ic13", sq[256]], ["ic14", sq[512]]]),
	}
	if check:
		var bad := 0
		for name in files:
			var have := FileAccess.get_file_as_bytes(out.path_join(name))
			if have != files[name]:
				print("ICON CHECK DIFF %s (committed %d bytes, fresh bake %d bytes)" % [name, have.size(), (files[name] as PackedByteArray).size()])
				bad += 1
		if bad == 0:
			print("ICON CHECK OK: %s matches a fresh bake byte for byte" % ", ".join(PackedStringArray(files.keys())))
		return 1 if bad else 0
	DirAccess.make_dir_recursive_absolute(_abs(out))
	for name in files:
		var fa := FileAccess.open(_abs(out.path_join(name)), FileAccess.WRITE)
		fa.store_buffer(files[name])
		fa.close()
		print("ICON wrote %s/%s %d bytes" % [out, name, (files[name] as PackedByteArray).size()])
	if prev != "":
		var pd := _abs(prev)
		DirAccess.make_dir_recursive_absolute(pd)
		em.save_png(pd.path_join("emblem-1x.png"))
		for n in sq:
			(sq[n] as Image).save_png(pd.path_join("icon_%d.png" % n))
		for n in [16, 32]:
			var nr := _square(em, 48, 1)
			nr.resize(n, n, Image.INTERPOLATE_NEAREST)
			nr.save_png(pd.path_join("nearest_%d.png" % n))
			var big := nr.duplicate() as Image
			big.resize(n * 8, n * 8, Image.INTERPOLATE_NEAREST)
			big.save_png(pd.path_join("nearest_%d_x8.png" % n))
			var fav := (sq[n] as Image).duplicate() as Image
			fav.resize(n * 8, n * 8, Image.INTERPOLATE_NEAREST)
			fav.save_png(pd.path_join("favicon_%d_x8.png" % n))
		# The website's emblem (site/assets/sprites/emblem/emblem-1x.png) vs this bake.
		var site_bytes := FileAccess.get_file_as_bytes(_abs(SRC + "emblem-1x.png"))
		var bake_bytes := em.save_png_to_buffer()
		var px := _same_pixels(em, _src("emblem-1x.png"))
		print("ICON site emblem-1x.png vs bake: bytes %s (%d vs %d), pixels %s" % [
			"IDENTICAL" if site_bytes == bake_bytes else "differ", site_bytes.size(), bake_bytes.size(),
			"IDENTICAL" if px == 0 else ("size differs" if px < 0 else "%d differ" % px)])
	return 0
