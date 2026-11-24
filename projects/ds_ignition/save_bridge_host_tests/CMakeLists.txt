cmake_minimum_required(VERSION 3.22)

project(rexglue_save_bridge_host_tests LANGUAGES CXX)

if(NOT REXGLUE_SDK_ROOT)
  message(FATAL_ERROR "Set REXGLUE_SDK_ROOT to the patched ReXGlue source tree")
endif()
file(TO_CMAKE_PATH "${REXGLUE_SDK_ROOT}" REXGLUE_SDK_ROOT)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_executable(
  saved_game_host_contract_tests
  test_saved_game_host_contract.cpp
  ${REXGLUE_SDK_ROOT}/src/xam/saved_game_host_contract.cpp
)
target_include_directories(
  saved_game_host_contract_tests
  PRIVATE ${REXGLUE_SDK_ROOT}/src
)

if(MSVC)
  target_compile_options(saved_game_host_contract_tests PRIVATE /W4 /WX)
else()
  target_compile_options(saved_game_host_contract_tests PRIVATE -Wall -Wextra -Werror)
endif()
