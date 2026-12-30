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


def check_constraint_echoes(constraints, report):
    # klt echoes scalar uncertainty on both sides, and null for any
    # unspecified side of an applied uncertainty or derate.
    uncertainty = constraints.get("clock_uncertainty_ns")
    if not isinstance(uncertainty, dict):
        uncertainty = {"setup_ns": uncertainty, "hold_ns": uncertainty}
    derate = constraints.get("timing_derate") or {}
    settings = {
        "clock_uncertainty": {key: uncertainty.get(key) for key in ("setup_ns", "hold_ns")},
        "clock_transition": {"ns": constraints.get("clock_transition_ns")},
        "timing_derate": {key: derate.get(key) for key in ("early", "late")},
    }
    for field, values in settings.items():
        applied = any(value is not None for value in values.values())
        expected = {"applied": True, **values} if applied else {"applied": False}
        echo = report[field]
        check(field, echo, expected)
        # In Python, boolean values compare equal to the numbers 0 and 1.
        if echo["applied"] is not applied or any(type(echo.get(key)) is bool for key in values):
            raise ValueError(f"{field}: invalid constraint echo {echo!r}")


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
    check_constraint_echoes(constraints, report)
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
