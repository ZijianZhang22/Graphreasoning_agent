# New RunPod: solve-only Task 2 workflow (official grading deferred)

RunPod only performs data preparation, three-arm real Agent inference, and patch/trace capture. A later independent Docker host or GitHub Actions grades the saved requests. **This intentionally deviates from Xiangrui's Task 2 protocol requiring official base/gold controls before held-out solving.** Do not call any `resolved` status until the official grader completes. Record this limitation in the report; if strict acceptance is required, grade the controls before the solver.

1. In RunPod console, create one GPU Pod (suggest L40S 48GB), official PyTorch template, persistent /workspace volume (100 GB minimum, ideally 150 GB for model & Git caches), connect via Web Terminal. Container root disk can be 30-50 GB; the persistent volume must hold all artifacts.
2. Clone your `Graphreasoning_agent` branch into `/workspace` (the complete deployment scripts are in `docagent_task2_runpod/`). No ZIP upload is needed.
3. In the Pod's terminal:

```bash
cd /workspace
git clone --branch feature/docagent-task1-runpod-qwen3-8b --single-branch https://github.com/ZijianZhang22/Graphreasoning_agent.git
cd /workspace/Graphreasoning_agent/docagent_task2_runpod

# Choose ONE. Coder is better suited to a software-repair primary cohort:
bash deploy_new_runpod.sh qwen3-coder:30b
# OR, to use the exact Task 1 model family/size instead:
# bash deploy_new_runpod.sh qwen3:8b
python3 solve_only_task2.py preflight
python3 solve_only_task2.py smoke
python3 pin_dataset_current.py
# If the printed revision differs, explicitly rerun with --write BEFORE prepare.
python3 pin_dataset_current.py --write
python3 solve_only_task2.py prepare
```

The deployment writes the selected model configuration to `backend.selected.json`, and `solve_only_task2.py` automatically uses it. It downloads **only the selected model**. Once `prepare` freezes a manifest, the launcher stores a SHA-256 backend lock and blocks switching model/config mid-study. To compare a second model, use a separate output directory and rerun all three arms of each issue; do not pool models in a single cohort.

The deploy script runs an isolated Ollama server on local port **11435**, backed by `/workspace/ollama-models`, avoiding a system Ollama instance auto-started on 11434. Both backend JSON files target 11435. No port exposure is required. If port 11435 is already occupied by an unknown service, inspect it before deployment.

4. Examine `screening_log.json` and `relevance.review_template.json` at `/workspace/docagent-task2/`. If the fixed 4-issue tier was not found, preserve logs and create a new study with a smaller complete tier **before seeing solver results**. Do not edit a frozen study's manifest in place.
5. To compute patches and traces:

```bash
cd /workspace/Graphreasoning_agent/docagent_task2_runpod
python3 solve_only_task2.py pilot
python3 solve_only_task2.py heldout
python3 solve_only_task2.py export
python3 solve_only_task2.py status
ls -lh /workspace/docagent-task2_submission.zip
```

6. Download `/workspace/docagent-task2_submission.zip` **and** retain all important raw artifacts if you need offline report regeneration after moving storage; do not terminate the Pod before confirming both backup and ZIP integrity.
7. For formal grade later: extract the ZIP on a compatible machine with a pinned DocAgent checkout; for each `grading_requests/<request-id>/request.json`, use `experiments/grader/remote_grade.py --request <...>/request.json --out <...>/results/<request-id>` in a Linux Docker environment, then check `done.json` `setup_error`, `outcome.json` and official test statuses. This requires official SWE-bench dependencies and dataset access; a fake or static diff check cannot score an issue.

The ZIP contains predictions and separate official base/reference control requests, but **does not contain hidden gold/test patches**. The grader gets these from the pinned public benchmark dataset in an isolated grader environment. No GPU is required to grade if the Docker host has enough CPU/RAM/disk.

Use no public Ollama port; the experiment server listens on `127.0.0.1:11435` inside the Pod only. Use a persistent disk and export before Stop/Terminate.
