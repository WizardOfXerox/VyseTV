# vyse_whisper

whisper.cpp (speech to words) for automatic subtitle sync on Apple devices. The app's Dart
(`lib/data/subtitles/whisper_sync.dart`) finds the bridge's functions by name with
`DynamicLibrary.process()`; when they are missing, Settings hides "Recognise the words spoken".

| Platform | How whisper.cpp gets into the app |
| --- | --- |
| Windows, Linux, Android (64-bit) | compiled into `vysetv_llama` with llama.cpp's ggml (`windows/llama`, `linux/llama`, `android/app/src/main/cpp`) |
| macOS, iPhone, iPad | this plugin's pod: `darwin/VyseWhisper.xcframework`, linked into the pod's framework |
| Apple TV | `tvos/Frameworks/VyseWhisper.xcframework`, linked into the app's own program (`tool/tvos/make_project.py`) |
| LG, Samsung | not at all |

## Pieces

- `../../third_party/whisper.cpp`: whisper.cpp v1.9.6, a git submodule.
- `apple/CMakeLists.txt`: whisper.cpp with its own ggml (Apple has no llama build to share one
  with): CPU code for the one architecture being built, no Metal (the bridge asks for no GPU),
  plus the bridge, `android/app/src/main/cpp/vysetv_whisper.cpp`. Accelerate does the matrix work
  on Mac and Apple TV; not on iPhone, where the BLAS ggml calls arrived in iOS 16.4 and the app
  runs from 15.5. A system function newer than a platform's floor stops the build
  (`-Werror=unguarded-availability`) rather than go missing on the oldest devices.
- `tool/build_apple.sh <macos|ios|ios-sim|tvos|tvos-sim> <out>`: builds those and joins them into
  one static library, `libvyse_whisper.a`, in an xcframework. The Mac library holds an Intel and
  an Apple silicon build, made one at a time (a build for both at once gets ggml's slow generic
  code).
- `darwin/Classes/vyse_whisper_keep.c`: a table of the bridge's six functions. Nothing native
  calls them, so without it the linker would take nothing from the library; on Apple TV the table
  is also what keeps them in the app's program. The Apple TV project compiles the same file.
- `tool/check_app.sh <App.app>`: after a build, checks the six functions are in the export table
  of the image Dart searches, and that the program loads the framework.
- `lib/core/selftest.dart` (in the app): started with `VYSE_SELFTEST=whisper`, the app looks the
  functions up the way `whisper_sync.dart` does and quits with 0 or 1; with
  `VYSE_SELFTEST_MODEL=<ggml model>` it also loads the model and listens to two seconds of silence.

## Builds

The GitHub jobs (`.github/workflows/build.yml`) fetch only this submodule, run
`build_apple.sh` before the app's build and `check_app.sh` after it:

- `macos`: `darwin/VyseWhisper.xcframework` (Intel and Apple silicon); the app is also started
  with `VYSE_SELFTEST=whisper`, once without a model and once with whisper.cpp's empty test model.
- `ios`: `darwin/VyseWhisper.xcframework` (iPhone); checked with `check_app.sh` only (nothing on a
  Mac runner starts an iPhone build).
- `tvos`: `tvos/Frameworks/VyseWhisper.xcframework`; `tvos-start` builds the simulator's and starts
  the app in the simulated Apple TV with `VYSE_SELFTEST=whisper`.

To build the iPhone or Mac app by hand on a Mac:

```
git submodule update --init third_party/whisper.cpp
bash packages/vyse_whisper/tool/build_apple.sh ios packages/vyse_whisper/darwin/VyseWhisper.xcframework
flutter build ios
```

whisper.cpp and its ggml are MIT licensed (`third_party/whisper.cpp/LICENSE`).
