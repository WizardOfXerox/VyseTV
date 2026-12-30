#!/bin/bash
# Checks a built Apple app holds whisper.cpp where its Dart looks for it. whisper_sync.dart looks
# the bridge's functions up by name with DynamicLibrary.process(), which searches every image the
# app has loaded: so each function must be in the export table of the app's own program (Apple
# TV: linked into it) or of vyse_whisper.framework (macOS, iPhone: the pod), and that framework
# must be one the program loads when it starts.
#
#   bash packages/vyse_whisper/tool/check_app.sh path/to/Runner.app
#
# The macOS job and the Apple TV start test also start the app and ask it (VYSE_SELFTEST=whisper,
# lib/core/selftest.dart); this is the check for the builds nothing here can start.
set -euo pipefail

app="${1:?the .app to look into}"
SYMS="vysetv_whisper_open vysetv_whisper_close vysetv_whisper_abort vysetv_whisper_transcribe vysetv_whisper_free vysetv_vad_probs"

if [ -d "$app/Contents" ]; then
  main="$app/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")"
  framework="$app/Contents/Frameworks/vyse_whisper.framework/vyse_whisper"
else
  main="$app/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Info.plist")"
  framework="$app/Frameworks/vyse_whisper.framework/vyse_whisper"
fi
[ -f "$main" ] || { echo "::error::no program in $app"; exit 1; }

if [ -e "$framework" ]; then
  image="$framework"
  loads="$(otool -L "$main")"
  if ! grep -q '@rpath/vyse_whisper.framework/' <<< "$loads"; then
    echo "::error::vyse_whisper.framework is in the app, but $(basename "$main") does not load it: Dart's look-up would not find it"
    head -n 40 <<< "$loads"
    exit 1
  fi
  echo "$(basename "$main") loads vyse_whisper.framework"
elif [ -f "$main.debug.dylib" ]; then
  # (a debug build from Xcode: the program is a stub that loads <program>.debug.dylib, where the
  # app's own code is; the Apple TV simulator's start test is one)
  image="$main.debug.dylib"
else
  image="$main"
fi
echo "whisper.cpp should be in: ${image#"$app"/} ($(lipo -archs "$image"), $(( $(stat -L -f%z "$image") / 1048576 )) MB)"

archs="$(lipo -archs "$image")"
# The export table is what dyld's look-up reads (dyld_info shows it); the symbol table (nm) is the
# fallback where dyld_info is missing, and only a hint where it is not (a stripped program keeps
# its exports and loses its symbol table)
bad=0
for arch in $archs; do
  exports="$(xcrun dyld_info -arch "$arch" -exports "$image" 2>/dev/null || true)"
  symbols="$(nm -gU -arch "$arch" "$image" 2>/dev/null || true)"
  [ -n "$exports" ] || echo "::warning::no dyld_info answer for $arch: only the symbol table is checked"
  for sym in $SYMS; do
    if [ -n "$exports" ] && ! grep -q -E "[[:space:]]_$sym\$" <<< "$exports"; then
      echo "::error::$sym is not in the export table of ${image#"$app"/} ($arch)"
      bad=1
    fi
    if ! grep -q " T _$sym\$" <<< "$symbols"; then
      if [ -n "$exports" ]; then
        echo "::warning::$sym is not in the symbol table of ${image#"$app"/} ($arch)"
      else
        echo "::error::$sym is not a function ${image#"$app"/} shows ($arch)"
        bad=1
      fi
    fi
  done
done
[ "$bad" = 0 ] || exit 1
echo "whisper.cpp: the bridge's $(echo "$SYMS" | wc -w | tr -d ' ') functions are exported by ${image#"$app"/} for $archs"
