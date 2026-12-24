#!/usr/bin/env bash
# Lane farm-levels, cloud only: each rule taken out ALONE must turn its test red. Every case has its own copy of the
# tree; one case per core at a time. Judge by "FARM RED PROOFS red=N of N, script errors 0" and "whole: N passed, 0 failed".
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/red_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
python3 - <<'PY'
import subprocess, os, re, shutil
from concurrent.futures import ThreadPoolExecutor, as_completed
C, L, I, S, H, P = "sim/colony.gd", "sim/levels.gd", "sim/industry.gd", "sim/sim.gd", "ui/colony_hud.gd", "ui/levels_panel.gd"
F = "test_farm_levels_"
CASES = [
    ("table", L, "const FARM_DAY := [0, 48, 72, 96,", "const FARM_DAY := [0, 48, 72, 150,", "test_farm_day_card_is_measured"),
    ("farm_drifts", L, "const FARM_FIELDS := [0, 12, 18,", "const FARM_FIELDS := [0, 12, 12,", "test_farm_day_card_is_measured"),
    ("fields_flat", L, "const FARM_FIELDS := [0, 12, 18, 24,", "const FARM_FIELDS := [0, 12, 12, 12,", F + "fields"),
    ("radius_flat", L, "const FARM_RADIUS := [0, 3, 4, 5,", "const FARM_RADIUS := [0, 3, 3, 3,", F + "reach"),
    ("fields_indoors", L, "const FARM_FIELDS := [0, 12, 18, 24, 0, 0, 0, 0]\nconst FARM_RADIUS := [0, 3, 4, 5, 0,", "const FARM_FIELDS := [0, 12, 18, 24, 12, 0, 0, 0]\nconst FARM_RADIUS := [0, 3, 4, 5, 3,", F + "fields"),
    ("no_cycle", C, "\t\tif Levels.lv(b) >= Levels.FARM_INDOOR:   # lane", "\t\tif Levels.lv(b) >= 99:   # lane", F + "indoors"),
    ("no_wheat", I, "var wheat: bool = c.grows_wheat()", "var wheat: bool = false", F + "indoors"),
    ("no_batch", I, "Defs.CROP_YIELD) * int(a.task.get(\"bt\", 1))", "Defs.CROP_YIELD)", F + "indoors"),
    ("steals", C, "return not taken.has(tk) and (", "return true and (", F + "take_nothing"),
    ("on_roads", C, "\tif roads.has(tk):\n\t\treturn false\n\tfor o in others:", "\tfor o in others:", F + "take_nothing"),
    ("foreign", C, "civs.owner_at(posmod(x, Defs.WORLD_W), y) >= 0:\n\t\treturn false\n\tif mine:", "civs.owner_at(posmod(x, Defs.WORLD_W), y) >= 99:\n\t\treturn false\n\tif mine:", F + "take_nothing"),
    ("old_save", S, "\t\tp.colony.refield_old()", "\t\tpass", F + "old_save"),
    ("every_load", C, "Levels.lv(b) > 1 and not b.has(\"fl\"):", "Levels.lv(b) > 1:", F + "old_save"),
    ("economy_step", C, "\tif b.kind == \"farm\":\n\t\trefield(b)\n\tb.progress", "\tb.progress", F + "company"),
    ("power_l3", L, "\tif fam == \"farm\" and level < FARM_INDOOR:\n\t\treturn 0", "\tif false:\n\t\treturn 0", F + "day"),
    ("card", P, "if fam == \"farm\" and not firm:", "if false:", F + "words"),
    ("window", H, "\"Grows indoors: no fields, no drought\" if indoor else ", "", F + "words"),
    ("wheat_ring", C, "\t\t_plough_under(b, was + _left_fields(b))", "\t\tpass", F + "fields"),
    ("inner_ring", C, "_plough_under(b, was + _left_fields(b))", "_plough_under(b, was)", F + "fields"),
    ("left_at_l2", C, "\t\t_plough_under(b, was + _left_fields(b))", "\t\tif Levels.lv(b) >= Levels.FARM_INDOOR:\n\t\t\t_plough_under(b, was + _left_fields(b))", F + "left"),
    ("eats_its_own", C, "\t\tif b.field.has(tk) or Levels", "\t\tif Levels", F + "left"),
    ("takes_shared", C, "\t\tif taken.has(tk) or world.blocked", "\t\tif world.blocked", F + "fields"),
    ("still_ripens", C, "\t\t\to.regrow.erase(tk) ", "\t\t\tpass ", F + "fields"),
    ("stage_twice", P, "if not out.has(shut):", "if true:", F + "words"),
    ("window_pace", H, "\t\t\t\"crop\":", "\t\t\t\"cropp\":", F + "words"),
]
def run(d, name, only="test_farm_levels"):
    try:
        out = subprocess.run([os.environ["G"], "--headless", "--path", d, "-s", "tests/run_tests.gd"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            timeout=900, env=dict(os.environ, COLONY_TEST_LOCK="0", COLONY_TEST_ONLY=only)).stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode("utf-8", "replace") + "\nTIMEOUT"
    open(os.environ["OUT"] + "/" + name + ".log", "w").write(out[-3000000:])
    return out
for only in ("test_farm_levels", "test_farm_day"):
  out = run(".", "whole_" + only, only)
  print("whole:", only, (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1], flush=True)
  print("\n".join(re.findall(r"^FARM(?:LV|DAY) .*", out, re.M)))
  print("\n".join(re.findall(r"^ *FAIL .*|^  \[.*|.*(?:SCRIPT ERROR|Parse Error).*", out, re.M)[:30]), flush=True)
def case(row):
    name, p, a, b, test = row
    d = "/tmp/red_" + name
    subprocess.run(["bash", "-c", "mkdir -p %s && tar cf - --exclude=./.git --exclude=./red_out --exclude='./Godot*' . | tar xf - -C %s" % (d, d)], check=True)
    whole = open(p, encoding="utf-8", newline="").read()
    if whole.count(a) != 1:
        return False, 1, "BAD CASE %s: %d places" % (name, whole.count(a))
    open(d + "/" + p, "w", encoding="utf-8", newline="").write(whole.replace(a, b))
    o = run(d, name, "test_farm_day" if "farm_day" in test else "test_farm_levels")
    shutil.rmtree(d, ignore_errors=True)
    err = len(re.findall("SCRIPT ERROR|Parse Error|Error calling method", o))
    ok = re.search(r"^ *FAIL .*%s( |$)" % test, o, re.M) is not None
    said = re.findall(r"\[[^\]]*%s\] (.*)" % test, o)
    return ok, err, "%s %s %s errors %d | %s" % ("RED  " if ok else "GREEN (bad)", name, test, err, (said or [""])[0][:200])
red = bad = 0
with ThreadPoolExecutor(os.cpu_count() or 2) as ex:
    for f in as_completed([ex.submit(case, r) for r in CASES]):
        ok, err, line = f.result()
        red += ok and err == 0
        bad += err
        print(line, flush=True)
print("FARM RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), bad))
PY
