#!/usr/bin/env bash
# Two commits give two numbers for the 200 trips of tests/test_space_routes.gd: which part of the world is it? Runs that
# test in a copy of each commit, writes the whole world down after some of the trips, and lists every place that differs.
#   cloud_space_trips_diff.sh <old commit> <new commit> [<more commits, number only>...]      (pushed commits; cloud only)
# Judge by "TRIPS DIFF OK|BAD" (OK = both ran and were compared, not: they are the same).
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
ROOT=$PWD
OUT=$ROOT/shots/trips
mkdir -p "$OUT"
cat > /tmp/trips_probe.py <<'P'
import io
p = "tests/test_space_routes.gd"
s = io.open(p, encoding="utf-8", newline="").read()
a = "\t\t\t\tdig = ShipTest._mix(dig, F._hash(h).hash())\n"
if s.count(a) != 1:
	raise SystemExit("PROBE BAD: found %d times" % s.count(a))
s = s.replace(a, a + "\t\t\t\t_probe(h, trips, dig)\n")
s += '''
static func _probe(u, n: int, dig: int) -> void:
	print("PROBE %d tick=%d space=%d worlds=%s dig=%d" % [n, u.tick, u.space_hash(), u.ids.map(func(id): return u.bodies[id].state_hash()), dig])
	if n in [1, 2, 5, 20, 60, 120, 200]:
		var f := FileAccess.open("res://probe_%d.json" % n, FileAccess.WRITE)
		f.store_string(JSON.stringify({"space": u.canonical(), "save": u.to_dict(),
			"state": u.ids.map(func(id): return u.bodies[id].state_array())}, "", false))
		f.close()
'''
io.open(p, "w", encoding="utf-8", newline="").write(s)
P
cat > /tmp/trips_diff.py <<'P'
import json, os, sys
old, new = sys.argv[1:3]
seen = {}                          # place -> [times, first trip, old, new]
def text(v):
	return json.dumps(v)[:150]
def note(path, n, a, b):
	e = seen.setdefault(path, [0, n, text(a), text(b)])
	e[0] += 1
def opened(v):                     # a planet asleep is a text in the save
	if isinstance(v, str) and v[:1] in "{[" and len(v) > 1:
		try:
			return json.loads(v)
		except ValueError:
			pass
	return v
def walk(a, b, path, n):
	a, b = opened(a), opened(b)
	if type(a) != type(b):
		return note(path, n, a, b)
	if isinstance(a, dict):
		for k in list(a) + [k for k in b if k not in a]:
			if k not in b: note(path + "." + k + " (only old)", n, a[k], None)
			elif k not in a: note(path + "." + k + " (only new)", n, None, b[k])
			else: walk(a[k], b[k], path + "." + k, n)
	elif isinstance(a, list):
		if len(a) != len(b):
			note(path + " (length)", n, [len(a), a[-2:]], [len(b), b[-2:]])
		for i, (x, y) in enumerate(zip(a, b)):
			walk(x, y, path + ("[%d]" % i if len(a) < 60 and path.count("[") < 3 else "[*]"), n)
	elif a != b:
		note(path, n, a, b)
done = 0
for n in (1, 2, 5, 20, 60, 120, 200):
	fs = ["%s/probe_%d.json" % (d, n) for d in (old, new)]
	if not all(os.path.exists(f) for f in fs):
		print("trip %d: not written by both" % n)
		continue
	a, b = (json.load(open(f, encoding="utf-8")) for f in fs)
	was = len(seen)
	for part in ("space", "state", "save"):
		walk(a[part], b[part], part, n)
	done += 1
	print("trip %d: %d places so far (%d new)" % (n, len(seen), len(seen) - was))
for path, e in sorted(seen.items())[:220]:
	print("DIFF %s | %d times, first at trip %d | %s -> %s" % (path, *e))
print("TRIPS DIFF %s: %d of 7 trips compared, %d places" % ("OK" if done == 7 else "BAD", done, len(seen)))
P
one() {
	local c=$1 d=/tmp/trips_$1
	mkdir -p "$d/home" && cp -r "$ROOT" "$d/tree" && cd "$d/tree" || exit 1
	rm -rf shots
	git fetch -q --depth 1 origin "$c" && git checkout -q -f "$c" || { echo "== $c: BAD (not fetched)"; return; }
	python3 /tmp/trips_probe.py || return
	bash tools/godot_import.sh "$G" . || return
	XDG_DATA_HOME=$d/home COLONY_TEST_ONLY=test_space_routes timeout 1200 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 > "$OUT/$c.log"
	echo "== $c: $(grep -a 'SPACEROUTES trips' "$OUT/$c.log") | $(grep -aE '^[0-9]+ passed' "$OUT/$c.log") | script errors $(grep -acE 'SCRIPT ERROR|Parse Error' "$OUT/$c.log")"
}
export -f one
export G ROOT OUT
printf '%s\n' "$@" | xargs -P 3 -I{} bash -c 'one {}'
python3 /tmp/trips_diff.py "/tmp/trips_$1/tree" "/tmp/trips_$2/tree" > "$OUT/diff.txt"
cut -c1-420 "$OUT/diff.txt" | head -150
echo "first trip with another number: $(diff <(grep -a '^PROBE' "$OUT/$1.log") <(grep -a '^PROBE' "$OUT/$2.log") | grep -a '^[<>]' | head -1 | cut -c1-200)"
tail -1 "$OUT/diff.txt"
