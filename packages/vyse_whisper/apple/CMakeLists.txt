# whisper.cpp for the Apple builds (macOS, iPhone, Apple TV): one static library,
# libvyse_whisper.a, holding whisper.cpp, its own ggml (CPU, with Apple's Accelerate for the
# matrix work) and the app's bridge (android/app/src/main/cpp/vysetv_whisper.cpp, the same file
# Windows, Linux and Android build). Apple has no llama build to share a ggml with, so the copy
# bundled with whisper.cpp is used. Made by ../tool/build_apple.sh, which says how to run it.
cmake_minimum_required(VERSION 3.21)
project(vyse_whisper C CXX)

get_filename_component(REPO "${CMAKE_CURRENT_LIST_DIR}/../../.." ABSOLUTE)
set(WHISPER_CPP_ROOT "${REPO}/third_party/whisper.cpp")
set(BRIDGE "${REPO}/android/app/src/main/cpp/vysetv_whisper.cpp")
if(NOT EXISTS "${WHISPER_CPP_ROOT}/src/whisper.cpp")
  message(FATAL_ERROR "${WHISPER_CPP_ROOT} is empty: git submodule update --init third_party/whisper.cpp")
endif()

set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_IS_DEV OFF CACHE BOOL "" FORCE)  # (its version reads 1.9.6, as on the other platforms)
set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
set(WHISPER_ALL_WARNINGS OFF CACHE BOOL "" FORCE)
set(WHISPER_CURL OFF CACHE BOOL "" FORCE)
set(WHISPER_SDL2 OFF CACHE BOOL "" FORCE)
set(WHISPER_COREML OFF CACHE BOOL "" FORCE)
# The bridge asks for no GPU (use_gpu = false), so no Metal. Accelerate does the matrix work on
# the CPU (ggml's BLAS backend, which whisper.cpp uses with or without a GPU), where the system
# has the BLAS ggml calls: from macOS 13.3, iOS 16.4 and tvOS 16.4. The iPhone app starts at iOS
# 15.5, so its library goes without (ggml's own CPU code does that work).
option(VYSE_WHISPER_BLAS "Accelerate's BLAS for the matrix work" ON)
set(GGML_METAL OFF CACHE BOOL "" FORCE)
set(GGML_BLAS ${VYSE_WHISPER_BLAS} CACHE BOOL "" FORCE)
set(GGML_BLAS_VENDOR "Apple" CACHE STRING "" FORCE)
set(GGML_ACCELERATE ON CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
set(GGML_BACKEND_DL OFF CACHE BOOL "" FORCE)
add_subdirectory("${WHISPER_CPP_ROOT}" whisper_cpp EXCLUDE_FROM_ALL)

add_library(vyse_whisper_bridge STATIC "${BRIDGE}")
target_compile_features(vyse_whisper_bridge PRIVATE cxx_std_17)
target_link_libraries(vyse_whisper_bridge PRIVATE whisper)

# Every piece the app needs, built by one target; ../tool/build_apple.sh joins their archives
# into libvyse_whisper.a (the names below are the ones it looks for)
set(PARTS vyse_whisper_bridge whisper ggml ggml-base ggml-cpu)
if(VYSE_WHISPER_BLAS)
  list(APPEND PARTS ggml-blas)
endif()
foreach(part IN LISTS PARTS)
  if(NOT TARGET ${part})
    message(FATAL_ERROR "no ${part} target in whisper.cpp's build: was it renamed or switched off?")
  endif()
endforeach()
add_custom_target(vyse_whisper_parts)
add_dependencies(vyse_whisper_parts ${PARTS})
