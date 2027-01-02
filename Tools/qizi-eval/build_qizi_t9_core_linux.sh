#!/usr/bin/env bash
# Build QiziT9Core (Release) + qizi_dict_compiler + qizi_t9_core_bridge for qizi-eval,
# and optionally build PR-5 dual-layer .qdict binaries into Tools/qizi-eval/.cache/.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
CACHE_DIR="${QIZI_T9_CACHE_DIR:-${SCRIPT_DIR}/.cache}"
BUILD_DIR="${CACHE_DIR}/build-qizi-t9-core"
BRIDGE_BIN="${BUILD_DIR}/qizi_t9_core_bridge"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"

mkdir -p "${CACHE_DIR}"

echo "==> [qizi-t9-core] Configuring & building QiziT9Core (Release) in ${BUILD_DIR}..."
cmake -S "${REPO_ROOT}/Core/QiziT9Core" -B "${BUILD_DIR}" -DCMAKE_BUILD_TYPE=Release
cmake --build "${BUILD_DIR}" -j"${JOBS}"

echo "==> [qizi-t9-core] Compiling qizi_t9_core_bridge -> ${BRIDGE_BIN}..."
CXX_BIN="${CXX:-g++}"
"${CXX_BIN}" -O3 -std=c++17 -Wall -Wextra -Wpedantic -Werror \
  -I"${REPO_ROOT}/Core/QiziT9Core/include" \
  "${SCRIPT_DIR}/cpp/qizi_t9_core_bridge.cpp" \
  "${BUILD_DIR}/libqizi_t9_core.a" \
  "${BUILD_DIR}/libqizi_kenlm.a" \
  -lpthread \
  -o "${BRIDGE_BIN}"

echo "==> [qizi-t9-core] Bridge ready: ${BRIDGE_BIN}"
