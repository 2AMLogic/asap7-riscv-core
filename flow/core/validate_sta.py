"""Bind a klt STA response to the request and staged files used for that run."""
import hashlib
import json
import sys
from pathlib import Path


def content_hash(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return "sha256:" + digest.hexdigest()


def check(field, got, expected):
    if got != expected:
        raise ValueError(f"{field}: got {got!r}, expected {expected!r}")


def validate(request_path, report_path, pdk_root):
    request = json.loads(request_path.read_text())
    report = json.loads(report_path.read_text())
    inputs = request_path.parent
    constraints = request["constraints"]
    check("status", report["status"], "ok")
    check("geometry_source", report["geometry_source"], "routed")
    check("hdl_toplevel", report["hdl_toplevel"], request["hdl_toplevel"])
    check("clock_mode", report["clock_mode"], "propagated" if constraints["propagated_clock"] else "ideal")
    targets = report["clock_targets"]
    clock, = targets["clocks"]
    check("clock port", clock["port"], constraints["clock_port"])
    if type(clock["period_ns"]) not in (int, float):
        raise ValueError("clock period must be a number")
    check("clock period", clock["period_ns"], constraints["clock_period_ns"])
    check("clock groups", targets["clock_groups"], [])
    check("DEF", report["provenance"]["input"]["content_hash"], content_hash(inputs / request["def"]))
    check("SPEF", report["spef_content_hash"], content_hash(inputs / request["spef"]))

    library = request["pdk"]["cell_library"]
    corners = report["corners"]
    check("corners", sorted(c["corner"] for c in corners), sorted(request["pdk"]["corners"]))
    for result in corners:
        corner = result["corner"]
        deck = result["deck"]
        check(f"{corner} deck", deck["name"], f"{library}__{corner}")
        check(f"{corner} Liberty", deck["content_hash"], content_hash(pdk_root / "lib" / f"{library}_{corner}.lib"))


if __name__ == "__main__":
    try:
        validate(*(Path(arg) for arg in sys.argv[1:]))
    except (KeyError, ValueError, TypeError, OSError) as exc:
        sys.exit(f"invalid STA report {sys.argv[2]}: {exc}")
