#ifndef RUNNER_MIPLAYER_HOST_BRIDGE_H_
#define RUNNER_MIPLAYER_HOST_BRIDGE_H_

#include <windows.h>

#include <flutter/flutter_engine.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_plugin_registrar.h>
#include <flutter_texture_registrar.h>

#include <atomic>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>

// Bridges Win32 native capabilities (TextureRegistrar PixelBuffer rendering,
// frameless custom chrome, drag-drop, and native file dialogs) to Flutter Dart.
class MiPlayerHostBridge {
 public:
  MiPlayerHostBridge(HWND hwnd, flutter::FlutterEngine* engine);
  ~MiPlayerHostBridge();

  MiPlayerHostBridge(const MiPlayerHostBridge&) = delete;
  MiPlayerHostBridge& operator=(const MiPlayerHostBridge&) = delete;

  // Handles relevant Win32 messages; returns a value when fully handled.
  std::optional<LRESULT> HandleWindowMessage(HWND hwnd, UINT message,
                                             WPARAM wparam,
                                             LPARAM lparam) noexcept;

  void ApplyFramelessChrome();
  void DetachVideoController();

 private:
  using FnEnableFrameBuffer = int32_t (*)(void*, void (*)(void*), void*);
  using FnDisableFrameBuffer = int32_t (*)(void*);
  using FnAcquireLatestFrame =
      int32_t (*)(void*, const uint8_t**, uint32_t*, uint32_t*, void**);
  using FnReleaseFrame = void (*)(void*);

  void LoadCoreDll();
  void SetupMethodChannel();
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  int64_t AttachVideoController(intptr_t controller_addr);
  const FlutterDesktopPixelBuffer* CopyPixelBuffer(size_t width, size_t height);
  static void __cdecl OnRustFrameReady(void* user_data);
  static void __cdecl ReleaseRustFrame(void* release_ctx);
  static const FlutterDesktopPixelBuffer* __cdecl PixelBufferCallback(
      size_t width, size_t height, void* user_data);

  void SetFullscreen(bool fullscreen);
  void SetAlwaysOnTop(bool always_on_top);
  void SetWindowBounds(int width, int height, int min_width, int min_height);
  flutter::EncodableValue PickFiles(const std::wstring& title,
                                    bool allow_multiple,
                                    const std::wstring& filter);
  flutter::EncodableValue SaveFile(const std::wstring& title,
                                   const std::wstring& default_name,
                                   const std::wstring& filter);

  HWND hwnd_;
  flutter::FlutterEngine* engine_;
  FlutterDesktopTextureRegistrarRef texture_registrar_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  int64_t texture_id_ = -1;

  HMODULE core_dll_ = nullptr;
  FnEnableFrameBuffer fn_enable_fb_ = nullptr;
  FnDisableFrameBuffer fn_disable_fb_ = nullptr;
  FnAcquireLatestFrame fn_acquire_frame_ = nullptr;
  static FnReleaseFrame s_release_frame_fn_;

  std::atomic<void*> controller_ptr_{nullptr};
  std::atomic<bool> alive_{true};

  bool is_fullscreen_ = false;
  WINDOWPLACEMENT saved_placement_{sizeof(WINDOWPLACEMENT)};
  LONG saved_style_ = WS_OVERLAPPEDWINDOW;
  int min_width_ = 640;
  int min_height_ = 420;
};

#endif  // RUNNER_MIPLAYER_HOST_BRIDGE_H_
