#!/usr/bin/env bash
# Lane reserve-cap, cloud only: parse check, the quick round (each test file in its own process), then the red proof: the
# repair broken one part at a time ("base" = as it was). Breaks this checkout, puts the file back each time.
# Judge by "RESERVE CAP quick files=N bad=0" and "RESERVE CAP RED PROOFS red=N of N, script errors 0".
# cloudtest --committed --fetch-depth 0 --timeout 40 --artifacts "keep_out/*.log" --setup "$SH" -- "bash tools/qa/cloud_reserve_cap.sh"
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/keep_out
mkdir -p "$OUT"
bash tools/qa/cloud_left_parse.sh "${BASE:-298f8ff0c}" || { echo "RESERVE CAP BAD parse"; exit 1; }
python3 -u - <<'PY'
import subprocess, os, re, sys
from concurrent.futures import ThreadPoolExecutor
def run(name, only):
    home = os.environ["OUT"] + "/home_" + name
    os.makedirs(home, exist_ok=True)
    try:
        out = subprocess.run([os.environ["G"], "--headless", "--path", ".", "-s", "tests/run_tests.gd"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            timeout=1200, env=dict(os.environ, COLONY_TEST_LOCK="0", COLONY_TEST_ONLY=only, XDG_DATA_HOME=home)).stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode("utf-8", "replace") + "\nTIMEOUT"
    open(os.environ["OUT"] + "/" + name + ".log", "w").write(out)
    return out
def errors(out):
    return len(re.findall("SCRIPT ERROR|Parse Error|Error calling method", out))
def quick(f):
    out = run(f, f)
    got = (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1]
    print("QUICK", f, got, "errors", errors(out))
    print("\n".join(re.findall(r"^(?: *FAIL .*|  \[.*|GROW.*|RESCAP.*|.*(?:SCRIPT ERROR|Parse Error).*)", out, re.M)[:30]))
    return not (got.endswith(" 0 failed") and not got.startswith("0 ") and errors(out) == 0)
FILES = os.environ.get("FILES") or "test_reserve_cap,test_cit_home_growth,test_brick_first,test_bricks,test_fs_econ,test_fs_fix_econ,test_econ_l4,test_econ_l4_contracts,test_econ_market,test_econ_owed,test_econ_l7,test_panel1222,test_econ_ui,test_uifix_screens"
FILES = FILES.split(",")
with ThreadPoolExecutor(4) as pool:
    bad = sum(pool.map(quick, FILES))
print("RESERVE CAP quick files=%d bad=%d" % (len(FILES), bad))
# The red proof: each part of the repair taken out by itself.
G, H = "sim/econ/government.gd", "sim/citizens/host_colony.gd"
CAP = "return mini(n, int(hst.econ_build_floor(r))) if _is_bres(r) else n"
NEW, GROW = "test_reserve_cap", "test_cit_home_growth"
CASES = [
    ("base", G, CAP, "return n", NEW, ["test_rescap_at_signing", "test_rescap_workshops", "test_rescap_played", "test_rescap_state_office", "test_rescap_save"]),
    ("base_home", G, CAP, "return n", GROW, ["test_grow_real_town_signed_full", "test_grow_real_floor"]),
    ("player_capped", G, "if n <= 0 or reserve_own.has(r) or", "if n <= 0 or", NEW, ["test_rescap_workshops", "test_rescap_played", "test_rescap_save"]),
    ("player_capped_home", G, "if n <= 0 or reserve_own.has(r) or", "if n <= 0 or", GROW, ["test_grow_real_floor"]),
    ("office_buys_back", G, "var short: int = buy - stock - pending", "var short: int = tgt - stock - pending", NEW, ["test_rescap_state_office"]),
    ("office_never_buys_his", G, "maxi(reserve_kept(e, hst, r) * div, want)", "want", NEW, ["test_rescap_state_office"]),
    ("not_saved", G, "if not reserve_own.is_empty() or not _own_guess(true).is_empty() else {})", "if false else {})", NEW, ["test_rescap_save"]),
    ("wheat_capped", G, CAP, "return mini(n, int(hst.econ_build_floor(r)))", NEW, ["test_rescap_other_goods"]),
]
red = errs = 0
for name, path, old, broken, only, tests in CASES:
    whole = open(path, encoding="utf-8", newline="").read()
    assert whole.count(old) == 1, (name, whole.count(old))
    open(path, "w", encoding="utf-8", newline="").write(whole.replace(old, broken))
    out = run("red_" + name, only)
    open(path, "w", encoding="utf-8", newline="").write(whole)
    err = errors(out)
    fell = re.findall(r"^ *FAIL .*:(test_\w+)", out, re.M)
    ok = set(tests) <= set(fell) and err == 0
    red += ok
    errs += err
    print("RED  " if ok else "GREEN (bad)", name, "wanted", tests, "fell", sorted(set(fell)), "errors", err, (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1])
    print("\n".join(re.findall(r"^(?:  \[.*)", out, re.M)[:8]))
print("RESERVE CAP RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), errs))
sys.exit(0 if bad == 0 and red == len(CASES) else 1)
PY
