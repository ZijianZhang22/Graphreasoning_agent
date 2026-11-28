#!/usr/bin/env bash
# Official SWE-bench grade for EXISTING DocAgent Task 2 (30B) on the same RunPod.
# Requires a WORKING Docker daemon and a pinned SWE-bench Python environment.
# Usage: bash grade_task2_existing_runpod.sh controls | attempts | all
set -Eeuo pipefail

PHASE="${1:-controls}"
case "$PHASE" in controls|attempts|all) ;; *) echo 'Usage: bash grade_task2_existing_runpod.sh controls|attempts|all' >&2; exit 2 ;; esac
SOURCE="${DOCAGENT_TASK2_OUT:-/workspace/docagent-task2}"
REPO="${DOCAGENT_UPSTREAM_DIR:-/workspace/docagent-task1/DocAgent}"
DEST="${TASK2_GRADE_OUT:-/workspace/task2-official-grades-30b}"
PIN='d44ab1bb365fb7c151577dbd321a52fbf06d38ae'

if ! command -v docker >/dev/null || ! docker info >/dev/null 2>&1; then
  echo 'ERROR: Docker daemon unavailable. Run docker info first; installing only the CLI is insufficient.' >&2
  exit 3
fi
if ! python3 -c 'import swebench' >/dev/null 2>&1; then
  echo 'ERROR: swebench is missing. Activate the pinned evaluator venv before running.' >&2
  exit 3
fi
[[ "$(git -C "$REPO" rev-parse HEAD)" == "$PIN" ]] || { echo 'ERROR: DocAgent SHA mismatch' >&2; exit 3; }
[[ -f "$REPO/experiments/grader/remote_grade.py" ]] || { echo 'ERROR: remote_grade.py missing' >&2; exit 3; }
[[ -d "$SOURCE/grading_requests" ]] || { echo 'ERROR: Missing grading_requests, run solve_only_task2.py export first' >&2; exit 3; }
mkdir -p "$DEST/results/controls" "$DEST/results/attempts" "$DEST/logs"
cd "$DEST"   # SWE-bench stores test logs relative to the current working directory

validate() {
  python3 - "$1" "$2" "$3" <<'PY'
import json,sys
from pathlib import Path
phase, req_path, out_path = sys.argv[1:]
req=json.loads(Path(req_path).read_text())
out=Path(out_path)
done=out/'done.json'
if not done.exists():
    raise SystemExit('ERROR: missing '+str(done))
record=json.loads(done.read_text())
if record.get('setup_error'):
    raise SystemExit('ERROR: grader setup_error: '+str(record['setup_error']))
def read(name):
    p=out/name/'outcome.json'
    if not p.exists():
        raise SystemExit('ERROR: missing '+str(p))
    return json.loads(p.read_text())
if phase=='controls':
    b,g=read('base_control'),read('gold_control')
    b_rep=b.get('report') or {}
    g_rep=g.get('report') or {}
    failed=((b_rep.get('tests_status') or {}).get('FAIL_TO_PASS') or {}).get('failure') or []
    base_ok=not b.get('error') and b_rep.get('resolved') is False and bool(failed)
    gold_ok=not g.get('error') and g_rep.get('resolved') is True
    print(f"CONTROL {req['instance_id']}: base_fail={base_ok}, gold_resolved={gold_ok}",flush=True)
    if not (base_ok and gold_ok):
        raise SystemExit('ERROR: invalid controls; do not interpret agent results on this issue')
else:
    for p in req.get('predictions',[]):
        o=read(p['attempt_id'])
        if o.get('error'):
            raise SystemExit(f"ERROR: {p['arm']} grader error: {o['error']}")
        if p.get('empty'):
            if not o.get('skipped_empty'):
                raise SystemExit(f"ERROR: expected skipped_empty for {p['arm']}")
            resolved=False; label='EMPTY_PATCH'
        else:
            report=o.get('report') or {}
            if report.get('resolved') not in (True,False):
                raise SystemExit(f"ERROR: missing official outcome for {p['arm']}")
            resolved=report['resolved'];label='RESOLVED' if resolved else 'UNRESOLVED'
        print(f"GRADE {req['instance_id']} {p['arm']}: {label}", flush=True)
PY
}

run_phase() {
  local kind="$1" request instance target log
  local count=0
  for request in "$SOURCE"/grading_requests/*-"$kind"-*/request.json; do
    [[ -f "$request" ]] || { echo "ERROR: No $kind grading requests found" >&2; exit 3; }
    instance="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["instance_id"])' "$request")"
    if [[ "$kind" == 'controls' ]]; then
      target="$DEST/results/controls/$instance"
    else
      validate controls "$(find "$SOURCE/grading_requests" -path "*/$instance-controls-*/request.json" -print -quit)" "$DEST/results/controls/$instance"
      target="$DEST/results/attempts/$instance"
    fi
    log="$DEST/logs/${kind}_${instance}.log"
    if [[ ! -f "$target/done.json" ]]; then
      echo "Running $kind for $instance, log=$log"
      python3 "$REPO/experiments/grader/remote_grade.py" --request "$request" --out "$target" > "$log" 2>&1 || {
        echo "ERROR: grader failed; tail $log" >&2; tail -n 60 "$log" >&2; exit 3;
      }
    else
      echo "Existing $kind output for $instance; verifying rather than rerunning"
    fi
    validate "$kind" "$request" "$target"
    count=$((count+1))
  done
  echo "Completed $kind for $count issues"
}

if [[ "$PHASE" == controls || "$PHASE" == all ]]; then run_phase controls; fi
if [[ "$PHASE" == attempts || "$PHASE" == all ]]; then run_phase attempts; fi
printf '\nOfficial results: %s/results/\n' "$DEST"
