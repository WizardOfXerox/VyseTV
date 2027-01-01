# vyse_cloudstream

## Android

The Android side of VyseTV's CloudStream support. It has no engine in it: `EngineService` opens the
downloaded one (`engine.apk`, never installed; built by `native/cloudstream/android-pack`) in the process
`:cloudstream`, and joins it to the app by a pair of sockets that speak the engine's own protocol, a JSON
line at a time.

- Nothing here runs until the app asks for the engine. The process ends with the app, or when the app closes the line.
- The engine sees Android's own classes and nothing of VyseTV's: its class loader has no way to them.
- Its folders and preferences are its own. That keeps things tidy; it is not a wall. An extension runs with the app's permissions.

## iPhone and iPad

`ios` runs the engine in a Java machine inside the app (OpenJDK's Zero, built by `native/cloudstream/tool/ios`).
A normal build has no such machine: the plugin is then empty and VyseTV says that the device can't run
extensions itself. With `Frameworks/OpenJDKRuntime.xcframework` in place the same build has it, asleep until
extensions are turned on; the engine's own files are still a download. It has only ever been compiled, if that:
see the job `cloudstream-ios` in `.github/workflows/cloudstream.yml`.
