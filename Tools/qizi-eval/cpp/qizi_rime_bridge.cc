// qizi_rime_bridge.cc
// Persistent stdin/stdout JSONL bridge linking directly to librime v0.5.6-octagram.
// Used by Tools/qizi-eval/adapters/librime_adapter.py for authentic keystroke-by-keystroke
// T9 evaluation with microsecond-accurate native C++ decoding latency.

#include <rime_api.h>

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

namespace {

std::string json_escape(const char* raw) {
  if (!raw) return "";
  std::string out;
  for (const unsigned char* p = reinterpret_cast<const unsigned char*>(raw); *p; ++p) {
    unsigned char c = *p;
    switch (c) {
      case '"':  out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\b': out += "\\b";  break;
      case '\f': out += "\\f";  break;
      case '\n': out += "\\n";  break;
      case '\r': out += "\\r";  break;
      case '\t': out += "\\t";  break;
      default:
        if (c < 0x20) {
          char buf[8];
          std::snprintf(buf, sizeof(buf), "\\u%04x", c);
          out += buf;
        } else {
          out.push_back(static_cast<char>(c));
        }
    }
  }
  return out;
}

std::vector<std::string> split_tabs(const std::string& line) {
  std::vector<std::string> parts;
  size_t start = 0;
  while (true) {
    size_t pos = line.find('\t', start);
    if (pos == std::string::npos) {
      parts.push_back(line.substr(start));
      break;
    }
    parts.push_back(line.substr(start, pos - start));
    start = pos + 1;
  }
  return parts;
}

struct Snapshot {
  bool handled = false;
  int64_t latency_us = 0;
  std::string commit_text;
  std::string input_keys;
  std::string preedit;
  int highlighted_index = 0;
  int sel_start = 0;
  int sel_end = 0;
  int cursor_pos = 0;
  struct Cand {
    int index;
    std::string text;
    std::string comment;
  };
  std::vector<Cand> candidates;
};

void collect_snapshot(RimeApi* api, RimeSessionId session, int limit, Snapshot& snap) {
  RIME_STRUCT(RimeCommit, commit);
  if (api->get_commit(session, &commit)) {
    if (commit.text) snap.commit_text = commit.text;
    api->free_commit(&commit);
  }

  const char* input = api->get_input(session);
  if (input) snap.input_keys = input;

  RIME_STRUCT(RimeContext, ctx);
  if (api->get_context(session, &ctx)) {
    if (ctx.composition.preedit) snap.preedit = ctx.composition.preedit;
    snap.sel_start = ctx.composition.sel_start;
    snap.sel_end = ctx.composition.sel_end;
    snap.cursor_pos = ctx.composition.cursor_pos;
    snap.highlighted_index = ctx.menu.highlighted_candidate_index;
    api->free_context(&ctx);
  }

  if (limit > 0) {
    RimeCandidateListIterator iter = {0};
    if (api->candidate_list_begin(session, &iter)) {
      int idx = 0;
      while (idx < limit && api->candidate_list_next(&iter)) {
        Snapshot::Cand c;
        c.index = idx;
        if (iter.candidate.text) c.text = iter.candidate.text;
        if (iter.candidate.comment) c.comment = iter.candidate.comment;
        snap.candidates.push_back(std::move(c));
        ++idx;
      }
      api->candidate_list_end(&iter);
    }
  }
}

void write_snapshot_json(const Snapshot& snap) {
  std::ostringstream oss;
  oss << "{\"ok\":true"
      << ",\"handled\":" << (snap.handled ? "true" : "false")
      << ",\"latency_us\":" << snap.latency_us
      << ",\"commit\":\"" << json_escape(snap.commit_text.c_str()) << "\""
      << ",\"input\":\"" << json_escape(snap.input_keys.c_str()) << "\""
      << ",\"preedit\":\"" << json_escape(snap.preedit.c_str()) << "\""
      << ",\"sel_start\":" << snap.sel_start
      << ",\"sel_end\":" << snap.sel_end
      << ",\"cursor_pos\":" << snap.cursor_pos
      << ",\"highlighted\":" << snap.highlighted_index
      << ",\"candidates\":[";
  for (size_t i = 0; i < snap.candidates.size(); ++i) {
    if (i > 0) oss << ",";
    const auto& c = snap.candidates[i];
    oss << "{\"index\":" << c.index
        << ",\"text\":\"" << json_escape(c.text.c_str()) << "\""
        << ",\"comment\":\"" << json_escape(c.comment.c_str()) << "\"}";
  }
  oss << "]}\n";
  std::cout << oss.str() << std::flush;
}

void write_error(const std::string& msg) {
  std::cout << "{\"ok\":false,\"error\":\"" << json_escape(msg.c_str()) << "\"}\n" << std::flush;
}

}  // namespace

int main() {
  std::ios::sync_with_stdio(false);
  std::cin.tie(nullptr);

  RimeApi* api = rime_get_api();
  if (!api) {
    write_error("rime_get_api() returned null");
    return 1;
  }

  bool initialized = false;
  RimeSessionId session = 0;
  std::string current_schema = "t9";
  std::string line;

  while (std::getline(std::cin, line)) {
    if (!line.empty() && line.back() == '\r') line.pop_back();
    if (line.empty()) continue;

    auto args = split_tabs(line);
    const std::string& cmd = args[0];

    if (cmd == "INIT") {
      if (args.size() < 4) {
        write_error("INIT requires shared_dir, user_dir, schema_id");
        continue;
      }
      if (initialized) {
        if (session) api->destroy_session(session);
        api->finalize();
        initialized = false;
        session = 0;
      }
      std::string shared_dir = args[1];
      std::string user_dir = args[2];
      current_schema = args[3];
      std::string log_dir = (args.size() >= 5 && !args[4].empty()) ? args[4] : "/tmp/qizi_rime_logs";

      RIME_STRUCT(RimeTraits, traits);
      traits.shared_data_dir = shared_dir.c_str();
      traits.user_data_dir = user_dir.c_str();
      traits.distribution_name = "QiziEval";
      traits.distribution_code_name = "qizi-eval";
      traits.distribution_version = "1.0";
      traits.app_name = "rime.qizi_eval";
      traits.min_log_level = 2;  // ERROR only to keep stderr clean
      traits.log_dir = log_dir.c_str();

      api->setup(&traits);
      api->initialize(&traits);
      initialized = true;

      session = api->create_session();
      if (!session) {
        write_error("RimeCreateSession failed");
        continue;
      }
      Bool selected = api->select_schema(session, current_schema.c_str());
      if (!selected) {
        write_error("RimeSelectSchema failed for " + current_schema);
        continue;
      }
      std::cout << "{\"ok\":true,\"schema\":\"" << json_escape(current_schema.c_str())
                << "\",\"has_lock_span\":" << (RIME_API_AVAILABLE(api, lock_input_span) ? "true" : "false")
                << ",\"has_clear_cache\":" << (RIME_API_AVAILABLE(api, clear_query_state_cache) ? "true" : "false")
                << "}\n" << std::flush;
    } else if (cmd == "RESET") {
      if (!session) { write_error("not initialized"); continue; }
      api->clear_composition(session);
      std::cout << "{\"ok\":true}\n" << std::flush;
    } else if (cmd == "KEY") {
      if (!session) { write_error("not initialized"); continue; }
      if (args.size() < 3) { write_error("KEY requires keycode and mask"); continue; }
      int keycode = std::stoi(args[1]);
      int mask = std::stoi(args[2]);
      int limit = (args.size() >= 4) ? std::stoi(args[3]) : 20;

      auto t0 = std::chrono::steady_clock::now();
      Bool handled = api->process_key(session, keycode, mask);
      Snapshot snap;
      snap.handled = (handled != False);
      collect_snapshot(api, session, limit, snap);
      auto t1 = std::chrono::steady_clock::now();
      snap.latency_us = std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();
      write_snapshot_json(snap);
    } else if (cmd == "SELECT") {
      if (!session) { write_error("not initialized"); continue; }
      if (args.size() < 2) { write_error("SELECT requires index"); continue; }
      size_t index = static_cast<size_t>(std::stoul(args[1]));
      int limit = (args.size() >= 3) ? std::stoi(args[2]) : 20;

      auto t0 = std::chrono::steady_clock::now();
      Bool ok = api->select_candidate(session, index);
      Snapshot snap;
      snap.handled = (ok != False);
      collect_snapshot(api, session, limit, snap);
      auto t1 = std::chrono::steady_clock::now();
      snap.latency_us = std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();
      write_snapshot_json(snap);
    } else if (cmd == "LOCK") {
      if (!session) { write_error("not initialized"); continue; }
      if (args.size() < 4) { write_error("LOCK requires pos, count, syllable"); continue; }
      size_t pos = static_cast<size_t>(std::stoul(args[1]));
      size_t count = static_cast<size_t>(std::stoul(args[2]));
      const std::string& syllable = args[3];
      int limit = (args.size() >= 5) ? std::stoi(args[4]) : 20;

      auto t0 = std::chrono::steady_clock::now();
      Bool ok = False;
      if (RIME_API_AVAILABLE(api, lock_input_span)) {
        ok = api->lock_input_span(session, pos, count, syllable.c_str());
      }
      Snapshot snap;
      snap.handled = (ok != False);
      collect_snapshot(api, session, limit, snap);
      auto t1 = std::chrono::steady_clock::now();
      snap.latency_us = std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();
      write_snapshot_json(snap);
    } else if (cmd == "REPLACE") {
      if (!session) { write_error("not initialized"); continue; }
      if (args.size() < 2) { write_error("REPLACE requires input"); continue; }
      const std::string& text = args[1];
      int limit = (args.size() >= 3) ? std::stoi(args[2]) : 20;

      auto t0 = std::chrono::steady_clock::now();
      Bool ok = False;
      if (RIME_API_AVAILABLE(api, replace_input)) {
        ok = api->replace_input(session, text.c_str());
      } else {
        api->clear_composition(session);
        ok = api->simulate_key_sequence(session, text.c_str());
      }
      Snapshot snap;
      snap.handled = (ok != False);
      collect_snapshot(api, session, limit, snap);
      auto t1 = std::chrono::steady_clock::now();
      snap.latency_us = std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();
      write_snapshot_json(snap);
    } else if (cmd == "COMMIT") {
      if (!session) { write_error("not initialized"); continue; }
      int limit = (args.size() >= 2) ? std::stoi(args[1]) : 20;

      auto t0 = std::chrono::steady_clock::now();
      Bool ok = api->commit_composition(session);
      Snapshot snap;
      snap.handled = (ok != False);
      collect_snapshot(api, session, limit, snap);
      auto t1 = std::chrono::steady_clock::now();
      snap.latency_us = std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();
      write_snapshot_json(snap);
    } else if (cmd == "STATE") {
      if (!session) { write_error("not initialized"); continue; }
      int limit = (args.size() >= 2) ? std::stoi(args[1]) : 20;
      Snapshot snap;
      snap.handled = true;
      collect_snapshot(api, session, limit, snap);
      write_snapshot_json(snap);
    } else if (cmd == "SET_OPT") {
      if (!session) { write_error("not initialized"); continue; }
      if (args.size() < 3) { write_error("SET_OPT requires name and 0|1"); continue; }
      api->set_option(session, args[1].c_str(), args[2] == "1" ? True : False);
      std::cout << "{\"ok\":true}\n" << std::flush;
    } else if (cmd == "CLEAR_CACHE") {
      if (RIME_API_AVAILABLE(api, clear_query_state_cache)) {
        api->clear_query_state_cache();
      }
      std::cout << "{\"ok\":true}\n" << std::flush;
    } else if (cmd == "FRESH_SESSION") {
      if (!initialized) { write_error("not initialized"); continue; }
      if (session) api->destroy_session(session);
      session = api->create_session();
      if (!session) { write_error("RimeCreateSession failed"); continue; }
      api->select_schema(session, current_schema.c_str());
      std::cout << "{\"ok\":true}\n" << std::flush;
    } else if (cmd == "QUIT") {
      std::cout << "{\"ok\":true}\n" << std::flush;
      break;
    } else {
      write_error("unknown command: " + cmd);
    }
  }

  if (initialized) {
    if (session) api->destroy_session(session);
    api->finalize();
  }
  return 0;
}
