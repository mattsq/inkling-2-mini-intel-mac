# Your task (Codex, `codex`): round 10, original work

You are working autonomously; nobody will answer questions in person. You can still reach the orchestrator through the board.
**Read `$HOME/inkling-2-mini/hunt6/shared/COMMON10.md` first**: the machine queue, your files, the board, the git flow, how changes
are judged, the current profile and what has already been tried.

**Stop by 12:07 local time**, with `REPORT-R10.md` complete. Write it first thing and keep it current. Use the whole time: when
one idea is done or dead, go on to the next. At most about 60 minutes on one idea without a judged gain, then move on.

## What "original work" means this round
- In rounds 8 and 9 you mostly landed other agents' patches. This round the ideas are yours: find where this machine loses time
  and build something new that wins it back.
- Not this round:
  - porting the held patches of earlier agents (`hunt6/codex/from-agy2/`, `writing-speed/patches/hunt9-held-*.patch`);
  - porting the online survey's findings (an Antigravity agent is collecting them in `hunt6/survey` for a later round).
- Your own unfinished round-9 item 3 (the fused 2-17-token NVFP4 expert block, `item3-nvfp4-draft-fusion-r9-on-4133fe6.patch`,
  applies on 6409175) is yours. Finish it if you rate it among your best ideas, not by default.

## Your usage budget
- Same model and effort as round 9 (GPT-5.6-Sol, high). In round 9 the 300 s waiting rule kept you to 65% of your 5-hour window
  over 2h50m, and you stopped cleanly. Keep doing that:
  - **when a judge or a long locked run is going and you have no code to write, wait with `write_stdin` and `yield_time_ms` 300000**
    (or the most the tool allows), never less than 60000. Don't narrate the wait;
  - prefer writing code or designing the next idea while a judge runs;
  - read logs with `grep` or `tail -n 20`, not whole files; read only the parts of the brief, board and reports you need.

## Your folder
- `src/`: git, branch `codex`, reset to `integration` (commit `6409175`, the live build, which includes your round-9 GEMM). The
  remote is `integration`. Your round-9 branch is kept as `round9-codex`; the exact-restore patch and item 3 are saved as patches here.
- `build/`: a Vulkan build, configured. `screen.sh` and `judge.sh` rebuild it.
- Your earlier reports `REPORT-R8.md` and `REPORT-R9.md` and your probes are here.

## In order
1. **Measure and think (about 30 minutes, then post).**
   - Read the profile in COMMON10.md (`hunt6/coord/r10/prof-*.txt`) and the "Already tried" lists.
   - Measure what the profile can't show, through the lock: for example `sample <pid> 5` on a running llama-bench, per-function
     time at a context depth of 4,000-8,000 tokens (where the long edit verifies its drafts), barrier and idle time per graph, or a
     kernel probe of your own against the bandwidth and FMA limits of this CPU.
   - Then post a `PLAN` with your ranked list of 3-6 ideas. For each, give:
     - the path it targets (writing, draft batches, prompts);
     - an estimate worked from the profile ("X is Y% of a pp8 batch; this saves Z% of it, so about W% end to end");
     - whether it is bit-exact;
     - why it isn't on the "Already tried" lists.
   - Start on the first idea straight away; don't wait for an answer. coord may reply with a NOTE.
2. **Build, probe, judge, one idea at a time, best first.**
   - Probe the kernel or the op first, then judge with the matching flags: `judge.sh NAME OPS` for writing, `--batch` for draft
     batches (add `--depth 4096` when attention or depth matters), `--prompt` for prompts.
   - Weigh your choices by what the owner runs: code edits through Claude Code on the local model. In the server's long edit, accepted
     drafts give 91% of the written tokens, and reading the prompt is about 30% of the wall time. So draft batches (2-17 tokens, at
     depth) and prompt reading matter most, then one-token writing.
   - One-token writing is already close to the memory bandwidth ceiling (COMMON10.md); a writing idea needs a reason to believe it
     saves time outside weight streaming.
3. **Anything outside `ggml/src/ggml-cpu/`** (the graph in `src/models/inkling2.cpp`, drafting in `common/`, the server): post a
   `PLAN` saying what you would change and why, and wait for coord's `NOTE` before you judge it. Design it while you wait.

## Terms for every change
- Bit-exact against the current code where you can: the quality gates have little room left (COMMON10.md, "Judging").
- Keep `params->use_ref` fallbacks for the op tests, fixed summation orders, and repeatable output run to run.
- If behaviour depends on the row count, check batches of 3 and 7 (COMMON10.md, "Odd batch sizes").
- When you gate a path by batch size, make sure the other sizes don't fall onto a slower path (round 8's lesson).

## How to work with coord
- Post a PLAN on the board before each idea, and DEADEND or CANDIDATE after.
- **When a judge says keep:**
  - commit it on `codex`, with the verdict line in the message;
  - post `MERGE-REQUEST <commit>: <what it does>; <verdict line>`;
  - carry on with the next idea without waiting. coord merges it, re-checks it in the live hybrid settings and posts a BASELINE;
    rebase onto it before your next screen or judge.
- coord may post a REVIEW of your commit. **Fix real problems first**: post what you changed, or why it isn't a problem.

## REPORT-R10.md
- Keep it up to date as you go. Start with your measurements and the ranked idea list. For each idea:
  - what you tried and why;
  - the exact commands;
  - every probe and judge round's numbers;
  - test, KLD, repeat and undo results;
  - commit or patch name;
  - what you'd try next.
- End it with a short list of what was merged, what was rejected, and what is left.
