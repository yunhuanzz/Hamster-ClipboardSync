cmake_minimum_required(VERSION 3.16)
project(QiziT9Core VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

option(QIZI_T9_BUILD_TOOLS "Build offline tools such as qizi_dict_compiler" ON)
option(QIZI_T9_BUILD_TESTS "Build C++ unit tests for QiziT9Core" ON)

add_library(qizi_t9_core STATIC
  src/qdict_format.cpp
  src/qdict_reader.cpp
  src/qdict_writer.cpp
  src/syllable_table.cpp
  src/syllable_dag.cpp
  src/qizi_t9_core_stub.cpp
)

add_library(Qizi::T9Core ALIAS qizi_t9_core)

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
endif()
