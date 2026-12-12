// The whisper bridge's functions (android/app/src/main/cpp/vysetv_whisper.cpp), kept in the app.
// The app's Dart finds them by name at run time (lib/data/subtitles/whisper_sync.dart,
// DynamicLibrary.process()) and no native code calls them, so without this table the linker
// would take nothing from libvyse_whisper.a: an archive gives only what something asks for.
// `used` keeps the table itself where the library goes into the app's own program (Apple TV,
// tool/tvos/make_project.py), which keeps only what is reachable; in the pod's framework
// (macOS, iPhone) every function with a name is kept and found anyway.
//
// (Declared with no arguments: only their addresses are taken here.)
extern void vysetv_whisper_open(void);
extern void vysetv_whisper_close(void);
extern void vysetv_whisper_abort(void);
extern void vysetv_whisper_transcribe(void);
extern void vysetv_whisper_free(void);
extern void vysetv_vad_probs(void);

__attribute__((used, visibility("default")))
void (*const vyse_whisper_keep[])(void) = {
    vysetv_whisper_open,
    vysetv_whisper_close,
    vysetv_whisper_abort,
    vysetv_whisper_transcribe,
    vysetv_whisper_free,
    vysetv_vad_probs,
};
