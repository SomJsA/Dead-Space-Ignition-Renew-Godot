cmake_minimum_required(VERSION 3.20)
project(ds_host_scene_sidecar LANGUAGES C)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_EXTENSIONS OFF)

add_library(ds_host_scene STATIC
  src/crack_resource.c
  src/host_scene_protocol.c
  src/minigame_input_map.c
)
target_include_directories(ds_host_scene PUBLIC include)

add_executable(ds_crack_scene_cli tools/crack_scene_cli.c)
target_link_libraries(ds_crack_scene_cli PRIVATE ds_host_scene)

enable_testing()
add_executable(ds_host_scene_tests tests/test_host_scene.c)
target_link_libraries(ds_host_scene_tests PRIVATE ds_host_scene)
add_test(NAME ds_host_scene_tests COMMAND ds_host_scene_tests)

if(MSVC)
  target_compile_options(ds_host_scene PRIVATE /W4 /WX)
  target_compile_options(ds_crack_scene_cli PRIVATE /W4 /WX)
  target_compile_options(ds_host_scene_tests PRIVATE /W4 /WX)
  target_compile_definitions(ds_crack_scene_cli PRIVATE _CRT_SECURE_NO_WARNINGS)
else()
  target_compile_options(ds_host_scene PRIVATE -Wall -Wextra -Wpedantic -Werror)
  target_compile_options(ds_crack_scene_cli PRIVATE -Wall -Wextra -Wpedantic -Werror)
  target_compile_options(ds_host_scene_tests PRIVATE -Wall -Wextra -Wpedantic -Werror)
endif()
