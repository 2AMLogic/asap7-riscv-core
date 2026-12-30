"""Bind a klt STA response to the request and staged files used for that run."""
import hashlib
import json
import re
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


def check_sweep_constraints(script, constraints):
    # klt 0.10 installs the clock and any path exceptions or I/O delays
    # between setting units and checking SPEF. sta.sh asks for one clock.
    # Even a live engine log from this directory can describe another
    # experiment if a wrapper ran klt with a different request here.
    port = constraints["clock_port"]
    period = float(constraints["clock_period_ns"])
    expected = [f"create_clock -name {port} -period {period} [get_ports {port}]"]
    if constraints["propagated_clock"]:
        expected.append(f"set_propagated_clock [get_clocks {port}]")
    if constraints.get("output_delay_ns") is not None:
        delay = float(constraints["output_delay_ns"])
        expected.append(f"set_output_delay {delay} -clock {port} [all_outputs]")
    _, units, body = script.partition("set_cmd_units -time ns -capacitance pF\n")
    commands, spef, _ = body.partition("\nset klt_spef_nets [list ")
    if not units or not spef or commands.splitlines() != expected:
        raise ValueError(f"engine constraints differ from the request on {port}")


def check_engine_run(inputs, request, result):
    # sta.sh creates an empty directory for each request. Use klt's local
    # evidence there, never the path envelopes supplied by the response.
    engine_dir = inputs / ".klt" / "sta"
    log = result["engine_log"]
    invocation = log["invocation_id"]
    if not re.fullmatch(r"[0-9a-f]{32}", invocation):
        raise ValueError(f"invalid OpenROAD invocation ID: {invocation!r}")
    metadata = engine_dir / "openroad-logs" / invocation / "invocation.json"
    recorded = json.loads(metadata.read_text())
    check("engine log", log, recorded)
    check("engine outcome", recorded["outcome"], "exited")
    check("engine return code", recorded["returncode"], 0)
    script = engine_dir / f"sta_{Path(request['def']).stem}__{result['corner']}.tcl"
    check("engine script", recorded["script_name"], script.name)
    script_bytes = script.read_bytes()
    check("engine script digest", recorded["script_sha256"], hashlib.sha256(script_bytes).hexdigest())
    constraints = request["constraints"]
    if constraints.keys() <= {"clock_port", "clock_period_ns", "propagated_clock", "output_delay_ns"}:
        check_sweep_constraints(script_bytes.decode(), constraints)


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
    # klt 0.10 supplies the canonical request digest for multicycle runs.
    provenance = report["provenance"]
    if constraints.get("multicycle_paths") or "request_sha256" in provenance:
        canonical = json.dumps(request, sort_keys=True, separators=(",", ":")).encode()
        check("request digest", provenance.get("request_sha256"), hashlib.sha256(canonical).hexdigest())
    check("DEF", provenance["input"]["content_hash"], content_hash(inputs / request["def"]))
    check("SPEF", report["spef_content_hash"], content_hash(inputs / request["spef"]))

    library = request["pdk"]["cell_library"]
    corners = report["corners"]
    check("corners", sorted(c["corner"] for c in corners), sorted(request["pdk"]["corners"]))
    for result in corners:
        corner = result["corner"]
        deck = result["deck"]
        check(f"{corner} deck", deck["name"], f"{library}__{corner}")
        check(f"{corner} Liberty", deck["content_hash"], content_hash(pdk_root / "lib" / f"{library}_{corner}.lib"))
        check_engine_run(inputs, request, result)


if __name__ == "__main__":
    try:
        validate(*(Path(arg) for arg in sys.argv[1:]))
    except (KeyError, ValueError, TypeError, OSError) as exc:
        sys.exit(f"invalid STA report {sys.argv[2]}: {exc}")
