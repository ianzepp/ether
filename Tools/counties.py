"""Produce regional overlays from clipped Census county polygons."""
import json
import sys

regions = []
for feature in json.load(open(sys.argv[1]))["features"]:
    meta = feature["properties"]
    shape = feature["geometry"]
    if shape["type"] != "Polygon":
        continue
    points = shape["coordinates"][0]
    # The center is a label anchor only, never a reported RF location.
    pairs = list(zip(points, points[1:]))
    weights = [x*y2-x2*y for ((x,y),(x2,y2)) in pairs]
    def center(k):
        return sum((a[k]+b[k])*w for (a,b),w in zip(pairs,weights))/(3*sum(weights))
    regions.append(dict(name=meta["NAME"]+" area",county=meta["NAME"],reference=meta["GEOID"],
                        lat=round(center(1),5),lon=round(center(0),5),
                        outline=[[round(y,5),round(x,5)] for x,y in points]))
with open(sys.argv[2],"w") as dst:
    json.dump(regions,dst,separators=(",",":"))
