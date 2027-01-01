#include "include/vyse_browser/vyse_browser_plugin_c_api.h"

#include <flutter/plugin_registrar_windows.h>

#include "vyse_browser_plugin.h"

void VyseBrowserPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  vyse_browser::VyseBrowserPlugin::RegisterWithRegistrar(
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}
