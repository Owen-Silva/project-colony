#!/usr/bin/env python3
"""python3 left_words.py <diff old..new, -U0> <file>: puts the old words back in single lines of <file> whose rest has changed
since (cloud_left_red.sh, when no whole change fits). Only the part that differs is looked for, with 40 letters before it, and
it must stand in the file exactly once."""
import sys

minus, plus, done, lost = [], [], 0, 0
text = open(sys.argv[2], encoding="utf-8", newline="").read()


def pair():
    global text, done, lost
    if len(minus) != len(plus):
        lost += 1
    else:
        for old, new in zip(minus, plus):
            a = 0
            while a < min(len(old), len(new)) and old[a] == new[a]:
                a += 1
            z = 0
            while z < min(len(old), len(new)) - a and old[-1 - z] == new[-1 - z]:
                z += 1
            left, right = new[max(0, a - 40):a], new[len(new) - z:][:4]
            if text.count(left + new[a:len(new) - z] + right) != 1:
                lost += 1
                continue
            text = text.replace(left + new[a:len(new) - z] + right, left + old[a:len(old) - z] + right)
            done += 1
    minus.clear()
    plus.clear()


for row in open(sys.argv[1], encoding="utf-8", newline="").read().split("\n"):
    if row.startswith(("---", "+++")):
        continue
    if row.startswith("@@"):
        pair()
    elif row.startswith("-"):
        minus.append(row[1:])
    elif row.startswith("+"):
        plus.append(row[1:])
pair()
open(sys.argv[2], "w", encoding="utf-8", newline="").write(text)
print("words put back in %d lines, %d not found" % (done, lost))
