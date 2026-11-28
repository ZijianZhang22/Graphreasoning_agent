#!/usr/bin/env bash
# One-click official SWE-bench grading for the EXISTING 30B Task 2 experiment.
# Usage: bash one_click_grade_30b.sh start|logs|status|run
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="/workspace/docagent-task2"
OUT="/workspace/task2-official-grades-30b"
BG="$OUT/background"
VENV="/workspace/swebench-venv"
mkdir -p "$BG"
running() {
  [[ -s "$BG/pid" ]] || return 1
  local p
  p="$(cat "$BG/pid")"
  kill -0 "$p" 2>/dev/null || return 1
  if [[ -r "/proc/$p/stat" ]]; then
    [[ "$(awk '{print $3}' "/proc/$p/stat")" != Z ]] || return 1
  fi
}
work() {
  trap 'rc=$?; echo "$(date -u +%FT%TZ) exit_code=$rc" > "$BG/last_exit.txt"' EXIT
  echo "Starting 30B official SWE-bench grading"
  python3 - "$SRC" <<'PY'
import json,sys
from pathlib import Path
p=Path(sys.argv[1])
req=list((p/'grading_requests').glob('*/request.json'))
c=[json.loads(x.read_text()) for x in req if '-controls-' in x.parent.name]
a=[json.loads(x.read_text()) for x in req if '-attempts-' in x.parent.name]
assert len(c)==5 and len(a)==5, f'Expected 5+5 grading requests, got {len(c)}+{len(a)}'
assert {x['instance_id'] for x in c}=={x['instance_id'] for x in a}
assert all(len(x['predictions'])==3 for x in a), 'Missing solver arms'
lock=p/'solver_backend.lock.json'
assert lock.is_file() and json.loads(lock.read_text())['model']=='qwen3-coder:30b', 'Model lock is missing or not 30B'
print('Verified: 5 issues, 15 predictions, Qwen3-Coder 30B',flush=True)
PY
  if ! docker info >/dev/null 2>&1; then
    if ! command -v docker >/dev/null || ! command -v dockerd >/dev/null; then
      echo '[setup] Installing Docker Engine ...'
      apt-get update -qq
      DEBIAN_FRONTEND=noninteractive apt-get install -y -qq docker.io
    fi
    if ! docker info >/dev/null 2>&1; then
      mkdir -p /workspace/docker-data
      echo '[setup] Starting Docker daemon; data root /workspace/docker-data ...'
      nohup dockerd --data-root=/workspace/docker-data > "$BG/dockerd.log" 2>&1 </dev/null &
      for i in $(seq 1 30); do
        if docker info >/dev/null 2>&1; then break; fi
        sleep 1
      done
    fi
  fi
  if ! docker info >/dev/null 2>&1; then
    echo 'ERROR: Docker daemon cannot run inside this Pod (possible nested Docker permission restriction).'
    tail -n 50 "$BG/dockerd.log" 2>/dev/null || true
    exit 4
  fi
  root="$(docker info --format '{{.DockerRootDir}}')"
  [[ -d "$root" ]] || root=/workspace
  free_kb="$(df -Pk "$root" | awk 'END{print $4}')"
  free_gib=$((free_kb / 1024 / 1024))
  echo "Docker storage: $root; available: $free_gib GiB"
  if (( free_gib < 45 )); then
    echo 'ERROR: Docker storage has under 45 GiB free. Move its data root to larger storage first.'
    exit 5
  elif (( free_gib < 120 )); then
    echo 'WARNING: under 120 GiB of free Docker storage; image pulls may run out of disk.'
  fi
  if ! command -v zip >/dev/null || ! python3 -m venv --help >/dev/null 2>&1; then
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq python3-venv zip
  fi
  if [[ ! -x "$VENV/bin/python" ]]; then
    echo '[setup] Creating Python virtual environment ...'
    python3 -m venv "$VENV"
  fi
  source "$VENV/bin/activate"
  pin="$(python - "$SRC" <<'PY'
import json,sys
from pathlib import Path
p=next((Path(sys.argv[1])/'grading_requests').glob('*-controls-*/request.json'))
print(json.loads(p.read_text())['swebench_revision'])
PY
)"
  if [[ ! -f "$VENV/.pinned_swebench" ]] || [[ "$(cat "$VENV/.pinned_swebench")" != "$pin" ]] || ! python -c 'import swebench' >/dev/null 2>&1; then
    echo "[setup] Installing pinned SWE-bench $pin ..."
    python -m pip install --upgrade pip
    python -m pip install "git+https://github.com/SWE-bench/SWE-bench@$pin"
    python -c 'import swebench; from swebench.harness import run_evaluation; print("SWE-bench ready")'
    echo "$pin" > "$VENV/.pinned_swebench"
  fi
  echo '[1/3] Official Base + Gold controls ...'
  bash "$HERE/grade_task2_existing_runpod.sh" controls
  echo '[2/3] Official grading of saved 30B patches ...'
  bash "$HERE/grade_task2_existing_runpod.sh" attempts
  echo '[3/3] Packaging grades (original experiment unchanged) ...'
  cd /workspace
  zip -qr -FS task2-official-grades-30b.zip task2-official-grades-30b
  echo 'DONE: /workspace/task2-official-grades-30b.zip'
}
case "$1" in
  start|"")
    if running; then echo "Already running: PID $(cat "$BG/pid")"; exit 0; fi
    logfile="$BG/grade_$(date -u +%Y%m%dT%H%M%SZ).log"
    echo "$logfile" > "$BG/current_log"
    echo 'STARTED' > "$BG/last_exit.txt"
    nohup bash "$HERE/one_click_grade_30b.sh" run > "$logfile" 2>&1 </dev/null &
    echo "$!" > "$BG/pid"
    echo "Started in background PID=$!. To view: bash one_click_grade_30b.sh logs"
    echo 'Keep the RunPod Pod running.'
    ;;
  run) work ;;
  status)
    if running; then echo "RUNNING PID=$(cat "$BG/pid")"; else echo 'NOT RUNNING'; fi
    [[ -f "$BG/last_exit.txt" ]] && cat "$BG/last_exit.txt"
    ;;
  logs)
    [[ -s "$BG/current_log" ]] || { echo 'No grading log'; exit 1; }
    tail -n 80 -f "$(cat "$BG/current_log")"
    ;;
  *) echo 'Usage: bash one_click_grade_30b.sh start|logs|status|run'; exit 2 ;;
esac
