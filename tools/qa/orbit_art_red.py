"""Red proofs of tests/test_orbit_art.gd (cloud only): puts one old piece back in ui/orbit_art.gd.
python3 tools/qa/orbit_art_red.py <case>   the file as it was at the start of the lane is ui/orbit_art_base.gd; the
new one is kept in ui/orbit_art.gd.new. Each case must turn the test named in CASES red."""
import re
import shutil
import sys

NEW, OLD, KEEP = "ui/orbit_art.gd", "ui/orbit_art_base.gd", "ui/orbit_art.gd.new"
CASES = {"mark": "test_orbit_art_mark", "capsule": "test_orbit_art_capsule", "wings": "test_orbit_art_platform_wings",
         "fire": "test_orbit_art_ship_is_one_picture", "number": "test_orbit_art_numbers",
         "still": "test_orbit_art_ship_is_one_picture", "windows": "test_orbit_art_platform_wings",
         "cords": "test_orbit_art_capsule", "rocket": "test_orbit_art_shots", "sliver": "test_orbit_art_every_picture"}


def block(text, name):
    return re.search(r'\t"' + re.escape(name) + r'": \[\n.*?\n\t\],\n', text, re.S)[0]


def swap(text, a, b):
    assert text.count(a) == 1, (text.count(a), a[:80])
    return text.replace(a, b)


def main(case):
    text, old = open(KEEP, encoding="utf-8").read(), open(OLD, encoding="utf-8").read()
    if case == "mark":
        ring = r"static func _ring_image.*?\treturn im\n"
        text = swap(text, re.search(ring, text, re.S)[0], re.search(ring, old, re.S)[0])
    elif case == "capsule":
        text = swap(text, block(text, "pod"), block(old, "pod"))
    elif case == "wings":
        for name in ("platform.own", "platform.foe"):
            text = swap(text, block(text, name), block(old, name))
    elif case == "fire":
        text = swap(text, "var im: Image = fire[i].duplicate()", "var im := Px.img(40, 40)")
    elif case == "number":
        text = swap(text, "const N_HIT := 105", "const N_HIT := 104")
    elif case == "still":
        text = swap(text, block(text, "flame.side.1"), block(old, "flame.side.1"))
    elif case == "windows":   # two again, as wide as the row
        for a, b in (("#b#HL#b#HL#b#HL#a#", "#bb#HL#bbb#HL#bba#"), ("#b#LL#b#LL#b#LL#a#", "#bb#LL#bbb#LL#baa#"),
                     ("#2#ff#2#ff#2#ff#1#", "#22#ff#2222#ff#22#"), ("#1#fe#2#fe#2#fe#1#", "#12#fe#2221#fe#11#")):
            text = swap(text, a, b)
    elif case == "cords":
        for name in ("pod.chute0", "pod.chute1"):
            text = swap(text, block(text, name), block(old, name))
    elif case == "rocket":
        text = swap(text, "u < 6.6 and", "u < 5.6 and")
    elif case == "sliver":
        text = swap(text, "if k == 1 and i == 0:", "if k > 9:")
    open(NEW, "w", encoding="utf-8").write(text)


if len(sys.argv) > 1 and sys.argv[1] in CASES:
    shutil.copy(NEW, KEEP) if not __import__("os").path.exists(KEEP) else None
    main(sys.argv[1])
else:
    print("\n".join("%s %s" % e for e in CASES.items()))
