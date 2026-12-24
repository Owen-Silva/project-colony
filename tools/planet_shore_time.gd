extends SceneTree
## Lane planet-shore: what a planet's colours cost to bake, in ms. Every landscape set of planet_shore_look.gd in six
## palettes, baked on this thread (work = its rows, finish = the upload), the fastest of REPEAT tries.
##   <godot> --headless --path . -s tools/planet_shore_time.gd -- --no-title [--tag=now]
## Prints SHOREMS lines. Knows nothing of the rule itself, so it also runs on a tree without it.
const Look = preload("res://tests/planet_shore_look.gd")
const Bake = preload("res://game/art/biome_bake.gd")

const REPEAT := 5
const PALS := [[0, 0], [0, 1], [1, 2], [1, 3], [2, 0], [2, 3]]

func _initialize() -> void:
	var tag := "now"
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--tag="):
			tag = a.trim_prefix("--tag=")
	_go.call_deferred(tag)

func _go(tag: String) -> void:
	Look.bake(Look.GROUPS[0], 0, 0)          # the recipe scripts load once
	Bake.reset()
	var sum := Vector2.ZERO
	var rows := 0
	for pal: Array in PALS:
		for n in Look.GROUPS.size():
			var best := Vector2(1e9, 1e9)
			for i in REPEAT:
				var p = Look.bake(Look.GROUPS[n], pal[0], pal[1])
				best = Vector2(minf(best.x, p.ms.work), minf(best.y, p.ms.finish))
				Bake.reset()
			print("SHOREMS %s g%d w%d set %d (%d landscapes): work %.1f finish %.1f" % [tag, pal[0], pal[1], n,
				Look.GROUPS[n].size(), best.x, best.y])
			if pal != [0, 0]:
				sum += best
				rows += Look.GROUPS[n].size()
	print("SHOREMS %s, away from home's palette: %.2f ms a landscape to paint, %.2f ms to put on the card" % [tag, sum.x / rows, sum.y / rows])
	quit()
