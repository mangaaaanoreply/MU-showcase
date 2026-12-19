"""Builds data/item_rank.json: a weak -> strong sort key for every item in the class catalogs.

Source: the client's Data/Local/item.bmd (u32 count, then 708-byte records XOR'ed with the
Bux key FC CF AB, then a u32 checksum). Record fields used:
  +4 u16 group, +6 u16 index, +596 u16 item level, +602 u16 damage max, +610 u16 defense.

Key per item = [primary, secondary]:
  weapons / shields (groups 0-6): [item level, damage max or defense]
  armour pieces and wings (7-12): [defense, item level]
Items missing from item.bmd (newer than the client data, e.g. the Imperial set) get primary
99999 so they come last. The settings UI then sorts by key, then by item index.

usage: python tools/build_item_rank.py [path/to/item.bmd]
"""
import glob
import json
import os
import struct
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BMD = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(HERE), "Client", "Data", "Local", "item.bmd")
KEY = (0xFC, 0xCF, 0xAB)
REC = 708

raw = open(BMD, "rb").read()
count = int.from_bytes(raw[:4], "little")
dec = bytes(b ^ KEY[i % 3] for i, b in enumerate(raw[4:4 + count * REC]))
stats = {}
for r in range(count):
    rec = dec[r * REC:(r + 1) * REC]
    group, index = struct.unpack_from("<HH", rec, 4)
    level, = struct.unpack_from("<H", rec, 596)
    dmg_max, = struct.unpack_from("<H", rec, 606)
    defense, = struct.unpack_from("<H", rec, 610)
    stats["%d_%d" % (group, index)] = (group, level, dmg_max, defense)

rank = {}
missing = []
for cat in sorted(glob.glob(os.path.join(HERE, "data", "classes", "*", "catalog.json"))):
    c = json.load(open(cat, encoding="utf-8"))
    for items in c["slots"].values():
        for it in items:
            iid = it["id"]
            if iid in rank:
                continue
            s = stats.get(iid)
            if s is None:
                rank[iid] = [99999, 0]
                missing.append(iid)
                continue
            group, level, dmg_max, defense = s
            rank[iid] = [level, dmg_max or defense] if group <= 6 else [defense, level]

out = os.path.join(HERE, "data", "item_rank.json")
with open(out, "w", encoding="utf-8", newline="\n") as f:
    json.dump(dict(sorted(rank.items(), key=lambda kv: [int(x) for x in kv[0].split("_")])), f, separators=(",", ":"))
print("%d items -> %s (%d not in item.bmd: %s)" % (len(rank), out, len(missing), " ".join(missing)))
