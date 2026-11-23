# Host build of the AutoMix native core (no Android, no NDK). Same sources and
# flags as libminemix via minemix_core.cmake, so a render test that passes here
# is exercising the code the phone runs.
#
#   cmake -S tool/mix_render -B build/mix_render
#   cmake --build build/mix_render --config Release
#   ctest --test-dir build/mix_render -C Release --output-on-failure
#
# Windows: the default generator is the newest Visual Studio found; Linux/macOS:
# any C++17 compiler. Nothing here needs a network or a package manager.
cmake_minimum_required(VERSION 3.16)
project(mix_render LANGUAGES CXX)

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE Release)
endif()

include("${CMAKE_CURRENT_SOURCE_DIR}/../../packages/just_audio/android/src/main/cpp/minemix_core.cmake")

add_executable(mix_render main.cpp render_tests.cpp resampler_tests.cpp)
target_link_libraries(mix_render PRIVATE minemix_core)
set_target_properties(mix_render PROPERTIES CXX_STANDARD 17 CXX_STANDARD_REQUIRED ON)

enable_testing()
add_test(NAME self_test COMMAND mix_render --self-test)
add_test(NAME render_tests COMMAND mix_render --test)
add_test(NAME resampler_tests COMMAND mix_render --resampler-test)
