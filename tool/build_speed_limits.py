"""Generate an offline AA road index from a regional OSM PBF (ODbL)."""
import struct
import sys
from collections import defaultdict
from pathlib import Path

import osmium

roads = set("""motorway trunk primary secondary tertiary unclassified residential
living_street service road track""".split())
roads.update(name + "_link" for name in list(roads))
buckets = defaultdict(bytearray)
known = set()
record = struct.Struct(">iiiiB")


def limit(tags):
    value = tags.get("maxspeed", "")
    if not value.isdecimal() or not 5 <= int(value) <= 130:
        return 0
    if any(k.startswith("maxspeed:") and k not in ("maxspeed:type", "maxspeed:source")
           for k in tags.keys()):
        return 0
    if tags.get("maxspeed:type", "") in ("variable", "signals") or "school_zone" in tags:
        return 0
    return int(value)


class Index(osmium.SimpleHandler):
    def way(self, way):
        if way.tags.get("highway") not in roads or way.tags.get("area") == "yes":
            return
        speed = limit(dict(way.tags))
        prev = None
        for node in way.nodes:
            if not node.location.valid():
                prev = None
                continue
            a, b = round(node.lat * 1e6), round(node.lon * 1e6)
            if prev and prev != (a, b):
                c, d = prev
                data = record.pack(c, d, a, b, speed)
                # Index all roads, including unsigned ones, to reject ambiguous fixes.
                for y in range((min(a,c)-250)//10000, (max(a,c)+250)//10000+1):
                    for x in range((min(b,d)-400)//10000, (max(b,d)+400)//10000+1):
                        key = y * 40000 + x
                        buckets[key].extend(data)
                        if speed:
                            known.add(key)
            prev = a, b


Index().apply_file(sys.argv[1], locations=True, idx="sparse_mem_array")
out = Path("android/app/src/aa/assets/limits.mmroads")
out.parent.mkdir(parents=True, exist_ok=True)
with out.open("wb") as f:
    f.write(struct.pack(">4sI", b"MMR1", len(known)))
    offset = 8 + 12 * len(known)
    for key in sorted(known):
        size = len(buckets[key])
        f.write(struct.pack(">iii", key, offset, size))
        offset += size
    for key in sorted(known):
        f.write(buckets[key])
print(len(known), "indexed tiles,", out.stat().st_size, "bytes")
