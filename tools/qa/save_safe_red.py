"""Lane save-safe, cloud only: puts one old line back into game/ and prints the test file that must then fail.
python3 tools/qa/save_safe_red.py <name>   (tools/qa/cloud_save_safe.sh runs it, then checks game/ out again)"""
import sys

WS = "game/world_store.gd"
SAFE = "test_save_safe"
REDS = {
    # 1: a cut-off swap falls back to world.prev.json
    "p1": (SAFE, WS, [("	if not FileAccess.file_exists(dir + SAVE_FILE) and _save_tick(dir + TMP_FILE) >",
                       "	if false and _save_tick(dir + TMP_FILE) >")]),
    # 2: a save writes over the only good copy
    "p2": (SAFE, WS, [("	if not _tmp_into_place(dir, bool(job.tmp_only)):", "	if false:")]),
    # 5: a failed move puts the .old in the file's place; and a write goes over the .tmp that waits
    "p5": (SAFE, WS, [("	return _move(tmp, path) == OK\n\nstatic func _move",
                       "	if _move(tmp, path) == OK:\n		return true\n	if not FileAccess.file_exists(path) and FileAccess.file_exists(old):\n"
                       "		DirAccess.copy_absolute(old, path)\n	return false\n\nstatic func _move")]),
    "p5b": (SAFE, WS, [("	if keep_old and FileAccess.file_exists(tmp) and", "	if false and")]),
}

test, path, swaps = REDS[sys.argv[1]]
with open(path, encoding="utf-8") as f:
    s = f.read()
for a, b in swaps:
    if s.count(a) != 1:
        sys.exit("%s: found %d times: %s" % (path, s.count(a), a))
    s = s.replace(a, b)
with open(path, "w", encoding="utf-8", newline="\n") as f:
    f.write(s)
print(test)
