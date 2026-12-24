#!/usr/bin/env bash
# Lane store-sells, cloud only: each rule of the town store's sale and credit taken out ALONE must turn its test red. Breaks this
# checkout and puts the file back after each case. Judge by "STORE SELLS RED PROOFS red=N of N" with the same N twice
# and "whole: 15 passed, 0 failed".
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/red_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
python3 - <<'PY'
import subprocess, os, re
C, H, V, U = "sim/citizens/citizens.gd", "sim/citizens/households.gd", "sim/citizens/view_api.gd", "ui/people_screen.gd"
WHOLE = {p: open(p, encoding="utf-8", newline="").read() for p in (C, H, V, U)}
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
    ("base", "DC.store_base(r) + need", "need", "test_store_keeps_its_floor"),
    ("public", "DC.store_base(r) + need", "DC.store_base(r)", "test_store_keeps_its_floor"),
    ("woodcutter", "\t\tkeep += _woodcutter_keep()\n", "\t\tpass\n", "test_store_keeps_its_floor"),
    ("grant", "\t\t\t\tkeep += maxi(0, int(owed[r]) - hh.claim(h, r))\n", "\t\t\t\tpass\n", "test_store_keeps_its_floor"),
    ("food", "int(DC.GOOD_TIER[r]) == DC.Tier.FOOD or int(pub[r]) <= ", "int(pub[r]) <= ", "test_store_keeps_its_floor"),
    ("news", "host.cit_news(_store_news(news, sold))", "host.cit_news(_store_news(news, \"\"))", "test_store_sale_is_told"),
    ("news_kept", "int(pub[r]) > 0:\n\t\tvar keep", "false:\n\t\tvar keep", "test_news_says_what_the_store_keeps"),
    ("news_empty", " and int(pub[r]) > 0:\n\t\tvar keep", ":\n\t\tvar keep", "test_news_says_what_the_store_keeps"),
    ("news_always", "\t\tif int(pub[r]) <= keep:\n", "\t\tif true:\n", "test_news_says_what_the_store_keeps"),
    ("home_kept", "\t\t\tif not kept.is_empty():\n", "\t\t\tif false:\n", "test_home_card_says_what_the_store_keeps", V),
    ("workshop_kept", "\t\tif not kept.is_empty():\n\t\t\treturn head + keeps + \". On", "\t\tif false:\n\t\t\treturn head + keeps + \". On", "test_workshop_card_says_what_the_store_keeps", V),
    ("home_kept_always", "\t\t\tif int(c.pub[int(e[0])]) <= keep:\n", "\t\t\tif true:\n", "test_home_card_says_what_the_store_keeps", V),
    ("log", "\t\tlog_line(sold)\n", "\t\tpass\n", "test_store_sale_is_told"),
    ("no_credit", "\t\tloaned += _store_loan(hid, spare, lent)\n", "\t\tpass\n", "test_store_lends_a_workshop_what_it_cannot_pay"),
    ("lend_homes", " and DC.is_business(hh.plan_kind[hid]):\n\t\t\tasks", ":\n\t\t\tasks", "test_store_lends_a_workshop_what_it_cannot_pay"),
    ("lend_twice", "\t\tif hh.debt[hid] == 0 and DC", "\t\tif DC", "test_store_lends_a_workshop_what_it_cannot_pay"),
    ("lend_past_floor", "mini(int(e[1]), int(spare[r]))", "int(e[1])", "test_store_lends_only_its_spare_and_only_before_the_charter"),
    ("lend_first", "\t\t\tasks.append(hid)\n", "\t\t\tloaned0 += _store_loan(hid, spare, lent)\n", "test_store_lends_only_its_spare_and_only_before_the_charter"),
    ("lend_after_charter", "\tif chartered:                  # the economy runs the store then\n\t\treturn \"\"\n", "",
        "test_store_lends_only_its_spare_and_only_before_the_charter"),
    ("never_paid", "\t\tn -= _debt_paid(owner, r, n)\n", "\t\tpass\n", "test_a_load_pays_the_debt"),
    ("pay_with_food", "free = clampi(over, 0, n * meal) / meal", "pass", "test_a_load_pays_the_debt"),
    ("pay_before_site", "free = mini(free, n - miss)", "pass", "test_a_load_pays_the_debt"),
    ("pay_too_much", "mini(free, (hh.debt[hid] + vp - 1) / vp)", "free", "test_a_load_pays_the_debt"),
    ("wedding", "\t\t\thh.debt[heir] += hh.debt[hid]\n", "\t\t\tpass\n", "test_debts_when_a_family_ends"),
    ("death", "\t_debt_less(hid, _store_paid(hid, purse, hh.debt[hid]))\n", "", "test_debts_when_a_family_ends"),
    ("write_off", "\t\t_stats[\"store_written_off\"] = int(_stats.get(\"store_written_off\", 0)) + rest\n", "", "test_debts_when_a_family_ends"),
    ("charter_keeps", "\t\thh.debt[h] = 0\n", "\t\tpass\n", "test_the_charter_lets_debts_off"),
    ("charter_silent", "\t_let_debts_off()\n", "\tfor h in hh.ids():\n\t\thh.debt[h] = 0\n", "test_the_charter_lets_debts_off"),
    ("no_save", "\t\td[\"debt\"] = Array(debt)\n", "\t\tpass\n", "test_debts_are_saved_and_hashed_only_when_there_are_any", H),
    ("always_saved", "\tif has_debt(): ", "\tif true: ", "test_debts_are_saved_and_hashed_only_when_there_are_any", H),
    ("no_hash", "\tif hh.has_debt(): ", "\tif false: ", "test_debts_are_saved_and_hashed_only_when_there_are_any"),
    ("always_hashed", "\tif hh.has_debt(): ", "\tif true: ", "test_debts_are_saved_and_hashed_only_when_there_are_any"),
    ("site_words", "if lacks.is_empty() and owed > 0:", "if false:", "test_the_player_reads_the_debt", V),
    ("owing_words", "\t\tif owed > 0:\n", "\t\tif false:\n", "test_the_player_reads_the_debt", V),
    ("home_words", "\t\tif not DC.is_business(String(c.hh.plan_kind[own])):\n", "\t\tif false:\n", "test_the_player_reads_the_debt", V),
    ("card_words", "return t if owed <= 0 else ", "return t if true else ", "test_the_player_reads_the_debt", U),
]
out = run("whole")
print("whole:", (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1])
print("\n".join(re.findall(r"^STORESELLS .*", out, re.M)))      # the words a player reads, for the reviewer
red = bad = 0
for name, a, b, test, *f in CASES:
    P = f[0] if f else C
    whole = WHOLE[P]
    assert whole.count(a) == 1, (name, whole.count(a))
    open(P, "w", encoding="utf-8", newline="").write(whole.replace(a, b).replace("\tvar loaned := 0\n", "\tvar loaned := loaned0\n")
        .replace("\tvar asks := PackedInt32Array()\n", "\tvar asks := PackedInt32Array()\n\tvar loaned0 := 0\n") if name == "lend_first" else whole.replace(a, b))
    out = run(name)
    open(P, "w", encoding="utf-8", newline="").write(whole)
    err = len(re.findall("SCRIPT ERROR|Parse Error|Error calling method", out))
    ok = re.search(r"^ *FAIL .*:%s( |$)" % test, out, re.M) is not None and err == 0
    red += ok
    bad += err
    said = re.findall(r"\[[^\]]*%s\] (.*)" % test, out)
    if name == "no_sale":
        print("no_sale = the game before this lane; fails:", " ".join(sorted(set(re.findall(r"^ *FAIL (\S+)", out, re.M)))))
    print("RED  " if ok else "GREEN (bad)", name, test, "errors", err, "|", (said or [""])[0][:200])
print("STORE SELLS RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), bad))
PY
