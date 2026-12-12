#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include <memory>
#include <string>
#include <vector>

#include "gamepads.h"
#include "now_playing.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // "vyse/taskbar": flash the taskbar button, and the unread badge on it (Party messages).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> taskbar_channel_;

  // "vyse/process": helper processes (the torrent engine) that must die with VyseTV, however it
  // ends. They go in a job object that kills everything in it when its last handle closes, which
  // Windows does itself when this process exits, crashes or is ended from Task Manager.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> process_channel_;
  // Installed font families, for Settings > Subtitles (libass finds them by name).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> fonts_channel_;
  // "vyse/folders": Windows' own folder picker (Settings > Downloads > Folder).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> folders_channel_;
  // "vyse/gamepad": game controllers, for lib/dpad/gamepad.dart (gamepads.h)
  std::unique_ptr<Gamepads> gamepads_;
  // "vyse/now_playing": what plays, in Windows' media box, and its buttons (now_playing.h)
  std::unique_ptr<NowPlaying> now_playing_;
  HANDLE kill_job_ = nullptr;
  HICON badge_icon_ = nullptr;
  void SetBadge(const std::vector<uint8_t>* rgba, int width, int height, const std::wstring& label);

  // "vyse/window": the colour behind the app (the theme's background, from Dart). While the window
  // is resized, Windows shows the window's own background where the picture hasn't caught up
  // yet; unpainted, that flashed white (2026-12-11). One brush each for this window's class and
  // the Flutter view's, so neither class deletes the other's.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_channel_;
  HBRUSH top_brush_ = nullptr;
  HBRUSH view_brush_ = nullptr;
  int dark_frame_ = -1;  // -1: Windows' own setting, else the app's (0 light, 1 dark)
  void SetBackground(COLORREF color);
  void ApplyDarkFrame();
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
