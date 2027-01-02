// swift-tools-version: 6.0
// Pure C++17 SwiftPM wrapper for QiziT9Core (shared with CMakeLists.txt).
// Strictly excludes CLI tools (qizi_dict_compiler), unit tests, and Linux eval bridge.

import PackageDescription

let package = Package(
  name: "QiziT9Core",
  platforms: [
    .iOS(.v15),
    .macOS(.v12),
  ],
  products: [
    .library(
      name: "QiziT9Core",
      targets: ["QiziT9Core"]),
  ],
  targets: [
    .target(
      name: "QiziT9Core",
      path: ".",
      exclude: [
        "CMakeLists.txt",
        "tools",
        "tests",
        "third_party/kenlm/COPYING.LESSER.3",
        "third_party/kenlm/LICENSE",
        "third_party/kenlm/util/double-conversion/LICENSE",
      ],
      sources: [
        // Embedded KenLM query + quantized binary support (synced with CMakeLists.txt)
        "third_party/kenlm/lm/bhiksha.cc",
        "third_party/kenlm/lm/binary_format.cc",
        "third_party/kenlm/lm/config.cc",
        "third_party/kenlm/lm/lm_exception.cc",
        "third_party/kenlm/lm/model.cc",
        "third_party/kenlm/lm/quantize.cc",
        "third_party/kenlm/lm/read_arpa.cc",
        "third_party/kenlm/lm/search_hashed.cc",
        "third_party/kenlm/lm/search_trie.cc",
        "third_party/kenlm/lm/sizes.cc",
        "third_party/kenlm/lm/trie.cc",
        "third_party/kenlm/lm/trie_sort.cc",
        "third_party/kenlm/lm/value_build.cc",
        "third_party/kenlm/lm/virtual_interface.cc",
        "third_party/kenlm/lm/vocab.cc",
        "third_party/kenlm/util/bit_packing.cc",
        "third_party/kenlm/util/double-conversion/bignum.cc",
        "third_party/kenlm/util/double-conversion/bignum-dtoa.cc",
        "third_party/kenlm/util/double-conversion/cached-powers.cc",
        "third_party/kenlm/util/double-conversion/double-to-string.cc",
        "third_party/kenlm/util/double-conversion/fast-dtoa.cc",
        "third_party/kenlm/util/double-conversion/fixed-dtoa.cc",
        "third_party/kenlm/util/double-conversion/string-to-double.cc",
        "third_party/kenlm/util/double-conversion/strtod.cc",
        "third_party/kenlm/util/ersatz_progress.cc",
        "third_party/kenlm/util/exception.cc",
        "third_party/kenlm/util/file.cc",
        "third_party/kenlm/util/file_piece.cc",
        "third_party/kenlm/util/float_to_string.cc",
        "third_party/kenlm/util/integer_to_string.cc",
        "third_party/kenlm/util/mmap.cc",
        "third_party/kenlm/util/murmur_hash.cc",
        "third_party/kenlm/util/parallel_read.cc",
        "third_party/kenlm/util/pool.cc",
        "third_party/kenlm/util/read_compressed.cc",
        "third_party/kenlm/util/scoped.cc",
        "third_party/kenlm/util/spaces.cc",
        "third_party/kenlm/util/string_piece.cc",
        // QiziT9Core library sources (synced with CMakeLists.txt)
        "src/qdict_format.cpp",
        "src/qdict_reader.cpp",
        "src/qdict_writer.cpp",
        "src/syllable_table.cpp",
        "src/syllable_dag.cpp",
        "src/kenlm_model.cpp",
        "src/beam_decoder.cpp",
        "src/user_db.cpp",
        "src/unified_ranker.cpp",
        "src/composition_session.cpp",
      ],
      publicHeadersPath: "include",
      cxxSettings: [
        .define("KENLM_MAX_ORDER", to: "6"),
        .headerSearchPath("include"),
        .headerSearchPath("third_party/kenlm"),
      ],
      linkerSettings: [
        .linkedLibrary("c++"),
      ]),
  ],
  cxxLanguageStandard: .cxx17
)
