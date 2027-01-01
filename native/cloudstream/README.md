# The CloudStream engine

Runs extensions made for the CloudStream app (`.cs3` files) for VyseTV. It is not part of the app: who
turns CloudStream extensions on in Settings downloads it (`tool/cloudstream`).

It is the `cs3_engine` package of SkyStream (GPL-3.0, `LICENSE`) with VyseTV's changes, and uses the
extension library of CloudStream (recloudstream, GPL-3.0). VyseTV talks to it a line of JSON at a time;
`engine/engine-core/src/main/kotlin/dev/akash/cs3engine/Engine.kt` says every request and event.

| Folder | What it is |
| --- | --- |
| `engine` | The engine, and its form for computers: extensions are translated to Java's own code |
| `android` | What Android needs on top; there extensions run as they are |
| `android-pack` | The Android engine as one file, opened by `packages/vyse_cloudstream` in a process of its own |
| `ios`, `tool/ios` | For iPhones: a Java inside the app; VyseTV's side is `packages/vyse_cloudstream/ios`. Compiled only on GitHub |
| `older_java` | Parts of newer Java for older Android |
| `test_extension` | A made-up extension and site for the tests |

## Building

1. `tool/build_cloudstream_library.sh` builds CloudStream's library from its source at a pinned commit into `m2`.
   It needs JDK 21 and the Android SDK.
2. Computers: `./gradlew :engine-jvm:dist` in `engine`, then `python tool/cloudstream/build_pack.py` once per system.
3. Android: `./gradlew assembleRelease` in `android-pack`, then `build_pack.py --apk` with the file it made.
4. `python tool/cloudstream/make_list.py` writes the list VyseTV reads. The release key signs it, by hand.
5. All of it on GitHub, iPhone included: `.github/workflows/cloudstream.yml`, only when asked for.
