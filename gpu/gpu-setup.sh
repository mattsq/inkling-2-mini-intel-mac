#!/bin/bash
# GPU experiment for Inkling 2 Mini on this Intel iMac (Radeon Pro 570, Vulkan on top of Metal via MoltenVK).
#
#   bash ~/inkling-2-mini/gpu/gpu-setup.sh
#
# 1. Unpacks the kit next to this script (MoltenVK 1.4.2, Vulkan and SPIR-V headers, pre-built shaders); the patches are in kit/patches
# 2. Downloads the same llama.cpp source as the working CPU runtime and applies the patches
# 3. Builds a Vulkan version (about 6 minutes on a 4-core i5; the whole script takes about 70). It also carries faster AVX2
#    code for the model's NVFP4 expert weights and its many tanh and sigmoid steps, which speeds up the CPU path as well
# 4. Checks that the Radeon is visible and runs GPU correctness tests
# 5. Waits for you to stop the running model, then compares the new build's outputs (CPU and GPU)
#    with the original CPU runtime on the real model
# 6. Benchmarks the original runtime against the new CPU kernel and two GPU set-ups
#
# Everything is written to gpu-report.txt in this folder. runtime/ and run.sh are not changed, but from then on run.sh uses
# the new build (RUNTIME=original for the downloaded one). Safe to re-run: finished steps are skipped.
set -euo pipefail

GPU_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$GPU_DIR/.." && pwd)"
cd "$GPU_DIR"

SRC_TAG="b12588-mix-c0c3de8"
SRC_URL="https://github.com/unslothai/llama.cpp/releases/download/${SRC_TAG}/llama.cpp-source-${SRC_TAG}.tar.gz"
SRC_SIZE=13661088
SRC_SHA256="92ee8439f9ae51a40f15c168ac64e1d657bf8b08d301c96f8fb2d58625573607"
KIT_FILE="inkling-vulkan-kit.tar.xz"
KIT_SHA256="cf5db311e52fc81ff8d351a21e2c4011974b9f96355c0bbdab2bc14e4f172846"

QUANT="$(cat "$ROOT/models/QUANT" 2>/dev/null || echo UD-Q4_K_XL)"
MODEL="$ROOT/models/Inkling-2-Mini-${QUANT}.gguf"
THREADS="$(sysctl -n hw.physicalcpu)"
BIN="$GPU_DIR/build/bin"
REPORT="$GPU_DIR/gpu-report.txt"

[ -f "$REPORT" ] && mv -f "$REPORT" "$GPU_DIR/gpu-report.previous.txt"
: > "$REPORT"

say()  { printf '\n==> %s\n' "$*" | tee -a "$REPORT"; }
note() { printf '%s\n' "$*" | tee -a "$REPORT"; }
die()  { printf '\nERROR: %s\n' "$*" | tee -a "$REPORT" >&2; exit 1; }
fsize() { if [ -f "$1" ]; then stat -f%z "$1"; else echo 0; fi; }
sha() { shasum -a 256 "$1" | awk '{print $1}'; }

fetch() { # URL DEST SIZE SHA256
  local url="$1" dest="$2" size="$3" want="$4" tries=0
  if [ "$(fsize "$dest")" = "$size" ]; then return 0; fi
  until [ "$(fsize "$dest.part")" = "$size" ]; do
    tries=$(( tries + 1 ))
    [ "$tries" -le 5 ] || die "download of $(basename "$dest") kept failing. Run the script again to resume."
    curl -fL --retry 5 --retry-delay 5 -C - -o "$dest.part" "$url" || sleep 5
  done
  if [ "$(sha "$dest.part")" != "$want" ]; then
    rm -f "$dest.part"
    die "checksum mismatch for $(basename "$dest"). The partial file was deleted; run the script again."
  fi
  mv "$dest.part" "$dest"
}

server_running() {
  lsof -nP -iTCP:8080 -sTCP:LISTEN >/dev/null 2>&1 || pgrep -f 'runtime/llama-server --model' >/dev/null 2>&1
}

# run NAME COMMAND... : log to NAME.log, report pass/fail and the summary lines
run() {
  local name="$1"; shift
  local rc=0
  "$@" > "$name.log" 2>&1 || rc=$?
  note "  $name: exit code $rc"
  perl -pe 's/\e\[[0-9;]*m//g' "$name.log" | grep -a -E 'tests passed|test\(s\) passed|test\(s\) failed|FAIL|Summary' | tail -n 4 | sed 's/^/    /' | tee -a "$REPORT" || true
  return 0
}

note "Inkling 2 Mini GPU experiment - $(date)"
note "Mac: $(sysctl -n hw.model), $(sysctl -n machdep.cpu.brand_string), macOS $(sw_vers -productVersion)"
note "GPU: $(system_profiler SPDisplaysDataType 2>/dev/null | awk -F': ' '/Chipset Model/ {print $2; exit}'), $(system_profiler SPDisplaysDataType 2>/dev/null | awk -F': ' '/VRAM/ {print $2; exit}')"
[ -f "$MODEL" ] || die "model not found at $MODEL (run ../setup.sh first)"

# ---------------------------------------------------------------- 1. kit
say "Unpacking the kit"
[ -f "$KIT_FILE" ] || die "$KIT_FILE is missing from $GPU_DIR"
if [ ! -f kit/.ok ]; then
  [ "$(sha "$KIT_FILE")" = "$KIT_SHA256" ] || die "checksum mismatch for $KIT_FILE"
  mkdir -p kit
  find kit -mindepth 1 -maxdepth 1 ! -name patches -exec rm -rf {} +   # kit/patches is part of the repository: keep it
  tar -xJf "$KIT_FILE" -C kit --strip-components=1
  touch kit/.ok
fi
[ -d kit/patches ] || die "gpu/kit/patches is missing (restore it from the repository, for example: git checkout -- gpu/kit/patches)"
note "  MoltenVK 1.4.2 (Khronos release build), shaders pre-built with glslc from shaderc 2023.8"

# ---------------------------------------------------------------- 2. source
say "Getting the llama.cpp source (${SRC_TAG}, same as the CPU runtime) and applying the patches"
fetch "$SRC_URL" "llama.cpp-source.tar.gz" "$SRC_SIZE" "$SRC_SHA256"
if [ ! -f src/.patched ]; then
  rm -rf src && mkdir src
  tar -xzf llama.cpp-source.tar.gz -C src --strip-components=1
  ( cd src && patch -p1 < ../kit/patches/ggml-vulkan-pregen.patch && patch -p1 < ../kit/patches/test-llama-archs-inkling2-host.patch \
      && patch -p1 < ../kit/patches/ggml-cpu-nvfp4-avx2.patch && patch -p1 < ../kit/patches/ggml-cpu-op-profiler.patch \
      && patch -p1 < ../kit/patches/test-backend-ops-inkling2-perf.patch && patch -p1 < ../kit/patches/ggml-superpages-macos.patch \
      && patch -p1 < ../kit/patches/llama-moe-cache-looped.patch && patch -p1 < ../kit/patches/llama-bench-moe-cache.patch \
      && patch -p1 < ../kit/patches/ggml-cpu-unary-avx2.patch && patch -p1 < ../kit/patches/ggml-cpu-nvfp4-prep.patch \
      && patch -p1 < ../kit/patches/ggml-vulkan-offload-matmul-only.patch \
      && patch -p1 < ../kit/patches/ggml-cpu-flash-attn-inkling2.patch && patch -p1 < ../kit/patches/ggml-cpu-op-profiler-one-token.patch \
      && patch -p1 < ../kit/patches/test-backend-ops-inkling2-fa-perf.patch && patch -p1 < ../kit/patches/ggml-sched-no-gpu-expand.patch \
      && patch -p1 < ../kit/patches/ggml-llama-prompt-timing-diagnostics.patch && patch -p1 < ../kit/patches/test-backend-ops-inkling2-kv-layout.patch \
      && patch -p1 < ../kit/patches/ggml-cpu-inkling2-opt-v2.patch && patch -p1 < ../kit/patches/ggml-vulkan-hybrid-opt-v2.patch \
      && patch -p1 < ../kit/patches/llama-inkling2-hybrid-opt-v2.patch \
      && patch -p1 < ../kit/patches/ggml-cpu-cont-mul-mat-overlap.patch \
      && patch -p1 < ../kit/patches/server-replay-livelock.patch \
      && patch -p1 < ../kit/patches/llama-ngram-rs-rollback.patch \
      && patch -p1 < ../kit/patches/hunt-2026-11-26-cpu.patch \
      && patch -p1 < ../kit/patches/hunt2-2026-11-26-agy.patch && patch -p1 < ../kit/patches/hunt3-2026-11-27-agy.patch && patch -p1 < ../kit/patches/hunt4-2026-11-28-combined.patch && patch -p1 < ../kit/patches/hunt6-2026-11-28-fa-small-q.patch && patch -p1 < ../kit/patches/hunt7-2026-11-29-nvfp4-stream-prompt-fa.patch && patch -p1 < ../kit/patches/hunt8-2026-11-29-gemv-stream-draft-kernels.patch && patch -p1 < ../kit/patches/hunt9-2026-11-30-q4k-iq4-batch-gemm.patch && patch -p1 < ../kit/patches/hunt10-2026-11-30-json-escaped-lookup.patch && patch -p1 < ../kit/patches/hunt11-2026-11-30-prompt-disk-cache.patch && patch -p1 < ../kit/patches/hunt12-2026-12-01-sparse-attention.patch && patch -p1 < ../kit/patches/hunt13-2026-12-02-prompt-fa-draft-sparse.patch && patch -p1 < ../kit/patches/hunt14-2026-12-03-prompt-matmuls.patch && patch -p1 < ../kit/patches/hunt16-2026-12-05-draft-batches.patch ) > patch.log 2>&1 \
    || { cat patch.log; die "the patches did not apply (see patch.log)"; }
  touch src/.patched
fi

# ---------------------------------------------------------------- 3. build
say "Building the Vulkan version"
command -v cmake >/dev/null 2>&1 || die "cmake not found"
xcode-select -p >/dev/null 2>&1 || die "Xcode command line tools are missing. Run: xcode-select --install"
note "  $(cmake --version | head -1); $(cc --version | head -1)"
if [ ! -f build/.built ]; then
  cmake -S src -B build -DCMAKE_BUILD_TYPE=Release \
    -DGGML_METAL=OFF -DGGML_VULKAN=ON -DGGML_NATIVE=ON \
    -DGGML_VULKAN_PREGEN_SHADERS="$GPU_DIR/kit/shaders" \
    -DVulkan_INCLUDE_DIR="$GPU_DIR/kit/vulkan-headers/include" \
    -DVulkan_LIBRARY="$GPU_DIR/kit/moltenvk/libMoltenVK.dylib" \
    -DVulkan_GLSLC_EXECUTABLE=/usr/bin/false \
    -DCMAKE_PREFIX_PATH="$GPU_DIR/kit/spirv-headers" \
    -DCMAKE_BUILD_RPATH="$GPU_DIR/kit/moltenvk" \
    -DLLAMA_BUILD_TESTS=ON -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=ON -DLLAMA_OPENSSL=OFF \
    > build-config.log 2>&1 || { tail -n 30 build-config.log | tee -a "$REPORT"; die "configure failed (see build-config.log)"; }
  echo "  compiling with $THREADS threads; this takes about 5-10 minutes (log: $GPU_DIR/build.log)"
  cmake --build build --config Release -j "$THREADS" \
    --target llama-server llama-bench llama-perplexity test-backend-ops test-llama-archs > build.log 2>&1 \
    || { tail -n 40 build.log | tee -a "$REPORT"; die "build failed (see build.log)"; }
  touch build/.built
else
  note "  already built"
fi

# ---------------------------------------------------------------- 4. GPU visible + correctness tests
say "Checking that the GPU is visible"
"$BIN/llama-server" --list-devices > devices.log 2>&1 || true
grep -a -E 'Vulkan|ggml_vulkan|Available' devices.log | tee -a "$REPORT" || true
grep -a -q 'Vulkan0' devices.log || die "the Vulkan build cannot see a GPU. See devices.log."

say "GPU correctness tests (each result is compared with the CPU)"
run tests-matmul    "$BIN/test-backend-ops" -b Vulkan0 -o MUL_MAT_ID,MUL_MAT -p 'type_a=(nvfp4|q8_0|bf16|f32|f16)'
run tests-other-ops "$BIN/test-backend-ops" -b Vulkan0 -o SOFT_MAX,SSM_CONV,GET_ROWS,RMS_NORM,CONCAT,FILL,CLAMP,SCALE,SUM_ROWS,LOG,SQRT,SQR,PAD,CPY,CONT,MUL,ADD,SUB,DIV,REPEAT,SIGMOID,TANH,SILU,SWIGLU,ADD_ID,SET_ROWS
run tests-inkling2  "$BIN/test-llama-archs" -a '^inkling2$' -b Vulkan0

# ---------------------------------------------------------------- 5. real model: GPU vs CPU
if server_running; then
  say "The model is still running from run.sh. Stop it now: press Ctrl-C in its Terminal window. Waiting..."
  while server_running; do sleep 3; done
  note "  stopped, continuing"
fi

say "Probing this Mac: memory bandwidth and CPU kernel speeds at this model's exact matrix shapes"
if cc -O3 -march=native -pthread kit/tools/membw.c -o membw > membw-build.log 2>&1; then
  ./membw "$THREADS" | sed 's/^/  /' | tee -a "$REPORT" || true
else
  note "  could not build the bandwidth probe (see membw-build.log)"
fi
"$BIN/test-backend-ops" perf -b CPU -o MUL_MAT,MUL_MAT_ID -p 'm=(3072|1024|2304|201024|64),n=(1|512),k=(2304|3072|1152|4608|64),' > perf-cpu.log 2>&1 || true
perl -pe 's/\e\[[0-9;]*m//g' perf-cpu.log | grep -a -E '^ +MUL_MAT' \
  | sed -E 's/,(type_b|bs|nr|per|k_v|o|m_v|ids_offset|skip|src_overlap|pad|offset_a)=[^,)]*(\]|,[0-9]+\])*//g; s/ {2,}/ /g' \
  | sed 's/^/  /' | tee -a "$REPORT" || true
note "  the same shapes on the GPU ('not supported' means the GPU cannot run that one, for example a buffer limit):"
"$BIN/test-backend-ops" perf -b Vulkan0 -o MUL_MAT,MUL_MAT_ID -p 'm=(3072|1024|2304|201024|64),n=(1|8|512),k=(2304|3072|1152|4608|64),' > perf-gpu.log 2>&1 || true
perl -pe 's/\e\[[0-9;]*m//g' perf-gpu.log | grep -a -E '^ +MUL_MAT' \
  | sed -E 's/,(type_b|bs|nr|per|k_v|o|m_v|ids_offset|skip|src_overlap|pad|offset_a)=[^,)]*(\]|,[0-9]+\])*//g; s/ {2,}/ /g' \
  | sed 's/^/  /' | tee -a "$REPORT" || true
grep -a -E 'ggml_vulkan: [0-9]+ =' perf-gpu.log | head -1 | sed 's/^/  /' | tee -a "$REPORT" || true

say "Profiling the new build on the CPU (where each token's time goes)"
GGML_CPU_PROFILE=1 "$BIN/llama-bench" -m "$MODEL" -t "$THREADS" -dev none -ngl 0 -p 0 -n 32 -r 1 > /dev/null 2> profile-decode.log || true
note "  writing tokens (decode):"
grep -a -A40 'by op and weight type' profile-decode.log | sed 's/^/  /' | tee -a "$REPORT" || true
GGML_CPU_PROFILE=1 "$BIN/llama-bench" -m "$MODEL" -t "$THREADS" -dev none -ngl 0 -p 256 -n 0 -r 1 > /dev/null 2> profile-prompt.log || true
note "  reading a 256-token prompt:"
grep -a -A30 'by op and weight type' profile-prompt.log | sed 's/^/  /' | tee -a "$REPORT" || true
note "  (full tables in profile-decode.log and profile-prompt.log)"

say "Comparing the new build with the original CPU runtime on the real model (KL divergence over 1,024 tokens)"
PPL_ARGS="-m $MODEL -f $GPU_DIR/src/README.md -c 512 --chunks 2 -t $THREADS --fit off"
kld_line() { grep -a -E 'Mean +KLD|Same top p|99\.0% +KLD|Maximum KLD' "$1" | sed 's/^/    /' | tee -a "$REPORT" || true; }
mean_kld() { grep -a -E 'Mean +KLD' "$1" | head -1 | awk '{print $3}'; }
if [ ! -s kld-base.bin ]; then
  note "  reference: the original CPU runtime you use now (about 3-8 minutes, most of it loading the model the first time)"
  # shellcheck disable=SC2086
  "$ROOT/runtime/llama-perplexity" $PPL_ARGS --kl-divergence-base kld-base.bin > ppl-reference.log 2>&1 \
    || { tail -n 20 ppl-reference.log | tee -a "$REPORT"; die "reference run failed (see ppl-reference.log)"; }
fi
for cfg in cpu offload hostexp cache; do
  case "$cfg" in
    cpu)     extra="-dev none";          label="new build, CPU only (faster kernels). The test Mac gave mean KLD 0.0042 +- 0.0028, same top token 99.0%: this looped MoE model amplifies rounding, and the unchanged code built for another CPU differs by 0.0015" ;;
    offload) extra="-ngl 0";             label="new build, GPU for big batches only, all weights in RAM (-ngl 0)" ;;
    hostexp) extra="-ngl 99 -ncmoe 99";  label="new build, GPU holds attention and output, experts in RAM (-ngl 99 -ncmoe 99)" ;;
    cache)   extra="-ngl 99 -ncmoe 99 -b 8 -ub 8 --moe-cache-mib 1024 --moe-cache-cpu-share 0.9"
             label="new build, as above plus a 1 GiB GPU cache of recently used experts (8 tokens at a time, as when writing)" ;;
  esac
  note "  $label"
  # shellcheck disable=SC2086
  if "$BIN/llama-perplexity" $PPL_ARGS $extra --kl-divergence-base kld-base.bin --kl-divergence > "ppl-$cfg.log" 2>&1; then
    kld_line "ppl-$cfg.log"
    k="$(mean_kld "ppl-$cfg.log")"
    if [ "$cfg" != cpu ] && [ -n "$k" ] && awk -v k="$k" 'BEGIN { exit !(k > 0.05) }'; then
      note "    mean KLD is high; retrying with MoltenVK fast math off"
      # shellcheck disable=SC2086
      MVK_CONFIG_FAST_MATH_ENABLED=0 "$BIN/llama-perplexity" $PPL_ARGS $extra --kl-divergence-base kld-base.bin --kl-divergence > "ppl-$cfg-nofastmath.log" 2>&1 || true
      kld_line "ppl-$cfg-nofastmath.log"
    fi
  else
    note "    run failed; last lines:"
    tail -n 15 "ppl-$cfg.log" | sed 's/^/    /' | tee -a "$REPORT"
  fi
done

# ---------------------------------------------------------------- 6. benchmarks
say "Benchmarks (pp = reading a prompt of that many tokens, tg = writing 32 tokens; numbers are tokens per second)"
BENCH_ARGS="-m $MODEL -t $THREADS -r 1"
note "  CPU, the original runtime you use now:"
# shellcheck disable=SC2086
"$ROOT/runtime/llama-bench" $BENCH_ARGS -p 512 -n 32 2>/dev/null | grep '^|' | tee -a "$REPORT" || note "    failed"
note "  CPU, new build with the faster NVFP4 kernels:"
# shellcheck disable=SC2086
"$BIN/llama-bench" $BENCH_ARGS -dev none -ngl 0 -p 32,64,128,512 -n 32 2>/dev/null | grep '^|' | tee -a "$REPORT" || note "    failed"
note "  GPU for big batches only (-ngl 0):"
# shellcheck disable=SC2086
"$BIN/llama-bench" $BENCH_ARGS -ngl 0 -p 32,64,128,512,2048 -n 32 -ub 512,2048 2>/dev/null | grep '^|' | tee -a "$REPORT" || note "    failed"
note "  GPU holds attention and output, experts in RAM (-ngl 99 -ncmoe 99):"
# shellcheck disable=SC2086
"$BIN/llama-bench" $BENCH_ARGS -ngl 99 -ncmoe 99 -p 512,2048 -n 32 -ub 512,2048 2>/dev/null | grep '^|' | tee -a "$REPORT" || note "    failed"
note "  same, writing 32 tokens after 8,192 tokens of conversation (how much a long chat slows writing):"
# shellcheck disable=SC2086
"$BIN/llama-bench" $BENCH_ARGS -ngl 99 -ncmoe 99 -p 0 -n 32 -d 8192 -ub 2048 2>/dev/null | grep '^|' | tee -a "$REPORT" || note "    failed"
note "  same, writing 128 tokens, with and without a GPU cache of recently used experts (--moe-cache-mib, --moe-cache-cpu-share):"
# shellcheck disable=SC2086
"$BIN/llama-bench" $BENCH_ARGS -ngl 99 -ncmoe 99 -p 0 -n 128 2>/dev/null | grep '^|' | tee -a "$REPORT" || note "    failed"
for mc in 1024:0.5 1024:0.9 1536:0.9; do
  note "    cache ${mc%%:*} MiB, CPU share of misses ${mc##*:}:"
  # shellcheck disable=SC2086
  LLAMA_BENCH_MOE_CACHE_MIB="${mc%%:*}" LLAMA_BENCH_MOE_CACHE_CPU_SHARE="${mc##*:}" "$BIN/llama-bench" $BENCH_ARGS -v -ngl 99 -ncmoe 99 -p 0 -n 128 \
    2> "moe-cache-${mc%%:*}-${mc##*:}.log" | grep '^|' | tee -a "$REPORT" \
    || { note "    failed; last lines:"; grep -a -v '^llama_graph_n_input' "moe-cache-${mc%%:*}-${mc##*:}.log" | tail -n 3 | sed 's/^/    /' | tee -a "$REPORT"; }
  grep -a -E 'llama_moe_cache: ubatch|MoE cache size|slots \(|later visits' "moe-cache-${mc%%:*}-${mc##*:}.log" | sed -E 's/^[0-9.]+ [A-Z] //; s/^/      /' | tee -a "$REPORT" || true
done
note "  same, plus the experts of looped layer 6 in GPU memory (layer 6 runs 3 times per token):"
# shellcheck disable=SC2086
"$BIN/llama-bench" $BENCH_ARGS -ngl 99 -ncmoe 99 -ot 'blk\.6\.ffn_(gate_up|down)_exps=Vulkan0' -p 0 -n 32 2> ot-layer6.log | grep '^|' | tee -a "$REPORT" \
  || { note "    failed (probably not enough GPU memory); last lines:"; tail -n 3 ot-layer6.log | sed 's/^/    /' | tee -a "$REPORT"; }

say "CPU tuning (new build): thread count, spin-wait between steps, and 2 MiB superpages for the weights"
note "  threads x poll (writing 32 tokens):"
"$BIN/llama-bench" -m "$MODEL" -r 1 -dev none -ngl 0 -p 0 -n 32 -t 3,4 --poll 0,50,100 2>/dev/null | grep '^|' | tee -a "$REPORT" || note "    failed"
note "  weights read into RAM, normal 4 KiB pages:"
# shellcheck disable=SC2086
"$BIN/llama-bench" $BENCH_ARGS -dev none -ngl 0 -lm none -p 0 -n 32 -r 2 2>/dev/null | grep '^|' | tee -a "$REPORT" || note "    failed"
note "  weights read into RAM, 2 MiB superpages (GGML_SUPERPAGES=1):"
# shellcheck disable=SC2086
GGML_SUPERPAGES=1 "$BIN/llama-bench" $BENCH_ARGS -dev none -ngl 0 -lm none -p 0 -n 32 -r 2 2> superpages.log | grep '^|' | tee -a "$REPORT" || note "    failed"
grep -a -i 'superpage' superpages.log | head -3 | sed 's/^/    /' | tee -a "$REPORT" || true

say "Finished. Full report: $REPORT"
note "Start the model with: bash $ROOT/run.sh. It now uses this build in hybrid mode (RUNTIME=original for the downloaded one)."
note "The benchmarks above use the original model and plain settings; run.sh's settings and the lean model (README) are faster."
