extends SceneTree
## Dev tool: dump the planet colour + cloud maps for some seeds and time the build.
##   <console> --headless --path . -s res://ui/home/designs/from_orbit/dev/map_preview.gd -- --out=DIR --seeds=1,2,3

const PlanetMap = preload("res://ui/home/designs/from_orbit/planet_map.gd")

func _init() -> void:
	var out := "user://from_orbit_maps"
	var seeds := [7, 77, 1234]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--seeds="):
			seeds = []
			for s in a.substr(8).split(","):
				seeds.append(int(s))
	DirAccess.make_dir_recursive_absolute(out)
	for s in seeds:
		var t0 := Time.get_ticks_usec()
		var m := PlanetMap.new(s)
		var id := WorkerThreadPool.add_group_task(m.run_item, m.task_count(), 4)
		WorkerThreadPool.wait_for_group_task_completion(id)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		var water := 0
		for k in range(0, m.color.size(), 4):
			if m.color[k + 2] > m.color[k + 1] and m.color[k + 2] > m.color[k]:
				water += 1
		print("seed %d: %.0f ms, blue-ish %.0f%%" % [s, ms, 100.0 * water / float(m.w * m.h)])
		m.color_image().save_png("%s/map_%d.png" % [out, s])
		m.cloud_image().save_png("%s/cloud_%d.png" % [out, s])
	quit()
