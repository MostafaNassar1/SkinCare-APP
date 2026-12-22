r"""Train everything of Phase 3 Steps 7.2-7.5 in one go on the GPU laptop, then benchmark it
(decided 2026-12-22: one trip to the GPU laptop instead of one per step).

    cd ml; conda activate hsn; $env:PYTHONPATH = "."; $env:SKINCARE_DATA_DIR = "D:\...\SkinCareData"
    python scripts/train_queue.py --plan     # what would run, nothing started
    python scripts/train_queue.py            # everything (about a day); run it again after a stop
    python scripts/train_queue.py --only D --only grader_b0   # some steps only

Steps, in this order (the most important first; each one is a separate Python process, so a crash
never takes the others down and the GPU memory is freed in between):
  D, grader_b0, grader_b3, type_app, F, H, E, G, benchmark, collect
- A finished step is skipped (its marker `queue_done.json` / its report exists), so after a power
  cut or a Windows restart the same command continues: a YOLO run that stopped half-way is resumed
  from its last.pt.
- A YOLO run is tried up to 3 times: resumed from its last.pt when it has one, otherwise started
  again with batch 2 (out of GPU memory at the start). Then the queue moves on: one bad run never
  blocks the others.
- benchmark: the robustness benchmark (Step 7.1) on the GPU for the current model C and the best.pt
  and last.pt of every finished run (its predictions are saved per condition, so it resumes too).
- collect: copies what the development laptop needs into <data>\bring_back\ (weights, results,
  reports, benchmark, logs; no datasets), so only that folder goes back on the USB drive.
Everything is logged in <data>\logs\ml\queue_<step>.log and summarised in queue_status.json.
"""

import argparse
import json
import os
import shutil
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path

from skincare_ml import config

YOLO_RUNS = ("D", "F", "H", "E", "G")
ORDER = ("D", "grader_b0", "grader_b3", "type_app", "F", "H", "E", "G", "benchmark", "collect")
BENCHMARK_WEIGHTS = ("best", "last")
SCRIPTS = Path(__file__).resolve().parent


def run_folder(run: str) -> Path:
    return config.prepared_dir() / "yolo_runs" / f"pimples_{run}"


def is_done(step: str) -> bool:
    if step in YOLO_RUNS:
        return (run_folder(step) / "queue_done.json").is_file()
    if step.startswith("grader_"):
        variant = step.removeprefix("grader_")
        return (config.prepared_dir() / "severity_grader" / f"report_{variant}.json").is_file()
    if step == "type_app":
        return (config.prepared_dir() / "lesion_types_app" / "report.json").is_file()
    return False  # benchmark resumes by itself, collect is cheap: both always run


YOLO_TRIES = 3


def finished_checkpoint(file: Path) -> bool:
    """Ultralytics marks the last.pt of a FINISHED run with epoch -1 (optimizer removed)."""
    import torch

    try:
        return torch.load(file, map_location="cpu", weights_only=False).get("epoch") == -1
    except Exception:  # noqa: BLE001  (a half-written file after a power cut: not finished)
        return False


def yolo_command(run: str, attempt: int) -> list[str] | None:
    """The command for this attempt: resume from last.pt if there is one (None = the run already
    finished), else start; a second start uses batch 2 (out of GPU memory at the start)."""
    base = [str(SCRIPTS / "train_yolo.py"), "--run", run, "--epoch-confidence"]
    last = run_folder(run) / "weights" / "last.pt"
    if last.is_file():
        return None if finished_checkpoint(last) else base + ["--resume"]
    command = base + (["--exist-ok"] if run_folder(run).exists() else [])
    return command + (["--batch", "2"] if attempt > 1 else [])


def benchmark_models() -> list[str]:
    models = ["C=yolo_pimples_final.pt"]
    for run in YOLO_RUNS:
        if not is_done(run):
            continue
        for weights in BENCHMARK_WEIGHTS:
            file = run_folder(run) / "weights" / f"{weights}.pt"
            if file.is_file():
                models.append(f"{run}_{weights}={file}")
    return models


def commands(step: str) -> list[list[str]]:
    if step in YOLO_RUNS:
        first = yolo_command(step, 1)
        return [first] if first else []
    if step.startswith("grader_"):
        return [[str(SCRIPTS / "train_severity_grader.py"), "--variant", step.removeprefix("grader_")]]
    if step == "type_app":
        return [[str(SCRIPTS / "train_type_app.py")]]
    if step == "benchmark":
        line = [str(SCRIPTS / "robustness_benchmark.py"), "--device", "0"]
        for model in benchmark_models():
            line += ["--model", model]
        return [line]
    return []  # collect: done in this process


def run_logged(command: list[str], log: Path) -> int:
    """Run one Python script, its output shown here AND appended to `log`."""
    log.parent.mkdir(parents=True, exist_ok=True)
    env = os.environ | {"PYTHONPATH": str(SCRIPTS.parent), "PYTHONUNBUFFERED": "1"}
    with open(log, "a", encoding="utf-8", errors="replace") as out:
        out.write(f"\n===== {datetime.now():%Y-%m-%d %H:%M:%S} {' '.join(command)}\n")
        process = subprocess.Popen([sys.executable, *command], stdout=subprocess.PIPE,
                                   stderr=subprocess.STDOUT, env=env, text=True, encoding="utf-8",
                                   errors="replace", cwd=SCRIPTS.parent)  # fmt: skip
        for line in process.stdout:
            sys.stdout.write(line)
            out.write(line)
            out.flush()
        return process.wait()


def collect(target: Path) -> dict:
    """Copy the results (not the datasets) into `target` for the trip back."""
    data, prepared = config.data_dir(), config.prepared_dir()
    copied = []

    def take(source: Path) -> None:
        if not source.exists():
            return
        destination = target / source.relative_to(data)
        destination.parent.mkdir(parents=True, exist_ok=True)
        if source.is_dir():
            shutil.copytree(source, destination, dirs_exist_ok=True)
        else:
            shutil.copy2(source, destination)
        copied.append(str(source.relative_to(data)))

    for run in YOLO_RUNS:
        take(run_folder(run))  # weights (best, last, every 5 or 10 epochs), results.csv, plots
    for variant in ("b0", "b3"):
        take(data / "models" / f"severity_grader_{variant}.pt")
    take(data / "models" / "lesion_type_model_app.pt")
    take(prepared / "severity_grader")
    take(prepared / "lesion_types_app")
    for file in (prepared / "robustness").glob("benchmark_*.json"):
        take(file)
    for file in (prepared / "robustness").glob("predictions_*.pkl"):
        take(file)
    for file in (data / "logs" / "ml").glob("queue_*"):
        take(file)
    take(data / "logs" / "ml" / "queue_status.json")
    return {"copied": copied}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Train D-H, the grader and the type model, then "
                                     "benchmark (Phase 3 Step 7).")  # fmt: skip
    parser.add_argument("--only", action="append", choices=ORDER, help="only these steps")
    parser.add_argument("--plan", action="store_true", help="show what would run and stop")
    args = parser.parse_args(argv)
    steps = [s for s in ORDER if not args.only or s in args.only]
    logs = config.data_dir() / "logs" / "ml"
    status_file = logs / "queue_status.json"
    status = json.loads(status_file.read_text(encoding="utf-8")) if status_file.is_file() else {}

    print(f"Data folder: {config.data_dir()}")
    for step in steps:
        state = "done, skipped" if is_done(step) else "to run"
        print(f"  {step:10} {state}")
        if args.plan and not is_done(step):
            for line in commands(step):
                print(f"             python {' '.join(line)}")
    if args.plan:
        return 0

    for step in steps:
        if is_done(step):
            continue
        started = time.time()
        print(f"\n########## {step} ({datetime.now():%H:%M}) ##########", flush=True)
        if step == "collect":
            status[step] = {"result": collect(config.data_dir() / "bring_back"), "finished": True}
        elif step in YOLO_RUNS:
            code = 1
            for attempt in range(1, YOLO_TRIES + 1):
                command = yolo_command(step, attempt)
                if command is None:  # finished before a stop that came before the marker
                    code = 0
                    break
                code = run_logged(command, logs / f"queue_{step}.log")
                print(f"{step}: attempt {attempt} ended with code {code}", flush=True)
                if code == 0:
                    break
            if code == 0:
                (run_folder(step) / "queue_done.json").write_text(json.dumps(
                    {"finished": datetime.now().isoformat()}) + "\n", encoding="utf-8")
            status[step] = {"exit_code": code, "finished": code == 0}
        else:
            code = 1
            for command in commands(step):
                code = run_logged(command, logs / f"queue_{step}.log")
            status[step] = {"exit_code": code, "finished": code == 0}
        status[step]["hours"] = round((time.time() - started) / 3600, 2)
        status[step]["when"] = datetime.now().isoformat(timespec="seconds")
        logs.mkdir(parents=True, exist_ok=True)
        status_file.write_text(json.dumps(status, indent=1) + "\n", encoding="utf-8")

    failed = [s for s in steps if s in status and not status[s].get("finished")]
    print(f"\nQueue finished. {'Failed: ' + ', '.join(failed) if failed else 'Every step finished.'}")
    print(f"Bring back the folder {config.data_dir() / 'bring_back'}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
