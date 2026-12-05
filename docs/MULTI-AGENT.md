# How the speed work was done: coding agents on one machine

Most of the kernel work came from rounds in which two coding agents worked at the same time on one 4-core Mac, coordinated by a
third. The scripts are in `hunt6/` (see `hunt6/README.md`); this page explains the method.

## Roles

- **Orchestrator** (Claude Code): writes the briefs, keeps the integration branch, re-checks every merge request in the live
  settings, builds and deploys only with the owner's approval, and runs the end-to-end checks after each deploy.
- **Two worker agents** (OpenAI Codex and Google Antigravity in these rounds), each in its own folder with a clone of the
  integration branch, its own build, and a brief (`hunt6/codex/TASK-R10.md` and `TASK-R11.md` are examples). Lanes split the work:
  one agent owned the one-token path, the other the batch path, each with a list of files and functions it may change.
- An agent could also be sent out to survey other people's work online, read-only (`hunt6/survey/TASK.md`).

## The rules that made it work

- **One fair queue for the machine** (`hunt6/shared/run-locked.sh`): every build, benchmark, op test and quality check takes the
  lock, runs are capped, and two waiting agents take turns. Without it, one agent's build would distort the other's benchmark.
- **One judge** (`hunt6/shared/judge.sh NAME OPS [--batch] [--depth N] [--tgdepth N] [--ppdepth N] [--prompt]`): builds the
  candidate, runs the op tests, alternates old and new builds over several rounds, and runs the quality gates (KL divergence
  at 1, 4, 16 and 512 tokens, repeatability, the draft-rollback check). It posts a one-line verdict.
- **A board** (`hunt6/shared/BOARD.md`, written with `post.sh`): one line per PLAN, FINDING, DEADEND, CANDIDATE, MERGE-REQUEST,
  REVIEW, QUESTION, NOTE or BASELINE. The orchestrator waits on it with `coord-watch.sh`.
- **Merge only judged wins**: an agent commits a change that the judge kept and posts a MERGE-REQUEST; the orchestrator re-checks it
  with the live settings (the agents' sandboxes can't reach the GPU), merges it, refreshes the control binaries and posts a
  BASELINE, and the agents rebase.
- **Exact where possible**: changes should give bit-identical output, because the gates have little room left, and an approximate
  reduction can flip which experts the router picks.
- **Each agent reviews the other's commits**; one review found a real bug.

## What we learned about running agents

- **Waiting costs usage.** Each time an agent checks on a running benchmark it re-reads its whole context. In one round half of an
  agent's tool calls were such checks and it ran out of quota early; a rule to wait in five-minute steps fixed that.
- **Cost is turns times context, not reasoning effort**, for Codex at least: higher reasoning effort cost little; a bigger model or more
  turns cost a lot.
- **Agents finish early or stop at quotas.** Briefs need a time plan, a "go deeper" fallback, and an instruction to keep the report
  current so partial work survives.
  In round 16 Codex ran out in the middle of its judge with its change uncommitted; the orchestrator committed the working
  tree, saved the patch, and checked it with the gates that had finished and a server replay (patch 37).
- **Kernel probes mislead** unless they use real shapes, weights larger than the cache, and the production thread count.
- **Prototypes need hardening.** Codex's sparse-attention prototype (round 12) passed its own tests, but its block budget was
  silently capped and its cache check missed rewritten positions, which a server test with moved codes exposed. The orchestrator
  finished it (patch 34).
- **Two agents can share one file if the brief splits it by function.** In round 13 both changed the CPU attention code
  (Antigravity the prompt path, Codex the 2-17-query path and sparse attention); their commits merged cleanly (patch 35).
- **Agents can't run the server here, so the orchestrator's replay is the last gate.** In round 14 a replay of real Claude Code
  requests rejected a draft policy that a simulator favoured and caught a prompt kernel that every judge gate had passed; the
  orchestrator bisected the kernel to one summation order and fixed it (patch 36).
- **The orchestrator's end-to-end tests found the biggest wins** (the JSON tool-call drafting fix and the prompt disk cache):
  measuring the real workload (Claude Code sessions) beat profiling a benchmark.
