#!/usr/bin/env bash
# Lane cross-fix, cloud only: each repair taken out ALONE must turn its test red (tests/test_cross_fix.gd). Every case has
# its own copy of the tree; one case per core at a time. "none" is the tree as it is.
# Judge by "CROSS RED PROOFS red=N of N, script errors 0" and "whole: N passed, 0 failed".
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/red_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
python3 - <<'PY'
import subprocess, os, re, shutil
from concurrent.futures import ThreadPoolExecutor, as_completed
H, Z, C, N = "sim/citizens/host_colony.gd", "sim/citizens/citizens.gd", "sim/colony.gd", "net/session.gd"
G, U, O, L, A = "ui/gov_screen.gd", "ui/colony_hud.gd", "ui/overview.gd", "ui/transport/lines_panel.gd", "ui/away_card.gd"
CASES = [
    ("a1", H, "\tids.sort()\n\tfor bid in ids:\n\t\tvar b = c.building(int(bid))\n\t\tif b == null or not b.done or not _state_staffs", "\tfor bid in ids:\n\t\tvar b = c.building(int(bid))\n\t\tif b == null or not b.done or not _state_staffs", "open_jobs_go_by"),
    ("a6", H, "\t\tif b.kind == \"quarry\" and int(b.get(\"dry\", 0)) != 0:   # cross-fix a6", "\t\tif false:   # cross-fix a6", "no_crew_for_a_quarry"),
    ("a2", H, "if DC.is_home(b.kind) and not b.has(\"eo\"):   # cross-fix a2", "if DC.is_home(b.kind):", "company_home"),
    ("a7_job", C, " and not roads.has(tk):   # v0.2.2: never till", ":   # v0.2.2: never till", "till_only"),
    ("a7_road", C, "not _dk.has(t.t) and not roads.has(t.t) and fm", "not _dk.has(t.t) and fm", "till_only"),
    ("a7_field", C, " and fm != null and fm.field.has(t.t):", ":", "till_only"),
    ("a4", H, "\t\tif not busy and not a.task.has(\"up\"):", "\t\tif not busy:", "raising_the_home"),
    ("a5", Z, "held(hid, r) - _sites_need(hid, r), 0, purse[r])      # never", "held(hid, r) - (maxi(0, int(b.need_res[r]) - int(host.cit_incoming(hh.plan_site[hid], r))) if r < b.need_res.size() else 0), 0, purse[r])      # never", "inherited_site"),
    ("b3", N, "\treturn not p.loads.has(int(p.get(\"load_at\", 0)))", "\treturn true", "old_answer"),
    ("c4", U, "if not b.has(\"eo\") and Growth.company_of(Growth._econ(c), b) < 0:", "if true:", "company_farm"),
    ("c6", G, "\t\t_put(e.name, pub_name(rows, int(r.id)))   # cross-fix c6", "\t\tpass   # cross-fix c6", "follows_name"),
    ("c7", G, "\t\treturn why if why != \"\" else PUB_NO_ROCK\n", "\t\tpass\n", "full_quarry"),
    ("c7_page", G, "\t\tvar why := pub_row_why(r)\n", "\t\tvar why := String(r.get(\"why\", \"\")) if int(r.staff) < want else \"\"\n", "shows_the_reason"),
    ("c5", O, "\"%s %d\" % [FamiliesPanel.stop_key(c), pop]", "FamiliesPanel.stop_key(c) + \"\"", "beds_for_newcomers"),
    ("c3", L, "\tif _list_key != was:\n\t\t_open_moved()\n", "", "open_line_follows"),
    ("c8", A, "\"Nobody grew older for %d %s while you were away.\" % [rest, \"day\" if rest == 1 else \"days\"]", "\"Nobody grew older while you were away.\"", "away_card"),
]
BAD = "SCRIPT ERROR|Parse Error|Error calling method"
def run(d, name):
    try:
        out = subprocess.run([os.environ["G"], "--headless", "--path", d, "-s", "tests/run_tests.gd"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            timeout=600, env=dict(os.environ, COLONY_TEST_LOCK="0", COLONY_TEST_ONLY="test_cross_fix")).stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode("utf-8", "replace") + "\nTIMEOUT"
    open(os.environ["OUT"] + "/" + name + ".log", "w").write(out[-3000000:])
    return out
out = run(".", "none")
print("whole:", (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1], "errors", len(re.findall(BAD, out)), flush=True)
print("\n".join(re.findall(r"^ *FAIL .*|^  \[.*|.*(?:%s).*(?:\n.*){0,2}" % BAD, out, re.M)[:40]), flush=True)
def case(row):
    name, p, a, b, test = row
    whole = open(p, encoding="utf-8", newline="").read()
    if whole.count(a) != 1:
        return False, 1, "BAD CASE %s: %d places" % (name, whole.count(a))
    d = "/tmp/red_" + name
    subprocess.run(["bash", "-c", "mkdir -p %s && tar cf - --exclude=./.git --exclude=./red_out --exclude='./Godot*' . | tar xf - -C %s" % (d, d)], check=True)
    open(d + "/" + p, "w", encoding="utf-8", newline="").write(whole.replace(a, b))
    o = run(d, name)
    shutil.rmtree(d, ignore_errors=True)
    err = len(re.findall(BAD, o))
    fails = re.findall(r"^ *FAIL .*?(\w*test_cross\w*)", o, re.M)
    ok = any(test in f for f in fails)
    said = re.findall(r"\[[^\]]*%s[^\]]*\] (.*)" % test, o)
    return ok, err, "%s %s errors %d fails %s | %s" % ("RED  " if ok else "GREEN (bad)", name, err, fails, (said or [""])[0][:200])
red = bad = 0
with ThreadPoolExecutor(os.cpu_count() or 2) as ex:
    for f in as_completed([ex.submit(case, r) for r in CASES]):
        ok, err, line = f.result()
        red += ok and err == 0
        bad += err
        print(line, flush=True)
print("CROSS RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), bad))
PY
