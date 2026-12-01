#!/bin/bash
# usage: build.sh FOLDER      (FOLDER holds src/; builds FOLDER/build, a Vulkan build like the live one, configured on first use)
# Run it through the lock: AGENT=you $HOME/inkling-2-mini/hunt6/shared/run-locked.sh 1200 bash $HOME/inkling-2-mini/hunt6/shared/build.sh $PWD
# (screen.sh and judge.sh do that for you). Log: FOLDER/build.log.
F=${1:?folder}; K=$HOME/inkling-2-mini/gpu/kit; cd "$F" || exit 1
if [ ! -f build/CMakeCache.txt ]; then
  cmake -S src -B build -DCMAKE_BUILD_TYPE=Release -DGGML_METAL=OFF -DGGML_VULKAN=ON -DGGML_NATIVE=ON \
    -DGGML_VULKAN_PREGEN_SHADERS="$K/shaders" -DVulkan_INCLUDE_DIR="$K/vulkan-headers/include" \
    -DVulkan_LIBRARY="$K/moltenvk/libMoltenVK.dylib" -DVulkan_GLSLC_EXECUTABLE=/usr/bin/false \
    -DCMAKE_PREFIX_PATH="$K/spirv-headers" -DCMAKE_BUILD_RPATH="$K/moltenvk" \
    -DLLAMA_BUILD_TESTS=ON -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=ON -DLLAMA_OPENSSL=OFF > build-config.log 2>&1 \
    || { echo "configure failed (see $F/build-config.log)"; tail -5 build-config.log; exit 1; }
fi
cmake --build build --config Release -j 4 --target llama-server llama-bench llama-perplexity test-backend-ops > build.log 2>&1
rc=$?; [ $rc = 0 ] && echo "build ok" || { echo "build FAILED (see $F/build.log)"; grep -E "error" build.log | head -15; }
exit $rc
