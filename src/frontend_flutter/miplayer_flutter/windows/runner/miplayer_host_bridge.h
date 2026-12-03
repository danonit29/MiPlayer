#ifndef RUNNER_MIPLAYER_HOST_BRIDGE_H_
#define RUNNER_MIPLAYER_HOST_BRIDGE_H_

#include <windows.h>

#include <flutter/flutter_engine.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <atomic>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "fullscreen_dock_overlay.h"

// Bridges Win32 native capabilities: D3D11 hardware-accelerated video child HWND
// with HRGN cutout for Flutter overlays (OSD, Subtitles, Quick Settings, HUD),
// frameless custom chrome, drag-drop, and native file dialogs.
class MiPlayerHostBridge {
 public:
  MiPlayerHostBridge(HWND hwnd, flutter::FlutterEngine* engine);
  ~MiPlayerHostBridge();

  MiPlayerHostBridge(const MiPlayerHostBridge&) = delete;
  MiPlayerHostBridge& operator=(const MiPlayerHostBridge&) = delete;

  std::optional<LRESULT> HandleWindowMessage(HWND hwnd, UINT message,
                                             WPARAM wparam,
                                             LPARAM lparam) noexcept;

  void ApplyFramelessChrome();
  void SetFlutterViewHwnd(HWND view_hwnd) { flutter_view_hwnd_ = view_hwnd; }
  void DetachVideoController();

 private:
  using FnSetVideoHwnd = int32_t (*)(void*, void*);
  using FnDisableFrameBuffer = int32_t (*)(void*);

  struct OverlayRect {
    double x = 0;
    double y = 0;
    double w = 0;
    double h = 0;
  };

  void LoadCoreDll();
  void CreateVideoSurface();
  void SetupMethodChannel();
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void AttachVideoController(intptr_t controller_addr);
  void UpdateVideoViewport(bool visible, bool hud_visible, double x, double y,
                           double width, double height,
                           const std::vector<OverlayRect>& occluders);
  void EnsureVideoSurfaceZOrder();

  void SetFullscreen(bool fullscreen);
  void SyncDockOverlayVisibility();
  void SetAlwaysOnTop(bool always_on_top);
  void SetWindowBounds(int width, int height, int min_width, int min_height);
  flutter::EncodableValue PickFiles(const std::wstring& title,
                                    bool allow_multiple,
                                    const std::wstring& filter);
  flutter::EncodableValue SaveFile(const std::wstring& title,
                                   const std::wstring& default_name,
                                   const std::wstring& filter);
  void NotifyDroppedFiles(HDROP hdrop);

  static LRESULT CALLBACK VideoWndProc(HWND hwnd, UINT message, WPARAM wparam,
                                       LPARAM lparam);
  static LRESULT CALLBACK GetMsgHookProc(int code, WPARAM wparam,
                                         LPARAM lparam);

  HWND hwnd_;
  HWND flutter_view_hwnd_ = nullptr;
  HWND video_hwnd_ = nullptr;
  HHOOK key_hook_ = nullptr;
  flutter::FlutterEngine* engine_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  HMODULE core_dll_ = nullptr;
  FnSetVideoHwnd fn_set_video_hwnd_ = nullptr;
  FnDisableFrameBuffer fn_disable_fb_ = nullptr;

  std::atomic<void*> controller_ptr_{nullptr};
  bool video_visible_ = false;
  bool hud_visible_ = true;
  bool window_active_ = true;
  ULONGLONG last_hover_tick_ = 0;

  std::unique_ptr<FullscreenDockOverlay> dock_overlay_;
  FullscreenDockOverlay::State last_dock_state_;

  bool is_fullscreen_ = false;
  bool always_on_top_ = false;
  WINDOWPLACEMENT saved_placement_{sizeof(WINDOWPLACEMENT)};
  LONG saved_style_ = WS_OVERLAPPEDWINDOW;
  int min_width_ = 640;
  int min_height_ = 420;
};

#endif  // RUNNER_MIPLAYER_HOST_BRIDGE_H_
