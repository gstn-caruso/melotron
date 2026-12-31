#!/usr/bin/env python3
"""Project pinned public-domain Natural Earth world polygons/points locally."""
import hashlib
import json
import pathlib
import re
import sys

SOURCES = {
    "countries": "6866c877d39cba9c357620878839b336d569f8c662d3cfab4cb1dbe2d39c977f",
    "tiny_countries": "753c4b167361f0f1223091d52f98aaddfb9101529eef263cc094057e43228c40",
    "tiny_countries_50m": "e44d2a67feed7fd0c74b4b2c0342ade1983c038e43e32acc461c82bfa6538009",
}

def read(path, kind):
    raw = pathlib.Path(path).read_bytes()
    if hashlib.sha256(raw).hexdigest() != SOURCES[kind]:
        raise ValueError(f"Unexpected {kind} source hash")
    return json.loads(raw)["features"]

def xy(point):
    lon, lat = point[:2]
    return round((lon + 180) * 1000 / 360, 1), round((90 - lat) * 500 / 180, 1)

def ring(points):
    return "M" + "L".join(f"{x:g},{y:g}" for x, y in map(xy, points)) + "Z"

def names(feature):
    prop = feature["properties"]
    code = prop["ISO_A2_EH"]
    return {
        "code": code if re.fullmatch(r"[A-Z]{2}", code or "") else None,
        "es": prop["NAME_ES"] or prop["NAME"],
        "en": prop["NAME_EN"] or prop["NAME"],
    }

def project(polygons, points):
    rows = []
    for feature in polygons:
        geom = feature["geometry"]
        groups = geom["coordinates"] if geom["type"] == "MultiPolygon" else [geom["coordinates"]]
        rows.append({**names(feature), "path": "".join(ring(r) for group in groups for r in group)})
    codes = {row["code"] for row in rows}
    for feature in points:
        row = names(feature)
        if row["code"] and row["code"] not in codes:
            rows.append({**row, "point": xy(feature["geometry"]["coordinates"])})
            codes.add(row["code"])
    return rows

if __name__ == "__main__":
    polygons, points, extra_points, destination = sys.argv[1:]
    rows = project(read(polygons, "countries"), read(points, "tiny_countries") + read(extra_points, "tiny_countries_50m"))
    pathlib.Path(destination).write_text(json.dumps(rows, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
