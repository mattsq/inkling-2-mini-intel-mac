# The agent harness (reference)

The scripts used to run two coding agents and an orchestrator on one machine (method: `docs/MULTI-AGENT.md`). They are included
as a reference, not as a turnkey tool: they assume this repository at `~/inkling-2-mini`, a model in `models/`, the Codex CLI and the
Antigravity CLI, and they expect folders this repository does not ship (`hunt6/integration` with a clone and build of the patched
source, a folder per agent with its own clone and build, the KLD reference outputs in `shared/kld-base-*.bin`, and the draft-rollback
checker `shared/rollback_check_live` with its text).

| File | What it does |
|---|---|
| `shared/run-locked.sh`, `run-locked.pl` | the fair machine queue: `AGENT=name run-locked.sh SECONDS command...` |
| `shared/common.sh` | paths, per-agent file lists, helpers (`med`, `post`, scope and base checks) |
| `shared/build.sh` | configure and build a Vulkan build of a folder's `src/` |
| `shared/screen.sh`, `judge.sh` | quick screen and the full judge (op tests, alternating speed rounds, quality gates) |
| `shared/kld-check.sh`, `repeat-check.sh`, `undo-check.sh`, `exact-check.sh` | the quality gates (`exact-check.sh`: same output as the control at batch sizes that are not a multiple of 4) |
| `shared/post.sh` | post one line to the board |
| `shared/COMMON10.md` | the shared brief of round 10 (rules, judging, profile, what was tried) |
| `coord-watch.sh` | the orchestrator's wait: returns on a board post, an agent stopping, or a heartbeat |
| `coord-merge.sh`, `coord-promote.sh` | merge a judged commit into integration; refresh the control binaries and post a BASELINE |
| `launch-codex.sh`, `launch-agy.sh`, `launch-survey.sh` | start an agent with its brief and a hard time limit |
| `codex/TASK-R10.md`, `TASK-R11.md`, `agy/TASK-round9.md`, `survey/TASK.md` | example briefs |
