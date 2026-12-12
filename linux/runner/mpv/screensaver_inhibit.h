#pragma once

namespace vyse {

// Keeps the desktop screensaver off while video plays, over D-Bus.
// Tries org.freedesktop.ScreenSaver first, then org.gnome.SessionManager
// (Cinnamon, MATE, GNOME). Does nothing if neither answers.
class ScreensaverInhibitor {
 public:
  void Acquire(const char* reason);
  void Release();

 private:
  unsigned int cookie_ = 0;
  int mode_ = 0;  // 0 none, 1 freedesktop, 2 session manager
};

}  // namespace vyse
