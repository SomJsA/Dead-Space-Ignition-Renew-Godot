# ds_ignition - ReXGlue Recompiled Project
#
# The SDK package provides rexglue_project and the rexglue_setup_* functions.

cmake_minimum_required(VERSION 3.25)
project(ds_ignition LANGUAGES C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

option(
  HLEIG_LEADERBOARD_TRACE_TEST_ONLY
  "Build the default-off leaderboard request trace hooks"
  OFF)
option(HLEIG_GODOT_STATE_BRIDGE "Build the original title with the Godot host bridge" OFF)

if (REXSDK_DIR)
  add_subdirectory("${REXSDK_DIR}" rexglue-sdk)
else ()
  find_package(rexglue REQUIRED CONFIG)
endif ()
rexglue_project(ds_ignition OUTPUT_DIR generated/default)

# Host sources. src/main.cpp stays on the executable.
set(DSIGNITION_HOST_SOURCES
  src/common/fore_portable.c
  src/ds_ignition_hooks.c
  src/host_movie_bridge.cpp
  src/ds_ignition_movie_trace.cpp
  src/host_scene_bridge.cpp
  src/host_scene_shadow.cpp
  src/host_scene_hardware_crack.cpp
  src/host_scene_draw_lease.cpp
  src/ds_ignition_host_scene_trace.cpp
  src/ds_ignition_save_trace.cpp
  src/leaderboard_request_trace.cpp
  src/runtime_script_probe.cpp
  src/lan_latency.cpp
  src/lan_latency_overlay.cpp
  src/room_frame_link.cpp
  src/room_input_capture.cpp
  src/room_trace_admission.cpp
  src/room_trace_frontend.cpp
  src/room_trace_session.cpp
)
if (WIN32)
  list(APPEND DSIGNITION_HOST_SOURCES
    src/pc_diagnostic_overlay.cpp
    src/pc_frame_timeline.cpp
  )
endif ()

if (ANDROID)
  list(APPEND DSIGNITION_HOST_SOURCES
    src/frame_stats_bridge.cpp
    src/host_scene_hardware_crack_draw_shadow.cpp
    src/virtual_xinput_bridge.cpp
  )
endif ()

# OBJECT and never STATIC, an archive drops the REX_EXPORT symbols.
add_library(ds_ignition_common OBJECT ${DSIGNITION_HOST_SOURCES})
if (HLEIG_LEADERBOARD_TRACE_TEST_ONLY)
  target_compile_definitions(
    ds_ignition_common PRIVATE HLEIG_LEADERBOARD_TRACE_TEST_ONLY=1)
endif()
rexglue_setup_host_library(ds_ignition_common)
target_include_directories(ds_ignition_common PRIVATE src)
if (HLEIG_GODOT_STATE_BRIDGE AND (ANDROID OR WIN32))
  add_subdirectory(host-engine/native)
  target_sources(ds_ignition_common PRIVATE src/hosted_input.cpp)
  target_compile_definitions(ds_ignition_common PRIVATE HLEIG_GODOT_STATE_BRIDGE=1)
  target_link_libraries(ds_ignition_common PUBLIC hleig_host_state)
endif ()
if (ANDROID)
  target_link_libraries(ds_ignition_common PUBLIC SDL3::SDL3-shared)
endif ()

if (WIN32 AND HLEIG_GODOT_STATE_BRIDGE)
  add_library(ds_ignition SHARED src/main.cpp)
elseif (WIN32)
  add_executable(ds_ignition WIN32 src/main.cpp)
elseif (ANDROID)
  # SDL3's Android activity loads the title entry point from libmain.so.
  # Keep the ReXGlue project target name stable while giving the APK the
  # conventional SDL shared-object name.
  add_library(ds_ignition SHARED src/main.cpp)
  set_target_properties(ds_ignition PROPERTIES OUTPUT_NAME main)
else ()
  add_executable(ds_ignition src/main.cpp)
endif ()

rexglue_setup_target(ds_ignition)
target_link_libraries(ds_ignition PRIVATE ds_ignition_common)
if (HLEIG_GODOT_STATE_BRIDGE AND (ANDROID OR WIN32))
  target_compile_definitions(ds_ignition PRIVATE HLEIG_GODOT_STATE_BRIDGE=1)
endif ()
if (ANDROID)
  target_link_libraries(ds_ignition PRIVATE log)
elseif (WIN32)
  target_link_libraries(ds_ignition PRIVATE dxgi psapi ws2_32 winhttp)
endif ()

if (WIN32)
  enable_testing()
  add_executable(ds_ignition_pc_frame_timeline_tests
    tests/test_pc_frame_timeline.cpp
    src/pc_frame_timeline.cpp
  )
  target_include_directories(ds_ignition_pc_frame_timeline_tests PRIVATE src)
  add_test(NAME ds_ignition_pc_frame_timeline_tests
           COMMAND ds_ignition_pc_frame_timeline_tests)

  add_executable(ds_ignition_leaderboard_candidate_encoding_tests
    tests/test_leaderboard_candidate_encoding.cpp
  )
  target_include_directories(
    ds_ignition_leaderboard_candidate_encoding_tests PRIVATE src)
  add_test(NAME ds_ignition_leaderboard_candidate_encoding_tests
           COMMAND ds_ignition_leaderboard_candidate_encoding_tests)

  add_executable(ds_ignition_host_scene_shadow_tests
    tests/test_host_scene_shadow.cpp
    src/host_scene_shadow.cpp
  )
  target_include_directories(ds_ignition_host_scene_shadow_tests PRIVATE src)
  add_test(NAME ds_ignition_host_scene_shadow_tests
           COMMAND ds_ignition_host_scene_shadow_tests)

  add_executable(ds_ignition_host_scene_draw_lease_tests
    tests/test_host_scene_draw_lease.cpp
    src/host_scene_draw_lease.cpp
    src/host_scene_shadow.cpp
  )
  target_include_directories(ds_ignition_host_scene_draw_lease_tests PRIVATE src)
  add_test(NAME ds_ignition_host_scene_draw_lease_tests
           COMMAND ds_ignition_host_scene_draw_lease_tests)

  add_executable(ds_ignition_host_scene_hardware_crack_tests
    tests/test_host_scene_hardware_crack.cpp
    src/host_scene_hardware_crack.cpp
  )
  target_include_directories(
    ds_ignition_host_scene_hardware_crack_tests PRIVATE src)
  add_test(NAME ds_ignition_host_scene_hardware_crack_tests
           COMMAND ds_ignition_host_scene_hardware_crack_tests)
endif ()

