#!/usr/bin/env python3
"""Fleet: India's areas and towns for "Near a place" / Find aircraft (Kamla Nagar, Andheri, Phata...).

Source: GeoNames (https://www.geonames.org), free under CC BY 4.0 (credit GeoNames). Run once on a computer with internet:

    python3 CRM/tools/fleet/geonames_areas.py            # downloads ~25 MB, writes fleet_area.csv next to this script

Then: Supabase > Table Editor > fleet_area > Insert > Import data from CSV > pick fleet_area.csv > Import.
Re-running later and importing again is safe only into an empty table (Table Editor > fleet_area > ... > Truncate first).
"""
import csv, io, os, sys, urllib.request, zipfile

BASE = "https://download.geonames.org/export/dump/"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fleet_area.csv")
HILLS = {"Uttarakhand", "Himachal Pradesh", "Jammu and Kashmir", "Ladakh", "Sikkim", "Arunachal Pradesh", "Meghalaya", "Nagaland",
         "Mizoram", "Manipur", "Tripura", "Goa", "Andaman and Nicobar"}
KEEP_ALWAYS = {"PPLC", "PPLA", "PPLA2", "PPLA3", "PPLA4", "PPLX", "PPLL", "PPLG"}   # capitals, district/sub-district seats, sections of cities, localities


def get(name):
    here = os.path.join(os.path.dirname(os.path.abspath(__file__)), name)
    if os.path.exists(here):                       # already downloaded (e.g. with curl) next to this script
        return open(here, "rb").read()
    print(f"downloading {name} ...", file=sys.stderr)
    req = urllib.request.Request(BASE + name, headers={"User-Agent": "WeOneCRM-Fleet setup (one-time download)"})
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            return r.read()
    except Exception as e:                         # e.g. Python without certificates on macOS
        sys.exit(f"Could not download {name} ({e}).\nDownload it yourself next to this script, then run again:\n"
                 f"  curl -o {here} {BASE}{name}")


def main():
    admin1 = {}
    for line in get("admin1CodesASCII.txt").decode("utf-8").splitlines():
        p = line.split("\t")
        if p[0].startswith("IN."):
            admin1[p[0][3:]] = p[1]
    admin2 = {}
    for line in get("admin2Codes.txt").decode("utf-8").splitlines():
        p = line.split("\t")
        if p[0].startswith("IN."):
            admin2[p[0][3:]] = p[1]
    z = zipfile.ZipFile(io.BytesIO(get("IN.zip")))
    rows, seen, kinds = [], set(), {}
    with z.open("IN.txt") as f:
        for line in io.TextIOWrapper(f, encoding="utf-8"):
            p = line.rstrip("\n").split("\t")
            if len(p) < 19 or p[6] != "P":
                continue
            gid, name, alt, lat, lon, code, a1, a2, pop = p[0], p[1], p[3], p[4], p[5], p[7], p[10], p[11], p[14]
            state = admin1.get(a1, "")
            pop = int(pop or 0)
            if not (code in KEEP_ALWAYS or pop >= 1000 or state in HILLS):
                continue
            district = admin2.get(f"{a1}.{a2}", "")
            key = (name.lower(), round(float(lat), 2), round(float(lon), 2))
            if key in seen:
                continue
            seen.add(key)
            # a few short English/ASCII alternate names help typing ("Bombay", "Gurgaon"); keep it small
            alts = [a for a in alt.split(",") if a and a.isascii() and a.lower() != name.lower()][:6]
            rows.append([gid, name, ",".join(alts)[:300], district, state, code, pop, lat, lon])
            kinds[code] = kinds.get(code, 0) + 1
    with open(OUT, "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["id", "name", "alt", "district", "state", "kind", "pop", "lat", "lon"])
        w.writerows(rows)
    size = os.path.getsize(OUT) / 1e6
    print(f"wrote {len(rows)} places ({size:.1f} MB) to {OUT}", file=sys.stderr)
    print("by kind: " + ", ".join(f"{k} {v}" for k, v in sorted(kinds.items(), key=lambda x: -x[1])), file=sys.stderr)


if __name__ == "__main__":
    main()
