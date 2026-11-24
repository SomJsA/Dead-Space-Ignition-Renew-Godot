cmake_minimum_required(VERSION 3.25)
project(ds_xex_probe LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if(NOT DEFINED REXSDK_ROOT)
  message(FATAL_ERROR "REXSDK_ROOT must point to the ReXGlue SDK checkout")
endif()
if(NOT DEFINED REXSDK_BIN)
  message(FATAL_ERROR "REXSDK_BIN must point to its win-amd64 library directory")
endif()

add_executable(
  ds_xex_probe
  xex_probe.cpp
  "${REXSDK_ROOT}/src/filesystem/xex.cpp"
  "${REXSDK_ROOT}/src/filesystem/lzx.cpp"
)
target_include_directories(
  ds_xex_probe
  PRIVATE
    "${REXSDK_ROOT}/include"
    "${REXSDK_ROOT}/src"
    "${REXSDK_ROOT}/thirdparty"
    "${REXSDK_ROOT}/thirdparty/excrypt/src"
    "${REXSDK_ROOT}/thirdparty/libmspack/libmspack/mspack"
)
target_link_directories(ds_xex_probe PRIVATE "${REXSDK_BIN}")
target_link_libraries(ds_xex_probe PRIVATE rexbase excrypt mspack)

if(MSVC)
  target_compile_options(
    ds_xex_probe
    PRIVATE /W4 /WX /Zc:preprocessor /wd4201 /wd4251 /wd4275 /utf-8
  )
endif()
