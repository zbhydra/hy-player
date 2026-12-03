import argparse
from hashlib import sha256
import json
from pathlib import Path
import runpy


CHECKER = Path(__file__).resolve().parent.with_name("k15-continuous-audio-check-v2-20261124") / "check_device_log.py"
CHECKER_SHA = "42f25af5f5aaf0d58c01460720be30534ace7340920ae5ab8d1747fcffbd308d"


def one(events, name, **fields):
    found = [record for stage, record in events if stage == name and
             all(record.get(key) == value for key, value in fields.items())]
    if len(found) != 1:
        raise ValueError(f"Expected one {name} event. Found {len(found)}.")
    return found[0]


def included_trial(events, mode, wait):
    trial = one(events, "first_output_trial", mode=mode)
    if trial["matched"] != "1":
        raise ValueError(f"Trial {mode} reached no eight-packet window.")
    marked = one(events, "codec_call", first_output_probe="1")
    configured = one(events, "codec_call", call="configure", code="0", same_configured="1")
    if (marked["ordinal"] != trial["probe_ordinal"] or
        marked["call"] != "output_query" or marked["same_configured"] != "1" or
        int(marked["timeout_us"]) != wait or int(configured["ordinal"]) >= int(marked["ordinal"])):
        raise ValueError(f"Trial {mode} has a different output query.")
    before, after = int(marked["before_ns"]), int(marked["after_ns"])
    if not 0 < before <= after:
        raise ValueError(f"Trial {mode} has invalid query clock samples.")
    source = one(events, "first_packet", fixture="adts")
    if (source["rate"], source["channels"], source["framing"], source["adts_frames"],
        source["is_adts"], source["pts_us"], source["bytes"]) != ("48000", "1", "adts", "1", "1", "0", "180"):
        raise ValueError(f"Trial {mode} has different ADTS fixture metadata.")
    evidence = one(events, "evidence", mode="drain")
    outcome = one(events, "continuous_result")
    return {"firstPacket": source, "query": marked, "observedQueryNs": after - before,
            "firstOutput": trial, "result": outcome, "evidence": evidence}


def comparison(trials, pid, a_run, b_run):
    if a_run == b_run:
        raise ValueError("Select distinct A and B runs.")
    baseline = included_trial(trials[(pid, a_run)], "A", 0)
    waiting = included_trial(trials[(pid, b_run)], "B", 20_000)
    if baseline["firstPacket"] != waiting["firstPacket"]:
        raise ValueError("The A and B first-packet observations differ.")
    return {"pid": pid, "aRun": a_run, "bRun": b_run, "A": baseline, "B": waiting}


def main():
    parser = argparse.ArgumentParser(description="Verify a matched pair of first-output diagnostic runs.")
    parser.add_argument("raw_log", type=Path)
    parser.add_argument("--pid", type=int, required=True)
    parser.add_argument("--a-run", type=int, required=True)
    parser.add_argument("--b-run", type=int, required=True)
    args = parser.parse_args()
    try:
        if sha256(CHECKER.read_bytes()).hexdigest() != CHECKER_SHA:
            raise ValueError("The frozen device log parser has changed.")
        parse = runpy.run_path(str(CHECKER))["parse"]
        raw = args.raw_log.read_bytes()
        result = comparison(parse(raw.decode("utf-8-sig")), args.pid, args.a_run, args.b_run)
    except (KeyError, OSError, ValueError) as error:
        parser.error(str(error))
    print(json.dumps({"logSha256": sha256(raw).hexdigest(), **result}, indent=2))


if __name__ == "__main__":
    main()
