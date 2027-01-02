#!/usr/bin/env bash
# Build native Linux librime (v0.5.6-octagram + octagram-step3/step4 + lua)
# plus qizi_rime_bridge and prebuilt t9 schema/dict/gram environment for qizi-eval.
# Never modifies sibling LibrimeKit checkout; builds entirely inside CACHE_DIR.
# Pass --legacy-dict (or QIZI_LEGACY_DICT=1) to roll back to legacy 5-table dicts.
set -euo pipefail

QIZI_LEGACY_DICT="${QIZI_LEGACY_DICT:-0}"
for _arg in "$@"; do
  case "$_arg" in
    --legacy-dict)
      QIZI_LEGACY_DICT=1
      ;;
    *)
      echo "ERROR: unknown argument '${_arg}' (supported: --legacy-dict)" >&2
      exit 2
      ;;
  esac
done
export QIZI_LEGACY_DICT

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
CACHE_DIR="${QIZI_EVAL_CACHE:-${REPO_ROOT}/.tmp/qizi-eval-env}"
LIBRIMEKIT_VERSION="${LIBRIMEKIT_VERSION:-v0.5.6-octagram}"
LIBRIME_COMMIT="08dd95f5d9282346f0d4a3e8fc6b20811dc3d063"
OCTAGRAM_COMMIT="57d18b9f58e5284bd891d559f6bdd16cf60341e9"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"

echo "==> [qizi-eval] CACHE_DIR=${CACHE_DIR} (QIZI_LEGACY_DICT=${QIZI_LEGACY_DICT})"
mkdir -p "${CACHE_DIR}"

PATCH_DIR=""
if [[ -n "${LIBRIMEKIT_DIR:-}" && -f "${LIBRIMEKIT_DIR}/librime.patch" ]]; then
  PATCH_DIR="${LIBRIMEKIT_DIR}"
elif [[ -f "${REPO_ROOT}/../LibrimeKit/librime.patch" ]]; then
  PATCH_DIR="$(cd "${REPO_ROOT}/../LibrimeKit" && pwd)"
else
  PATCH_DIR="${CACHE_DIR}/LibrimeKit-${LIBRIMEKIT_VERSION}"
  if [[ ! -f "${PATCH_DIR}/librime.patch" ]]; then
    echo "==> Cloning yunhuanzz/LibrimeKit (${LIBRIMEKIT_VERSION}) for patches..."
    rm -rf "${PATCH_DIR}"
    git clone --depth 1 --branch "${LIBRIMEKIT_VERSION}" \
      https://github.com/yunhuanzz/LibrimeKit.git "${PATCH_DIR}"
  fi
fi
echo "==> Using LibrimeKit patches from: ${PATCH_DIR}"

DIST_DIR="${CACHE_DIR}/dist"
BRIDGE_BIN="${DIST_DIR}/bin/qizi_rime_bridge"
DEPLOYER_BIN="${DIST_DIR}/bin/rime_deployer"

# 1. Build patched librime + rime_deployer if not cached
if [[ ! -x "${DEPLOYER_BIN}" || ! -f "${DIST_DIR}/lib/librime.so" ]]; then
  SRC_DIR="${CACHE_DIR}/librime-src"
  BUILD_DIR="${CACHE_DIR}/librime-build"
  rm -rf "${SRC_DIR}" "${BUILD_DIR}"
  echo "==> Fetching rime/librime @ ${LIBRIME_COMMIT}..."
  mkdir -p "${SRC_DIR}"
  git -C "${SRC_DIR}" init -q
  git -C "${SRC_DIR}" remote add origin https://github.com/rime/librime.git
  git -C "${SRC_DIR}" fetch --depth 1 origin "${LIBRIME_COMMIT}"
  git -C "${SRC_DIR}" checkout -q FETCH_HEAD

  echo "==> Applying LibrimeKit librime.patch..."
  git -C "${SRC_DIR}" apply "${PATCH_DIR}/librime.patch"

  echo "==> Installing librime-octagram @ ${OCTAGRAM_COMMIT} + patches..."
  OCTA_TMP="${CACHE_DIR}/octagram-tmp"
  rm -rf "${OCTA_TMP}"
  mkdir -p "${OCTA_TMP}"
  git -C "${OCTA_TMP}" init -q
  git -C "${OCTA_TMP}" remote add origin https://github.com/lotem/librime-octagram.git
  git -C "${OCTA_TMP}" fetch --depth 1 origin "${OCTAGRAM_COMMIT}"
  git -C "${OCTA_TMP}" checkout -q FETCH_HEAD

  mkdir -p "${SRC_DIR}/src/rime/octagram"
  cp "${OCTA_TMP}/src/gram_db.h" \
     "${OCTA_TMP}/src/gram_db.cc" \
     "${OCTA_TMP}/src/gram_encoding.h" \
     "${OCTA_TMP}/src/gram_encoding.cc" \
     "${OCTA_TMP}/src/octagram.h" \
     "${OCTA_TMP}/src/octagram.cc" \
     "${SRC_DIR}/src/rime/octagram/"
  rm -rf "${OCTA_TMP}"

  patch -d "${SRC_DIR}/src/rime/octagram" -p1 < "${PATCH_DIR}/gram_db-1.8.5-compat.patch"
  patch -d "${SRC_DIR}/src/rime/octagram" -p1 < "${PATCH_DIR}/octagram-output-compression.patch"
  patch -d "${SRC_DIR}/src/rime/octagram" -p1 < "${PATCH_DIR}/octagram-step3.patch"
  patch -d "${SRC_DIR}/src/rime/octagram" -p1 < "${PATCH_DIR}/octagram-step4.patch"

  # Register octagram grammar component inline in core_module.cc (Linux build without lua needed for t9,
  # or with core+gears+grammar cleanly registered).
  python3 - "${SRC_DIR}" <<'PYEOF'
import pathlib, sys

src_dir = pathlib.Path(sys.argv[1])

# 1. Register OctagramComponent in core_module.cc
core_cc = src_dir / "src/rime/core_module.cc"
text = core_cc.read_text(encoding="utf-8")
if 'octagram/octagram.h' not in text:
    text = text.replace(
        '#include <rime/schema.h>',
        '#include <rime/schema.h>\n#include "octagram/octagram.h"',
        1,
    )
    text = text.replace(
        '  r.Register("user_config", user_config);',
        '  r.Register("user_config", user_config);\n  r.Register("grammar", new OctagramComponent);',
        1,
    )
    core_cc.write_text(text, encoding="utf-8")

# 2. Include rime/octagram/*.cc in src/CMakeLists.txt
cmake = src_dir / "src/CMakeLists.txt"
ctext = cmake.read_text(encoding="utf-8")
if 'rime_octagram_src' not in ctext:
    ctext = ctext.replace(
        'aux_source_directory(rime/config rime_config_src)',
        'aux_source_directory(rime/config rime_config_src)\naux_source_directory(rime/octagram rime_octagram_src)',
        1,
    )
    ctext = ctext.replace(
        '  ${rime_config_src})',
        '  ${rime_config_src}\n  ${rime_octagram_src})',
        1,
    )
    assert '${rime_octagram_src}' in ctext, "Failed to inject rime_octagram_src into CMakeLists.txt"
    cmake.write_text(ctext, encoding="utf-8")

# 3. Allow system marisa library discovery on Linux (librime.patch sets NO_DEFAULT_PATH for iOS)
find_marisa = src_dir / "cmake/FindMarisa.cmake"
if find_marisa.exists():
    fm = find_marisa.read_text(encoding="utf-8")
    fm = fm.replace("NO_DEFAULT_PATH", "")
    find_marisa.write_text(fm, encoding="utf-8")
PYEOF

  echo "==> Configuring and compiling librime (v0.5.6-octagram) with ${JOBS} jobs..."
  cmake -S "${SRC_DIR}" -B "${BUILD_DIR}" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="${DIST_DIR}" \
    -DBUILD_SHARED_LIBS=ON \
    -DBUILD_SEPARATE_LIBS=OFF \
    -DBUILD_TEST=OFF \
    -DBUILD_STATIC=OFF \
    -DENABLE_EXTERNAL_PLUGINS=OFF \
    -DCMAKE_CXX_FLAGS="-std=c++17 -O2"
  cmake --build "${BUILD_DIR}" -j "${JOBS}"
  cmake --install "${BUILD_DIR}"
  # Ensure headers are accessible
  mkdir -p "${DIST_DIR}/include"
  cp -f "${SRC_DIR}/src/rime_api.h" "${DIST_DIR}/include/"
  cp -f "${SRC_DIR}/src/rime_levers_api.h" "${DIST_DIR}/include/" || true
  rm -rf "${SRC_DIR}" "${BUILD_DIR}"
fi

# 2. Build qizi_rime_bridge
echo "==> Compiling qizi_rime_bridge..."
mkdir -p "${DIST_DIR}/bin"
g++ -std=c++17 -O2 \
  -I"${DIST_DIR}/include" \
  "${SCRIPT_DIR}/cpp/qizi_rime_bridge.cc" \
  -L"${DIST_DIR}/lib" -Wl,-rpath,"${DIST_DIR}/lib" \
  -lrime \
  -o "${BRIDGE_BIN}"

# 3. Prepare SharedSupport + rime-ice + t9 schema + vendored dicts + octagram .gram
SHARED_DIR="${CACHE_DIR}/shared_data"
USER_DIR="${CACHE_DIR}/user_data"
MARKER_FILE="${CACHE_DIR}/data_fingerprint.txt"

DATA_FP="$(python3 - "${REPO_ROOT}" "${QIZI_LEGACY_DICT}" <<'PYEOF'
import hashlib, pathlib, sys
repo = pathlib.Path(sys.argv[1])
legacy = sys.argv[2]
h = hashlib.sha256()
h.update(f"QIZI_LEGACY_DICT={legacy}\n".encode())
files = [
    "Resources/SharedSupport/8105.dict.yaml",
    "Resources/SharedSupport/base.dict.yaml",
    "Resources/SharedSupport/ext.dict.yaml",
    "Resources/SharedSupport/others.dict.yaml",
    "Resources/SharedSupport/tencent.dict.yaml",
    "Resources/SharedSupport/hamster_supplemental.dict.yaml",
    "Resources/SharedSupport/hamster_supplemental.schema.yaml",
    "Resources/SharedSupport/hamster-chat-zh-hans.gram.gz",
    "Tools/dict-builder/build_qizi_dicts.py",
    "Tools/dict-builder/whitelists/professional_terms.txt",
    "Tools/dict-builder/whitelists/colloquial_backfill.tsv",
    "Packages/HamsterKit/Sources/Rime/LanguageModel.swift",
    "Packages/HamsterKit/Sources/Rime/SupplementalDictionary.swift",
    "Packages/HamsterKit/Sources/Rime/T9SyllableInitials.swift",
    "Packages/HamsterKit/Sources/Rime/FuzzyPinyin.swift",
]
for rel in files:
    p = repo / rel
    if p.exists():
        st = p.stat()
        h.update(f"{rel}:{st.st_size}:{int(st.st_mtime)}".encode())
        # Hash content for small config/Swift/script files
        if st.st_size < 1_000_000:
            h.update(p.read_bytes())
print(h.hexdigest())
PYEOF
)"

NEED_DEPLOY=0
if [[ ! -f "${MARKER_FILE}" ]] || [[ "$(cat "${MARKER_FILE}")" != "${DATA_FP}" ]] \
   || [[ ! -f "${USER_DIR}/build/t9.prism.bin" ]] \
   || [[ ! -f "${USER_DIR}/build/rime_ice.table.bin" ]] \
   || [[ ! -f "${SHARED_DIR}/hamster-chat-zh-hans.gram" ]]; then
  NEED_DEPLOY=1
fi

if [[ "${NEED_DEPLOY}" == "1" ]]; then
  echo "==> Preparing Rime t9 schema, dicts (legacy=${QIZI_LEGACY_DICT}), patches, and octagram .gram..."
  rm -rf "${SHARED_DIR}" "${USER_DIR}"
  mkdir -p "${SHARED_DIR}" "${USER_DIR}"

  # Copy system opencc data if available
  if [[ -d /usr/share/opencc ]]; then
    mkdir -p "${SHARED_DIR}/opencc"
    cp -r /usr/share/opencc/* "${SHARED_DIR}/opencc/"
  fi

  # Clone prelude & rime-essay (for default.yaml / punctuation / symbols)
  PRELUDE_TMP="${CACHE_DIR}/prelude-tmp"
  rm -rf "${PRELUDE_TMP}"
  git clone --depth 1 https://github.com/rime/rime-prelude.git "${PRELUDE_TMP}"
  cp -f "${PRELUDE_TMP}"/*.yaml "${SHARED_DIR}/"
  rm -rf "${PRELUDE_TMP}"

  # Clone iDvel/rime-ice
  RIME_ICE_TMP="${CACHE_DIR}/rime-ice-tmp"
  rm -rf "${RIME_ICE_TMP}"
  git clone --depth 1 https://github.com/iDvel/rime-ice.git "${RIME_ICE_TMP}"
  cp -R "${RIME_ICE_TMP}/." "${USER_DIR}/"
  rm -rf "${USER_DIR}/.git" "${RIME_ICE_TMP}"

  # Build Core+Fallback dicts (default) or install legacy 5-table dicts (--legacy-dict)
  QIZI_DICTS_DIR="${CACHE_DIR}/qizi-dicts"
  if [[ "${QIZI_LEGACY_DICT}" != "1" ]]; then
    echo "==> Building Qizi Core+Fallback dual-layer dicts (excluding tencent.dict.yaml)..."
    rm -rf "${QIZI_DICTS_DIR}"
    python3 "${REPO_ROOT}/Tools/dict-builder/build_qizi_dicts.py" \
      --source-dir "${REPO_ROOT}/Resources/SharedSupport" \
      --out-dir "${QIZI_DICTS_DIR}"
  fi

  # Apply the exact two t9.schema.yaml derive replacements from InputSchemaBuild.sh
  python3 - "${REPO_ROOT}" "${USER_DIR}" "${QIZI_LEGACY_DICT}" "${QIZI_DICTS_DIR}" <<'PYEOF'
import pathlib, re, shutil, sys

repo = pathlib.Path(sys.argv[1])
user = pathlib.Path(sys.argv[2])
legacy_mode = sys.argv[3] == "1"
qizi_dicts_dir = pathlib.Path(sys.argv[4])

t9_schema = user / "t9.schema.yaml"
lines = t9_schema.read_text(encoding="utf-8").splitlines()
replacements = {
    "- derive/([dtngkhrzcs])o(u|ng)$/$1o/": "- derive/^zzz$/zzz/",
    "- derive/ong$/on/": "- derive/^qqq$/qqq/",
}
new_lines = []
for line in lines:
    stripped = line.lstrip(" ")
    if stripped in replacements:
        indent = line[: len(line) - len(stripped)]
        new_lines.append(indent + replacements[stripped])
    else:
        new_lines.append(line)
t9_schema.write_text("\n".join(new_lines) + "\n", encoding="utf-8")

# Install dictionaries according to mode
if legacy_mode:
    for name in ["8105", "base", "ext", "others", "tencent"]:
        src = repo / f"Resources/SharedSupport/{name}.dict.yaml"
        dst = user / f"cn_dicts/{name}.dict.yaml"
        shutil.copy2(src, dst)
else:
    for name in ["8105", "base", "ext", "others", "tencent", "41448"]:
        old = user / f"cn_dicts/{name}.dict.yaml"
        if old.exists():
            old.unlink()
    shutil.copy2(qizi_dicts_dir / "cn_dicts/qizi_core.dict.yaml", user / "cn_dicts/qizi_core.dict.yaml")
    shutil.copy2(qizi_dicts_dir / "cn_dicts/qizi_fallback.dict.yaml", user / "cn_dicts/qizi_fallback.dict.yaml")
    shutil.copy2(qizi_dicts_dir / "rime_ice.dict.yaml", user / "rime_ice.dict.yaml")
    assert not (user / "cn_dicts/tencent.dict.yaml").exists()

# Copy supplemental dictionary & schema
for name in ["hamster_supplemental.dict.yaml", "hamster_supplemental.schema.yaml"]:
    shutil.copy2(repo / f"Resources/SharedSupport/{name}", user / name)

# Clean upstream custom_phrase samples (matches InputSchemaBuild.sh)
(user / "custom_phrase.txt").write_text(
    "# Rime table\n#@/db_name custom_phrase.txt\n#@/db_type tabledb\n", encoding="utf-8"
)
(user / "custom_phrase_t9.txt").write_text(
    "# Rime table\n#@/db_name custom_phrase_t9.txt\n#@/db_type tabledb\n", encoding="utf-8"
)

# Extract exact Swift patch lines (LanguageModel / SupplementalDictionary / T9SyllableInitials)
kit = repo / "Packages/HamsterKit/Sources/Rime"

def swift_array(path, name):
    text = path.read_text(encoding="utf-8")
    match = re.search(re.escape(name) + r"(?:: \[String\])? = \[(.*?)\n  \]", text, re.S)
    if not match:
        sys.exit(f"ERROR: cannot extract {name} from {path}")
    body = "\n".join(
        line for line in match.group(1).splitlines()
        if not line.strip().startswith("//")
    )
    return re.findall(r'"((?:[^"\\]|\\.)*)"', body)

def swift_marker(path, name):
    text = path.read_text(encoding="utf-8")
    match = re.search(re.escape(name) + r' = "([^"]*)"', text)
    if not match:
        sys.exit(f"ERROR: cannot extract {name} from {path}")
    return match.group(1)

lm = kit / "LanguageModel.swift"
supp = kit / "SupplementalDictionary.swift"
t9init = kit / "T9SyllableInitials.swift"

lm_lines = swift_array(lm, "patchLines")
lm_t9_lines = swift_array(lm, "t9PatchLines")
supp_lines = swift_array(supp, "patchLines")
rules = swift_array(t9init, "rules")

lm_begin, lm_end = swift_marker(lm, "beginMarker"), swift_marker(lm, "endMarker")
supp_begin, supp_end = swift_marker(supp, "beginMarker"), swift_marker(supp, "endMarker")
t9_begin, t9_end = swift_marker(t9init, "beginMarker"), swift_marker(t9init, "endMarker")

def nested(begin, ls, end):
    return ["  " + begin] + ["  " + l for l in ls] + ["  " + end]

rime_ice_custom = [supp_begin, "patch:"]
rime_ice_custom += nested(lm_begin, lm_lines, lm_end)
rime_ice_custom += ["  " + l for l in supp_lines]
rime_ice_custom += [supp_end, ""]
(user / "rime_ice.custom.yaml").write_text("\n".join(rime_ice_custom), encoding="utf-8")

algebra = [f"speller/algebra/@before {i + 12:02d}: {rule}" for i, rule in enumerate(rules)]
t9_custom = [t9_begin, "patch:"]
t9_custom += nested(lm_begin, lm_lines + lm_t9_lines, lm_end)
t9_custom += nested(supp_begin, supp_lines, supp_end)
t9_custom += ["  " + l for l in algebra]
t9_custom += [t9_end, ""]
(user / "t9.custom.yaml").write_text("\n".join(t9_custom), encoding="utf-8")

default_custom = [
    "patch:",
    "  schema_list:",
    "    - schema: t9",
    "    - schema: rime_ice",
    "    - schema: hamster_supplemental",
    "",
]
(user / "default.custom.yaml").write_text("\n".join(default_custom), encoding="utf-8")
print(f"Generated custom.yaml: lm={len(lm_lines)}+{len(lm_t9_lines)}, supp={len(supp_lines)}, t9_rules={len(rules)}")
PYEOF

  # Decompress vendored octagram .gram into SHARED_DIR (and verify SHA256)
  GRAM_GZ="${REPO_ROOT}/Resources/SharedSupport/hamster-chat-zh-hans.gram.gz"
  GRAM_DST="${SHARED_DIR}/hamster-chat-zh-hans.gram"
  echo "==> Decompressing hamster-chat-zh-hans.gram..."
  gunzip -c "${GRAM_GZ}" > "${GRAM_DST}"
  GRAM_SHA="$(sha256sum "${GRAM_DST}" | awk '{print $1}')"
  EXPECTED_SHA="e9cfa86e5862af2634b17992bcd43301d36f320d4bf9202ed0278569f7840b5a"
  if [[ "${GRAM_SHA}" != "${EXPECTED_SHA}" ]]; then
    echo "ERROR: gram SHA256 mismatch: got ${GRAM_SHA}, want ${EXPECTED_SHA}" >&2
    exit 1
  fi
  # Also symlink into user_dir so both shared & user lookups find it
  ln -sf "${GRAM_DST}" "${USER_DIR}/hamster-chat-zh-hans.gram"

  echo "==> Deploying t9 + rime_ice schemas with rime_deployer..."
  LD_LIBRARY_PATH="${DIST_DIR}/lib:${LD_LIBRARY_PATH:-}" \
    "${DEPLOYER_BIN}" --build "${USER_DIR}" "${SHARED_DIR}" || true

  for req in build/rime_ice.table.bin build/t9.prism.bin build/t9.schema.yaml; do
    if [[ ! -f "${USER_DIR}/${req}" ]]; then
      echo "ERROR: missing deployed artifact ${USER_DIR}/${req}" >&2
      ls -la "${USER_DIR}/build" >&2 || true
      exit 1
    fi
  done

  echo "${DATA_FP}" > "${MARKER_FILE}"
fi

echo "==> [qizi-eval] Environment ready:"
echo "    bridge: ${BRIDGE_BIN}"
echo "    shared: ${SHARED_DIR}"
echo "    user:   ${USER_DIR}"
ls -lh "${USER_DIR}/build/rime_ice.table.bin" "${USER_DIR}/build/t9.prism.bin" "${SHARED_DIR}/hamster-chat-zh-hans.gram"
