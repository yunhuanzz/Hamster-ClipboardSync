#include <cstdio>
#include <iostream>
#include <string>

#include "qizi/qdict_format.h"
#include "qizi/qdict_reader.h"
#include "qizi/qdict_writer.h"

namespace {

void PrintUsage(const char* prog) {
  std::cerr
      << "Usage:\n"
      << "  Single dictionary:\n"
      << "    " << prog
      << " --input <in.tsv> --output <out.qdict> --kind <core|fallback> [--no-verify]\n"
      << "  Dual isolated dictionaries (PR-5 Core + Fallback):\n"
      << "    " << prog
      << " --core-tsv <qizi_core.tsv> --core-out <qizi_core.qdict>\n"
      << "       --fallback-tsv <qizi_fallback.tsv> --fallback-out <qizi_fallback.qdict>"
      << " [--no-verify]\n";
}

bool BuildOne(const std::string& tsv_path,
              const std::string& out_path,
              qizi::t9::QDictKind kind,
              bool verify) {
  qizi::t9::QDictBuildStats stats{};
  std::string err;
  if (!qizi::t9::CompileQDictFromTsv(tsv_path, kind, out_path, &stats, &err)) {
    std::cerr << "[qizi_dict_compiler] ERROR compiling " << tsv_path << ": " << err << "\n";
    return false;
  }

  const char* kind_name = (kind == qizi::t9::QDictKind::kCore) ? "core" : "fallback";
  std::printf(
      "[qizi_dict_compiler] Compiled %s -> %s (kind=%s, entries=%u, trie_nodes=%u, "
      "syllables=%u, short_codes=%u, str_pool=%llu B, total=%llu B, crc32=0x%08X)\n",
      tsv_path.c_str(), out_path.c_str(), kind_name, stats.deduplicated_entries,
      stats.trie_node_count, stats.syllable_count, stats.short_code_count,
      static_cast<unsigned long long>(stats.string_pool_bytes),
      static_cast<unsigned long long>(stats.total_file_bytes), stats.crc32);

  if (verify) {
    qizi::t9::QDictReader reader;
    if (!reader.Open(out_path, &err, /*verify_crc=*/true)) {
      std::cerr << "[qizi_dict_compiler] ERROR verifying mmap read of " << out_path << ": " << err
                << "\n";
      return false;
    }
    if (reader.kind() != kind) {
      std::cerr << "[qizi_dict_compiler] ERROR dict_kind mismatch on verify\n";
      return false;
    }
    std::printf("[qizi_dict_compiler] Verified mmap + CRC32 + 64B alignment OK: %s\n",
                out_path.c_str());
  }
  return true;
}

}  // namespace

int main(int argc, char** argv) {
  std::string input_path;
  std::string output_path;
  std::string kind_str;

  std::string core_tsv;
  std::string core_out;
  std::string fallback_tsv;
  std::string fallback_out;
  bool verify = true;

  for (int i = 1; i < argc; ++i) {
    const std::string arg = argv[i];
    auto next_val = [&](std::string* dst) -> bool {
      if (i + 1 >= argc) {
        std::cerr << "Missing value for " << arg << "\n";
        return false;
      }
      *dst = argv[++i];
      return true;
    };

    if (arg == "--input") {
      if (!next_val(&input_path)) return 2;
    } else if (arg == "--output") {
      if (!next_val(&output_path)) return 2;
    } else if (arg == "--kind") {
      if (!next_val(&kind_str)) return 2;
    } else if (arg == "--core-tsv") {
      if (!next_val(&core_tsv)) return 2;
    } else if (arg == "--core-out") {
      if (!next_val(&core_out)) return 2;
    } else if (arg == "--fallback-tsv") {
      if (!next_val(&fallback_tsv)) return 2;
    } else if (arg == "--fallback-out") {
      if (!next_val(&fallback_out)) return 2;
    } else if (arg == "--verify") {
      verify = true;
    } else if (arg == "--no-verify") {
      verify = false;
    } else if (arg == "-h" || arg == "--help") {
      PrintUsage(argv[0]);
      return 0;
    } else {
      std::cerr << "Unknown argument: " << arg << "\n";
      PrintUsage(argv[0]);
      return 2;
    }
  }

  const bool single_mode = !input_path.empty() || !output_path.empty() || !kind_str.empty();
  const bool dual_mode = !core_tsv.empty() || !core_out.empty() || !fallback_tsv.empty() ||
                         !fallback_out.empty();

  if (single_mode == dual_mode) {
    PrintUsage(argv[0]);
    return 2;
  }

  if (single_mode) {
    if (input_path.empty() || output_path.empty() || kind_str.empty()) {
      PrintUsage(argv[0]);
      return 2;
    }
    qizi::t9::QDictKind kind = qizi::t9::QDictKind::kCore;
    if (kind_str == "core") {
      kind = qizi::t9::QDictKind::kCore;
    } else if (kind_str == "fallback") {
      kind = qizi::t9::QDictKind::kFallback;
    } else {
      std::cerr << "Invalid --kind '" << kind_str << "': expected 'core' or 'fallback'\n";
      return 2;
    }
    return BuildOne(input_path, output_path, kind, verify) ? 0 : 1;
  }

  // Dual mode: compile both isolated dictionaries.
  if (core_tsv.empty() || core_out.empty() || fallback_tsv.empty() || fallback_out.empty()) {
    PrintUsage(argv[0]);
    return 2;
  }
  if (!BuildOne(core_tsv, core_out, qizi::t9::QDictKind::kCore, verify)) {
    return 1;
  }
  if (!BuildOne(fallback_tsv, fallback_out, qizi::t9::QDictKind::kFallback, verify)) {
    return 1;
  }
  return 0;
}
