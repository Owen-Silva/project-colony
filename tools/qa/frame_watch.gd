extends RefCounted
## Lane play-1224: frame times of a real run (tools/qa/play_driver.gd). Frames in which the script itself worked (a
## picture, a fast-forward, its planning step) and the two after them are left out. "FRAMES" line every 10 game minutes,
## "PAUSE" line for each frame over 250 ms, the whole run at the end. Cloud numbers: compare only on one machine.

var qa
var last_us := 0
var skip := 3
var shots_seen := 0
var part: Array = []
var all: Array = []
var worst: Array = []            # [ms, game min, last log line]
var next_g := 10.0
var left_out := 0

func _init(p_qa) -> void:
	qa = p_qa

## The script is about to do work of its own.
func busy(n := 2) -> void:
	skip = maxi(skip, n)

func frame() -> void:
	var now := Time.get_ticks_usec()
	var ms := (now - last_us) / 1000.0
	last_us = now
	if qa.shots.size() != shots_seen:
		shots_seen = qa.shots.size()
		skip = maxi(skip, 2)
	if skip > 0:
		skip -= 1
		left_out += 1
		return
	if qa.main == null or not qa.main.playing:
		return
	part.append(ms)
	if ms >= 250.0:
		worst.append([ms, snappedf(qa.game_min(), 0.01), String(qa.log_lines.back()).left(110) if not qa.log_lines.is_empty() else ""])
		if worst.size() <= 60:
			qa.say("PAUSE", "%d ms | after: %s" % [int(ms), worst.back()[2]])
	if qa.game_min() >= next_g:
		_row("to minute %d" % int(next_g), part)
		next_g += 10.0
		all.append_array(part)
		part = []

func finish() -> void:
	all.append_array(part)
	part = []
	_row("whole run", all)
	worst.sort_custom(func(a, b): return a[0] > b[0])
	for w in worst.slice(0, 8):
		qa.say("FRAMES", "long: %d ms at minute %.2f after %s" % [int(w[0]), w[1], w[2]])

func _row(what: String, a: Array) -> void:
	if a.is_empty():
		return
	var s := a.duplicate()
	s.sort()
	var sum := 0.0
	for v in s:
		sum += v
	var n := s.size()
	qa.say("FRAMES", "%s: n=%d left_out=%d mean=%.1f p50=%.1f p95=%.1f p99=%.1f max=%.1f ms over100=%d over250=%d" % [what, n, left_out,
		sum / n, s[n / 2], s[mini(n - 1, n * 95 / 100)], s[mini(n - 1, n * 99 / 100)], s[n - 1],
		s.filter(func(v): return v >= 100.0).size(), s.filter(func(v): return v >= 250.0).size()])
