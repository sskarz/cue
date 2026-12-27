#!/usr/bin/env python3
"""
Fair, real-world >5-turn A/B benchmark for Aere Cue:
  Baseline (CUE_SWM_BENCHMARK=1, CUE_SWM_LITE=0)
  vs.
  SWM-Lite (CUE_SWM_BENCHMARK=1, CUE_SWM_LITE=1)

Methodology:
- Uses the signed /Applications/Cue.app binary directly (real macOS Accessibility,
  ScreenCapture, and Keychain model config).
- Alternated AB/BA task order to eliminate warm-cache / network / model latency drift:
    t1: baseline -> swm_lite
    t2: swm_lite -> baseline
    t3: baseline -> swm_lite
    t4: swm_lite -> baseline
- Clean state reset before EVERY single run:
    * Kills previous Cue process (resets in-memory WorldStateGraph & SkillComposer)
    * Removes ~/Library/Application Support/Benson/conversation.json (backed up & restored on exit)
    * Closes benchmark apps (Safari, TextEdit, Calculator)
    * Resets /tmp/cue-swm-bench/ cleanly
- Dispatches identical natural-language prompts via the telemetry-gated
  DistributedNotification `com.aere.cue.benchmarkCommand`.
- Preserves ALL raw traces (swm-lite-metrics.jsonl, events.log, llm-requests.jsonl,
  stage-timings.jsonl, output files, and objective programmatic verification JSON)
  under cue/build/swm-benchmark/.
"""

import argparse
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Tuple

HOME = Path.home()
CUE_APP = Path("/Applications/Cue.app")
CUE_BIN = CUE_APP / "Contents/MacOS/Cue"
LOGS_DIR = HOME / "Library/Logs/Benson"
SUPPORT_DIR = HOME / "Library/Application Support/Benson"
METRICS_JSONL = LOGS_DIR / "swm-lite-metrics.jsonl"
EVENTS_LOG = LOGS_DIR / "events.log"
LLM_REQUESTS_JSONL = LOGS_DIR / "llm-requests.jsonl"
STAGE_TIMINGS_JSONL = LOGS_DIR / "stage-timings.jsonl"
CONVERSATION_JSON = SUPPORT_DIR / "conversation.json"

BENCH_SCRATCH = Path("/tmp/cue-swm-bench")
REPO_CUE_DIR = Path(__file__).resolve().parent.parent
OUT_ROOT = REPO_CUE_DIR / "build/swm-benchmark"


def read_text_or_rtf(path: Path) -> str:
    """Read plain text or convert RTF/RTFD to plain text via macOS textutil."""
    if not path.exists():
        return ""
    if path.suffix.lower() in (".rtf", ".rtfd") or path.is_dir():
        try:
            res = subprocess.run(
                ["textutil", "-convert", "txt", "-stdout", str(path)],
                capture_output=True,
                text=True,
                timeout=10,
            )
            if res.returncode == 0:
                return res.stdout
        except Exception:
            pass
    try:
        raw = path.read_text(encoding="utf-8", errors="replace")
        if raw.lstrip().startswith("{\\rtf"):
            res = subprocess.run(
                ["textutil", "-convert", "txt", "-stdout", str(path)],
                capture_output=True,
                text=True,
                timeout=10,
            )
            if res.returncode == 0:
                return res.stdout
        return raw
    except Exception:
        return ""


def find_output_file(stem: str) -> Optional[Path]:
    """Locate output file even if TextEdit saved it as .rtf or .txt.rtf."""
    candidates = [
        BENCH_SCRATCH / f"{stem}.txt",
        BENCH_SCRATCH / f"{stem}.rtf",
        BENCH_SCRATCH / f"{stem}.txt.rtf",
        BENCH_SCRATCH / stem,
    ]
    for c in candidates:
        if c.exists():
            return c
    return None


def verify_t1() -> Dict[str, Any]:
    path = find_output_file("t1_wiki")
    if not path:
        return {"passed": False, "reason": f"Output file {BENCH_SCRATCH / 't1_wiki'}.txt(.rtf) not found"}
    text = read_text_or_rtf(path)
    low = text.lower()
    checks = {
        "has_swift": "swift" in low,
        "has_chris_lattner": "chris lattner" in low,
        "has_apple": "apple" in low,
    }
    passed = all(checks.values())
    return {
        "passed": passed,
        "output_file": str(path),
        "evidence_scope": "Output content only; GUI actions and navigation are not verified.",
        "checks": checks,
        "content_preview": text[:500],
    }


def verify_t2() -> Dict[str, Any]:
    path = find_output_file("t2_hn")
    if not path:
        return {"passed": False, "reason": f"Output file {BENCH_SCRATCH / 't2_hn'}.txt(.rtf) not found"}
    text = read_text_or_rtf(path)
    lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
    low = text.lower()
    first_line = lines[0] if lines else ""
    checks = {
        "has_nonempty_title": len(first_line) >= 8,
        "has_hn_source": "news.ycombinator.com" in low or "ycombinator" in low,
        "has_at_least_2_lines": len(lines) >= 2,
    }
    passed = all(checks.values())
    return {
        "passed": passed,
        "output_file": str(path),
        "evidence_scope": "Output content only; GUI actions and navigation are not verified.",
        "checks": checks,
        "content_preview": text[:500],
    }


def verify_t3() -> Dict[str, Any]:
    path = find_output_file("t3_gh_calc")
    if not path:
        return {"passed": False, "reason": f"Output file {BENCH_SCRATCH / 't3_gh_calc'}.txt(.rtf) not found"}
    text = read_text_or_rtf(path)
    low = text.lower()
    # 42 * 137 + 256 = 6010 (allow "6,010" or "6010")
    normalized_digits = re.sub(r",", "", text)
    checks = {
        "has_swift_repo": "swift" in low,
        "has_result_6010": "6010" in normalized_digits,
    }
    passed = all(checks.values())
    return {
        "passed": passed,
        "output_file": str(path),
        "evidence_scope": "Output content only; GUI actions and navigation are not verified.",
        "checks": checks,
        "content_preview": text[:500],
    }


def verify_t4() -> Dict[str, Any]:
    path = find_output_file("t4_multiapp")
    if not path:
        return {"passed": False, "reason": f"Output file {BENCH_SCRATCH / 't4_multiapp'}.txt(.rtf) not found"}
    text = read_text_or_rtf(path)
    low = text.lower()
    # 84 * 19 = 1596 (allow "1,596" or "1596")
    normalized_digits = re.sub(r",", "", text)
    checks = {
        "has_product_1596": "1596" in normalized_digits,
        "has_alan_turing": "alan turing" in low or "turing" in low,
    }
    passed = all(checks.values())
    return {
        "passed": passed,
        "output_file": str(path),
        "evidence_scope": "Output content only; GUI actions and navigation are not verified.",
        "checks": checks,
        "content_preview": text[:500],
    }


def setup_t4() -> None:
    inbox = BENCH_SCRATCH / "inbox"
    inbox.mkdir(parents=True, exist_ok=True)
    (inbox / "brief.txt").write_text("Numbers to multiply: 84 and 19\n", encoding="utf-8")


TASKS: List[Dict[str, Any]] = [
    {
        "id": "t1",
        "name": "Wikipedia Multi-Page Navigation (Safari -> TextEdit)",
        "order": ["baseline", "swm_lite"],
        "prompt": (
            "Open Safari and navigate to https://en.wikipedia.org/wiki/Swift_(programming_language). "
            "On that page, click the link for Chris Lattner to open his Wikipedia article, "
            "then navigate to https://en.wikipedia.org/wiki/Apple_Inc. "
            "Finally, open TextEdit, create a new document, write three lines: "
            "'Language: Swift', 'Creator: Chris Lattner', and 'Company: Apple Inc.', "
            "and save the file to /tmp/cue-swm-bench/t1_wiki.txt."
        ),
        "setup": None,
        "verify": verify_t1,
    },
    {
        "id": "t2",
        "name": "Hacker News Multi-Step Browse (Safari -> TextEdit)",
        "order": ["swm_lite", "baseline"],
        "prompt": (
            "Open Safari and go to https://news.ycombinator.com. "
            "Click 'newest' in the top navigation bar, then click 'ask' in the top navigation bar "
            "to view Ask HN posts, and click on the first Ask HN post title to open its discussion page. "
            "Then open TextEdit, create a new document, type the title of that Ask HN post on the first line "
            "and 'Source: news.ycombinator.com' on the second line, "
            "and save it to /tmp/cue-swm-bench/t2_hn.txt."
        ),
        "setup": None,
        "verify": verify_t2,
    },
    {
        "id": "t3",
        "name": "GitHub Tabs + Calculator Math + TextEdit Report",
        "order": ["baseline", "swm_lite"],
        "prompt": (
            "Open Safari and go to https://github.com/apple/swift. "
            "Click on the Issues tab, then click on the Pull requests tab. "
            "Next, open the macOS Calculator app and compute 42 * 137 + 256. "
            "Finally, open TextEdit, create a new document with two lines: "
            "'Repo: swiftlang/swift' and 'Result: <the number from Calculator>', "
            "and save it to /tmp/cue-swm-bench/t3_gh_calc.txt."
        ),
        "setup": None,
        "verify": verify_t3,
    },
    {
        "id": "t4",
        "name": "Finder Inbox + Calculator + Wikipedia Search + TextEdit",
        "order": ["swm_lite", "baseline"],
        "prompt": (
            "Open Finder and navigate to /tmp/cue-swm-bench/inbox which contains brief.txt. "
            "Open brief.txt in TextEdit to read the two numbers inside it. "
            "Then open Calculator and multiply those two numbers together. "
            "Next, open Safari, go to https://en.wikipedia.org, search for 'Alan Turing' and open his article. "
            "Finally, create a new TextEdit document containing 'Product: <the multiplied result>' "
            "and 'Subject: Alan Turing', and save it to /tmp/cue-swm-bench/t4_multiapp.txt."
        ),
        "setup": setup_t4,
        "verify": verify_t4,
    },
]


def kill_cue() -> None:
    subprocess.run(["pkill", "-TERM", "-f", str(CUE_BIN)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(20):
        r = subprocess.run(["pgrep", "-f", str(CUE_BIN)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if r.returncode != 0:
            return
        time.sleep(0.25)
    subprocess.run(["pkill", "-KILL", "-f", str(CUE_BIN)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(0.5)


def reset_benchmark_environment(task_setup: Optional[Callable[[], None]]) -> None:
    """Cleanly reset Cue, benchmark apps, conversation memory, and scratch directory."""
    kill_cue()

    # Close benchmark apps cleanly (leave user's Chrome/Aere/Discord/etc. untouched)
    for app in ("Safari", "TextEdit", "Calculator"):
        subprocess.run(["pkill", "-TERM", "-x", app], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(1.0)
    for app in ("Safari", "TextEdit", "Calculator"):
        subprocess.run(["pkill", "-KILL", "-x", app], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    # Clear Cue conversation memory so prior runs never bleed into the next run
    if CONVERSATION_JSON.exists():
        CONVERSATION_JSON.unlink()

    # Reset scratch folder
    if BENCH_SCRATCH.exists():
        shutil.rmtree(BENCH_SCRATCH, ignore_errors=True)
    BENCH_SCRATCH.mkdir(parents=True, exist_ok=True)
    if task_setup is not None:
        task_setup()

    time.sleep(0.5)


def launch_cue(arm: str) -> None:
    swm_val = "1" if arm == "swm_lite" else "0"
    cmd = [
        "open",
        "-n",
        "-a",
        str(CUE_APP),
        "--env",
        "CUE_SWM_BENCHMARK=1",
        "--env",
        f"CUE_SWM_LITE={swm_val}",
    ]
    subprocess.run(cmd, check=True)
    # Wait for Cue to finish startup and register DistributedNotification observer
    time.sleep(4.5)


def post_benchmark_command(command: str) -> None:
    swift_code = (
        'import Foundation\n'
        'let cmd = ProcessInfo.processInfo.environment["CUE_BENCH_CMD"] ?? ""\n'
        'DistributedNotificationCenter.default().postNotificationName(\n'
        '    Notification.Name("com.aere.cue.benchmarkCommand"),\n'
        '    object: cmd,\n'
        '    userInfo: nil,\n'
        '    deliverImmediately: true\n'
        ')\n'
        'RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))\n'
    )
    env = os.environ.copy()
    env["CUE_BENCH_CMD"] = command
    subprocess.run(["swift", "-e", swift_code], env=env, check=True, timeout=30)


def file_byte_size(path: Path) -> int:
    return path.stat().st_size if path.exists() else 0


def read_lines_since_offset(path: Path, offset: int) -> str:
    if not path.exists():
        return ""
    with path.open("rb") as f:
        size = f.seek(0, os.SEEK_END)
        if offset > size:
            offset = 0
        f.seek(offset)
        return f.read().decode("utf-8", errors="replace")


def count_jsonl_lines(path: Path) -> int:
    if not path.exists():
        return 0
    with path.open("r", encoding="utf-8", errors="replace") as f:
        return sum(1 for ln in f if ln.strip())


def read_new_jsonl_records(path: Path, start_line: int) -> List[Dict[str, Any]]:
    if not path.exists():
        return []
    out = []
    with path.open("r", encoding="utf-8", errors="replace") as f:
        lines = [ln.strip() for ln in f if ln.strip()]
    for ln in lines[start_line:]:
        try:
            out.append(json.loads(ln))
        except json.JSONDecodeError:
            pass
    return out


def get_cue_model_info() -> Dict[str, str]:
    info: Dict[str, str] = {}
    for key in ("jarvis.providerChoice", "jarvis.openRouter.modelID", "jarvis.anthropic.modelID", "jarvis.openai.modelID"):
        r = subprocess.run(
            ["defaults", "read", "com.aere.cue", key],
            capture_output=True,
            text=True,
        )
        if r.returncode == 0:
            info[key] = r.stdout.strip()
    return info


def run_single(task: Dict[str, Any], arm: str, timeout_s: int, run_index: int) -> Dict[str, Any]:
    task_id = task["id"]
    run_dir = OUT_ROOT / "runs" / f"{run_index:02d}_{task_id}_{arm}"
    run_dir.mkdir(parents=True, exist_ok=True)

    print(f"\n=== [Run {run_index:02d}] {task_id} ({task['name']}) | arm={arm} ===", flush=True)
    reset_benchmark_environment(task.get("setup"))
    launch_cue(arm)

    metrics_start_line = count_jsonl_lines(METRICS_JSONL)
    events_offset = file_byte_size(EVENTS_LOG)
    llm_offset = file_byte_size(LLM_REQUESTS_JSONL)
    stage_offset = file_byte_size(STAGE_TIMINGS_JSONL)

    wall_start = time.monotonic()
    started_iso = datetime.now(timezone.utc).isoformat()
    post_benchmark_command(task["prompt"])

    metric_record: Optional[Dict[str, Any]] = None
    timed_out = False

    while True:
        elapsed = time.monotonic() - wall_start
        new_recs = read_new_jsonl_records(METRICS_JSONL, metrics_start_line)
        if new_recs:
            metric_record = new_recs[-1]
            break
        if elapsed >= timeout_s:
            timed_out = True
            break
        time.sleep(0.5)

    wall_elapsed_ms = int(round((time.monotonic() - wall_start) * 1000))
    ended_iso = datetime.now(timezone.utc).isoformat()

    # Give filesystem/TextEdit a brief moment to flush before verification
    time.sleep(1.5)

    verification = task["verify"]()

    # The verifier checks content only; preserve its limitations even for missing files.
    verification.setdefault("evidence_scope", "Output content only; GUI actions and navigation are not verified.")

    # Capture raw logs for this run
    events_slice = read_lines_since_offset(EVENTS_LOG, events_offset)
    llm_slice = read_lines_since_offset(LLM_REQUESTS_JSONL, llm_offset)
    stage_slice = read_lines_since_offset(STAGE_TIMINGS_JSONL, stage_offset)

    (run_dir / "events.log").write_text(events_slice, encoding="utf-8")
    (run_dir / "llm_requests.jsonl").write_text(llm_slice, encoding="utf-8")
    (run_dir / "stage_timings.jsonl").write_text(stage_slice, encoding="utf-8")
    (run_dir / "verification.json").write_text(json.dumps(verification, indent=2), encoding="utf-8")

    # Copy any scratch outputs produced during this run for auditability
    outputs_copy = run_dir / "outputs"
    if BENCH_SCRATCH.exists():
        shutil.copytree(BENCH_SCRATCH, outputs_copy, dirs_exist_ok=True)

    if verification.get("output_file"):
        verification["archived_output_file"] = str(outputs_copy / Path(verification["output_file"]).relative_to(BENCH_SCRATCH))
        (run_dir / "verification.json").write_text(json.dumps(verification, indent=2), encoding="utf-8")

    run_record: Dict[str, Any] = {
        "run_index": run_index,
        "task_id": task_id,
        "task_name": task["name"],
        "arm": arm,
        "prompt": task["prompt"],
        "started_at": started_iso,
        "ended_at": ended_iso,
        "harness_wall_clock_ms": wall_elapsed_ms,
        "timed_out": timed_out,
        "verified_passed": bool(verification.get("passed")),
        "verification": verification,
        "metrics": metric_record,
        "run_dir": str(run_dir),
    }

    (run_dir / "run_record.json").write_text(json.dumps(run_record, indent=2), encoding="utf-8")
    if metric_record is not None:
        (run_dir / "metrics.json").write_text(json.dumps(metric_record, indent=2), encoding="utf-8")
        with (OUT_ROOT / "raw_metrics.jsonl").open("a", encoding="utf-8") as mf:
            mf.write(json.dumps(metric_record) + "\n")

    # Print concise status
    if metric_record:
        print(
            f"  -> done in {metric_record.get('wallClockMs', wall_elapsed_ms)} ms | "
            f"cue_succeeded={metric_record.get('succeeded')} | verified={verification.get('passed')} | "
            f"turns={metric_record.get('turns')} | vlm={metric_record.get('vlmCalls')} | "
            f"in_tok={metric_record.get('inputTokens')} | out_tok={metric_record.get('outputTokens')} | "
            f"heals={metric_record.get('localSelfHealsSucceeded')}/{metric_record.get('localSelfHealsAttempted')} | "
            f"contracts={metric_record.get('contractHits')}/{metric_record.get('contractHits', 0) + metric_record.get('contractMisses', 0)} | "
            f"graph_hits={metric_record.get('graphCacheHits')}",
            flush=True,
        )
    else:
        print(
            f"  -> TIMED OUT after {wall_elapsed_ms} ms | verified={verification.get('passed')}",
            flush=True,
        )

    kill_cue()
    return run_record


def summarize_arm(runs: List[Dict[str, Any]]) -> Dict[str, Any]:
    if not runs:
        return {}

    def vals(fn: Callable[[Dict[str, Any]], Optional[float]]) -> List[float]:
        out = []
        for r in runs:
            v = fn(r)
            if v is not None:
                out.append(float(v))
        return out

    def stats(xs: List[float]) -> Dict[str, Optional[float]]:
        if not xs:
            return {"mean": None, "median": None, "min": None, "max": None, "sum": None}
        return {
            "mean": round(statistics.mean(xs), 2),
            "median": round(statistics.median(xs), 2),
            "min": round(min(xs), 2),
            "max": round(max(xs), 2),
            "sum": round(sum(xs), 2),
        }

    m = lambda k: (lambda r: r["metrics"].get(k) if r.get("metrics") else None)

    return {
        "n_runs": len(runs),
        "verified_passes": sum(1 for r in runs if r["verified_passed"]),
        "verified_pass_rate": round(sum(1 for r in runs if r["verified_passed"]) / len(runs), 4),
        "cue_reported_successes": sum(1 for r in runs if r.get("metrics") and r["metrics"].get("succeeded")),
        "timeouts": sum(1 for r in runs if r["timed_out"]),
        "turns": stats(vals(m("turns"))),
        "vlmCalls": stats(vals(m("vlmCalls"))),
        "wallClockMs": stats(vals(lambda r: r["metrics"].get("wallClockMs") if r.get("metrics") else r["harness_wall_clock_ms"])),
        "inputTokens": stats(vals(m("inputTokens"))),
        "cachedReadTokens": stats(vals(m("cachedReadTokens"))),
        "outputTokens": stats(vals(m("outputTokens"))),
        "estimatedUSD": stats(vals(m("estimatedUSD"))),
        "localSelfHealsAttempted": stats(vals(m("localSelfHealsAttempted"))),
        "localSelfHealsSucceeded": stats(vals(m("localSelfHealsSucceeded"))),
        "contractHits": stats(vals(m("contractHits"))),
        "contractMisses": stats(vals(m("contractMisses"))),
        "graphCacheHits": stats(vals(m("graphCacheHits"))),
        "graphInvalidations": stats(vals(m("graphInvalidations"))),
        "graphInvalidations_note": "Counts alone do not prove correct or timely invalidation.",
        "skillComposerHits": stats(vals(m("skillComposerHits"))),
        "skillComposerStepsExecuted": stats(vals(m("skillComposerStepsExecuted"))),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Live Mac A/B Benchmark: Baseline Cue vs SWM-Lite")
    parser.add_argument("--tasks", default="t1,t2,t3,t4", help="Comma-separated task IDs to run")
    parser.add_argument("--timeout", type=int, default=210, help="Per-run timeout in seconds")
    args = parser.parse_args()

    selected_ids = [t.strip() for t in args.tasks.split(",") if t.strip()]
    selected_tasks = [t for t in TASKS if t["id"] in selected_ids]
    if not selected_tasks:
        print(f"No matching tasks for --tasks={args.tasks}", file=sys.stderr)
        return 1

    OUT_ROOT.mkdir(parents=True, exist_ok=True)
    backup_dir = OUT_ROOT / "backup"
    backup_dir.mkdir(parents=True, exist_ok=True)

    # Clear previous raw_metrics.jsonl in OUT_ROOT for a fresh benchmark run
    raw_metrics_path = OUT_ROOT / "raw_metrics.jsonl"
    if raw_metrics_path.exists():
        raw_metrics_path.unlink()

    # Backup original conversation.json if not already backed up
    conv_backup = backup_dir / "conversation.json.orig"
    if CONVERSATION_JSON.exists() and not conv_backup.exists():
        shutil.copy2(CONVERSATION_JSON, conv_backup)

    model_info = get_cue_model_info()
    print(f"Starting SWM-Lite A/B Benchmark | model={model_info} | timeout={args.timeout}s", flush=True)

    all_runs: List[Dict[str, Any]] = []
    run_index = 0
    try:
        for task in selected_tasks:
            for arm in task["order"]:
                run_index += 1
                rec = run_single(task, arm, args.timeout, run_index)
                all_runs.append(rec)
    finally:
        # Clean up scratch apps and restore user's original conversation.json
        kill_cue()
        for app in ("Safari", "TextEdit", "Calculator"):
            subprocess.run(["pkill", "-TERM", "-x", app], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if conv_backup.exists():
            SUPPORT_DIR.mkdir(parents=True, exist_ok=True)
            shutil.copy2(conv_backup, CONVERSATION_JSON)

    baseline_runs = [r for r in all_runs if r["arm"] == "baseline"]
    swm_runs = [r for r in all_runs if r["arm"] == "swm_lite"]

    summary = {
        "benchmark_version": "1.0",
        "completed_at": datetime.now(timezone.utc).isoformat(),
        "cue_app": str(CUE_APP),
        "model_config": model_info,
        "timeout_seconds": args.timeout,
        "task_order": [{"task_id": t["id"], "name": t["name"], "order": t["order"]} for t in selected_tasks],
        "aggregate": {
            "baseline": summarize_arm(baseline_runs),
            "swm_lite": summarize_arm(swm_runs),
        },
        "runs": all_runs,
    }

    summary_path = OUT_ROOT / "summary.json"
    summary_path.write_text(json.dumps(summary, indent=2), encoding="utf-8")
    print(f"\nBenchmark complete! Summary saved to {summary_path}", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
