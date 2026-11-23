# libminemix.so: the native half of AutoMix v2 (docs/PLAN-automix-v2.md).
#
# Built by the just_audio module (android/build.gradle, externalNativeBuild) for
# the ABIs Flutter ships: arm64-v8a, armeabi-v7a, x86_64. The portable core is in
# minemix_core.cmake, shared with the host build in tool/mix_render.
cmake_minimum_required(VERSION 3.22)
project(minemix_android LANGUAGES CXX)

include("${CMAKE_CURRENT_LIST_DIR}/minemix_core.cmake")

# A debug APK would otherwise build the DSP at -O0, far too slow to run on the
# audio path; -O2 comes after CMake's own flags so it wins in every build type.
target_compile_options(minemix_core PRIVATE -O2 -ffunction-sections -fdata-sections)

add_library(minemix SHARED jni.cpp)
target_link_libraries(minemix PRIVATE minemix_core)
target_compile_options(minemix PRIVATE -O2 -fvisibility=hidden -Wall -Wextra)

# Android 15+ devices may use 16 KB memory pages: every LOAD segment must be
# aligned to 16 KB or the library does not load there (Google Play requires it
# for apps targeting Android 15+). NDK r28 does this by default; spelled out so a
# pinned older NDK cannot silently regress it.
target_link_options(minemix PRIVATE
    -Wl,-z,max-page-size=16384
    -Wl,--gc-sections
    -Wl,--exclude-libs,ALL)
