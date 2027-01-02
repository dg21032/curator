#!/usr/bin/env python3
"""Builds the offline atlas in CuratorCore/Sources/CuratorCore/Resources from GeoNames (CC BY 4.0).
Needs: pip install geonamescache reverse_geocoder. Towns of 1,000 people or more, smallest latitude first."""
import collections, csv, json, math, os, pathlib, struct, unicodedata
import geonamescache, reverse_geocoder
out = pathlib.Path(__file__).resolve().parent.parent / "CuratorCore/Sources/CuratorCore/Resources"; out.mkdir(exist_ok=True)
g = geonamescache.GeonamesCache(min_city_population=1000); cities = list(g.get_cities().values()); countries = g.get_countries()
codes = sorted(countries); number = {c: i for i, c in enumerate(codes)}
# Region names come from the other package, matched by town name and place.
near = collections.defaultdict(list)
with open(os.path.join(os.path.dirname(reverse_geocoder.__file__), "rg_cities1000.csv"), encoding="utf-8") as f:
    for r in csv.DictReader(f): near[(r["cc"], round(float(r["lat"]), 1), round(float(r["lon"]), 1))].append((float(r["lat"]), float(r["lon"]), r["admin1"]))
votes = collections.defaultdict(collections.Counter)
for c in cities:
    for lat, lon, name in near.get((c["countrycode"], round(c["latitude"], 1), round(c["longitude"], 1)), []):
        if abs(lat - c["latitude"]) + abs(lon - c["longitude"]) < .004 and name: votes[(c["countrycode"], c["admin1code"])][name] += 1
regions = [[number[cc], v.most_common(1)[0][0]] for (cc, code), v in sorted(votes.items())]; which = {k: i + 1 for i, k in enumerate(sorted(votes))}
cities = sorted((c for c in cities if c["countrycode"] in number), key=lambda c: (c["latitude"], c["longitude"]))
rows = b"".join(struct.pack("<hhBHB", round(c["latitude"] * 360), round(c["longitude"] * 180), number[c["countrycode"]], which.get((c["countrycode"], c["admin1code"]), 0),
                            min(255, round(math.log2(max(c["population"], 1)) * 10))) for c in cities)
(out / "towns.bin").write_bytes(struct.pack("<I", len(cities)) + rows + "\n".join(c["name"].replace("\n", " ") for c in cities).encode())
def plain(s): return "".join(ch for ch in unicodedata.normalize("NFD", s.lower()) if not unicodedata.combining(ch))
other = {}
for i, c in enumerate(cities):
    if c["population"] < 150000: continue
    names = {plain(a) for a in c["alternatenames"] if len(a) > 3 and a[0].isalpha() and all(ord(ch) < 0x250 for ch in a) and not a.isupper()} - {plain(c["name"])}
    if names: other[i] = sorted(names, key=len)[:10]
json.dump({"countries": [[c, countries[c]["name"], countries[c]["continentcode"]] for c in codes], "regions": regions, "names": other},
          open(out / "places.json", "w"), ensure_ascii=False, separators=(",", ":"))
print(len(cities), "towns", len(regions), "regions", [f"{p.name} {p.stat().st_size // 1024} KB" for p in out.iterdir()])
print([r[1] for r in regions if codes[r[0]] in ("IT", "GB")], [codes[r[0]] for r in regions if r[1] == "Georgia"])
