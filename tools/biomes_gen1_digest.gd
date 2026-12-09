extends SceneTree
## BIO-GEN gen 1 frozen check: digests of the original (gen 1) worlds through the API main already has, so the
## same file runs on this branch and on a main checkout and the outputs must be identical line for line:
##   godot --headless --path . -s tools/biomes_gen1_digest.gd
## Per seed: generate_chunk bytes (mid-latitude, seam, poles), terrain_at samples (tile path, x shifted by world
## widths), deposit_cell over every latitude, and the Sim.new_game landing (seeds 1-8). Prints "GEN1 ..." lines.
## tools/cloud_biomes_gen1_main.sh runs it on both trees and diffs. Everything is load()ed (no preload), so a
## different constructor arity on the other tree is never a parse error.

const SEEDS := [1, 77, 424242, 5, 99]
const LANDING_SEEDS := 8

func _initialize() -> void:
	var Defs = load("res://sim/defs.gd")
	var WG = load("res://sim/world_gen.gd")
	var SimS = load("res://sim/sim.gd")
	var wc: int = Defs.WORLD_WIDTH_CHUNKS
	var hc: int = Defs.WORLD_HEIGHT_CHUNKS
	var lines := 0
	for s in SEEDS:
		var g = WG.new(s)
		var cctx := HashingContext.new()
		cctx.start(HashingContext.HASH_MD5)
		var chunks := []
		for i in 24:
			chunks.append(Vector2i((i * 37 + s * 101) % wc, 20 + (i * 53 + s * 7) % (hc - 40)))
		chunks += [Vector2i(0, 160), Vector2i(wc - 1, 160), Vector2i(-1, 161), Vector2i(wc / 2, 2), Vector2i(17, 3),
			Vector2i(500, hc - 4), Vector2i(77, hc - 1), Vector2i(5, 0)]
		for v in chunks:
			cctx.update(g.generate_chunk(v.x, v.y))
		var tiles := PackedByteArray()
		var tg = WG.new(s)
		for i in 4000:
			var x: int = (i * 7919 + s * 31) % Defs.WORLD_W + ((i % 3) - 1) * Defs.WORLD_W
			var y: int = (i * 104729 + s) % Defs.WORLD_H
			tiles.append(tg.terrain_at(x, y))
		var dep := PackedStringArray()
		for ccy in range(20, Defs.WORLD_H / Defs.DEPOSIT_CELL - 20, 6):
			for ccx in range(0, Defs.WORLD_W / Defs.DEPOSIT_CELL, 16):
				var d: Dictionary = g.deposit_cell(ccx, ccy)
				if not d.is_empty():
					dep.append(str(d))
		print("GEN1 seed %d chunks %s (%d) tiles %s (%d) deposits %s (%d)" % [s, cctx.finish().hex_encode(), chunks.size(),
			tiles.hex_encode().md5_text(), tiles.size(), "|".join(dep).md5_text(), dep.size()])
		lines += 1
	for sd in range(1, LANDING_SEEDS + 1):
		var sim = SimS.new()
		sim.new_game(sd)
		print("GEN1 landing seed %d hero %d %d" % [sd, sim.hero_x, sim.hero_y])
		lines += 1
	print("GEN1 DONE %d lines" % lines)
	quit()
