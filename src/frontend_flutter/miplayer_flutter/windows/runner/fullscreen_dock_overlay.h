#ifndef RUNNER_FULLSCREEN_DOCK_OVERLAY_H_
#define RUNNER_FULLSCREEN_DOCK_OVERLAY_H_

#include <windows.h>

#include <cstdint>
#include <functional>
#include <string>

// Per-pixel alpha-blended WS_EX_LAYERED popup toolbar shown in Fullscreen mode.
// Floats directly above the D3D11 video HWND without punching SetWindowRgn holes,
// giving true VLC-style translucency over live video frames and subtitles.
class FullscreenDockOverlay {
 public:
  struct State {
    bool visible = false;
    bool playing = false;
    bool muted = false;
    bool quick_settings_open = false;
    int64_t time_ms = 0;
    int64_t duration_ms = 0;
    int volume = 100;
    double rate = 1.0;
    std::wstring time_text = L"00:00";
    std::wstring duration_text = L"00:00";
  };

  using ActionCallback =
      std::function<void(const std::string& action, double value)>;
  using HoverCallback = std::function<void(bool hovered)>;

  FullscreenDockOverlay(HWND owner_hwnd, ActionCallback on_action,
                        HoverCallback on_hover);
  ~FullscreenDockOverlay();

  FullscreenDockOverlay(const FullscreenDockOverlay&) = delete;
  FullscreenDockOverlay& operator=(const FullscreenDockOverlay&) = delete;

  void UpdateState(const State& state);
  void SyncMonitorPosition();
  void SetVisible(bool visible);
  HWND hwnd() const { return hwnd_; }

 private:
  enum class HitZone {
    kNone,
    kSeekBar,
    kMute,
    kVolumeBar,
    kPrev,
    kBack10,
    kPlayPause,
    kFwd10,
    kNext,
    kSpeed,
    kQuickSettings,
    kExitFullscreen,
  };

  static constexpr int kLogicalWidth = 520;
  static constexpr int kLogicalHeight = 50;
  static constexpr int kBottomMargin = 6;

  static LRESULT CALLBACK WndProc(HWND hwnd, UINT message, WPARAM wparam,
                                  LPARAM lparam);

  HitZone HitTest(float lx, float ly) const;
  float SeekRatioAt(float lx) const;
  int VolumeAt(float lx) const;

  void Render();
  void HandleMouseMove(int px, int py);
  void HandleLeftDown(int px, int py);
  void HandleLeftUp(int px, int py);

  HWND owner_hwnd_;
  HWND hwnd_ = nullptr;
  ActionCallback on_action_;
  HoverCallback on_hover_;

  State state_;
  double dpi_scale_ = 1.0;
  int px_width_ = kLogicalWidth;
  int px_height_ = kLogicalHeight;

  bool is_hovered_ = false;
  bool tracking_mouse_ = false;
  HitZone hover_zone_ = HitZone::kNone;
  HitZone active_drag_ = HitZone::kNone;
  float drag_seek_ratio_ = -1.0f;
  float seek_hover_ratio_ = -1.0f;
  int drag_volume_ = -1;
};

#endif  // RUNNER_FULLSCREEN_DOCK_OVERLAY_H_
