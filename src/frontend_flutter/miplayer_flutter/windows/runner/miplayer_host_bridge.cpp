#include "miplayer_host_bridge.h"

#include <commdlg.h>
#include <dwmapi.h>
#include <shellapi.h>

#include <algorithm>
#include <vector>

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif

namespace {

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

}  // namespace

MiPlayerHostBridge::FnReleaseFrame MiPlayerHostBridge::s_release_frame_fn_ =
    nullptr;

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

  LoadCoreDll();
  SetupMethodChannel();
}

void MiPlayerHostBridge::ApplyFramelessChrome() {
  SetWindowPos(hwnd_, nullptr, 0, 0, 0, 0,
               SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                   SWP_NOACTIVATE);
}

MiPlayerHostBridge::~MiPlayerHostBridge() {
  alive_.store(false, std::memory_order_release);
  DetachVideoController();
  if (texture_registrar_ && texture_id_ >= 0) {
    FlutterDesktopTextureRegistrarUnregisterExternalTexture(
        texture_registrar_, texture_id_, nullptr, nullptr);
    texture_id_ = -1;
  }
  if (core_dll_) {
    FreeLibrary(core_dll_);
    core_dll_ = nullptr;
  }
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
  if (!core_dll_) {
    return;
  }

  fn_enable_fb_ = reinterpret_cast<FnEnableFrameBuffer>(
      GetProcAddress(core_dll_, "miplayer_enable_frame_buffer"));
  fn_disable_fb_ = reinterpret_cast<FnDisableFrameBuffer>(
      GetProcAddress(core_dll_, "miplayer_disable_frame_buffer"));
  fn_acquire_frame_ = reinterpret_cast<FnAcquireLatestFrame>(
      GetProcAddress(core_dll_, "miplayer_acquire_latest_frame"));
  s_release_frame_fn_ = reinterpret_cast<FnReleaseFrame>(
      GetProcAddress(core_dll_, "miplayer_release_frame"));
}

void MiPlayerHostBridge::SetupMethodChannel() {
  if (!engine_) return;

  FlutterDesktopPluginRegistrarRef registrar_ref =
      engine_->GetRegistrarForPlugin("MiPlayerHostBridge");
  if (registrar_ref) {
    texture_registrar_ =
        FlutterDesktopRegistrarGetTextureRegistrar(registrar_ref);
  }

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      engine_->messenger(), "com.miplayer/host",
      &flutter::StandardMethodCodec::GetInstance());

  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleMethodCall(call, std::move(result));
      });
}

void MiPlayerHostBridge::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const auto* args =
      std::get_if<flutter::EncodableMap>(call.arguments());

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
    const int64_t tex_id =
        AttachVideoController(static_cast<intptr_t>(addr));
    result->Success(flutter::EncodableValue(tex_id));
    return;
  }

  if (method == "detachVideoController") {
    DetachVideoController();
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
    SetFullscreen(fs);
    result->Success(flutter::EncodableValue(is_fullscreen_));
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

  if (method == "pickFiles") {
    std::wstring title = L"Chọn file";
    bool allow_multiple = true;
    if (args) {
      auto t_it = args->find(flutter::EncodableValue("title"));
      if (t_it != args->end() && std::holds_alternative<std::string>(t_it->second)) {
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
      if (t_it != args->end() && std::holds_alternative<std::string>(t_it->second)) {
        title = Utf8ToWide(std::get<std::string>(t_it->second));
      }
      auto n_it = args->find(flutter::EncodableValue("defaultName"));
      if (n_it != args->end() && std::holds_alternative<std::string>(n_it->second)) {
        def_name = Utf8ToWide(std::get<std::string>(n_it->second));
      }
    }
    result->Success(SaveFile(title, def_name, BuildFilterPattern(args)));
    return;
  }

  result->NotImplemented();
}

int64_t MiPlayerHostBridge::AttachVideoController(intptr_t controller_addr) {
  if (!texture_registrar_ || !fn_enable_fb_ || !fn_acquire_frame_ ||
      controller_addr == 0) {
    return -1;
  }

  if (texture_id_ < 0) {
    FlutterDesktopTextureInfo info{};
    info.type = kFlutterDesktopPixelBufferTexture;
    info.pixel_buffer_config.callback =
        &MiPlayerHostBridge::PixelBufferCallback;
    info.pixel_buffer_config.user_data = this;
    texture_id_ = FlutterDesktopTextureRegistrarRegisterExternalTexture(
        texture_registrar_, &info);
  }

  void* ptr = reinterpret_cast<void*>(controller_addr);
  controller_ptr_.store(ptr, std::memory_order_release);
  fn_enable_fb_(ptr, &MiPlayerHostBridge::OnRustFrameReady, this);
  return texture_id_;
}

void MiPlayerHostBridge::DetachVideoController() {
  void* ptr = controller_ptr_.exchange(nullptr, std::memory_order_acq_rel);
  if (ptr && fn_disable_fb_) {
    fn_disable_fb_(ptr);
  }
}

void __cdecl MiPlayerHostBridge::OnRustFrameReady(void* user_data) {
  auto* self = static_cast<MiPlayerHostBridge*>(user_data);
  if (!self || !self->alive_.load(std::memory_order_acquire)) {
    return;
  }
  if (self->texture_registrar_ && self->texture_id_ >= 0) {
    FlutterDesktopTextureRegistrarMarkExternalTextureFrameAvailable(
        self->texture_registrar_, self->texture_id_);
  }
}

const FlutterDesktopPixelBuffer* __cdecl MiPlayerHostBridge::PixelBufferCallback(
    size_t width, size_t height, void* user_data) {
  auto* self = static_cast<MiPlayerHostBridge*>(user_data);
  if (!self) return nullptr;
  return self->CopyPixelBuffer(width, height);
}

void __cdecl MiPlayerHostBridge::ReleaseRustFrame(void* release_ctx) {
  if (release_ctx && s_release_frame_fn_) {
    s_release_frame_fn_(release_ctx);
  }
}

const FlutterDesktopPixelBuffer* MiPlayerHostBridge::CopyPixelBuffer(
    size_t /*width*/, size_t /*height*/) {
  void* ctrl = controller_ptr_.load(std::memory_order_acquire);
  if (!ctrl || !fn_acquire_frame_ || !alive_.load(std::memory_order_acquire)) {
    return nullptr;
  }

  const uint8_t* pixels = nullptr;
  uint32_t w = 0;
  uint32_t h = 0;
  void* release_ctx = nullptr;

  const int32_t has_frame =
      fn_acquire_frame_(ctrl, &pixels, &w, &h, &release_ctx);
  if (has_frame != 1 || !pixels || w == 0 || h == 0) {
    return nullptr;
  }

  thread_local FlutterDesktopPixelBuffer tl_buffer{};
  tl_buffer.buffer = pixels;
  tl_buffer.width = static_cast<size_t>(w);
  tl_buffer.height = static_cast<size_t>(h);
  tl_buffer.release_callback = &MiPlayerHostBridge::ReleaseRustFrame;
  tl_buffer.release_context = release_ctx;
  return &tl_buffer;
}

void MiPlayerHostBridge::SetFullscreen(bool fullscreen) {
  if (is_fullscreen_ == fullscreen) return;
  if (fullscreen) {
    saved_style_ = GetWindowLong(hwnd_, GWL_STYLE);
    GetWindowPlacement(hwnd_, &saved_placement_);

    MONITORINFO mi{sizeof(MONITORINFO)};
    if (GetMonitorInfo(MonitorFromWindow(hwnd_, MONITOR_DEFAULTTOPRIMARY),
                       &mi)) {
      SetWindowLong(hwnd_, GWL_STYLE,
                    saved_style_ & ~WS_OVERLAPPEDWINDOW);
      SetWindowPos(hwnd_, HWND_TOP, mi.rcMonitor.left, mi.rcMonitor.top,
                   mi.rcMonitor.right - mi.rcMonitor.left,
                   mi.rcMonitor.bottom - mi.rcMonitor.top,
                   SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
      is_fullscreen_ = true;
    }
  } else {
    SetWindowLong(hwnd_, GWL_STYLE, saved_style_);
    SetWindowPlacement(hwnd_, &saved_placement_);
    SetWindowPos(hwnd_, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
    is_fullscreen_ = false;
  }
}

void MiPlayerHostBridge::SetAlwaysOnTop(bool always_on_top) {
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

std::optional<LRESULT> MiPlayerHostBridge::HandleWindowMessage(
    HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) noexcept {
  switch (message) {
    case WM_NCCALCSIZE: {
      if (wparam == TRUE) {
        if (IsZoomed(hwnd) && !is_fullscreen_) {
          auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
          const UINT dpi = GetDpiForWindow(hwnd);
          const int pad =
              GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) +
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
        const POINT pt{static_cast<LONG>(static_cast<short>(LOWORD(lparam))),
                       static_cast<LONG>(static_cast<short>(HIWORD(lparam)))};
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
      auto* mmi = reinterpret_cast<MINMAXINFO*>(lparam);
      const double scale = GetDpiScale(hwnd);
      mmi->ptMinTrackSize.x = static_cast<LONG>(min_width_ * scale);
      mmi->ptMinTrackSize.y = static_cast<LONG>(min_height_ * scale);
      return 0;
    }

    case WM_DROPFILES: {
      HDROP hdrop = reinterpret_cast<HDROP>(wparam);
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
      return 0;
    }
  }
  return std::nullopt;
}
