cmake_minimum_required(VERSION 3.20)

project(ds_xam_profile_compat LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_library(ds_xam_profile_compat STATIC
  src/xam_profile_compat.cpp
)
target_include_directories(ds_xam_profile_compat PUBLIC include)

add_executable(ds_xam_profile_compat_tests
  tests/test_xam_profile_compat.cpp
)
target_link_libraries(ds_xam_profile_compat_tests PRIVATE ds_xam_profile_compat)

enable_testing()
add_test(NAME ds_xam_profile_compat_tests COMMAND ds_xam_profile_compat_tests)

if(MSVC)
  target_compile_options(ds_xam_profile_compat PRIVATE /W4 /WX)
  target_compile_options(ds_xam_profile_compat_tests PRIVATE /W4 /WX)
else()
  target_compile_options(ds_xam_profile_compat PRIVATE -Wall -Wextra -Wpedantic -Werror)
  target_compile_options(ds_xam_profile_compat_tests PRIVATE -Wall -Wextra -Wpedantic -Werror)
endif()
