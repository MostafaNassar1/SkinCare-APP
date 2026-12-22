r"""The comparison table of a robustness benchmark (Phase 3 Step 7, chosen on VALIDATION).

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/compare_round.py C:\SkinCareData\bring_back_20261223\prepared\robustness\benchmark_<time>.json

Rule agreed for choosing a pimple finder (2026-12-22): the main score is the AVERAGE severity
agreement over all 21 conditions (clean + 20 damages); a model whose clean-photo severity is more than 2 points below
the baseline C is not chosen, whatever its average; between close models, the faster one on the
server wins (measured separately). Prints one row per model, best average first, and the
"never trained" checks (screenshot, beauty mode) separately: improving there shows real robustness.
"""

import argparse
import json
import sys
from pathlib import Path

from skincare_ml.app_scale import NEVER_TRAINED

BASELINE = "C"
CLEAN_DROP_ALLOWED = 0.02
COLUMNS = ("clean", "typical bad selfie", "out of focus 0.3%", "shaking 2%", "small face 500 px",
           "low light 16", "JPEG 25", "screenshot")  # fmt: skip


def rows(report: dict) -> list[dict]:
    table = []
    for name, model in report["models"].items():
        conditions = model["conditions"]
        severity = {c: v["severity_agreement"] for c, v in conditions.items()}
        unseen = [v["severity_agreement"] for v in conditions.values()
                  if v.get("group") in NEVER_TRAINED]  # fmt: skip
        table.append({
            "model": name,
            "average": sum(severity.values()) / len(severity),
            "clean": severity.get("clean"),
            "unseen": sum(unseen) / len(unseen) if unseen else None,
            "found_clean": conditions.get("clean", {}).get("dots_recall"),
            "found_average": sum(v["dots_recall"] for v in conditions.values()) / len(conditions),
            "severity": severity,
        })  # fmt: skip
    base = next((r for r in table if r["model"] == BASELINE), None)
    for row in table:
        row["allowed"] = base is None or row["clean"] is None or base["clean"] is None or (
            row["clean"] >= base["clean"] - CLEAN_DROP_ALLOWED)
    return sorted(table, key=lambda r: -r["average"])


def percent(value) -> str:
    return "  -  " if value is None else f"{value:5.1%}"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Compare the models of a robustness benchmark.")
    parser.add_argument("benchmark", type=Path)
    args = parser.parse_args(argv)
    report = json.loads(args.benchmark.read_text(encoding="utf-8"))
    table = rows(report)
    print(f"{report['faces']} validation faces. Severity agreement with the dermatologists:\n")
    header = f"{'model':10} {'average':>7} {'unseen':>6} " + " ".join(f"{c[:11]:>11}" for c in COLUMNS)
    print(header + "  found clean / avg")
    for row in table:
        cells = " ".join(f"{percent(row['severity'].get(c)):>11}" for c in COLUMNS)
        mark = "" if row["allowed"] else "  (clean drop > 2 points: not chosen)"
        print(f"{row['model']:10} {percent(row['average']):>7} {percent(row['unseen']):>6} {cells}  "
              f"{percent(row['found_clean'])} / {percent(row['found_average'])}{mark}")  # fmt: skip
    return 0


if __name__ == "__main__":
    sys.exit(main())
