#!/bin/bash
# Inkling 2 Mini on an Intel Mac (CPU only).
#
#   bash ~/inkling-2-mini/setup.sh
#
# 1. Profiles this Mac and writes profile.txt
# 2. Downloads Unsloth's llama.cpp build that supports Inkling 2 (Intel macOS, CPU), checksum-verified
# 3. Downloads the GGUF model and the vision projector from Hugging Face, checksum-verified
# 4. Starts the model with run.sh (chat UI at http://127.0.0.1:8080)
#
# Safe to re-run: downloads resume where they stopped and finished files are skipped.
# Choose another quant with, for example:  QUANT=UD-Q8_K_XL bash ~/inkling-2-mini/setup.sh
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

LLAMA_TAG="b12588-mix-c0c3de8"
LLAMA_URL="https://github.com/unslothai/llama.cpp/releases/download/${LLAMA_TAG}/llama-${LLAMA_TAG}-bin-macos-x64.tar.gz"
LLAMA_SIZE=12443952
LLAMA_SHA256="142c45991da6361f49855e31fc379a71a04f2d6426ad55753914a0defa6f94ec"

HF_BASE="https://huggingface.co/unsloth/Inkling-2-Mini-GGUF/resolve/main"
MMPROJ_FILE="mmproj-F16.gguf"
MMPROJ_SIZE=639348160
MMPROJ_SHA256="3bff75ffeb2d6e0371ba7bd42e30d26a7d98aea681fa44b03b5a20891cfa2c5f"

say() { printf '\n==> %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
fsize() { if [ -f "$1" ]; then stat -f%z "$1"; else echo 0; fi; }

# fetch URL DEST SIZE SHA256 : resumable download, then size and checksum check
fetch() {
  local url="$1" dest="$2" size="$3" sha="$4" tries=0
  if [ "$(fsize "$dest")" = "$size" ]; then
    echo "  already downloaded: $(basename "$dest")"
    return 0
  fi
  echo "  downloading $(basename "$dest") ($(( size / 1000000 )) MB)"
  until [ "$(fsize "$dest.part")" = "$size" ]; do
    tries=$(( tries + 1 ))
    [ "$tries" -le 5 ] || die "download of $(basename "$dest") kept failing. Run the script again to resume."
    curl -fL --retry 5 --retry-delay 5 -C - -o "$dest.part" "$url" || sleep 5
  done
  echo "  verifying checksum of $(basename "$dest")"
  if [ "$(shasum -a 256 "$dest.part" | awk '{print $1}')" != "$sha" ]; then
    rm -f "$dest.part"
    die "checksum mismatch for $(basename "$dest"). The partial file was deleted; run the script again."
  fi
  mv "$dest.part" "$dest"
}

# ---------------------------------------------------------------- 1. profile
say "Profiling this Mac (saved to $DIR/profile.txt)"
RAM_GB=$(( $(sysctl -n hw.memsize) / 1073741824 ))
{
  echo "Machine profile for Inkling 2 Mini - $(date)"
  echo
  echo "Model identifier : $(sysctl -n hw.model)"
  echo "CPU              : $(sysctl -n machdep.cpu.brand_string)"
  echo "Cores            : $(sysctl -n hw.physicalcpu) physical, $(sysctl -n hw.logicalcpu) logical"
  echo "RAM              : ${RAM_GB} GB"
  echo "Architecture     : $(uname -m)"
  echo "CPU features     : $(sysctl -n machdep.cpu.features 2>/dev/null) $(sysctl -n machdep.cpu.leaf7_features 2>/dev/null)"
  echo
  sw_vers
  echo
  echo "Free disk space where the model will live:"
  df -h "$DIR" | tail -1
  diskutil info / 2>/dev/null | grep -E 'Device / Media Name|Solid State|Fusion|Protocol' || true
  echo
  memory_pressure 2>/dev/null | tail -1 || true
  echo
  system_profiler SPHardwareDataType SPDisplaysDataType SPMemoryDataType 2>/dev/null \
    | grep -v -i -E 'serial|uuid|udid|^[[:space:]]*$' || true
  echo
  echo "Tools:"
  for t in curl shasum tar git cmake python3 brew ollama; do
    printf '  %-8s %s\n' "$t" "$(command -v "$t" 2>/dev/null || echo 'not found')"
  done
} > profile.txt 2>&1
sed -n '1,12p' profile.txt

[ "$(uname -m)" = "x86_64" ] || die "This script is for Intel Macs. On Apple silicon, use Unsloth's macos-arm64 build instead."
LEAF7="$(sysctl -n machdep.cpu.leaf7_features 2>/dev/null || true)"
case " $LEAF7 " in
  *" AVX2 "*) ;;
  *) die "This CPU does not report AVX2, which the prebuilt runtime needs." ;;
esac

# ---------------------------------------------------------------- 2. pick a quant
if [ -z "${QUANT:-}" ]; then
  if   [ "$RAM_GB" -ge 28 ]; then QUANT="UD-Q4_K_XL"
  elif [ "$RAM_GB" -ge 20 ]; then QUANT="UD-IQ3_XXS"
  elif [ "$RAM_GB" -ge 14 ]; then QUANT="UD-Q2_K_XL"
  else die "Only ${RAM_GB} GB of RAM. Inkling 2 Mini needs at least about 14 GB free for its smallest useful quant."
  fi
fi
case "$QUANT" in
  UD-Q4_K_XL) MODEL_SIZE=17629759456; MODEL_SHA256="e62d463c135ffe283df8d94b279a96ca145ac128b52ce854478613045bf4de15" ;;
  UD-Q8_K_XL) MODEL_SIZE=22867451616; MODEL_SHA256="dfb04bf37bee457f98800989dedf93ec442ede8636dbea9433992f1e527e9a41" ;;
  UD-IQ3_XXS) MODEL_SIZE=11663309504; MODEL_SHA256="bd7ef0865adf119b5183e45e741c629bafa649769b33b5ebf689bb4bcc4690d6" ;;
  UD-Q2_K_XL) MODEL_SIZE=9138715328;  MODEL_SHA256="20292e8142b69535ca88a5d04439d0fdeb4dc698d44c002dca706dcf92901441" ;;
  *) die "Unknown QUANT '$QUANT'. Use UD-Q4_K_XL, UD-Q8_K_XL, UD-IQ3_XXS or UD-Q2_K_XL." ;;
esac
MODEL_FILE="Inkling-2-Mini-${QUANT}.gguf"
say "Using ${QUANT} ($(( MODEL_SIZE / 1000000000 )) GB) for ${RAM_GB} GB of RAM"

mkdir -p models
have=$(( $(fsize "models/$MODEL_FILE") + $(fsize "models/$MODEL_FILE.part") + $(fsize "models/$MMPROJ_FILE") + $(fsize "models/$MMPROJ_FILE.part") ))
need=$(( MODEL_SIZE + MMPROJ_SIZE + LLAMA_SIZE * 4 + 2000000000 - have ))
avail=$(( $(df -k "$DIR" | awk 'NR==2 {print $4}') * 1024 ))
[ "$avail" -ge "$need" ] || die "Not enough disk space: about $(( need / 1000000000 )) GB needed, $(( avail / 1000000000 )) GB free."

# ---------------------------------------------------------------- 3. runtime
say "Getting the llama.cpp runtime with Inkling 2 support (Unsloth build ${LLAMA_TAG}, Intel CPU)"
if [ ! -x runtime/llama-server ]; then
  fetch "$LLAMA_URL" "llama-macos-x64.tar.gz" "$LLAMA_SIZE" "$LLAMA_SHA256"
  rm -rf runtime && mkdir -p runtime
  tar -xzf llama-macos-x64.tar.gz -C runtime --strip-components=1
  rm -f llama-macos-x64.tar.gz
else
  echo "  already installed: runtime/llama-server"
fi
runtime/llama-server --version >/dev/null 2>&1 \
  || die "runtime/llama-server would not start on this Mac. Output: $(runtime/llama-server --version 2>&1 | tail -3)"
echo "  $(runtime/llama-server --version 2>&1 | grep -i -m1 version || true)"

# ---------------------------------------------------------------- 4. model
say "Downloading the model from Hugging Face (unsloth/Inkling-2-Mini-GGUF)"
fetch "$HF_BASE/$MODEL_FILE"  "models/$MODEL_FILE"  "$MODEL_SIZE"  "$MODEL_SHA256"
fetch "$HF_BASE/$MMPROJ_FILE" "models/$MMPROJ_FILE" "$MMPROJ_SIZE" "$MMPROJ_SHA256"
echo "$QUANT" > models/QUANT

say "Setup finished. Starting Inkling 2 Mini."
exec bash "$DIR/run.sh"
