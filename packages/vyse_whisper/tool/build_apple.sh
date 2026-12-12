#!/bin/bash
# Builds whisper.cpp (speech to words, for automatic subtitle sync) for one Apple platform, as
# the xcframework the app links (see ../README.md):
#
#   bash packages/vyse_whisper/tool/build_apple.sh <platform> <where/VyseWhisper.xcframework>
#
#   macos     Intel and Apple silicon in one library, macOS 14.0 and newer (the app's floor)
#   ios       iPhone and iPad, iOS 15.5 and newer
#   ios-sim   the iPhone simulator (Apple silicon)
#   tvos      Apple TV, tvOS 17.0 and newer
#   tvos-sim  the Apple TV simulator (Apple silicon)
#
# Needs a Mac with Xcode and CMake, and third_party/whisper.cpp checked out
# (git submodule update --init third_party/whisper.cpp). The GitHub jobs macos, ios, tvos and
# tvos-start run it before the app's build. The xcframework holds one static library,
# libvyse_whisper.a: whisper.cpp, its ggml (CPU, and Accelerate but for iPhone) and the app's bridge
# (android/app/src/main/cpp/vysetv_whisper.cpp), built from ../apple/CMakeLists.txt.
set -euo pipefail

platform="${1:?which platform: macos, ios, ios-sim, tvos or tvos-sim}"
out="${2:?where the xcframework goes}"
here="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$here/../.." && pwd)"
builds="$here/build"

[ -f "$repo/third_party/whisper.cpp/src/whisper.cpp" ] || {
  echo "third_party/whisper.cpp is empty: git submodule update --init third_party/whisper.cpp" >&2
  exit 1
}
echo "whisper.cpp $(git -C "$repo/third_party/whisper.cpp" describe --tags --always 2>/dev/null || echo '?') for $platform"
mkdir -p "$builds"

# One architecture of one platform: builds every piece (CMake's Xcode generator, as whisper.cpp's
# and llama.cpp's own Apple builds use it) and joins their archives into $builds/<slice>/libvyse_whisper.a.
# One architecture at a time: ggml picks its CPU code by the architecture, and a build for two
# at once gets its slow generic code on both.
build_slice() {
  local slice="$1" sdk="$2" arch="$3" floor="$4" system="${5:-}" blas="${6:-ON}"
  local build="$builds/$slice"
  # (-Werror=unguarded-availability: a system function newer than the platform's floor, called
  # without a check, would be missing on the oldest devices: the build stops instead)
  local flags="-Wno-macro-redefined -Wno-shorten-64-to-32 -Wno-unused-command-line-argument -Werror=unguarded-availability -Werror=unguarded-availability-new"
  local args=(-G Xcode
    -DCMAKE_OSX_SYSROOT="$sdk"
    -DCMAKE_OSX_ARCHITECTURES="$arch"
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$floor"
    -DCMAKE_XCODE_ATTRIBUTE_SUPPORTED_PLATFORMS="$sdk"
    -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_REQUIRED=NO
    -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO
    -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY=
    -DVYSE_WHISPER_BLAS="$blas"
    "-DCMAKE_C_FLAGS=$flags"
    "-DCMAKE_CXX_FLAGS=$flags")
  [ -z "$system" ] || args+=(-DCMAKE_SYSTEM_NAME="$system")
  rm -rf "$build"
  echo "== $slice ($sdk, $arch, from $floor, Accelerate's BLAS $blas)"
  cmake -S "$here/apple" -B "$build" "${args[@]}" > "$build.configure.log" 2>&1 || {
    tail -n 80 "$build.configure.log"
    echo "configuring $slice failed (the whole of it: $build.configure.log)" >&2
    exit 1
  }
  grep -E 'whisper.cpp version|BLAS|Accelerate|detected|Unknown|generic' "$build.configure.log" | head -n 20 || true
  cmake --build "$build" --config Release --target vyse_whisper_parts -- -quiet -jobs "$(sysctl -n hw.ncpu)"
  local parts=() name found names=(vyse_whisper_bridge whisper ggml ggml-base ggml-cpu)
  [ "$blas" = OFF ] || names+=(ggml-blas)
  for name in "${names[@]}"; do
    found="$(find "$build" -name "lib$name.a" -path '*Release*')"
    if [ -z "$found" ] || [ "$(printf '%s\n' "$found" | wc -l | tr -d ' ')" != 1 ]; then
      echo "$slice: lib$name.a: expected one, found: ${found:-none}" >&2
      exit 1
    fi
    parts+=("$found")
  done
  xcrun libtool -static -no_warning_for_no_symbols -o "$build/libvyse_whisper.a" "${parts[@]}"
}

case "$platform" in
  macos)
    build_slice macos-arm64 macosx arm64 14.0
    build_slice macos-x86_64 macosx x86_64 14.0
    mkdir -p "$builds/macos"
    lib="$builds/macos/libvyse_whisper.a"
    lipo -create "$builds/macos-arm64/libvyse_whisper.a" "$builds/macos-x86_64/libvyse_whisper.a" -output "$lib"
    ;;
  # (no BLAS on iPhone: Accelerate has the one ggml calls from iOS 16.4, the app runs from 15.5)
  ios)      build_slice ios iphoneos arm64 15.5 iOS OFF;            lib="$builds/ios/libvyse_whisper.a" ;;
  ios-sim)  build_slice ios-sim iphonesimulator arm64 15.5 iOS OFF; lib="$builds/ios-sim/libvyse_whisper.a" ;;
  tvos)     build_slice tvos appletvos arm64 17.0 tvOS;            lib="$builds/tvos/libvyse_whisper.a" ;;
  tvos-sim) build_slice tvos-sim appletvsimulator arm64 17.0 tvOS; lib="$builds/tvos-sim/libvyse_whisper.a" ;;
  *) echo "no such platform: $platform (macos, ios, ios-sim, tvos, tvos-sim)" >&2; exit 2 ;;
esac

# The bridge's functions are what the app's Dart looks up by name (lib/data/subtitles/whisper_sync.dart)
for arch in $(lipo -archs "$lib"); do
  missing=""
  symbols="$(nm -gU -arch "$arch" "$lib" 2>/dev/null || true)"
  for sym in vysetv_whisper_open vysetv_whisper_close vysetv_whisper_abort vysetv_whisper_transcribe vysetv_whisper_free vysetv_vad_probs; do
    grep -q " T _$sym\$" <<< "$symbols" || missing="$missing $sym"
  done
  [ -z "$missing" ] || { echo "not in libvyse_whisper.a ($arch):$missing" >&2; exit 1; }
done

rm -rf "$out"
mkdir -p "$(dirname "$out")"
xcodebuild -create-xcframework -library "$lib" -output "$out" > /dev/null
echo "$out: $(lipo -archs "$lib"), $(( $(stat -f%z "$lib") / 1048576 )) MB"
plutil -p "$out/Info.plist" | grep -E 'LibraryIdentifier|SupportedPlatform'
