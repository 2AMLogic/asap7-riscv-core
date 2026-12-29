"""List every DRC marker of a counter run and whether it lies on a TIEHIx1 instance.

A marker is "on" an instance when its box touches the instance's bounding box in
the routed GDS, so a marker whose source cell is a via master is still counted.

usage, from flow/smoke/:
  uvx --from klayout-tools==0.10.15 python -I analysis/2026-12-29-via-in-pin/tie_markers.py \
      committed=records/2026-12-25 control=analysis/2026-12-29-via-in-pin/control \
      variant=analysis/2026-12-29-via-in-pin/variant
"""
import json, re, sys
import klayout.db as kdb
for name, rec in (a.split("=", 1) for a in sys.argv[1:]):
    ly = kdb.Layout(); ly.read(rec + "/layout/counter.gds")
    top = ly.cell("counter")
    ties = [(ly.cell(i.cell_index).name, i.bbox()) for i in top.each_inst()
            if ly.cell(i.cell_index).name.startswith("TIEHI")]
    names = dict(re.findall(r"^\s*- (\S+) (TIEHIx1_\S+)", open(rec + "/layout/counter.def").read(), re.M))
    print(name, "dbu", ly.dbu, "TIEHI in gds", len(ties), "in def", len(names))
    drc = json.load(open(rec + "/drc.json"))
    for v in drc["violations"]:
        b = v["bbox"]; box = kdb.Box(b["left"], b["bottom"], b["right"], b["top"])
        hit = [(n, tuple(round(c*ly.dbu,3) for c in (t.left,t.bottom,t.right,t.top))) for n, t in ties if t.touches(box)]
        um = tuple(round(b[k]*ly.dbu,4) for k in ("left","bottom","right","top"))
        print(" ", v["rule"], um, v["source_cell"], "TIE:" if hit else "", hit if hit else "")
