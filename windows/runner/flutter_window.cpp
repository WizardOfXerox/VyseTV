#include "flutter_window.h"

#include <algorithm>
#include <optional>
#include <set>
#include <string>
#include <vector>

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <shobjidl.h>

#include "flutter/generated_plugin_registrant.h"
#include "mpv/display_mode_manager.h"
#include "mpv/mpv_plugin.h"
#include "utils.h"

namespace {

// The window is shown when the app draws its first frame. Should it never draw one, this timer
// shows the window anyway (see OnCreate).
constexpr UINT_PTR kShowAnywayTimerId = 0x5651;
constexpr UINT kShowAnywayAfterMs = 3500;

// A 32-bit icon from straight (not premultiplied) RGBA pixels.
HICON IconFromRgba(const std::vector<uint8_t>& rgba, int width, int height) {
  if (width <= 0 || height <= 0 || rgba.size() < static_cast<size_t>(width) * height * 4) return nullptr;
  BITMAPV5HEADER bi = {};
  bi.bV5Size = sizeof(bi);
  bi.bV5Width = width;
  bi.bV5Height = -height;  // top-down
  bi.bV5Planes = 1;
  bi.bV5BitCount = 32;
  bi.bV5Compression = BI_BITFIELDS;
  bi.bV5RedMask = 0x00FF0000;
  bi.bV5GreenMask = 0x0000FF00;
  bi.bV5BlueMask = 0x000000FF;
  bi.bV5AlphaMask = 0xFF000000;
  void* bits = nullptr;
  HDC dc = GetDC(nullptr);
  HBITMAP color = CreateDIBSection(dc, reinterpret_cast<BITMAPINFO*>(&bi), DIB_RGB_COLORS, &bits, nullptr, 0);
  ReleaseDC(nullptr, dc);
  if (!color || !bits) return nullptr;
  auto* px = static_cast<uint8_t*>(bits);
  for (size_t i = 0; i < static_cast<size_t>(width) * height; i++) {
    px[i * 4 + 0] = rgba[i * 4 + 2];  // B
    px[i * 4 + 1] = rgba[i * 4 + 1];  // G
    px[i * 4 + 2] = rgba[i * 4 + 0];  // R
    px[i * 4 + 3] = rgba[i * 4 + 3];  // A
  }
  HBITMAP mask = CreateBitmap(width, height, 1, 1, nullptr);
  ICONINFO ii = {};
  ii.fIcon = TRUE;
  ii.hbmMask = mask;
  ii.hbmColor = color;
  HICON icon = CreateIconIndirect(&ii);
  DeleteObject(color);
  DeleteObject(mask);
  return icon;
}

// Every installed font family, sorted, without the vertical-writing "@" twins.
int CALLBACK CollectFontFamily(const LOGFONTW* lf, const TEXTMETRICW*, DWORD, LPARAM param) {
  if (lf->lfFaceName[0] != L'@') reinterpret_cast<std::set<std::wstring>*>(param)->insert(lf->lfFaceName);
  return 1;
}

std::string Utf8(const std::wstring& w) {
  if (w.empty()) return {};
  const int n = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
  std::string out(static_cast<size_t>(n), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), out.data(), n, nullptr, nullptr);
  return out;
}

flutter::EncodableList InstalledFontFamilies() {
  std::set<std::wstring> names;
  LOGFONTW lf = {};
  lf.lfCharSet = DEFAULT_CHARSET;
  HDC dc = GetDC(nullptr);
  EnumFontFamiliesExW(dc, &lf, CollectFontFamily, reinterpret_cast<LPARAM>(&names), 0);
  ReleaseDC(nullptr, dc);
  std::vector<std::string> sorted;
  for (const auto& n : names) sorted.push_back(Utf8(n));
  std::sort(sorted.begin(), sorted.end(), [](const std::string& a, const std::string& b) {
    return _stricmp(a.c_str(), b.c_str()) < 0;
  });
  flutter::EncodableList list;
  for (const auto& n : sorted) list.push_back(flutter::EncodableValue(n));
  return list;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  // The mpv player (video + music cores), see windows/runner/mpv/.
  MpvPlayerPluginRegisterWithRegistrar(flutter_controller_->engine()->GetRegistrarForPlugin("MpvPlayerPlugin"));
  MpvAudioPlayerPluginRegisterWithRegistrar(
      flutter_controller_->engine()->GetRegistrarForPlugin("MpvAudioPlayerPlugin"));
  MpvAudio2PlayerPluginRegisterWithRegistrar(
      flutter_controller_->engine()->GetRegistrarForPlugin("MpvAudio2PlayerPlugin"));
  MpvAudio3PlayerPluginRegisterWithRegistrar(
      flutter_controller_->engine()->GetRegistrarForPlugin("MpvAudio3PlayerPlugin"));
  MpvAudioListenerPluginRegisterWithRegistrar(
      flutter_controller_->engine()->GetRegistrarForPlugin("MpvAudioListenerPlugin"));

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // helper processes that live and die with VyseTV
  process_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "vyse/process",
      &flutter::StandardMethodCodec::GetInstance());
  process_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        // "startHidden": a command line run with no window at all, outliving VyseTV (the updater's
        // script: started the usual way, each tool it ran opened a console window of its own)
        if (call.method_name() == "startHidden") {
          const auto* line = std::get_if<std::string>(call.arguments());
          if (!line || line->empty()) return result->Error("bad-args", "startHidden takes a command line");
          int n = MultiByteToWideChar(CP_UTF8, 0, line->data(), static_cast<int>(line->size()), nullptr, 0);
          std::vector<wchar_t> cmd(static_cast<size_t>(n) + 1, L'\0');
          MultiByteToWideChar(CP_UTF8, 0, line->data(), static_cast<int>(line->size()), cmd.data(), n);
          STARTUPINFOW si = {};
          si.cb = sizeof(si);
          si.dwFlags = STARTF_USESHOWWINDOW;
          si.wShowWindow = SW_HIDE;
          PROCESS_INFORMATION pi = {};
          // a console of its own that is never shown (its tools share it), its own process group,
          // and out of any job VyseTV was started in, so closing VyseTV doesn't end it
          DWORD flags = CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP | CREATE_UNICODE_ENVIRONMENT;
          BOOL ok = CreateProcessW(nullptr, cmd.data(), nullptr, nullptr, FALSE, flags | CREATE_BREAKAWAY_FROM_JOB, nullptr, nullptr, &si, &pi);
          if (!ok && GetLastError() == ERROR_ACCESS_DENIED) {
            ok = CreateProcessW(nullptr, cmd.data(), nullptr, nullptr, FALSE, flags, nullptr, nullptr, &si, &pi);
          }
          if (!ok) return result->Success(flutter::EncodableValue(false));
          CloseHandle(pi.hThread);
          CloseHandle(pi.hProcess);
          return result->Success(flutter::EncodableValue(true));
        }
        if (call.method_name() != "adopt") return result->NotImplemented();
        const auto* pid = std::get_if<int32_t>(call.arguments());
        if (!pid) return result->Error("bad-args", "adopt takes a process id");
        if (!kill_job_) {
          kill_job_ = CreateJobObjectW(nullptr, nullptr);
          if (kill_job_) {
            JOBOBJECT_EXTENDED_LIMIT_INFORMATION info = {};
            info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
            SetInformationJobObject(kill_job_, JobObjectExtendedLimitInformation, &info, sizeof(info));
          }
        }
        bool ok = false;
        if (kill_job_) {
          HANDLE proc = OpenProcess(PROCESS_SET_QUOTA | PROCESS_TERMINATE, FALSE, static_cast<DWORD>(*pid));
          if (proc) {
            ok = AssignProcessToJobObject(kill_job_, proc) != FALSE;
            CloseHandle(proc);
          }
        }
        result->Success(flutter::EncodableValue(ok));
      });

  // Settings > Subtitles: the fonts libass can use here
  fonts_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "vyse/fonts",
      &flutter::StandardMethodCodec::GetInstance());
  fonts_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() != "families") return result->NotImplemented();
        result->Success(flutter::EncodableValue(InstalledFontFamilies()));
      });

  // Settings > Downloads > Folder: Windows' own "Select Folder" dialog, over VyseTV's window.
  // "pick" takes {title, start} (both optional) and answers the folder's path, or null.
  folders_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "vyse/folders",
      &flutter::StandardMethodCodec::GetInstance());
  folders_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        // "pick": a folder (where downloads go). "pickFile": a subtitle file to load in the player,
        // in the same dialog owned by this window, so it opens in front of the app (full screen too);
        // with "pattern" and "patternName", files of another kind (an EPUB book: "*.epub")
        const bool pickFile = call.method_name() == "pickFile";
        if (!pickFile && call.method_name() != "pick") return result->NotImplemented();
        std::wstring title, start, pattern, pattern_name;
        bool pickBook = false;
        if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
          auto kindIt = args->find(flutter::EncodableValue("kind"));
          if (kindIt != args->end()) {
            if (const auto* ks = std::get_if<std::string>(&kindIt->second)) pickBook = (*ks == "book");
          }
          auto text = [args](const char* key) -> std::wstring {
            auto it = args->find(flutter::EncodableValue(key));
            if (it == args->end()) return L"";
            const auto* s = std::get_if<std::string>(&it->second);
            if (!s || s->empty()) return L"";
            int n = MultiByteToWideChar(CP_UTF8, 0, s->data(), static_cast<int>(s->size()), nullptr, 0);
            std::wstring w(n, L'\0');
            MultiByteToWideChar(CP_UTF8, 0, s->data(), static_cast<int>(s->size()), w.data(), n);
            return w;
          };
          title = text("title");
          start = text("start");
          pattern = text("pattern");
          pattern_name = text("patternName");
        }
        IFileOpenDialog* dialog = nullptr;
        if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog)))) {
          return result->Error("unavailable", "The folder picker could not be opened");
        }
        DWORD options = 0;
        dialog->GetOptions(&options);
        if (pickFile) {
          dialog->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST | FOS_PATHMUSTEXIST);
          const bool own = !pattern.empty() && !pattern_name.empty();
          const COMDLG_FILTERSPEC types[] = {
              {own ? pattern_name.c_str() : (pickBook ? L"Books & Comics (*.epub, *.cbz)" : L"Subtitles (*.srt, *.vtt, *.ass, *.ssa, *.sub)"),
               own ? pattern.c_str() : (pickBook ? L"*.epub;*.cbz" : L"*.srt;*.vtt;*.ass;*.ssa;*.sub")},
              {L"All files", L"*.*"},
          };
          dialog->SetFileTypes(2, types);
          dialog->SetFileTypeIndex(1);
        } else {
          dialog->SetOptions(options | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST);
        }
        if (!title.empty()) dialog->SetTitle(title.c_str());
        if (!start.empty()) {
          IShellItem* folder = nullptr;
          if (SUCCEEDED(SHCreateItemFromParsingName(start.c_str(), nullptr, IID_PPV_ARGS(&folder)))) {
            dialog->SetFolder(folder);
            folder->Release();
          }
        }
        std::optional<std::string> picked;
        if (SUCCEEDED(dialog->Show(GetHandle()))) {
          IShellItem* item = nullptr;
          if (SUCCEEDED(dialog->GetResult(&item))) {
            PWSTR path = nullptr;
            if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path)) && path) {
              picked = Utf8FromUtf16(path);
              CoTaskMemFree(path);
            }
            item->Release();
          }
        }
        dialog->Release();
        if (picked) return result->Success(flutter::EncodableValue(*picked));
        result->Success();
      });

  // Party: flash the taskbar button for a message, and show the unread count on it
  taskbar_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "vyse/taskbar",
      &flutter::StandardMethodCodec::GetInstance());
  taskbar_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        HWND hwnd = GetHandle();
        if (call.method_name() == "flash") {
          // orange until the window comes to the front, like Discord
          if (hwnd && GetForegroundWindow() != hwnd) {
            FLASHWINFO fi = {};
            fi.cbSize = sizeof(fi);
            fi.hwnd = hwnd;
            fi.dwFlags = FLASHW_TRAY | FLASHW_TIMERNOFG;
            FlashWindowEx(&fi);
          }
          result->Success();
        } else if (call.method_name() == "badge") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) {
            SetBadge(nullptr, 0, 0, L"");
            return result->Success();
          }
          auto get = [args](const char* key) -> const flutter::EncodableValue* {
            auto it = args->find(flutter::EncodableValue(key));
            return it == args->end() ? nullptr : &it->second;
          };
          const auto* w = get("w");
          const auto* h = get("h");
          const auto* px = get("rgba");
          const auto* label = get("label");
          std::wstring text;
          if (label) {
            if (const auto* l = std::get_if<std::string>(label)) text.assign(l->begin(), l->end());
          }
          if (w && h && px && std::holds_alternative<int32_t>(*w) && std::holds_alternative<int32_t>(*h) &&
              std::holds_alternative<std::vector<uint8_t>>(*px)) {
            SetBadge(&std::get<std::vector<uint8_t>>(*px), std::get<int32_t>(*w), std::get<int32_t>(*h), text);
          }
          result->Success();
        } else {
          result->NotImplemented();
        }
      });

  // Game controllers: read once the app turns them on (Settings can turn them off)
  gamepads_ = std::make_unique<Gamepads>(flutter_controller_->engine()->messenger(), GetHandle());
  now_playing_ = std::make_unique<NowPlaying>(flutter_controller_->engine()->messenger(), GetHandle());

  // The colour behind the app: dark until the app sends its theme's (lib/core/platform/window_background.dart)
  SetBackground(RGB(0, 0, 0));
  window_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "vyse/window",
      &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() != "background") return result->NotImplemented();
        const auto* args = call.arguments();
        int64_t argb = 0;
        if (const auto* v = args ? std::get_if<int32_t>(args) : nullptr) {
          argb = static_cast<uint32_t>(*v);
        } else if (const auto* w = args ? std::get_if<int64_t>(args) : nullptr) {
          argb = *w;
        } else {
          return result->Error("bad-args", "an ARGB colour");
        }
        SetBackground(RGB((argb >> 16) & 0xFF, (argb >> 8) & 0xFF, argb & 0xFF));
        result->Success();
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (HWND hwnd = this->GetHandle()) ::KillTimer(hwnd, kShowAnywayTimerId);
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  // A start that never draws a frame must not leave VyseTV running with no window: nothing to
  // see, nothing to close, and one more copy in Task Manager with every try (two testers,
  // 2026-12-12). After a while the window is shown as it is, and its close button ends the
  // program. (A start that draws has shown the window long before, and this does nothing.)
  ::SetTimer(GetHandle(), kShowAnywayTimerId, kShowAnywayAfterMs, nullptr);

  return true;
}

void FlutterWindow::SetBadge(const std::vector<uint8_t>* rgba, int width, int height, const std::wstring& label) {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  ITaskbarList3* taskbar = nullptr;
  if (FAILED(CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&taskbar))) || !taskbar) return;
  if (SUCCEEDED(taskbar->HrInit())) {
    HICON icon = rgba ? IconFromRgba(*rgba, width, height) : nullptr;
    taskbar->SetOverlayIcon(hwnd, icon, icon ? label.c_str() : nullptr);
    if (badge_icon_) DestroyIcon(badge_icon_);
    badge_icon_ = icon;
  }
  taskbar->Release();
}

void FlutterWindow::OnDestroy() {
  gamepads_ = nullptr;
  now_playing_ = nullptr;
  taskbar_channel_ = nullptr;
  fonts_channel_ = nullptr;
  if (badge_icon_) {
    DestroyIcon(badge_icon_);
    badge_icon_ = nullptr;
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::SetBackground(COLORREF color) {
  HBRUSH top = CreateSolidBrush(color);
  HBRUSH view = CreateSolidBrush(color);
  if (!top || !view) {
    if (top) DeleteObject(top);
    if (view) DeleteObject(view);
    return;
  }
  if (HWND hwnd = GetHandle()) {
    SetClassLongPtrW(hwnd, GCLP_HBRBACKGROUND, reinterpret_cast<LONG_PTR>(top));
    InvalidateRect(hwnd, nullptr, TRUE);
  }
  if (flutter_controller_ && flutter_controller_->view()) {
    if (HWND v = flutter_controller_->view()->GetNativeWindow()) {
      SetClassLongPtrW(v, GCLP_HBRBACKGROUND, reinterpret_cast<LONG_PTR>(view));
    }
  }
  // (the classes now hold the new brushes: the old ones are this window's to delete)
  if (top_brush_) DeleteObject(top_brush_);
  if (view_brush_) DeleteObject(view_brush_);
  top_brush_ = top;
  view_brush_ = view;

  // Windows' own frame, drawn around the window while it's resized, follows the app: dark for a
  // dark app even when Windows is set to light
  const int luma = (GetRValue(color) * 299 + GetGValue(color) * 587 + GetBValue(color) * 114) / 1000;
  dark_frame_ = luma < 128 ? 1 : 0;
  ApplyDarkFrame();
}

void FlutterWindow::ApplyDarkFrame() {
  HWND hwnd = GetHandle();
  if (!hwnd || dark_frame_ < 0) return;
  BOOL dark = dark_frame_ == 1;
  DwmSetWindowAttribute(hwnd, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */, &dark, sizeof(dark));
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // the game controllers' timer: theirs alone, before anything else sees it
  if (message == WM_TIMER && wparam == Gamepads::kTimerId) {
    if (gamepads_) gamepads_->Poll();
    return 0;
  }
  // a button pressed in Windows' media box (now_playing.h)
  if (message == NowPlaying::kMessage) {
    if (now_playing_) now_playing_->OnMessage(wparam, lparam);
    return 0;
  }
  // no frame was ever drawn (see OnCreate): the window shows all the same
  if (message == WM_TIMER && wparam == kShowAnywayTimerId) {
    ::KillTimer(hwnd, kShowAnywayTimerId);
    if (!::IsWindowVisible(hwnd)) Show();
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_DISPLAYCHANGE:
      // One bounded, serialized retry for a display that may have reconnected.
      mpv::DisplayModeManager::RecoverIfNeeded();
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_DWMCOLORIZATIONCOLORCHANGED: {
      // (Windows' own light or dark setting changed: the frame stays the app's)
      const LRESULT done = Win32Window::MessageHandler(hwnd, message, wparam, lparam);
      ApplyDarkFrame();
      return done;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
