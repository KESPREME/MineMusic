# The portable core of libminemix, shared by the Android build (CMakeLists.txt in
# this directory) and the host build (tool/mix_render/CMakeLists.txt), so the two
# can never compile different sources or flags for the DSP.
#
# Defines the static library `minemix_core`. Plain C++17, no Android headers.

set(MINEMIX_CPP_DIR "${CMAKE_CURRENT_LIST_DIR}")

add_library(minemix_core STATIC
    "${MINEMIX_CPP_DIR}/minemix.cpp"
    "${MINEMIX_CPP_DIR}/mix_plan.cpp"
    "${MINEMIX_CPP_DIR}/mix_renderer.cpp"
    "${MINEMIX_CPP_DIR}/resampler.cpp")
set_target_properties(minemix_core PROPERTIES
    CXX_STANDARD 17
    CXX_STANDARD_REQUIRED ON
    CXX_EXTENSIONS OFF
    POSITION_INDEPENDENT_CODE ON)
target_include_directories(minemix_core PUBLIC "${MINEMIX_CPP_DIR}")
# SYSTEM: warnings inside the vendored headers are not ours to fix.
target_include_directories(minemix_core SYSTEM PUBLIC
    "${MINEMIX_CPP_DIR}/third_party/signalsmith-stretch/include"
    "${MINEMIX_CPP_DIR}/third_party/signalsmith-linear/include")

if(MSVC)
  # /bigobj: Signalsmith Linear instantiates a lot of templates (its own CMake
  # adds it). /wd4305 /wd4244: MSVC does not honour SYSTEM for those headers'
  # double -> float literals.
  target_compile_options(minemix_core PRIVATE /bigobj /utf-8 /W3 /wd4305 /wd4244)
else()
  target_compile_options(minemix_core PRIVATE -Wall -Wextra)
endif()
