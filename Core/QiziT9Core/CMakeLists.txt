cmake_minimum_required(VERSION 3.16)
project(QiziT9Core VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

option(QIZI_T9_BUILD_TOOLS "Build offline tools such as qizi_dict_compiler" ON)
option(QIZI_T9_BUILD_TESTS "Build C++ unit tests for QiziT9Core" ON)

# Pure C++17 embedded KenLM query + quantized binary support (zero Boost / system libs).
add_library(qizi_kenlm STATIC
  third_party/kenlm/lm/bhiksha.cc
  third_party/kenlm/lm/binary_format.cc
  third_party/kenlm/lm/config.cc
  third_party/kenlm/lm/lm_exception.cc
  third_party/kenlm/lm/model.cc
  third_party/kenlm/lm/quantize.cc
  third_party/kenlm/lm/read_arpa.cc
  third_party/kenlm/lm/search_hashed.cc
  third_party/kenlm/lm/search_trie.cc
  third_party/kenlm/lm/sizes.cc
  third_party/kenlm/lm/trie.cc
  third_party/kenlm/lm/trie_sort.cc
  third_party/kenlm/lm/value_build.cc
  third_party/kenlm/lm/virtual_interface.cc
  third_party/kenlm/lm/vocab.cc
  third_party/kenlm/util/bit_packing.cc
  third_party/kenlm/util/double-conversion/bignum.cc
  third_party/kenlm/util/double-conversion/bignum-dtoa.cc
  third_party/kenlm/util/double-conversion/cached-powers.cc
  third_party/kenlm/util/double-conversion/double-to-string.cc
  third_party/kenlm/util/double-conversion/fast-dtoa.cc
  third_party/kenlm/util/double-conversion/fixed-dtoa.cc
  third_party/kenlm/util/double-conversion/string-to-double.cc
  third_party/kenlm/util/double-conversion/strtod.cc
  third_party/kenlm/util/ersatz_progress.cc
  third_party/kenlm/util/exception.cc
  third_party/kenlm/util/file.cc
  third_party/kenlm/util/file_piece.cc
  third_party/kenlm/util/float_to_string.cc
  third_party/kenlm/util/integer_to_string.cc
  third_party/kenlm/util/mmap.cc
  third_party/kenlm/util/murmur_hash.cc
  third_party/kenlm/util/parallel_read.cc
  third_party/kenlm/util/pool.cc
  third_party/kenlm/util/read_compressed.cc
  third_party/kenlm/util/scoped.cc
  third_party/kenlm/util/spaces.cc
  third_party/kenlm/util/string_piece.cc
)
target_compile_definitions(qizi_kenlm PUBLIC KENLM_MAX_ORDER=6)
target_compile_features(qizi_kenlm PUBLIC cxx_std_17)
target_include_directories(qizi_kenlm SYSTEM PUBLIC
  $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/third_party/kenlm>
)
if(NOT MSVC)
  target_compile_options(qizi_kenlm PRIVATE -w)
endif()

add_library(qizi_t9_core STATIC
  src/qdict_format.cpp
  src/qdict_reader.cpp
  src/qdict_writer.cpp
  src/syllable_table.cpp
  src/syllable_dag.cpp
  src/kenlm_model.cpp
  src/beam_decoder.cpp
  src/user_db.cpp
  src/unified_ranker.cpp
  src/composition_session.cpp
)

add_library(Qizi::T9Core ALIAS qizi_t9_core)

target_link_libraries(qizi_t9_core PRIVATE qizi_kenlm)

target_include_directories(qizi_t9_core
  PUBLIC
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
    $<INSTALL_INTERFACE:include>
)

target_compile_features(qizi_t9_core PUBLIC cxx_std_17)

if(MSVC)
  target_compile_options(qizi_t9_core PRIVATE /W4 /WX)
else()
  target_compile_options(qizi_t9_core PRIVATE
    -Wall
    -Wextra
    -Wpedantic
    -Wconversion
    -Wsign-conversion
    -Werror
  )
endif()

if(QIZI_T9_BUILD_TOOLS)
  add_executable(qizi_dict_compiler tools/qizi_dict_compiler.cpp)
  target_link_libraries(qizi_dict_compiler PRIVATE qizi_t9_core)
  if(NOT MSVC)
    target_compile_options(qizi_dict_compiler PRIVATE
      -Wall -Wextra -Wpedantic -Wconversion -Wsign-conversion -Werror
    )
  endif()
endif()

if(QIZI_T9_BUILD_TESTS)
  enable_testing()

  add_executable(test_qdict tests/test_qdict.cpp)
  target_link_libraries(test_qdict PRIVATE qizi_t9_core)
  if(NOT MSVC)
    target_compile_options(test_qdict PRIVATE -Wall -Wextra -Wpedantic -Werror)
  endif()
  add_test(NAME qizi_t9_qdict COMMAND test_qdict)

  add_executable(test_syllable_dag tests/test_syllable_dag.cpp)
  target_link_libraries(test_syllable_dag PRIVATE qizi_t9_core)
  if(NOT MSVC)
    target_compile_options(test_syllable_dag PRIVATE -Wall -Wextra -Wpedantic -Werror)
  endif()
  add_test(NAME qizi_t9_syllable_dag COMMAND test_syllable_dag)

  add_executable(test_fuzzy_dag tests/test_fuzzy_dag.cpp)
  target_link_libraries(test_fuzzy_dag PRIVATE qizi_t9_core)
  if(NOT MSVC)
    target_compile_options(test_fuzzy_dag PRIVATE -Wall -Wextra -Wpedantic -Werror)
  endif()
  add_test(NAME qizi_t9_fuzzy_dag COMMAND test_fuzzy_dag)

  find_package(Threads REQUIRED)

  add_executable(test_kenlm tests/test_kenlm.cpp)
  target_link_libraries(test_kenlm PRIVATE qizi_t9_core Threads::Threads)
  if(NOT MSVC)
    target_compile_options(test_kenlm PRIVATE -Wall -Wextra -Wpedantic -Werror)
  endif()
  add_test(NAME qizi_t9_kenlm COMMAND test_kenlm)

  add_executable(test_beam_decoder tests/test_beam_decoder.cpp)
  target_link_libraries(test_beam_decoder PRIVATE qizi_t9_core)
  if(NOT MSVC)
    target_compile_options(test_beam_decoder PRIVATE -Wall -Wextra -Wpedantic -Werror)
  endif()
  add_test(NAME qizi_t9_beam_decoder COMMAND test_beam_decoder)

  add_executable(test_typo_1edit tests/test_typo_1edit.cpp)
  target_link_libraries(test_typo_1edit PRIVATE qizi_t9_core)
  if(NOT MSVC)
    target_compile_options(test_typo_1edit PRIVATE -Wall -Wextra -Wpedantic -Werror)
  endif()
  add_test(NAME qizi_t9_typo_1edit COMMAND test_typo_1edit)

  add_executable(test_latency_and_budget tests/test_latency_and_budget.cpp)
  target_link_libraries(test_latency_and_budget PRIVATE qizi_t9_core)
  if(NOT MSVC)
    target_compile_options(test_latency_and_budget PRIVATE -Wall -Wextra -Wpedantic -Werror)
  endif()
  add_test(NAME qizi_t9_latency_and_budget COMMAND test_latency_and_budget)

  add_executable(test_user_db tests/test_user_db.cpp)
  target_link_libraries(test_user_db PRIVATE qizi_t9_core)
  if(NOT MSVC)
    target_compile_options(test_user_db PRIVATE -Wall -Wextra -Wpedantic -Werror)
  endif()
  add_test(NAME qizi_t9_user_db COMMAND test_user_db)

  add_executable(test_unified_ranker tests/test_unified_ranker.cpp)
  target_link_libraries(test_unified_ranker PRIVATE qizi_t9_core)
  if(NOT MSVC)
    target_compile_options(test_unified_ranker PRIVATE -Wall -Wextra -Wpedantic -Werror)
  endif()
  add_test(NAME qizi_t9_unified_ranker COMMAND test_unified_ranker)

  add_executable(test_composition_session tests/test_composition_session.cpp)
  target_link_libraries(test_composition_session PRIVATE qizi_t9_core)
  if(NOT MSVC)
    target_compile_options(test_composition_session PRIVATE -Wall -Wextra -Wpedantic -Werror)
  endif()
  add_test(NAME qizi_t9_composition_session COMMAND test_composition_session)

  add_executable(test_zero_cross_talk tests/test_zero_cross_talk.cpp)
  target_link_libraries(test_zero_cross_talk PRIVATE qizi_t9_core)
  target_compile_definitions(test_zero_cross_talk PRIVATE
    QIZI_REPO_ROOT="${CMAKE_CURRENT_SOURCE_DIR}/../.."
  )
  if(NOT MSVC)
    target_compile_options(test_zero_cross_talk PRIVATE -Wall -Wextra -Wpedantic -Werror)
  endif()
  add_test(NAME qizi_t9_zero_cross_talk COMMAND test_zero_cross_talk)
endif()
