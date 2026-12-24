#!/usr/bin/env bash
# Lane store-sells, cloud only: each rule of the town store's sale taken out ALONE must turn its test red. Breaks this
# checkout and puts citizens.gd back after each case. Judge by "STORE SELLS RED PROOFS red=N of N" with the same N twice
# and "whole: 5 passed, 0 failed".
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/red_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
python3 - <<'PY'
import subprocess, os, re
P = "sim/citizens/citizens.gd"
whole = open(P, encoding="utf-8", newline="").read()
def run(name):
    out = subprocess.run([os.environ["G"], "--headless", "--path", ".", "-s", "tests/run_tests.gd"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        timeout=600, env=dict(os.environ, COLONY_TEST_LOCK="0", COLONY_TEST_ONLY="test_store_sells")).stdout.decode("utf-8", "replace")
    open(os.environ["OUT"] + "/" + name + ".log", "w").write(out)
    return out
CASES = [
    ("no_sale", "\tvar sold := _store_sale(d)\n", "\tvar sold := \"\"\n", "test_store_sells_a_building_family_its_logs"),
    ("free", "worth -= _store_paid(hid, purse, n * int(DC.BASE_VP[r]))", "worth -= 0", "test_store_gives_nothing_away"),
    ("hoard", "var n: int = mini(int(e[1]), mini(int(spare[r]), worth / int(DC.BASE_VP[r])))",
        "var n: int = mini(int(spare[r]), worth / int(DC.BASE_VP[r]))", "test_store_sells_a_building_family_its_logs"),
    ("base", "int(pub[r]) - DC.store_base(r)", "int(pub[r])", "test_store_keeps_its_floor"),
    ("public", "\t\tover -= int(host.cit_public_need(r))\n", "", "test_store_keeps_its_floor"),
    ("woodcutter", "\t\t\tover -= _woodcutter_keep()\n", "\t\t\tpass\n", "test_store_keeps_its_floor"),
    ("grant", "\t\t\t\t\tover -= maxi(0, int(owed[r]) - hh.claim(h, r))\n", "\t\t\t\t\tpass\n", "test_store_keeps_its_floor"),
    ("food", "\t\tif int(DC.GOOD_TIER[r]) == DC.Tier.FOOD:\n\t\t\tcontinue\n\t\tvar over", "\t\tvar over", "test_store_keeps_its_floor"),
    ("news", "host.cit_news(_store_news(news, sold))", "host.cit_news(_store_news(news, \"\"))", "test_store_sale_is_told"),
    ("log", "\t\tlog_line(sold)\n", "\t\tpass\n", "test_store_sale_is_told"),
]
out = run("whole")
print("whole:", (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1])
red = bad = 0
for name, a, b, test in CASES:
    assert whole.count(a) == 1, (name, whole.count(a))
    open(P, "w", encoding="utf-8", newline="").write(whole.replace(a, b))
    out = run(name)
    err = len(re.findall("SCRIPT ERROR|Parse Error|Error calling method", out))
    ok = re.search(r"^ *FAIL .*:%s( |$)" % test, out, re.M) is not None and err == 0
    red += ok
    bad += err
    said = re.findall(r"\[[^\]]*%s\] (.*)" % test, out)
    if name == "no_sale":
        print("no_sale = the game before this lane; fails:", " ".join(sorted(set(re.findall(r"^ *FAIL (\S+)", out, re.M)))))
    print("RED  " if ok else "GREEN (bad)", name, test, "errors", err, "|", (said or [""])[0][:200])
open(P, "w", encoding="utf-8", newline="").write(whole)
print("STORE SELLS RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), bad))
PY
