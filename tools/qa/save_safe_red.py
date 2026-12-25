"""Lane save-safe, cloud only: puts one old line back into game/ and prints the test file that must then fail.
python3 tools/qa/save_safe_red.py <name>   (tools/qa/cloud_save_safe.sh runs it, then checks game/ out again)"""
import sys

WS = "game/world_store.gd"
SAFE = "test_save_safe"
WL = "game/world_lock.gd"
MAIN = "game/main.gd"
SB = "game/server_backup.gd"
TM = "ui/title_menu.gd"
REDS = {
    # 1: a cut-off swap falls back to world.prev.json
    "p1": (SAFE, WS, [("	if not FileAccess.file_exists(dir + SAVE_FILE) and _save_tick(dir + TMP_FILE) >",
                       "	if false and _save_tick(dir + TMP_FILE) >")]),
    # 2: a save writes over the only good copy
    "p2": (SAFE, WS, [("	if not _tmp_into_place(dir, bool(job.tmp_only)):", "	if false:")]),
    # 2, second reader's point 1: a world.json that can not be read, nor moved, costs the good world.prev.json
    "r1": (SAFE, WS, [("	job.stuck = job.stuck and", "	job.stuck = false and")]),
    # 4, second reader's point 5: only mp.json itself is asked who is banned
    "r5": (SAFE, SB, [("		now_mp = _read(s) if now_mp.is_empty() else now_mp", "		pass")]),
    # 4, second reader's point 3: a file that can not be put back is only noted
    "r3": (SAFE, SB, [("			if from != k or not _copied(k, p + BEFORE):", "			if not _copied(k, p + BEFORE):\n				note += \"; not put back\"\n				continue\n			if false:")]),
    # 4, second reader's point 2: with restore.json unreadable nobody asks what was written since
    "r2": (SAFE, SB, [("		leave = leave or (good(p) and not _from_restore(world_dir, f, md5))\n", "")]),
    # 5: a failed move puts the .old in the file's place; and a write goes over the .tmp that waits
    "p5": (SAFE, WS, [("	return _move(tmp, path) == OK\n\nstatic func _move",
                       "	if _move(tmp, path) == OK:\n		return true\n	if not FileAccess.file_exists(path) and FileAccess.file_exists(old):\n"
                       "		DirAccess.copy_absolute(old, path)\n	return false\n\nstatic func _move")]),
    "p5b": (SAFE, WS, [("	if keep_old and FileAccess.file_exists(tmp) and", "	if false and")]),
    # 3: who does not find itself in the lock plays on all the same; and Play looks at the lock but does not take it
    "p3": (SAFE, WL, [("		h = _live(l)\n", "		return {}\n")]),
    "p3b": (SAFE, MAIN, [('	var held: Dictionary = WorldLock.take(dir, "game")\n', '	var held: Dictionary = WorldLock.holder(dir)\n')]),
    # 3, second reader's point 4: who lost its guard writes all the same; and a dead one's guard is waited for
    "r4": (SAFE, WL, [("		if mark != \"\":\n			var e", "		if false:\n			var e")]),
    "r4b": (SAFE, WL, [("				gone = not alive(pid,", "				gone = false and not alive(pid,")]),
    # 3, for the race of eight programs only: no guard folder, nothing read back
    "race": ("lock_race", WL, [("= {} if last else _guard(dir, was, text, until)\n", "= {}\n"),
                               ("		h = _live(l)\n", "		return {}\n")]),
    # 4: a restore that was cut off stays half done
    "p4": (SAFE, "game/server_backup.gd", [("	if not FileAccess.file_exists(world_dir + JOURNAL):", "	if true:")]),
    # lane bid-order: the title page writes into a world without undoing a cut-off restore; or while another one has it
    "b1": (SAFE, WS, [("	var u: Dictionary = load(\"res://game/server_backup.gd\").undo_restore(dir)\n	if u", "	var u := {\"note\": \"\", \"error\": \"\"}\n	if u")]),
    "b2": (SAFE, WS, [("	if not mine and not lock.take(dir, \"game\").is_empty():\n		refused = \"held\"\n		return false\n", "")]),
    "b3": (SAFE, TM, [("	store.write_into(id, func() -> bool:", "	var job := (func() -> bool:"), ("		return wm.set_setting(\"pvp\", host_pvp))\n", "		return wm.set_setting(\"pvp\", host_pvp))\n	job.call()\n")]),
    # lane ships-2: a world is deleted file by file where it stands (Windows: an open file leaves half a world)
    "d1": ("test_ships_2", WS, [("	if _move(root + id, gone) != OK:\n", "	gone = root + id\n	if false:\n")]),
    # 6: the land's frames run on the stand-in plains when the landing cover's time is up
    "p6": ("test_prewarm", "game/prewarm.gd", [("		if _baking():\n			_let_go()", "		if false:\n			_let_go()")]),
    # 6, second reader's point 6: the cover comes back during play for the land's frames
    "r6": ("test_prewarm", "game/prewarm.gd", [("func _let_go() -> void:\n	finish()\n	queue_free()\n", "func _let_go() -> void:\n	_draw(true, true)\n	_drop_cover()\n"),
                                               ("			_draw(true, true)\n			stage = LAND_HERO\n", "			_draw(true, true)\n			if cover == null:\n				_put_cover()\n			stage = LAND_HERO\n")]),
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
