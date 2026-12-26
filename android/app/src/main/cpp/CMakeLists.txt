cmake_minimum_required(VERSION 3.22.1)
project(sada_whisper LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

# Detect optional whisper.cpp source tree (cloned via scripts/setup_whisper_cpp.sh)
set(WHISPER_DIR "${CMAKE_CURRENT_SOURCE_DIR}/whisper.cpp")
set(HAS_WHISPER OFF)
if(EXISTS "${WHISPER_DIR}/CMakeLists.txt")
    set(HAS_WHISPER ON)
    message(STATUS "Sada: Found whisper.cpp at ${WHISPER_DIR} — enabling real native STT")
    set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
    set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
    set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
    set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
    set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
    add_subdirectory("${WHISPER_DIR}" "${CMAKE_CURRENT_BINARY_DIR}/whisper_build")
else()
    message(STATUS "Sada: whisper.cpp not yet cloned — compiling VAD + JNI stub safely")
endif()

add_library(sada_whisper SHARED
    vad_processor.cpp
    whisper_jni.cpp
)

# High-performance vectorization flags for ARM64 Android CPUs
if(ANDROID_ABI STREQUAL "arm64-v8a")
    target_compile_options(sada_whisper PRIVATE -O3 -ffast-math -march=armv8-a+fp+simd)
else()
    target_compile_options(sada_whisper PRIVATE -O3 -ffast-math)
endif()

target_include_directories(sada_whisper PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")

if(HAS_WHISPER)
    target_compile_definitions(sada_whisper PRIVATE SADA_HAS_WHISPER=1)
    target_include_directories(sada_whisper PRIVATE
        "${WHISPER_DIR}/include"
        "${WHISPER_DIR}/ggml/include"
    )
    target_link_libraries(sada_whisper PRIVATE whisper log android)
else()
    target_compile_definitions(sada_whisper PRIVATE SADA_HAS_WHISPER=0)
    if(ANDROID)
        target_link_libraries(sada_whisper PRIVATE log android)
    endif()
endif()
