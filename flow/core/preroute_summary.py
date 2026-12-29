"""Summarise one flow/core/preroute_timing.sh scratch tree as a JSON record.

usage: preroute_summary.py <scratch> <top> <input-rev> <netlist-src>
                           <netlist-sha256> <old-merge-rev>
       preroute_summary.py --candidate <scratch> <top> <input-rev>
                           <netlist-src> <netlist-sha256> <period-ns>...

ASAP7 is a predictive PDK; every timing figure is a predicted tool result.
Exits non-zero, naming the file, when an expected result is missing.
"""
import collections
import json
import math
import re
import statistics
import sys

MODULE = re.compile(r"^module\s+(\S+?)\s*\((.*?)^endmodule", re.M | re.S)
INSTANCE = re.compile(r"^\s+(\\\S+|[A-Za-z_]\w*)\s+(\\\S+|[A-Za-z_]\w*)\s+\($", re.M)
COMPONENT = re.compile(
    r"^\s*- (\S+) (\S+).*?\+ (?:PLACED|FIXED) \( (-?\d+) (-?\d+) \) (\w+)", re.M)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def plain(name):
    """A Verilog or DEF identifier without its escaping backslashes."""
    return name.replace("\\", "")


def short_module(name):
    """`$paramod$<hash>\\cve2_top` and `$paramod\\cve2_alu\\RV32B=...` -> cell name."""
    found = re.findall(r"cve2_[a-z0-9_]+", name)
    return found[0] if found else name


def hierarchy(netlist, top):
    """{instance path: module name} of every module instance below top."""
    bodies = {m.group(1): m.group(2) for m in MODULE.finditer(netlist)}
    out = {"": top}

    def walk(module, prefix):
        for kind, inst in INSTANCE.findall(bodies[module]):
            if kind in bodies:
                path = prefix + plain(inst)
                out[path] = short_module(kind)
                walk(kind, path + "/")

    walk(top, "")
    return out


def owner(pin, modules):
    """(instance path, module) holding a pin; ports belong to the top."""
    parts = plain(pin).split("/")
    for n in range(len(parts) - 1, 0, -1):
        path = "/".join(parts[:n])
        if path in modules:
            return path, modules[path]
    return "", modules[""]


def ranked(report, modules):
    rows = []
    for rank, p in enumerate(json.loads(read(report))["checks"], 1):
        if rank > 10:
            break
        through = []
        for point in p["source_path"]:
            name = owner(point["pin"], modules)[1]
            if not through or through[-1] != name:
                through.append(name)
        start, end = owner(p["startpoint"], modules), owner(p["endpoint"], modules)
        rows.append({
            "rank": rank,
            "slack_ns": round(p["slack"] * 1e9, 5),
            "path_group": p["path_group"],
            "startpoint": plain(p["startpoint"]),
            "start_instance": start[0], "start_module": start[1],
            "endpoint": plain(p["endpoint"]),
            "end_instance": end[0], "end_module": end[1],
            "modules_traversed": through,
        })
    return rows


def number(path, key):
    m = re.search(r"%s\s+(?:max|min)?\s*(-?[\d.]+(?:e[+-]?\d+)?|INF)" % key, read(path))
    if not m or m.group(1) == "INF" or abs(float(m.group(1))) >= 1e38:
        return None  # flagged by the caller's "missing" list
    return float(m.group(1))


def corner(prefix, modules, missing):
    log = read(prefix + ".log")
    counts = {k: int(v) for k, v in re.findall(r"^KLT_COUNT (\w+) (\d+)$", log, re.M)}
    out = {"objects": counts}
    for tag in ("pinned", "io0"):
        # One entry per endpoint: its worst slack over every path group.
        ends = collections.defaultdict(dict)
        for delay, name, slack in re.findall(
                r"^KLT_END %s (max|min) (\S+) (\S+)$" % tag, log, re.M):
            name, slack = plain(name), float(slack)
            ends[delay][name] = min(slack, ends[delay].get(name, slack))
        check = read("%s_%s_check_setup.rpt" % (prefix, tag))
        unconstrained, section = [], False
        for line in check.splitlines():
            if line.startswith("Warning:"):
                section = "unconstrained endpoint" in line
            elif section and line.startswith("  "):
                unconstrained.append(line.strip())
        block = {"unconstrained_endpoints": unconstrained}
        for kind, delay in (("setup", "max"), ("hold", "min")):
            stem = "%s_%s_%s" % (prefix, tag, kind)
            block[kind] = {
                "worst_slack_ns": number(stem + "_wns.rpt", "worst slack"),
                "total_negative_slack_ns": number(stem + "_tns.rpt", "tns"),
                "constrained_endpoints": len(ends[delay]),
                "negative_slack_endpoints": sum(s < 0 for s in ends[delay].values()),
                "constrained_endpoints_by_pin": dict(collections.Counter(
                    n.rsplit("/", 1)[1] if "/" in n else "output port"
                    for n in ends[delay])),
                "worst_paths": ranked(stem + "_paths.json", modules),
            }
            if block[kind]["worst_slack_ns"] is None:
                missing.append("%s %s %s worst slack" % (prefix.rsplit("/", 1)[-1], tag, kind))
        out["pinned_constraints" if tag == "pinned" else "supplementary_zero_io_delay"] = block
    return out


def components(path):
    text = read(path)
    dbu = int(re.search(r"^UNITS DISTANCE MICRONS (\d+)", text, re.M).group(1))
    body = text[text.index("\nCOMPONENTS "):text.index("\nEND COMPONENTS")]
    return {plain(n): (c, int(x) / dbu, int(y) / dbu, o)
            for n, c, x, y, o in COMPONENT.findall(body)}


def compare(a, b):
    """Placement difference of two component maps, matched by instance name.
    Tap/endcap cells (PHY_*/TAP_*) are fixed by the floorplan and left out."""
    a = {k: v for k, v in a.items() if not k.startswith(("PHY_", "TAP_"))}
    b = {k: v for k, v in b.items() if not k.startswith(("PHY_", "TAP_"))}
    common = sorted(a.keys() & b.keys())
    dist = [math.dist(a[k][1:3], b[k][1:3]) for k in common]
    return {
        "instances": [len(a), len(b)],
        "identical": a == b,
        "names_in_both": len(common),
        "names_only_in_first": len(a.keys() - b.keys()),
        "names_only_in_second": len(b.keys() - a.keys()),
        "same_cell_location_orientation": sum(a[k] == b[k] for k in common),
        "cell_master_differs": sum(a[k][0] != b[k][0] for k in common),
        "moved": sum(d > 0 for d in dist),
        "displacement_um": {"median": round(statistics.median(dist), 4),
                            "mean": round(statistics.fmean(dist), 4),
                            "max": round(max(dist), 4)},
    }


def candidate(scratch, top, rev, netlist_src, netlist_sha, *periods):
    """One netlist, corrected library only, STA at each period and SS/TT."""
    modules = hierarchy(read(scratch + "/netlist.v"), top)
    missing = []
    work = scratch + "/work_new"
    r = json.loads(read(work + "/response.json"))
    keys = ("status", "stage_reached", "timing_status", "worst_slack_ns",
            "total_negative_slack_ns", "nominal_hold_slack_ns", "utilization_pct",
            "die_area_um2", "wirelength_um", "clock_skew_ns", "clock_roots", "seed",
            "environment", "warnings")
    sta = {p: {c: corner("%s/sta_new_p%s_%s" % (scratch, p, c), modules, missing)
               for c in ("SS", "TT")} for p in periods}
    print(json.dumps({
        "predicted": True,
        "note": "Pre-route predicted timing on the ASAP7 predictive PDK. Stage reached: "
                "clock-tree synthesis; no global or detailed route. Wire delays are "
                "placement-based estimates, not extracted. No T1 item is claimed. "
                "Placement and clock tree were built for the request's 1.0 ns clock; "
                "other STA periods re-time that same checkpoint.",
        "input_rev": rev,
        "input_netlist": {"path": netlist_src, "sha256": netlist_sha},
        "constraints": {"pinned": "create_clock clk_i at the STA period; no I/O delays",
                        "supplementary": "pinned plus 0 ns input and output delay; "
                                         "not part of the pinned flow"},
        "request": json.loads(read(work + "/par.req.json")),
        "klt_in_flow": {k: r.get(k) for k in keys},
        "missing_results": missing,
        "sta_by_period_ns": sta,
    }))


def main(scratch, top, rev, netlist_src, netlist_sha, old_rev):
    netlist = read(scratch + "/netlist.v")
    modules = hierarchy(netlist, top)
    missing = []
    variants, placed = {}, {}
    for v in ("new", "old", "repeat"):
        work = "%s/work_%s" % (scratch, v)
        r = json.loads(read(work + "/response.json"))
        request = json.loads(read(work + "/par.req.json"))
        placed[v] = components("%s/.klt/place-and-route/%s.cts.def" % (work, top))
        keys = ("status", "stage_reached", "timing_status", "worst_slack_ns",
                "total_negative_slack_ns", "nominal_hold_slack_ns", "utilization_pct",
                "die_area_um2", "wirelength_um", "clock_skew_ns", "clock_roots", "seed",
                "environment", "warnings")
        variants[v] = {"klt_in_flow": {k: r.get(k) for k in keys}}
    for v in ("new", "old"):
        variants[v]["sta_corrected_library"] = {
            c: corner("%s/sta_%s_%s" % (scratch, v, c), modules, missing)
            for c in ("SS", "TT")}
    print(json.dumps({
        "predicted": True,
        "note": "Pre-route predicted timing on the ASAP7 predictive PDK. Stage reached: "
                "clock-tree synthesis; no global or detailed route. Wire delays are "
                "placement-based estimates, not extracted. No T1 item is claimed.",
        "input_rev": rev,
        "input_netlist": {"path": netlist_src, "sha256": netlist_sha},
        "library_variants": {
            "new": "flow/merge_lib.py at input_rev (template union)",
            "old": "flow/merge_lib.py at %s (pre-fix)" % old_rev,
            "repeat": "second run of 'new', to separate run-to-run variation",
        },
        "constraints": {"pinned": "create_clock clk_i 1.0 ns; no I/O delays",
                        "supplementary": "pinned plus 0 ns input and output delay; "
                                         "not part of the pinned flow"},
        "request": request,
        "missing_results": missing,
        "runs": variants,
        "placement_comparison": {
            "new_vs_old": compare(placed["new"], placed["old"]),
            "new_vs_repeat": compare(placed["new"], placed["repeat"]),
        },
    }))


if __name__ == "__main__":
    if sys.argv[1] == "--candidate":
        candidate(*sys.argv[2:])
    else:
        main(*sys.argv[1:])
