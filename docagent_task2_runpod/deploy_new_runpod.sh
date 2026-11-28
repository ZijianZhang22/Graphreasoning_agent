#!/usr/bin/env bash
# Prepare a fresh RunPod (PyTorch template). Uses no GitHub credentials.
# Requires a persistent /workspace disk and Internet access.
set -Eeuo pipefail

TASK2_ROOT="/workspace/docagent-task1/DocAgent"
MODEL_DIR="/workspace/ollama-models"
# Dedicated port avoids an Ollama service auto-started by the installer at :11434.
OLLAMA_ENDPOINT="127.0.0.1:11435"
PIN_SHA="d44ab1bb365fb7c151577dbd321a52fbf06d38ae"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TASK2_OUT="${DOCAGENT_TASK2_OUT:-/workspace/docagent-task2}"

# Choose one model, not both. Default: coding-specialized Qwen3-Coder.
if [ "$#" -gt 1 ]; then
  echo 'Usage: bash deploy_new_runpod.sh [qwen3-coder:30b|qwen3:8b]' >&2
  exit 2
fi
MODEL="${1:-qwen3-coder:30b}"
case "$MODEL" in
  qwen3-coder:30b) BACKEND_FILE="$HERE/backend.qwen3-coder-30b.json" ;;
  qwen3:8b) BACKEND_FILE="$HERE/backend.qwen3-8b.json" ;;
  *)
    echo 'Choose exactly one: qwen3-coder:30b or qwen3:8b' >&2
    exit 2 ;;
esac


command -v nvidia-smi >/dev/null || { echo 'ERROR: No NVIDIA GPU detected. Check RunPod type/template.' >&2; exit 2; }
nvidia-smi --query-gpu=name,memory.total --format=csv,noheader
for cmd in git curl unzip python3; do
  if ! command -v "$cmd" >/dev/null; then
    if command -v apt-get >/dev/null && [ "$(id -u)" -eq 0 ]; then
      apt-get update -qq && apt-get install -y -qq git curl unzip python3
      break
    else
      echo "Missing required command: $cmd" >&2; exit 2
    fi
  fi
done

# Do not silently change the backend of an already frozen cohort.
if [ -f "$TASK2_OUT/prepared/frozen.json" ]; then
  if [ ! -f "$HERE/backend.selected.json" ]; then
    echo "ERROR: Frozen experiment exists but backend.selected.json is missing; inspect it before continuing." >&2
    exit 2
  fi
  LOCKED_MODEL="$(python3 - "$HERE/backend.selected.json" <<'PYLOCK'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f:
    print(json.load(f)['settings']['model'])
PYLOCK
)"
  if [ "$LOCKED_MODEL" != "$MODEL" ]; then
    echo "ERROR: Frozen experiment uses $LOCKED_MODEL; requested $MODEL." >&2
    echo "Create a separate output directory and manifest for a second-model experiment." >&2
    exit 2
  fi
fi

mkdir -p /workspace/docagent-task1 "$TASK2_OUT" "$MODEL_DIR"
if ! [ -d "$TASK2_ROOT/.git" ]; then
  git clone https://github.com/xiangruiSun/DocAgent.git "$TASK2_ROOT"
fi
cd "$TASK2_ROOT"
git fetch --quiet origin "$PIN_SHA" || true
if ! git cat-file -e "$PIN_SHA^{commit}" 2>/dev/null; then
  echo "ERROR: Pin $PIN_SHA unavailable; do NOT silently replace with HEAD" >&2
  exit 2
fi
git checkout --detach --quiet "$PIN_SHA"
cat <<EOF
DocAgent pinned commit: $(git rev-parse HEAD)
Task 2 benchmark: $TASK2_ROOT/experiments/paired_runs/bench.py
EOF

if ! command -v ollama >/dev/null; then
  curl -fsSL https://ollama.com/install.sh | sh
fi
# Only launch an Ollama server if one is not already reachable.
# If a server is already running, the host configuration determines its model directory.
if ! curl -fsS --max-time 4 "http://$OLLAMA_ENDPOINT/api/tags" >/dev/null 2>&1; then
  echo 'Starting Ollama server with persistent model directory...'
  OLLAMA_MODELS="$MODEL_DIR" OLLAMA_HOST="$OLLAMA_ENDPOINT" \
    nohup ollama serve >/workspace/ollama-serve.log 2>&1 </dev/null &
  for i in $(seq 1 30); do
    if curl -fsS --max-time 3 "http://$OLLAMA_ENDPOINT/api/tags" >/dev/null 2>&1; then break; fi
    sleep 2
  done
fi
curl -fsS --max-time 5 "http://$OLLAMA_ENDPOINT/api/tags" >/dev/null || {
  echo 'ERROR: Ollama did not start. View /workspace/ollama-serve.log' >&2; exit 2;
}
export OLLAMA_MODELS="$MODEL_DIR"
export OLLAMA_HOST="$OLLAMA_ENDPOINT"
if [ ! -f "$BACKEND_FILE" ]; then
  echo "ERROR: Missing model config $BACKEND_FILE" >&2
  exit 2
fi
# Existing system Ollama services may use their own model directory; see README.
echo "Selected model: $MODEL. Downloading ONLY this model."
ollama pull "$MODEL"
ollama list
cp "$BACKEND_FILE" "$HERE/backend.selected.json"
echo "Selected backend: $HERE/backend.selected.json"
echo 'READY. Next: python3 solve_only_task2.py preflight, smoke, prepare, pilot, heldout, export.'
