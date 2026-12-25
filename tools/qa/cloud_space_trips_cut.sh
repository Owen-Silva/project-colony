#!/usr/bin/env bash
# Why did the number of the 200 trips (tests/test_space_routes.gd, DIGEST) change? The trips as they are, and with the
# rules in CUTS taken out again: with them out it must be the old number. Linux and Windows (Git Bash), cloud only.
#   cloud_space_trips_cut.sh <old number> [new number] [each]     (each: with one rule out at a time, too)
# Judge by "TRIPS CUT OK|BAD".
set -u
OLD=$1 NEW=${2:-[0-9]+}
mkdir -p ../dl ../w
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
case "$(uname -s)" in
	MINGW*|MSYS*|CYGWIN*) O=windows; Z=Godot_v4.7.2-stable_win64.exe.zip; B=Godot_v4.7.2-stable_win64_console.exe ;;
	*) O=linux; Z=Godot_v4.7.2-stable_linux.x86_64.zip; B=Godot_v4.7.2-stable_linux.x86_64 ;;
esac
PY=python3; $PY -c "" 2>/dev/null || PY=python
curl -sSL -o ../dl/t.zip "$REL/$Z" && $PY -m zipfile -e ../dl/t.zip ../dl || { echo "TRIPS CUT BAD $O (no engine)"; exit 1; }
G=$(cd ../dl && pwd)/$B; chmod +x "$G"
W=$(cd ../w && pwd)
cat > ../w/cut.py <<'P'
import io, sys
FL, RT, RE = "sim/space/flights.gd", "sim/space/routes.gd", "sim/space/rest.gd"
CUTS = [
	# What lane line3-fix changed in the simulation (the rules of line2-fix, cut before these: this file in 810519804..af29ee9fb).
	# 0, 1: no route to a pad another ship on its route stands on (3d8ef3437).
	(RT, "if int(rt.b) > 0 and int(o.ph) == Ships.Ph.LOADING and int(o.from) == there and int(o.get(\"pad\", 0)) == int(rt.b):", "if false:"),
	(RT, "if stands > 0 and int(o.route.b) == stands:", "if false:"),
	# 2: a town that is gone takes its rows and its old books with it (8bc675a68).
	(RE, "\t_ended(w, u.bodies[id])\n", ""),
	# 3: a ship with fuel outlives the town whose pad it stood on (4fdbfa44f).
	(FL, "\tif b == null and int(r.get(\"fuel\", 0)) > 0:      # also", "\tif c == null:\n\t\tlose(u, int(r.id))\n\t\treturn\n\tif b == null and int(r.get(\"fuel\", 0)) > 0:      # also"),
	# 4, 5, 6, 7: a ship on a route without a town there keeps no planet awake (92e33743e, a383359e7).
	(RE, "if left <= -SOON and Routes.on(r) and u.population(pid, id) < 0:", "if false:"),
	(RT, "if not l.is_empty() and u.population(pid, here) < 0:", "if false:"),
	(RT, "\t\tif u.population(pid, here) < 0:\n\t\t\treturn _stuck(\"no town there\")\n", ""),
	(RT, "not (r.load.is_empty() or u.population(pid, here) < 0)", "not r.load.is_empty()"),
	# 8: an empty ship needs clear ground where there is no town too (c7c76b215).
	(FL, "\t\telif pad == 0:                   # no town", "\t\telif false:                      # no town"),
	# 9: a planet whose last town is gone keeps its id counter (c4ac73aea).
	("sim/sim.gd", "return world.next_id if world.next_id > 1 and rules_colony() == null else 0", "return 0"),
]
for path, a, b in CUTS if sys.argv[2] == "all" else [CUTS[int(i)] for i in sys.argv[2].split(",")]:
	p = sys.argv[1] + "/" + path
	s = io.open(p, encoding="utf-8").read()
	if s.count(a) != 1:
		sys.exit("not cut: %s found %d times" % (path, s.count(a)))
	io.open(p, "w", encoding="utf-8", newline="\n").write(s.replace(a, b))
P
bash tools/godot_import.sh "$G" . > ../w/import.log 2>&1 || { tail -5 ../w/import.log; echo "TRIPS CUT BAD $O (import)"; exit 1; }
cp -r . ../w/now && cp -r . ../w/cut || exit 1
$PY ../w/cut.py ../w/cut all || { echo "TRIPS CUT BAD $O (not cut)"; exit 1; }
one() {
	(cd "$W/$1" && COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_space_routes timeout 1500 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 > "$W/$1.log")
	echo "== $O $1: $(grep -a 'SPACEROUTES trips' "$W/$1.log" | tr -d '\r') | $(grep -aE '^[0-9]+ passed' "$W/$1.log" | tail -1 | tr -d '\r') | script errors $(grep -acE 'SCRIPT ERROR|Parse Error' "$W/$1.log")"
}
one now & one cut & wait
if [ "${3:-}" = each ]; then
	for i in 0,1 2 3 4,5,6,7 8 9; do
		cp -r . "$W/c$i" && $PY ../w/cut.py "$W/c$i" $i && one c$i &
		[ $i = 3 ] && wait
	done
	wait
	grep -aE 'SPACEROUTES (trips|seen|stands|pads)' "$W"/*.log | tr -d '\r' | sed 's|^.*/w/||' | cut -c1-1500
fi
if grep -aqE "SPACEROUTES trips.*digest=$NEW([^0-9]|$)" "$W/now.log" && grep -aqE "SPACEROUTES trips.*digest=$OLD([^0-9]|$)" "$W/cut.log"; then
	echo "TRIPS CUT OK $O"
else
	echo "TRIPS CUT BAD $O"
fi
