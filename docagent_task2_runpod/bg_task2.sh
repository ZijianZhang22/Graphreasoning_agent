#!/usr/bin/env bash
# Background deployment / solve-only Task 2 on RunPod.
# Does NOT grade predictions; preserves all artifacts for later official grading.
set -Eeuo pipefail

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
RUN_ROOT="${DOCAGENT_TASK2_OUT:-/workspace/docagent-task2}"
BG_DIR="${DOCAGENT_TASK2_BG_DIR:-$RUN_ROOT/background}"
mkdir -p "$BG_DIR"

usage() {
  cat <<'USAGE'
Usage: bash bg_task2.sh start-setup [qwen3:8b|qwen3-coder:30b] | start-test | status | logs
  start-setup  Download/install ONLY the selected model; defaults to qwen3:8b for backwards compatibility
  start-test   Execute preflight -> fake smoke -> check pinned dataset ->
               prepare -> pilot -> heldout -> export in background.
               Requires successful setup first. Stops at first failure.
  status       Show background PID, last exit code and current log
  logs         Follow the most recent log (Ctrl-C exits tail only)
The Pod must stay RUNNING. Stop/Terminate ends the background process.
Results remain UNGRADED until the official SWE-bench evaluator runs.
USAGE
}

alive() {
  local pid=""
  [[ -f "$BG_DIR/current.pid" ]] || return 1
  pid="$(cat "$BG_DIR/current.pid")"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  kill -0 "$pid" 2>/dev/null || return 1
  # Detached children may remain as zombies on some Pod/container init setups.
  # A zombie is finished and must not block the next stage.
  if [[ -r "/proc/$pid/stat" ]]; then
    local state
    state="$(awk '{print $3}' "/proc/$pid/stat")"
    [[ "$state" != "Z" && "$state" != "X" ]] || return 1
  fi
}

worker() {
  local kind="$1" selected_model="${2:-}" exit_status=0
  STAGE="$kind"
  trap 'exit_status=$?; printf "%s %s exit_code=%s\n" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$STAGE" "$exit_status" > "$BG_DIR/last_exit.txt"' EXIT
  cd "$HERE"
  echo "START $(date -u +%Y-%m-%dT%H:%M:%SZ): $kind"
  echo "Working directory: $HERE"
  if [[ "$kind" == "setup" ]]; then
    bash "$HERE/deploy_new_runpod.sh" "${selected_model:-qwen3:8b}"
    echo "SETUP COMPLETE: only ${selected_model:-qwen3:8b} was requested."
  elif [[ "$kind" == "test" ]]; then
    python3 - "$HERE/backend.selected.json" <<'PY'
import json, sys
from pathlib import Path
p = Path(sys.argv[1])
if not p.exists():
    raise SystemExit('ERROR: backend.selected.json absent; run start-setup first')
with p.open(encoding='utf-8') as f:
    data = json.load(f)
model = data['settings']['model']
if model not in ('qwen3:8b', 'qwen3-coder:30b'):
    raise SystemExit('ERROR: unsupported selected model: ' + str(model))
print('Selected model for this run: ' + model, flush=True)
PY
    python3 -u solve_only_task2.py preflight
    python3 -u solve_only_task2.py smoke
    # Deliberately refuse to repin the dataset silently. Inspect and repin
    # manually BEFORE running, if the published revision has changed.
    python3 -u pin_dataset_current.py
    python3 -u solve_only_task2.py prepare
    python3 -u solve_only_task2.py pilot
    python3 -u solve_only_task2.py heldout
    python3 -u solve_only_task2.py export
    echo "SOLVE-ONLY COMPLETE: ${RUN_ROOT}_submission.zip"
    echo 'Note: no official SWE-bench grades yet.'
  else
    echo "Invalid worker: $kind" >&2
    exit 2
  fi
  echo "FINISH $(date -u +%Y-%m-%dT%H:%M:%SZ): $kind"
}

start_job() {
  local kind="$1" selected_model="${2:-}" stamp logfile pid
  if [[ "$kind" == "setup" ]]; then
    selected_model="${selected_model:-qwen3:8b}"
    case "$selected_model" in qwen3:8b|qwen3-coder:30b) ;; *) echo "ERROR: unsupported model $selected_model" >&2; exit 2 ;; esac
  elif [[ -n "$selected_model" ]]; then
    echo 'ERROR: start-test takes no model argument; it uses backend.selected.json from setup.' >&2
    exit 2
  fi
  if alive; then
    echo "ERROR: Background task is still running (PID $(cat "$BG_DIR/current.pid"))." >&2
    echo 'Use: bash bg_task2.sh status' >&2
    exit 2
  fi
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"
  logfile="$BG_DIR/${kind}_${stamp}_$$.log"
  printf '%s\n' "$logfile" > "$BG_DIR/current.log"
  printf '%s\n' "STARTED $kind $(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$BG_DIR/last_exit.txt"
  nohup bash "$HERE/bg_task2.sh" "_worker_${kind}" "$selected_model" > "$logfile" 2>&1 < /dev/null &
  pid=$!
  printf '%s\n' "$pid" > "$BG_DIR/current.pid"
  echo "Started $kind in background, PID $pid"
  echo "Log: $logfile"
  echo "Watch: bash '$HERE/bg_task2.sh' logs"
  echo 'You can close the RunPod terminal, but keep the Pod running.'
}

case "${1:-}" in
  start-setup) start_job setup "${2:-}" ;;
  start-test) start_job test "${2:-}" ;;
  _worker_setup) worker setup "${2:-}" ;;
  _worker_test) worker test ;;
  status)
    if alive; then
      echo "RUNNING PID=$(cat "$BG_DIR/current.pid")"
    else
      echo 'NOT RUNNING'
    fi
    [[ -f "$BG_DIR/last_exit.txt" ]] && cat "$BG_DIR/last_exit.txt"
    [[ -f "$BG_DIR/current.log" ]] && echo "Log: $(cat "$BG_DIR/current.log")"
    ;;
  logs)
    if [[ ! -f "$BG_DIR/current.log" ]]; then
      echo 'No log yet. Start a background job first.' >&2
      exit 2
    fi
    tail -n 80 -f "$(cat "$BG_DIR/current.log")"
    ;;
  *) usage; exit 2 ;;
esac
