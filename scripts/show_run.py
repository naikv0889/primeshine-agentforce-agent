#!/usr/bin/env python3
"""Prints one saved run so the replies can be read and graded.

Shows each conversation, the actions that really ran (from the trace) with their
inputs, and the saved record. Usage: python3 scripts/show_run.py first [E01,R05]
"""
import json, pathlib, sys

run = pathlib.Path(__file__).resolve().parent.parent / "evidence" / "eval" / sys.argv[1]
only = sys.argv[2].split(",") if len(sys.argv) > 2 else None
for path in sorted(run.glob("[ER][0-9][0-9].json")):
    d = json.loads(path.read_text())
    if only and d["id"] not in only:
        continue
    print(f"\n===== {d['id']}  record_ok={d['record_ok']}  {d['error'] or ''}")
    for t in d["turns"]:
        print(f"  CUSTOMER: {t['customer']}\n  AGENT: {' / '.join(t['agent'].split(chr(10)))}")
    folder = run / f"{d['id']}-trace"
    plans = json.loads((folder / "metadata.json").read_text())["planIds"] if folder.exists() else []
    for n, plan in enumerate(plans, 1):
        for step in json.loads((folder / "traces" / f"{plan}.json").read_text())["plan"]:
            if step["type"] == "FunctionStep":
                f = step["function"]
                out = {k: v for k, v in f["output"].items() if k in ("canQuote", "total", "submitted", "status", "reason", "message")}
                print(f"  ACTION (message {n}): {f['name']} {json.dumps(f['input'])} -> {json.dumps(out)}")
    for r in d["records"]:
        print("  SAVED:", {k: r[k] for k in ("Name", "CreatedBy", "Status__c", "Quoted_Total__c", "Deposit__c", "Requested_Start__c")})
