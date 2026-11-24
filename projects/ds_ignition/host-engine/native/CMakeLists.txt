cmake_minimum_required(VERSION 3.25)
project(hleig_host_state LANGUAGES CXX)

add_library(hleig_host_state SHARED hleig_host_state.cpp)
target_compile_features(hleig_host_state PRIVATE cxx_std_20)
target_include_directories(hleig_host_state PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_compile_definitions(hleig_host_state PRIVATE HLEIG_HOST_STATE_BUILD=1)
set_target_properties(hleig_host_state PROPERTIES CXX_VISIBILITY_PRESET hidden)
if (ANDROID)
  target_link_options(hleig_host_state PRIVATE "-Wl,--exclude-libs,ALL")
endif ()

option(HLEIG_BUILD_GODOT_EXTENSION "Build the client-facing GDExtension" ${PROJECT_IS_TOP_LEVEL})
option(HLEIG_HOST_STATE_TEST_SUPPORT "Expose recorded input publication in a test extension" OFF)
if (NOT HLEIG_BUILD_GODOT_EXTENSION)
  return()
endif()

set(HLEIG_GODOT_CPP_DIR "" CACHE PATH "Source directory of godot-cpp godot-4.5-stable")
if (NOT EXISTS "${HLEIG_GODOT_CPP_DIR}/CMakeLists.txt")
  message(FATAL_ERROR "Set HLEIG_GODOT_CPP_DIR to a local godot-cpp checkout")
endif()
set(GODOTCPP_BUILD_PROFILE "${CMAKE_CURRENT_SOURCE_DIR}/godot_cpp_profile.json" CACHE FILEPATH "")
set(GODOTCPP_TARGET template_release CACHE STRING "")
add_subdirectory("${HLEIG_GODOT_CPP_DIR}" godot-cpp EXCLUDE_FROM_ALL)

add_library(hleig_act13_extension SHARED godot_state_extension.cpp)
target_link_libraries(hleig_act13_extension PRIVATE godot::cpp hleig_host_state)
target_compile_features(hleig_act13_extension PRIVATE cxx_std_20)
set_target_properties(hleig_act13_extension PROPERTIES
  CXX_VISIBILITY_PRESET hidden
  BUILD_RPATH_USE_ORIGIN ON
  INSTALL_RPATH "$ORIGIN")
if (ANDROID)
  target_link_libraries(hleig_act13_extension PRIVATE ${CMAKE_DL_LIBS})
  target_link_options(hleig_act13_extension PRIVATE "-Wl,--exclude-libs,ALL")
endif ()
if (HLEIG_HOST_STATE_TEST_SUPPORT)
  target_compile_definitions(hleig_act13_extension PRIVATE HLEIG_HOST_STATE_TEST_SUPPORT=1)
endif()

install(TARGETS hleig_host_state hleig_act13_extension RUNTIME DESTINATION bin LIBRARY DESTINATION bin)
install(FILES hleig_act13.gdextension DESTINATION .)
