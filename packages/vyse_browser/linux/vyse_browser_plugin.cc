#include "include/vyse_browser/vyse_browser_plugin.h"

#include <dlfcn.h>
#include <flutter_linux/flutter_linux.h>

#include <string>

// The part of the plugin every start of the app loads. It knows nothing of WebKitGTK, which many
// systems don't have and an app that needed it would not start without: the part that does
// (webkit.cc, a library of its own beside this one) is opened when a page is first wanted, on the
// method `start` of `vyse_browser/linux`. That answers false where it, or WebKitGTK, isn't there.

namespace {

struct Plugin {
  FlMethodChannel* channel;
  FlView* view;
  FlBinaryMessenger* messenger;
  bool started = false;
};

// The library's own folder.
std::string Folder() {
  Dl_info info;
  if (!dladdr(reinterpret_cast<void*>(&vyse_browser_plugin_register_with_registrar), &info) || !info.dli_fname) return "";
  const std::string path = info.dli_fname;
  const auto slash = path.rfind('/');
  return slash == std::string::npos ? "" : path.substr(0, slash + 1);
}

bool Start(Plugin* plugin) {
  if (plugin->started) return true;
  if (!plugin->view) return false;
  void* library = dlopen((Folder() + "libvyse_browser_webkit.so").c_str(), RTLD_NOW | RTLD_LOCAL);
  if (!library) {
    g_message("vyse_browser: no browser on this system: %s", dlerror());
    return false;
  }
  auto start = reinterpret_cast<void (*)(FlView*, FlBinaryMessenger*)>(dlsym(library, "vyse_browser_webkit_start"));
  if (!start) return false;
  start(plugin->view, plugin->messenger);
  plugin->started = true;
  return true;
}

void OnCall(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(fl_method_call_get_name(call), "start") == 0) {
    g_autoptr(FlValue) there = fl_value_new_bool(Start(static_cast<Plugin*>(data)));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(there));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

void Free(gpointer data) {
  auto* plugin = static_cast<Plugin*>(data);
  g_clear_object(&plugin->messenger);
  delete plugin;
}

}  // namespace

void vyse_browser_plugin_register_with_registrar(FlPluginRegistrar* registrar) {
  FlBinaryMessenger* messenger = fl_plugin_registrar_get_messenger(registrar);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  auto* plugin = new Plugin{nullptr, fl_plugin_registrar_get_view(registrar), FL_BINARY_MESSENGER(g_object_ref(messenger))};
  // (kept for as long as the app runs, as the messenger keeps its handler)
  plugin->channel = fl_method_channel_new(messenger, "vyse_browser/linux", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(plugin->channel, OnCall, plugin, Free);
}
