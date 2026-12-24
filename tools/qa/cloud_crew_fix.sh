#!/usr/bin/env bash
# Lane crew-fix, cloud only: the works crew after the charter (sim/citizens: _crew_refill, cit_crew, staff, _take_post).
#   units "<test files>"   those unit files, 3 at once, each with a home of its own. Judge by "UNITS GATE OK|BAD"
#   red                    each repair taken out ALONE must turn its test red. Judge by "CREW FIX RED PROOFS red=N of N"
#   town "<sides>" "<seeds>" <args>   tools/qa/bricks_town.gd, one tree per side: tip | free (_crew_hire(need) as before
#                          the repair: a gatherer is hired like anyone) | last (gatherers when nobody without work is left)
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
. tools/qa/cloud_capped.sh
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/town_out
mkdir -p "$OUT"
[ -f "$OUT/import.log" ] || bash tools/godot_import.sh "$G" . "$OUT/import.log" || { echo "CREW FIX BAD import"; exit 1; }
MODE=$1; shift
case "$MODE" in
units)
	one() {
		export HOME=/tmp/h_$1 XDG_DATA_HOME=/tmp/h_$1/share COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$1
		mkdir -p "$XDG_DATA_HOME"
		capped "$OUT/t_$1.log" 1500 "$G" --headless --path . -s tests/run_tests.gd
	}
	for T in $1; do
		while [ "$(jobs -rp | wc -l)" -ge 3 ]; do wait -n; done
		one "$T" &
	done
	wait
	bad=0
	for T in $1; do
		f=$OUT/t_$T.log
		echo "== $T: $(grep -aE '[0-9]+ passed' "$f" | tail -1)"
		grep -aE "^ *FAIL|SCRIPT ERROR|Parse Error|Error calling method|^ *\[[a-z_0-9]*:" "$f" | cut -c1-300 | head -20
		grep -aqE "[1-9][0-9]* passed, 0 failed" "$f" || bad=$((bad + 1))
		grep -aqE "SCRIPT ERROR|Parse Error|Error calling method" "$f" && bad=$((bad + 1))
	done
	echo "UNITS GATE $([ $bad = 0 ] && echo OK || echo "BAD $bad") files=$(echo $1 | wc -w)" ;;
red)
	python3 - <<'PY'
import subprocess, os, re
C, H, U = "sim/citizens/citizens.gd", "sim/citizens/host_colony.gd", "ui/gov_screen.gd"
WHOLE = {p: open(p, encoding="utf-8", newline="").read() for p in (C, H, U)}
def run(name):
    out = subprocess.run([os.environ["G"], "--headless", "--path", ".", "-s", "tests/run_tests.gd"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        timeout=900, env=dict(os.environ, COLONY_TEST_LOCK="0", COLONY_TEST_ONLY="test_crew_refill")).stdout.decode("utf-8", "replace")
    open(os.environ["OUT"] + "/red_" + name + ".log", "w").write(out)
    return out
# 1_load takes out two lines: the end of a step forgets the places, and a cit_crew order counts them anew. Either one
# alone keeps a loaded world the same for this order.
ALSO = {"1_load": (C, "\tif t == \"cit_crew\" and chartered:\n\t\thost.recount_places()\n", "")}
CASES = [
    ("1_load", H, "\t_short_tick = -1\n\t_bank_tick = -1\n", "\t_short_tick = -1\n", "test_crew_refill_pay_order_after_a_load"),
    ("1_order", C, "\tif t == \"cit_crew\" and chartered:\n\t\thost.recount_places()\n", "\tif t == \"cit_crew\" and chartered:\n\t\tpass\n",
        "test_crew_refill_two_pay_orders_on_one_tick"),
    ("3_words", U, "Public buildings add their own places on top while the public food can pay them. More places hire", "More places hire",
        "test_crew_refill_words_say_the_places_added"),
    ("4_staff", H, "if want < int(b.workers) or (want == 0 and cit.chartered):", "if want < int(b.workers):", "test_crew_refill_vacancy_at_zero"),
    ("4_post", H, " \\\n\t\t\t\tor (cit.chartered and int(b.workers) >= pub_staff_want(int(bid))):", ":", "test_crew_refill_vacancy_at_zero"),
    ("5_work", C, "_crew_hire(need, true)", "_crew_hire(need)", "test_crew_refill_leaves_people_at_work"),
]
out = run("whole")
print("whole:", (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1])
sick = set(re.findall(r"^ *FAIL \S*?:(\S+)", out, re.M))      # red with nothing taken out: such a test proves nothing
red = bad = 0
for name, P, a, b, test in CASES:
    edits = [(P, a, b)] + ([ALSO[name]] if name in ALSO else [])
    n = [WHOLE[p].count(x) for p, x, y in edits]
    if n != [1] * len(edits):
        print("GREEN (bad)", name, "its lines stand", n, "times")
        continue
    for p, x, y in edits:
        open(p, "w", encoding="utf-8", newline="").write(WHOLE[p].replace(x, y))
    out = run(name)
    for p, x, y in edits:
        open(p, "w", encoding="utf-8", newline="").write(WHOLE[p])
    err = len(re.findall("SCRIPT ERROR|Parse Error|Error calling method", out))
    ok = re.search(r"^ *FAIL .*:%s( |$)" % test, out, re.M) is not None and err == 0 and test not in sick
    red += ok
    bad += err
    fails = sorted(set(re.findall(r"^ *FAIL \S*?:(\S+)", out, re.M)))
    said = ["PROVES NOTHING: red on the whole tree too"] if test in sick else re.findall(r"\[[^\]]*%s\] (.*)" % test, out)
    print("RED  " if ok else "GREEN (bad)", name, test, "errors", err, "| all that fail:", " ".join(fails), "|", (said or [""])[0][:250])
print("CREW FIX RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), bad))
PY
	;;
town)
	SIDES=$1 SEEDS=$2; shift 2
	for side in $SIDES; do
		[ "$side" = tip ] && continue
		rm -rf "../$side"; cp -r . "../$side"
		SIDE=$side python3 - <<'PY' || { echo "CREW FIX BAD side $side"; exit 1; }
import os
side = os.environ["SIDE"]
p = "../" + side + "/sim/citizens/citizens.gd"
s = open(p, encoding="utf-8", newline="").read()
a = "\t\t_crew_hire(need, true)\n"
b = {"free": "\t\t_crew_hire(need)\n", "last": """\t\tneed -= _crew_hire(need, true)
\t\tfor aid in host.cit_idle_adults():
\t\t\tif need <= 0:
\t\t\t\tbreak
\t\t\tif int(host.cit_agent(int(aid)).get("job", 0)) == DC.Job.COMMONS:
\t\t\t\tset_job(int(aid), DC.Job.CREW, 0)
\t\t\t\tneed -= 1
"""}[side]
assert s.count(a) == 1, s.count(a)
open(p, "w", encoding="utf-8", newline="").write(s.replace(a, b))
PY
	done
	for s in $SEEDS; do for side in $SIDES; do
		d=../$side; [ "$side" = tip ] && d=.
		capped "$OUT/${side}_$s.log" 9600 "$G" --headless --path "$d" -s tools/qa/bricks_town.gd -- --seed="$s" --wall=9300 "$@" &
	done; done
	wait
	bad=0
	for s in $SEEDS; do for side in $SIDES; do
		f=$OUT/${side}_$s.log
		grep -aE "^(C|HASH|TOWN3) " "$f" | cut -c1-900 | sed "s/^/$side /"
		grep -am 5 -E "SCRIPT ERROR|Parse Error|Error calling" "$f" && bad=1
		grep -aqE "^TOWN3 .* end=days " "$f" || bad=1
	done; done
	echo "CREW TOWNS $([ $bad = 0 ] && echo OK || echo BAD)" ;;
esac
