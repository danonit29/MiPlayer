#include "miplayer_host_bridge.h"

#include <commdlg.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif

namespace {

constexpr const wchar_t kVideoClassName[] = L"MIPLAYER_D3D11_VIDEO_SURFACE";
constexpr UINT WM_MIPLAYER_SET_FULLSCREEN = WM_APP + 101;
bool g_video_class_registered = false;
MiPlayerHostBridge* g_active_bridge = nullptr;
POINT g_last_cursor_pos{-9999, -9999};

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return {};
  const int len =
      MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  if (len <= 0) return {};
  std::wstring wide(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, wide.data(), len);
  if (!wide.empty() && wide.back() == L'\0') {
    wide.pop_back();
  }
  return wide;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return {};
  const int len = WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, nullptr, 0,
                                      nullptr, nullptr);
  if (len <= 0) return {};
  std::string utf8(static_cast<size_t>(len), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, utf8.data(), len, nullptr,
                      nullptr);
  if (!utf8.empty() && utf8.back() == '\0') {
    utf8.pop_back();
  }
  return utf8;
}

std::wstring BuildFilterPattern(const flutter::EncodableMap* args) {
  if (args) {
    auto name_it = args->find(flutter::EncodableValue("filterName"));
    auto spec_it = args->find(flutter::EncodableValue("filterSpec"));
    if (name_it != args->end() && spec_it != args->end() &&
        std::holds_alternative<std::string>(name_it->second) &&
        std::holds_alternative<std::string>(spec_it->second)) {
      std::wstring filter = Utf8ToWide(std::get<std::string>(name_it->second));
      filter.push_back(L'\0');
      filter += Utf8ToWide(std::get<std::string>(spec_it->second));
      filter.push_back(L'\0');
      filter += L"All Files (*.*)";
      filter.push_back(L'\0');
      filter += L"*.*";
      filter.push_back(L'\0');
      filter.push_back(L'\0');
      return filter;
    }
  }
  const wchar_t kDefault[] = L"All Files (*.*)\0*.*\0\0";
  return std::wstring(kDefault, sizeof(kDefault) / sizeof(wchar_t) - 1);
}

double GetDpiScale(HWND hwnd) {
  const UINT dpi = GetDpiForWindow(hwnd);
  return dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
}

double ReadDouble(const flutter::EncodableMap& map, const char* key,
                  double fallback = 0.0) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return fallback;
  if (const auto* d = std::get_if<double>(&it->second)) return *d;
  if (const auto* i32 = std::get_if<int32_t>(&it->second)) {
    return static_cast<double>(*i32);
  }
  if (const auto* i64 = std::get_if<int64_t>(&it->second)) {
    return static_cast<double>(*i64);
  }
  return fallback;
}

}  // namespace

MiPlayerHostBridge::MiPlayerHostBridge(HWND hwnd,
                                       flutter::FlutterEngine* engine)
    : hwnd_(hwnd), engine_(engine) {
  BOOL dark_mode = TRUE;
  DwmSetWindowAttribute(hwnd_, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark_mode,
                        sizeof(dark_mode));
  DWORD corner_pref = 2;  // DWMWCP_ROUND
  DwmSetWindowAttribute(hwnd_, DWMWA_WINDOW_CORNER_PREFERENCE, &corner_pref,
                        sizeof(corner_pref));

  DragAcceptFiles(hwnd_, TRUE);

  g_active_bridge = this;
  key_hook_ = SetWindowsHookExW(WH_GETMESSAGE, &MiPlayerHostBridge::GetMsgHookProc,
                                nullptr, GetCurrentThreadId());

  LoadCoreDll();
  CreateVideoSurface();
  SetupMethodChannel();
  dock_overlay_ = std::make_unique<FullscreenDockOverlay>(
      hwnd_,
      [this](const std::string& action, double value) {
        if (channel_) {
          flutter::EncodableMap payload;
          payload[flutter::EncodableValue("action")] =
              flutter::EncodableValue(action);
          payload[flutter::EncodableValue("value")] =
              flutter::EncodableValue(value);
          channel_->InvokeMethod(
              "onDockAction",
              std::make_unique<flutter::EncodableValue>(payload));
        }
      },
      [this](bool hovered) {
        if (channel_) {
          channel_->InvokeMethod(
              "onDockHover",
              std::make_unique<flutter::EncodableValue>(hovered));
        }
      });
}

MiPlayerHostBridge::~MiPlayerHostBridge() {
  dock_overlay_.reset();
  if (key_hook_) {
    UnhookWindowsHookEx(key_hook_);
    key_hook_ = nullptr;
  }
  if (g_active_bridge == this) {
    g_active_bridge = nullptr;
  }
  DetachVideoController();
  if (video_hwnd_) {
    DestroyWindow(video_hwnd_);
    video_hwnd_ = nullptr;
  }
  if (core_dll_) {
    FreeLibrary(core_dll_);
    core_dll_ = nullptr;
  }
}

void MiPlayerHostBridge::ApplyFramelessChrome() {
  SetWindowPos(hwnd_, nullptr, 0, 0, 0, 0,
               SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                   SWP_NOACTIVATE);
}

void MiPlayerHostBridge::LoadCoreDll() {
  wchar_t exe_path[MAX_PATH] = {};
  GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
  std::wstring exe_dir(exe_path);
  const size_t pos = exe_dir.find_last_of(L"\\/");
  if (pos != std::wstring::npos) {
    exe_dir = exe_dir.substr(0, pos + 1);
  }
  const std::wstring local_dll = exe_dir + L"miplayer_core.dll";
  core_dll_ = LoadLibraryW(local_dll.c_str());
  if (!core_dll_) {
    core_dll_ = LoadLibraryW(L"miplayer_core.dll");
  }
  if (!core_dll_) return;

  fn_set_video_hwnd_ = reinterpret_cast<FnSetVideoHwnd>(
      GetProcAddress(core_dll_, "miplayer_set_video_hwnd"));
  fn_disable_fb_ = reinterpret_cast<FnDisableFrameBuffer>(
      GetProcAddress(core_dll_, "miplayer_disable_frame_buffer"));
}

void MiPlayerHostBridge::CreateVideoSurface() {
  if (!g_video_class_registered) {
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.style = CS_DBLCLKS | CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = &MiPlayerHostBridge::VideoWndProc;
    wc.hInstance = GetModuleHandle(nullptr);
    wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
    wc.hbrBackground = CreateSolidBrush(RGB(0, 0, 0));
    wc.lpszClassName = kVideoClassName;
    RegisterClassExW(&wc);
    g_video_class_registered = true;
  }

  video_hwnd_ = CreateWindowExW(
      0, kVideoClassName, L"", WS_CHILD | WS_CLIPSIBLINGS, 0, 0, 0, 0, hwnd_,
      nullptr, GetModuleHandle(nullptr), this);
  if (video_hwnd_) {
    DragAcceptFiles(video_hwnd_, TRUE);
  }
}

void MiPlayerHostBridge::SetupMethodChannel() {
  if (!engine_) return;

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      engine_->messenger(), "com.miplayer/host",
      &flutter::StandardMethodCodec::GetInstance());

  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleMethodCall(call, std::move(result));
  });
}

void MiPlayerHostBridge::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());

  if (method == "attachVideoController") {
    int64_t addr = 0;
    if (args) {
      auto it = args->find(flutter::EncodableValue("address"));
      if (it != args->end()) {
        if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
          addr = *v64;
        } else if (const auto* v32 = std::get_if<int32_t>(&it->second)) {
          addr = *v32;
        }
      }
    }
    AttachVideoController(static_cast<intptr_t>(addr));
    result->Success(flutter::EncodableValue(static_cast<int64_t>(-1)));
    return;
  }

  if (method == "detachVideoController") {
    DetachVideoController();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "updateVideoViewport") {
    bool visible = false;
    bool hud_visible = true;
    double x = 0, y = 0, w = 0, h = 0;
    std::vector<OverlayRect> occluders;
    if (args) {
      auto vis_it = args->find(flutter::EncodableValue("visible"));
      if (vis_it != args->end() &&
          std::holds_alternative<bool>(vis_it->second)) {
        visible = std::get<bool>(vis_it->second);
      }
      auto hud_it = args->find(flutter::EncodableValue("hudVisible"));
      if (hud_it != args->end() &&
          std::holds_alternative<bool>(hud_it->second)) {
        hud_visible = std::get<bool>(hud_it->second);
      }
      x = ReadDouble(*args, "x");
      y = ReadDouble(*args, "y");
      w = ReadDouble(*args, "width");
      h = ReadDouble(*args, "height");
      auto occ_it = args->find(flutter::EncodableValue("occluders"));
      if (occ_it != args->end()) {
        if (const auto* list =
                std::get_if<flutter::EncodableList>(&occ_it->second)) {
          for (const auto& entry : *list) {
            if (const auto* rect_map =
                    std::get_if<flutter::EncodableMap>(&entry)) {
              OverlayRect r;
              r.x = ReadDouble(*rect_map, "x");
              r.y = ReadDouble(*rect_map, "y");
              r.w = ReadDouble(*rect_map, "w");
              r.h = ReadDouble(*rect_map, "h");
              if (r.w > 1.0 && r.h > 1.0) {
                occluders.push_back(r);
              }
            }
          }
        }
      }
    }
    UpdateVideoViewport(visible, hud_visible, x, y, w, h, occluders);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "startDrag") {
    if (!is_fullscreen_) {
      ReleaseCapture();
      SendMessage(hwnd_, WM_NCLBUTTONDOWN, HTCAPTION, 0);
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "minimize") {
    ShowWindow(hwnd_, SW_MINIMIZE);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "toggleMaximize") {
    if (is_fullscreen_) {
      SetFullscreen(false);
    } else if (IsZoomed(hwnd_)) {
      ShowWindow(hwnd_, SW_RESTORE);
    } else {
      ShowWindow(hwnd_, SW_MAXIMIZE);
    }
    result->Success(flutter::EncodableValue(IsZoomed(hwnd_) != FALSE));
    return;
  }

  if (method == "isMaximized") {
    result->Success(flutter::EncodableValue(IsZoomed(hwnd_) != FALSE));
    return;
  }

  if (method == "closeWindow") {
    DetachVideoController();
    PostMessage(hwnd_, WM_CLOSE, 0, 0);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setFullscreen") {
    bool fs = false;
    if (args) {
      auto it = args->find(flutter::EncodableValue("fullscreen"));
      if (it != args->end() && std::holds_alternative<bool>(it->second)) {
        fs = std::get<bool>(it->second);
      }
    }
    PostMessage(hwnd_, WM_MIPLAYER_SET_FULLSCREEN, fs ? 1 : 0, 0);
    result->Success(flutter::EncodableValue(fs));
    return;
  }

  if (method == "setAlwaysOnTop") {
    bool on_top = false;
    if (args) {
      auto it = args->find(flutter::EncodableValue("alwaysOnTop"));
      if (it != args->end() && std::holds_alternative<bool>(it->second)) {
        on_top = std::get<bool>(it->second);
      }
    }
    SetAlwaysOnTop(on_top);
    result->Success(flutter::EncodableValue(on_top));
    return;
  }

  if (method == "setWindowBounds") {
    int width = 0, height = 0, min_w = min_width_, min_h = min_height_;
    if (args) {
      auto get_int = [&](const char* key, int fallback) {
        auto it = args->find(flutter::EncodableValue(key));
        if (it != args->end()) {
          if (const auto* p = std::get_if<int32_t>(&it->second)) return *p;
          if (const auto* p = std::get_if<int64_t>(&it->second)) {
            return static_cast<int>(*p);
          }
        }
        return fallback;
      };
      width = get_int("width", 0);
      height = get_int("height", 0);
      min_w = get_int("minWidth", min_width_);
      min_h = get_int("minHeight", min_height_);
    }
    SetWindowBounds(width, height, min_w, min_h);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "updateFullscreenDock") {
    if (args) {
      auto read_bool = [&](const char* k, bool fb) {
        auto it = args->find(flutter::EncodableValue(k));
        if (it != args->end() && std::holds_alternative<bool>(it->second)) {
          return std::get<bool>(it->second);
        }
        return fb;
      };
      auto read_i64 = [&](const char* k, int64_t fb) {
        auto it = args->find(flutter::EncodableValue(k));
        if (it != args->end()) {
          if (const auto* p = std::get_if<int64_t>(&it->second)) return *p;
          if (const auto* p = std::get_if<int32_t>(&it->second)) {
            return static_cast<int64_t>(*p);
          }
        }
        return fb;
      };
      auto read_str = [&](const char* k, const std::wstring& fb) {
        auto it = args->find(flutter::EncodableValue(k));
        if (it != args->end() &&
            std::holds_alternative<std::string>(it->second)) {
          return Utf8ToWide(std::get<std::string>(it->second));
        }
        return fb;
      };
      last_dock_state_.visible = read_bool("visible", false);
      last_dock_state_.playing = read_bool("playing", false);
      last_dock_state_.muted = read_bool("muted", false);
      last_dock_state_.quick_settings_open =
          read_bool("quickSettingsOpen", false);
      last_dock_state_.time_ms = read_i64("timeMs", 0);
      last_dock_state_.duration_ms = read_i64("durationMs", 0);
      last_dock_state_.volume = static_cast<int>(read_i64("volume", 100));
      last_dock_state_.rate = ReadDouble(*args, "rate", 1.0);
      last_dock_state_.time_text = read_str("timeText", L"00:00");
      last_dock_state_.duration_text = read_str("durationText", L"00:00");
    }
    SyncDockOverlayVisibility();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "pickFiles") {
    std::wstring title = L"Chọn file";
    bool allow_multiple = true;
    if (args) {
      auto t_it = args->find(flutter::EncodableValue("title"));
      if (t_it != args->end() &&
          std::holds_alternative<std::string>(t_it->second)) {
        title = Utf8ToWide(std::get<std::string>(t_it->second));
      }
      auto m_it = args->find(flutter::EncodableValue("allowMultiple"));
      if (m_it != args->end() && std::holds_alternative<bool>(m_it->second)) {
        allow_multiple = std::get<bool>(m_it->second);
      }
    }
    result->Success(
        PickFiles(title, allow_multiple, BuildFilterPattern(args)));
    return;
  }

  if (method == "saveFile") {
    std::wstring title = L"Lưu file";
    std::wstring def_name = L"playlist.m3u8";
    if (args) {
      auto t_it = args->find(flutter::EncodableValue("title"));
      if (t_it != args->end() &&
          std::holds_alternative<std::string>(t_it->second)) {
        title = Utf8ToWide(std::get<std::string>(t_it->second));
      }
      auto n_it = args->find(flutter::EncodableValue("defaultName"));
      if (n_it != args->end() &&
          std::holds_alternative<std::string>(n_it->second)) {
        def_name = Utf8ToWide(std::get<std::string>(n_it->second));
      }
    }
    result->Success(SaveFile(title, def_name, BuildFilterPattern(args)));
    return;
  }

  result->NotImplemented();
}

void MiPlayerHostBridge::AttachVideoController(intptr_t controller_addr) {
  if (controller_addr == 0 || !video_hwnd_) return;
  void* ptr = reinterpret_cast<void*>(controller_addr);
  controller_ptr_.store(ptr, std::memory_order_release);
  if (fn_disable_fb_) {
    fn_disable_fb_(ptr);
  }
  if (fn_set_video_hwnd_) {
    fn_set_video_hwnd_(ptr, video_hwnd_);
  }
}

void MiPlayerHostBridge::DetachVideoController() {
  void* ptr = controller_ptr_.exchange(nullptr, std::memory_order_acq_rel);
  if (ptr) {
    if (fn_disable_fb_) {
      fn_disable_fb_(ptr);
    }
    if (fn_set_video_hwnd_) {
      fn_set_video_hwnd_(ptr, nullptr);
    }
  }
}

void MiPlayerHostBridge::UpdateVideoViewport(
    bool visible, bool hud_visible, double x, double y, double width,
    double height, const std::vector<OverlayRect>& occluders) {
  if (!video_hwnd_) return;
  const bool hud_changed = (hud_visible_ != hud_visible);
  hud_visible_ = hud_visible;
  video_visible_ = visible && width > 2.0 && height > 2.0;

  if (!video_visible_) {
    ShowWindow(video_hwnd_, SW_HIDE);
    SetWindowRgn(video_hwnd_, nullptr, FALSE);
    return;
  }

  const double scale = GetDpiScale(hwnd_);
  const int px_x = static_cast<int>(std::lround(x * scale));
  const int px_y = static_cast<int>(std::lround(y * scale));
  const int px_w = (std::max)(1, static_cast<int>(std::lround(width * scale)));
  const int px_h = (std::max)(1, static_cast<int>(std::lround(height * scale)));

  SetWindowPos(video_hwnd_, HWND_TOP, px_x, px_y, px_w, px_h,
               SWP_NOACTIVATE | SWP_SHOWWINDOW);

  if (occluders.empty()) {
    SetWindowRgn(video_hwnd_, nullptr, TRUE);
  } else {
    HRGN full_rgn = CreateRectRgn(0, 0, px_w, px_h);
    for (const auto& r : occluders) {
      const int left = (std::max)(0, static_cast<int>(std::floor(r.x * scale)));
      const int top = (std::max)(0, static_cast<int>(std::floor(r.y * scale)));
      const int right =
          (std::min)(px_w, static_cast<int>(std::ceil((r.x + r.w) * scale)));
      const int bottom =
          (std::min)(px_h, static_cast<int>(std::ceil((r.y + r.h) * scale)));
      if (right > left && bottom > top) {
        HRGN cut = CreateRectRgn(left, top, right, bottom);
        CombineRgn(full_rgn, full_rgn, cut, RGN_DIFF);
        DeleteObject(cut);
      }
    }
    if (!SetWindowRgn(video_hwnd_, full_rgn, TRUE)) {
      DeleteObject(full_rgn);
    }
  }

  if (hud_changed && is_fullscreen_) {
    SyncDockOverlayVisibility();
    PostMessage(video_hwnd_, WM_SETCURSOR,
                reinterpret_cast<WPARAM>(video_hwnd_),
                MAKELPARAM(HTCLIENT, WM_MOUSEMOVE));
  }
}

void MiPlayerHostBridge::EnsureVideoSurfaceZOrder() {
  if (video_hwnd_ && video_visible_) {
    SetWindowPos(video_hwnd_, HWND_TOP, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  }
}

void MiPlayerHostBridge::SetFullscreen(bool fullscreen) {
  if (is_fullscreen_ == fullscreen || !IsWindow(hwnd_)) return;
  if (fullscreen) {
    saved_style_ = GetWindowLongW(hwnd_, GWL_STYLE);
    GetWindowPlacement(hwnd_, &saved_placement_);

    MONITORINFO mi{sizeof(MONITORINFO)};
    if (GetMonitorInfo(MonitorFromWindow(hwnd_, MONITOR_DEFAULTTOPRIMARY),
                       &mi)) {
      is_fullscreen_ = true;
      const LONG fs_style =
          (saved_style_ & ~(WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX |
                            WS_MAXIMIZEBOX | WS_SYSMENU | WS_MAXIMIZE)) |
          WS_CLIPCHILDREN;
      SetWindowLongW(hwnd_, GWL_STYLE, fs_style);

      DWORD corner_pref = 1;  // DWMWCP_DONOTROUND
      DwmSetWindowAttribute(hwnd_, DWMWA_WINDOW_CORNER_PREFERENCE, &corner_pref,
                            sizeof(corner_pref));

      const int mon_w = mi.rcMonitor.right - mi.rcMonitor.left;
      const int mon_h = mi.rcMonitor.bottom - mi.rcMonitor.top;
      SetWindowPos(hwnd_, HWND_TOPMOST, mi.rcMonitor.left, mi.rcMonitor.top,
                   mon_w, mon_h, SWP_FRAMECHANGED | SWP_NOOWNERZORDER);
      SetForegroundWindow(hwnd_);
      SetFocus(flutter_view_hwnd_ ? flutter_view_hwnd_ : hwnd_);
      EnsureVideoSurfaceZOrder();
      SyncDockOverlayVisibility();
    }
  } else {
    is_fullscreen_ = false;
    SyncDockOverlayVisibility();
    SetWindowLongW(hwnd_, GWL_STYLE, saved_style_);

    DWORD corner_pref = 2;  // DWMWCP_ROUND
    DwmSetWindowAttribute(hwnd_, DWMWA_WINDOW_CORNER_PREFERENCE, &corner_pref,
                          sizeof(corner_pref));

    SetWindowPos(hwnd_, always_on_top_ ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0,
                 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER | SWP_FRAMECHANGED |
                     SWP_NOACTIVATE);
    SetWindowPlacement(hwnd_, &saved_placement_);
    EnsureVideoSurfaceZOrder();
  }
}

void MiPlayerHostBridge::SyncDockOverlayVisibility() {
  if (!dock_overlay_) return;
  FullscreenDockOverlay::State effective = last_dock_state_;
  effective.visible =
      is_fullscreen_ && hud_visible_ && window_active_ && last_dock_state_.visible;
  dock_overlay_->UpdateState(effective);
}

void MiPlayerHostBridge::SetAlwaysOnTop(bool always_on_top) {
  always_on_top_ = always_on_top;
  if (is_fullscreen_) return;
  SetWindowPos(hwnd_, always_on_top ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

void MiPlayerHostBridge::SetWindowBounds(int width, int height, int min_width,
                                         int min_height) {
  min_width_ = (std::max)(320, min_width);
  min_height_ = (std::max)(200, min_height);
  if (width > 0 && height > 0 && !is_fullscreen_) {
    if (IsZoomed(hwnd_)) {
      ShowWindow(hwnd_, SW_RESTORE);
    }
    const double scale = GetDpiScale(hwnd_);
    const int px_w = static_cast<int>(width * scale);
    const int px_h = static_cast<int>(height * scale);
    SetWindowPos(hwnd_, nullptr, 0, 0, px_w, px_h,
                 SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
  }
}

flutter::EncodableValue MiPlayerHostBridge::PickFiles(
    const std::wstring& title, bool allow_multiple,
    const std::wstring& filter) {
  std::vector<wchar_t> buffer(32768, L'\0');
  OPENFILENAMEW ofn{};
  ofn.lStructSize = sizeof(ofn);
  ofn.hwndOwner = hwnd_;
  ofn.lpstrFilter = filter.c_str();
  ofn.lpstrFile = buffer.data();
  ofn.nMaxFile = static_cast<DWORD>(buffer.size());
  ofn.lpstrTitle = title.c_str();
  ofn.Flags = OFN_EXPLORER | OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST |
              OFN_NOCHANGEDIR | (allow_multiple ? OFN_ALLOWMULTISELECT : 0);

  flutter::EncodableList paths;
  if (!GetOpenFileNameW(&ofn)) {
    return flutter::EncodableValue(paths);
  }

  const wchar_t* p = buffer.data();
  std::wstring first(p);
  p += first.size() + 1;
  if (*p == L'\0') {
    paths.push_back(flutter::EncodableValue(WideToUtf8(first)));
  } else {
    while (*p != L'\0') {
      std::wstring file(p);
      paths.push_back(
          flutter::EncodableValue(WideToUtf8(first + L"\\" + file)));
      p += file.size() + 1;
    }
  }
  return flutter::EncodableValue(paths);
}

flutter::EncodableValue MiPlayerHostBridge::SaveFile(
    const std::wstring& title, const std::wstring& default_name,
    const std::wstring& filter) {
  std::vector<wchar_t> buffer(MAX_PATH * 2, L'\0');
  wcsncpy_s(buffer.data(), buffer.size(), default_name.c_str(), _TRUNCATE);

  OPENFILENAMEW ofn{};
  ofn.lStructSize = sizeof(ofn);
  ofn.hwndOwner = hwnd_;
  ofn.lpstrFilter = filter.c_str();
  ofn.lpstrFile = buffer.data();
  ofn.nMaxFile = static_cast<DWORD>(buffer.size());
  ofn.lpstrTitle = title.c_str();
  ofn.Flags = OFN_EXPLORER | OFN_OVERWRITEPROMPT | OFN_NOCHANGEDIR;

  if (!GetSaveFileNameW(&ofn)) {
    return flutter::EncodableValue();
  }
  return flutter::EncodableValue(WideToUtf8(std::wstring(buffer.data())));
}

void MiPlayerHostBridge::NotifyDroppedFiles(HDROP hdrop) {
  const UINT count = DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
  flutter::EncodableList dropped;
  for (UINT i = 0; i < count; ++i) {
    const UINT len = DragQueryFileW(hdrop, i, nullptr, 0);
    if (len > 0) {
      std::wstring path(len + 1, L'\0');
      DragQueryFileW(hdrop, i, path.data(), len + 1);
      path.resize(len);
      dropped.push_back(flutter::EncodableValue(WideToUtf8(path)));
    }
  }
  DragFinish(hdrop);
  if (channel_ && !dropped.empty()) {
    channel_->InvokeMethod("onFilesDropped",
                           std::make_unique<flutter::EncodableValue>(dropped));
  }
}

LRESULT CALLBACK MiPlayerHostBridge::GetMsgHookProc(int code, WPARAM wparam,
                                                    LPARAM lparam) {
  auto* self = g_active_bridge;
  if (code == HC_ACTION && wparam == PM_REMOVE && self &&
      self->flutter_view_hwnd_) {
    auto* msg = reinterpret_cast<MSG*>(lparam);
    if (msg->message == WM_KEYDOWN || msg->message == WM_KEYUP ||
        msg->message == WM_SYSKEYDOWN || msg->message == WM_SYSKEYUP) {
      if (msg->hwnd != self->flutter_view_hwnd_ &&
          (msg->hwnd == self->hwnd_ || IsChild(self->hwnd_, msg->hwnd))) {
        msg->hwnd = self->flutter_view_hwnd_;
        SetFocus(self->flutter_view_hwnd_);
      }
    }
  }
  return CallNextHookEx(nullptr, code, wparam, lparam);
}

LRESULT CALLBACK MiPlayerHostBridge::VideoWndProc(HWND hwnd, UINT message,
                                                  WPARAM wparam,
                                                  LPARAM lparam) {
  if (message == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    return TRUE;
  }

  auto* self = reinterpret_cast<MiPlayerHostBridge*>(
      GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (self) {
    switch (message) {
      case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;

      case WM_SETCURSOR:
        if (LOWORD(lparam) == HTCLIENT && self->is_fullscreen_ &&
            !self->hud_visible_) {
          SetCursor(nullptr);
          return TRUE;
        }
        break;

      case WM_ERASEBKGND: {
        HDC hdc = reinterpret_cast<HDC>(wparam);
        RECT rc{};
        GetClientRect(hwnd, &rc);
        FillRect(hdc, &rc, static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)));
        return 1;
      }

      case WM_LBUTTONDOWN:
        if (self->flutter_view_hwnd_) {
          SetFocus(self->flutter_view_hwnd_);
        }
        if (self->channel_) {
          self->channel_->InvokeMethod(
              "onVideoTap", std::make_unique<flutter::EncodableValue>());
        }
        return 0;

      case WM_LBUTTONDBLCLK:
        if (self->channel_) {
          self->channel_->InvokeMethod(
              "onVideoDoubleTap", std::make_unique<flutter::EncodableValue>());
        }
        return 0;

      case WM_MOUSEMOVE: {
        POINT pt{};
        GetCursorPos(&pt);
        if (std::abs(pt.x - g_last_cursor_pos.x) >= 2 ||
            std::abs(pt.y - g_last_cursor_pos.y) >= 2) {
          g_last_cursor_pos = pt;
          const ULONGLONG now = GetTickCount64();
          if (now - self->last_hover_tick_ >= 100) {
            self->last_hover_tick_ = now;
            if (self->channel_) {
              self->channel_->InvokeMethod(
                  "onVideoHover", std::make_unique<flutter::EncodableValue>());
            }
          }
        }
        return 0;
      }

      case WM_MOUSEWHEEL: {
        const int delta = GET_WHEEL_DELTA_WPARAM(wparam);
        if (self->channel_) {
          self->channel_->InvokeMethod(
              "onVideoWheel",
              std::make_unique<flutter::EncodableValue>(delta));
        }
        return 0;
      }

      case WM_KEYDOWN:
      case WM_KEYUP:
      case WM_SYSKEYDOWN:
      case WM_SYSKEYUP:
        if (self->flutter_view_hwnd_) {
          SetFocus(self->flutter_view_hwnd_);
          PostMessage(self->flutter_view_hwnd_, message, wparam, lparam);
        }
        return 0;

      case WM_DROPFILES:
        self->NotifyDroppedFiles(reinterpret_cast<HDROP>(wparam));
        return 0;
    }
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

std::optional<LRESULT> MiPlayerHostBridge::HandleWindowMessage(
    HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) noexcept {
  switch (message) {
    case WM_NCCALCSIZE: {
      if (wparam == TRUE) {
        if (IsZoomed(hwnd) && !is_fullscreen_) {
          auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
          const UINT dpi = GetDpiForWindow(hwnd);
          const int pad = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) +
                          GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
          params->rgrc[0].left += pad;
          params->rgrc[0].top += pad;
          params->rgrc[0].right -= pad;
          params->rgrc[0].bottom -= pad;
        }
        return 0;
      }
      break;
    }

    case WM_NCHITTEST: {
      if (!is_fullscreen_ && !IsZoomed(hwnd)) {
        const POINT pt{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
        RECT rc{};
        GetWindowRect(hwnd, &rc);
        const int border = static_cast<int>(6 * GetDpiScale(hwnd));
        const bool left = pt.x >= rc.left && pt.x < rc.left + border;
        const bool right = pt.x < rc.right && pt.x >= rc.right - border;
        const bool top = pt.y >= rc.top && pt.y < rc.top + border;
        const bool bottom = pt.y < rc.bottom && pt.y >= rc.bottom - border;

        if (top && left) return HTTOPLEFT;
        if (top && right) return HTTOPRIGHT;
        if (bottom && left) return HTBOTTOMLEFT;
        if (bottom && right) return HTBOTTOMRIGHT;
        if (left) return HTLEFT;
        if (right) return HTRIGHT;
        if (top) return HTTOP;
        if (bottom) return HTBOTTOM;
      }
      break;
    }

    case WM_GETMINMAXINFO: {
      LRESULT def_res = DefWindowProcW(hwnd, message, wparam, lparam);
      auto* mmi = reinterpret_cast<MINMAXINFO*>(lparam);
      const double scale = GetDpiScale(hwnd);
      mmi->ptMinTrackSize.x = static_cast<LONG>(min_width_ * scale);
      mmi->ptMinTrackSize.y = static_cast<LONG>(min_height_ * scale);
      return def_res;
    }

    case WM_MIPLAYER_SET_FULLSCREEN:
      SetFullscreen(wparam != 0);
      return 0;

    case WM_SIZE:
      if (is_fullscreen_ && dock_overlay_) {
        dock_overlay_->SyncMonitorPosition();
      }
      EnsureVideoSurfaceZOrder();
      break;

    case WM_ACTIVATE: {
      window_active_ = (LOWORD(wparam) != WA_INACTIVE);
      if (is_fullscreen_) {
        SetWindowPos(
            hwnd_,
            window_active_ ? HWND_TOPMOST
                           : (always_on_top_ ? HWND_TOPMOST : HWND_NOTOPMOST),
            0, 0, 0, 0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER | SWP_NOACTIVATE);
        SyncDockOverlayVisibility();
      }
      EnsureVideoSurfaceZOrder();
      break;
    }

    case WM_CLOSE:
      if (dock_overlay_) dock_overlay_->SetVisible(false);
      DetachVideoController();
      break;

    case WM_DROPFILES:
      NotifyDroppedFiles(reinterpret_cast<HDROP>(wparam));
      return 0;
  }
  return std::nullopt;
}
