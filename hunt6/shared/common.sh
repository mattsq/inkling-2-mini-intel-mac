# sourced by the hunt6 scripts; run them from your own folder (hunt6/agy or hunt6/codex)
H=$HOME/inkling-2-mini; S=$H/hunt6/shared; I=$H/hunt6/integration
M=$H/models/Inkling-2-Mini-UD-Q4_K_XL-lean-q4_k-im.gguf
F=$PWD; export AGENT=${AGENT:-$(basename "$F")}
LK=$S/run-locked.sh; mkdir -p "$F/logs"
# files each agent may change (the judge refuses others; ask on the board for anything else). An entry ending in / allows every file
# under it. Round 14 (3 Dec): agy owns ggml-cpu (prompt matmuls); codex owns prompt-lookup drafting in common/ and its own tools
own_agy='ggml/src/ggml-cpu/ tests/test-backend-ops.cpp'
own_codex='common/speculative.cpp common/speculative.h common/ngram-map.cpp common/ngram-map.h tools/longkld/ tools/specbench/ tools/CMakeLists.txt'
# superpages are off for hunt runs: since the 2 Dec restart they are granted, and each superpage load evicts the cached model and
# re-reads it from disk (about 2 minutes); HUNT_SUPERPAGES=1 turns them back on
cpu() { export GGML_BLAS_MIN_BATCH=1000000 GGML_MACOS_QOS=1 GGML_SUPERPAGES=${HUNT_SUPERPAGES:-0}; unset GGML_OP_OFFLOAD_MIN_BATCH GGML_SCHED_NO_GPU_EXPAND LLAMA_GPU_OUTPUT LLAMA_GPU_LAYER_RANGE GGML_VK_MAX_NODES_PER_SUBMIT; }
hyb() { cpu; export LLAMA_GPU_OUTPUT=1 GGML_OP_OFFLOAD_MIN_BATCH=1000000 GGML_SCHED_NO_GPU_EXPAND=2 GGML_VK_MAX_NODES_PER_SUBMIT=1000; }
HYBDEV=(-dev Vulkan0 -ngl 0 --no-host 1)
# median (min-max) per test of a llama-bench JSON file
med() { python3 -c "
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: print('no result'); sys.exit()
out=[]
for t in d:
    s=sorted(t['samples_ts']); n='pp%d'%t['n_prompt'] if t['n_gen']==0 else 'tg%d'%t['n_gen']
    if t.get('n_depth',0): n+='@d%d'%t['n_depth']
    out.append('%s %.3f (%.3f-%.3f)'%(n,s[len(s)//2],s[0],s[-1]))
print('; '.join(out))" "$1"; }
# "test median" pairs from a med() line, for comparisons
medmap() { echo "$1" | tr ';' '\n' | awk 'NF>=2 {print $1, $2}'; }
# post a line to the board: post TYPE text...
post() { local t=$1; shift; printf -- '- %s %s %s: %s\n' "$(date +%H:%M)" "$AGENT" "$t" "$*" >> $S/BOARD.md; }
# files changed against the integration head (committed and not), and whether they are this agent's
changed_files() { git -C "$F/src" diff --name-only "$(git -C $I/src rev-parse HEAD)" -- 2>/dev/null; git -C "$F/src" diff --name-only HEAD 2>/dev/null; }
check_scope() {
  local own; eval own=\$own_$AGENT; local bad=""
  for f in $(changed_files | sort -u); do ok=0
    for o in $own; do case $o in */) case $f in "$o"*) ok=1 ;; esac ;; *) [ "$f" = "$o" ] && ok=1 ;; esac; done
    [ $ok = 1 ] || bad="$bad $f"; done
  [ -z "$bad" ] || { echo "SCOPE: these files are not yours this round:$bad. Ask on the board (post PLAN) and wait for a NOTE from coord, or revert them."; return 1; }
}
check_base() {
  local ih; ih=$(git -C $I/src rev-parse HEAD)
  git -C "$F/src" merge-base --is-ancestor "$ih" HEAD 2>/dev/null || { echo "BASE: your src/ is not on top of the integration head ${ih:0:7}. Run: git -C src fetch integration && git -C src rebase integration/integration"; return 1; }
  [ "$(cat $I/bin/COMMIT 2>/dev/null)" = "$ih" ] || { echo "BASE: the control binaries are being refreshed by coord; wait a few minutes and retry."; return 1; }
}
# agents' sandboxes can't reach the GPU (MoltenVK needs Metal, which the sandbox blocks), so their screens and judges run with
# everything on the CPU; coord (outside any sandbox) re-checks each merge in the live hybrid settings
if [ "$AGENT" = coord ]; then RUNDEV=("${HYBDEV[@]}"); runenv() { hyb; }; else RUNDEV=(-dev none -ngl 0); runenv() { cpu; }; fi
