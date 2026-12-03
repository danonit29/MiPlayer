#include "fullscreen_dock_overlay.h"

#include <windowsx.h>
#include <gdiplus.h>

#include <algorithm>
#include <cmath>
#include <cstdio>

namespace {

constexpr wchar_t kOverlayClassName[] = L"MIPLAYER_FS_LAYERED_DOCK";

class GdiplusSessionGuard {
 public:
  static void Acquire() {
    if (ref_count_++ == 0) {
      Gdiplus::GdiplusStartupInput input;
      if (Gdiplus::GdiplusStartup(&token_, &input, nullptr) == Gdiplus::Ok) {
        initialized_ = true;
      }
    }
  }

  static void Release() {
    if (ref_count_ > 0 && --ref_count_ == 0 && initialized_) {
      Gdiplus::GdiplusShutdown(token_);
      initialized_ = false;
      token_ = 0;
    }
  }

 private:
  static inline ULONG_PTR token_ = 0;
  static inline int ref_count_ = 0;
  static inline bool initialized_ = false;
};

bool g_overlay_class_registered = false;

void AddRoundedRectPath(Gdiplus::GraphicsPath& path, float x, float y, float w,
                        float h, float r) {
  const float d = r * 2.0f;
  path.Reset();
  path.AddArc(x, y, d, d, 180.0f, 90.0f);
  path.AddArc(x + w - d, y, d, d, 270.0f, 90.0f);
  path.AddArc(x + w - d, y + h - d, d, d, 0.0f, 90.0f);
  path.AddArc(x, y + h - d, d, d, 90.0f, 90.0f);
  path.CloseFigure();
}

std::wstring FormatMsShort(int64_t ms) {
  if (ms < 0) ms = 0;
  const int64_t total_sec = ms / 1000;
  const int64_t hrs = total_sec / 3600;
  const int64_t mins = (total_sec % 3600) / 60;
  const int64_t secs = total_sec % 60;
  wchar_t buf[32]{};
  if (hrs > 0) {
    swprintf_s(buf, L"%lld:%02lld:%02lld", hrs, mins, secs);
  } else {
    swprintf_s(buf, L"%02lld:%02lld", mins, secs);
  }
  return std::wstring(buf);
}

std::wstring FormatRateLabel(double rate) {
  wchar_t buf[16]{};
  const int r100 = static_cast<int>(std::lround(rate * 100.0));
  if (r100 % 100 == 0) {
    swprintf_s(buf, L"%dx", r100 / 100);
  } else if (r100 % 10 == 0) {
    swprintf_s(buf, L"%.1fx", rate);
  } else {
    swprintf_s(buf, L"%.2fx", rate);
  }
  return std::wstring(buf);
}

// Logical bounds matching HitTest & Render identically.
constexpr float kSeekLeft = 52.0f;
constexpr float kSeekRight = 468.0f;
constexpr float kVolLeft = 36.0f;
constexpr float kVolRight = 92.0f;

}  // namespace

FullscreenDockOverlay::FullscreenDockOverlay(HWND owner_hwnd,
                                             ActionCallback on_action,
                                             HoverCallback on_hover)
    : owner_hwnd_(owner_hwnd),
      on_action_(std::move(on_action)),
      on_hover_(std::move(on_hover)) {
  GdiplusSessionGuard::Acquire();

  if (!g_overlay_class_registered) {
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.style = CS_DBLCLKS;
    wc.lpfnWndProc = &FullscreenDockOverlay::WndProc;
    wc.hInstance = GetModuleHandle(nullptr);
    wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
    wc.lpszClassName = kOverlayClassName;
    RegisterClassExW(&wc);
    g_overlay_class_registered = true;
  }

  hwnd_ = CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, kOverlayClassName,
      L"", WS_POPUP, 0, 0, kLogicalWidth, kLogicalHeight, owner_hwnd_, nullptr,
      GetModuleHandle(nullptr), this);
  SyncMonitorPosition();
}

FullscreenDockOverlay::~FullscreenDockOverlay() {
  if (hwnd_) {
    DestroyWindow(hwnd_);
    hwnd_ = nullptr;
  }
  GdiplusSessionGuard::Release();
}

void FullscreenDockOverlay::SyncMonitorPosition() {
  if (!hwnd_ || !IsWindow(owner_hwnd_)) return;
  MONITORINFO mi{sizeof(MONITORINFO)};
  if (!GetMonitorInfo(MonitorFromWindow(owner_hwnd_, MONITOR_DEFAULTTOPRIMARY),
                      &mi)) {
    return;
  }

  const UINT dpi = GetDpiForWindow(owner_hwnd_);
  dpi_scale_ = dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
  px_width_ = static_cast<int>(std::lround(kLogicalWidth * dpi_scale_));
  px_height_ = static_cast<int>(std::lround(kLogicalHeight * dpi_scale_));
  const int bottom_px =
      static_cast<int>(std::lround(kBottomMargin * dpi_scale_));

  const int mon_w = mi.rcMonitor.right - mi.rcMonitor.left;
  const int x = mi.rcMonitor.left + (mon_w - px_width_) / 2;
  const int y = mi.rcMonitor.bottom - px_height_ - bottom_px;

  SetWindowPos(hwnd_, HWND_TOPMOST, x, y, px_width_, px_height_,
               SWP_NOACTIVATE | (state_.visible ? 0 : SWP_NOZORDER));
}

void FullscreenDockOverlay::SetVisible(bool visible) {
  if (state_.visible == visible) return;
  state_.visible = visible;
  if (!hwnd_) return;

  if (visible) {
    SyncMonitorPosition();
    Render();
    ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
    SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  } else {
    active_drag_ = HitZone::kNone;
    drag_seek_ratio_ = -1.0f;
    seek_hover_ratio_ = -1.0f;
    drag_volume_ = -1;
    hover_zone_ = HitZone::kNone;
    if (is_hovered_) {
      is_hovered_ = false;
      if (on_hover_) on_hover_(false);
    }
    ShowWindow(hwnd_, SW_HIDE);
  }
}

void FullscreenDockOverlay::UpdateState(const State& state) {
  const bool vis_changed = (state_.visible != state.visible);
  const bool need_redraw =
      vis_changed || state_.playing != state.playing ||
      state_.muted != state.muted ||
      state_.quick_settings_open != state.quick_settings_open ||
      state_.volume != state.volume ||
      std::abs(state_.rate - state.rate) > 0.005 ||
      state_.time_text != state.time_text ||
      state_.duration_text != state.duration_text ||
      state_.time_ms != state.time_ms ||
      state_.duration_ms != state.duration_ms;

  const bool target_vis = state.visible;
  state_ = state;
  if (vis_changed) {
    state_.visible = !target_vis;
    SetVisible(target_vis);
  } else if (state_.visible && need_redraw) {
    Render();
  }
}

FullscreenDockOverlay::HitZone FullscreenDockOverlay::HitTest(float lx,
                                                              float ly) const {
  if (ly >= 1.0f && ly <= 18.0f && lx >= kSeekLeft - 4.0f &&
      lx <= kSeekRight + 4.0f) {
    return HitZone::kSeekBar;
  }
  if (ly >= 19.0f && ly <= 47.0f) {
    if (lx >= 8.0f && lx <= 32.0f) return HitZone::kMute;
    if (lx > 32.0f && lx <= kVolRight + 4.0f) return HitZone::kVolumeBar;
    if (lx >= 196.0f && lx < 220.0f) return HitZone::kPrev;
    if (lx >= 220.0f && lx < 246.0f) return HitZone::kBack10;
    if (lx >= 246.0f && lx <= 274.0f) return HitZone::kPlayPause;
    if (lx > 274.0f && lx < 300.0f) return HitZone::kFwd10;
    if (lx >= 300.0f && lx < 324.0f) return HitZone::kNext;
    if (lx >= 412.0f && lx < 454.0f) return HitZone::kSpeed;
    if (lx >= 456.0f && lx < 482.0f) return HitZone::kQuickSettings;
    if (lx >= 484.0f && lx <= 512.0f) return HitZone::kExitFullscreen;
  }
  return HitZone::kNone;
}

float FullscreenDockOverlay::SeekRatioAt(float lx) const {
  const float span = kSeekRight - kSeekLeft;
  if (span <= 1.0f) return 0.0f;
  return std::clamp((lx - kSeekLeft) / span, 0.0f, 1.0f);
}

int FullscreenDockOverlay::VolumeAt(float lx) const {
  const float span = kVolRight - kVolLeft;
  if (span <= 1.0f) return 100;
  const float ratio = std::clamp((lx - kVolLeft) / span, 0.0f, 1.0f);
  return static_cast<int>(std::lround(ratio * 200.0f));
}

void FullscreenDockOverlay::Render() {
  if (!hwnd_ || !state_.visible) return;

  HDC screen_dc = GetDC(nullptr);
  HDC mem_dc = CreateCompatibleDC(screen_dc);

  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = px_width_;
  bmi.bmiHeader.biHeight = -px_height_;  // top-down
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  void* bits = nullptr;
  HBITMAP dib =
      CreateDIBSection(mem_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!dib) {
    DeleteDC(mem_dc);
    ReleaseDC(nullptr, screen_dc);
    return;
  }
  HGDIOBJ old_bmp = SelectObject(mem_dc, dib);

  {
    Gdiplus::Graphics g(mem_dc);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);
    g.Clear(Gdiplus::Color(0, 0, 0, 0));

    const float s = static_cast<float>(dpi_scale_);
    g.ScaleTransform(s, s);

    // 1. Frosted translucent glass pill (~58% alpha so movie & subtitles shine through cleanly)
    Gdiplus::GraphicsPath pill;
    AddRoundedRectPath(pill, 0.5f, 0.5f, kLogicalWidth - 1.0f,
                       kLogicalHeight - 1.0f, 10.0f);
    Gdiplus::LinearGradientBrush bg_brush(
        Gdiplus::PointF(0.0f, 0.0f),
        Gdiplus::PointF(0.0f, static_cast<float>(kLogicalHeight)),
        Gdiplus::Color(156, 36, 40, 50), Gdiplus::Color(142, 22, 24, 32));
    g.FillPath(&bg_brush, &pill);

    Gdiplus::Pen border_pen(Gdiplus::Color(80, 255, 255, 255), 1.0f);
    g.DrawPath(&border_pen, &pill);

    Gdiplus::FontFamily font_fam(L"Segoe UI");
    Gdiplus::Font small_font(&font_fam, 9.5f, Gdiplus::FontStyleRegular,
                             Gdiplus::UnitPoint);
    Gdiplus::Font bold_small(&font_fam, 9.5f, Gdiplus::FontStyleBold,
                             Gdiplus::UnitPoint);
    Gdiplus::SolidBrush text_white(Gdiplus::Color(235, 250, 250, 252));
    Gdiplus::SolidBrush text_muted(Gdiplus::Color(195, 215, 218, 226));

    // 2. Top Seekbar Row
    const float pct = (drag_seek_ratio_ >= 0.0f)
                          ? drag_seek_ratio_
                          : (state_.duration_ms > 0
                                 ? std::clamp(
                                       static_cast<float>(state_.time_ms) /
                                           static_cast<float>(state_.duration_ms),
                                       0.0f, 1.0f)
                                 : 0.0f);

    Gdiplus::StringFormat left_fmt;
    left_fmt.SetAlignment(Gdiplus::StringAlignmentNear);
    left_fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    const std::wstring cur_str =
        (drag_seek_ratio_ >= 0.0f && state_.duration_ms > 0)
            ? FormatMsShort(
                  static_cast<int64_t>(state_.duration_ms * drag_seek_ratio_))
            : state_.time_text;
    g.DrawString(cur_str.c_str(), -1, &small_font,
                 Gdiplus::RectF(10.0f, 2.0f, 40.0f, 15.0f), &left_fmt,
                 &text_white);

    Gdiplus::StringFormat right_fmt;
    right_fmt.SetAlignment(Gdiplus::StringAlignmentFar);
    right_fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    g.DrawString(state_.duration_text.c_str(), -1, &small_font,
                 Gdiplus::RectF(470.0f, 2.0f, 40.0f, 15.0f), &right_fmt,
                 &text_muted);

    const float seek_w = kSeekRight - kSeekLeft;
    const bool seek_hot =
        (hover_zone_ == HitZone::kSeekBar || active_drag_ == HitZone::kSeekBar);
    const float track_h = seek_hot ? 4.5f : 3.0f;
    const float track_y = 9.5f - track_h * 0.5f;

    Gdiplus::SolidBrush track_bg(Gdiplus::Color(95, 255, 255, 255));
    g.FillRectangle(&track_bg, kSeekLeft, track_y, seek_w, track_h);

    if (seek_hover_ratio_ >= 0.0f) {
      Gdiplus::SolidBrush hover_fill(Gdiplus::Color(85, 255, 255, 255));
      g.FillRectangle(&hover_fill, kSeekLeft, track_y,
                      seek_w * seek_hover_ratio_, track_h);
    }

    Gdiplus::SolidBrush red_brush(Gdiplus::Color(235, 229, 9, 20));
    g.FillRectangle(&red_brush, kSeekLeft, track_y, seek_w * pct, track_h);

    const float thumb_x = kSeekLeft + seek_w * pct;
    const float thumb_r = seek_hot ? 5.0f : 3.8f;
    Gdiplus::SolidBrush white_brush(Gdiplus::Color(245, 255, 255, 255));
    g.FillEllipse(&white_brush, thumb_x - thumb_r, 9.5f - thumb_r,
                  thumb_r * 2.0f, thumb_r * 2.0f);

    // Helper for button hover highlight
    auto drawHoverBg = [&](HitZone z, float x, float y, float w, float h) {
      if (hover_zone_ == z) {
        Gdiplus::GraphicsPath hp;
        AddRoundedRectPath(hp, x, y, w, h, 5.0f);
        Gdiplus::SolidBrush hb(Gdiplus::Color(55, 255, 255, 255));
        g.FillPath(&hb, &hp);
      }
    };

    // 3. Volume controls (left)
    const int eff_vol =
        state_.muted ? 0 : (drag_volume_ >= 0 ? drag_volume_ : state_.volume);
    drawHoverBg(HitZone::kMute, 9.0f, 22.0f, 22.0f, 22.0f);
    {
      // Speaker glyph
      Gdiplus::PointF spk[6] = {{13.0f, 30.5f}, {16.0f, 30.5f},
                                {20.0f, 27.0f}, {20.0f, 39.0f},
                                {16.0f, 35.5f}, {13.0f, 35.5f}};
      g.FillPolygon(&text_white, spk, 6);
      Gdiplus::Pen wave_pen(
          eff_vol == 0 ? Gdiplus::Color(220, 255, 110, 110)
                       : Gdiplus::Color(220, 240, 240, 245),
          1.4f);
      if (eff_vol == 0) {
        g.DrawLine(&wave_pen, 22.5f, 29.5f, 27.5f, 36.5f);
        g.DrawLine(&wave_pen, 27.5f, 29.5f, 22.5f, 36.5f);
      } else {
        g.DrawArc(&wave_pen, 20.5f, 29.5f, 4.0f, 7.0f, -55.0f, 110.0f);
        if (eff_vol >= 70) {
          g.DrawArc(&wave_pen, 21.0f, 27.0f, 7.0f, 12.0f, -55.0f, 110.0f);
        }
      }
    }

    // Volume slider
    const float vol_pct = std::clamp(eff_vol / 200.0f, 0.0f, 1.0f);
    const float vol_w = kVolRight - kVolLeft;
    g.FillRectangle(&track_bg, kVolLeft, 31.5f, vol_w, 3.0f);
    g.FillRectangle(&red_brush, kVolLeft, 31.5f, vol_w * vol_pct, 3.0f);
    const float vx = kVolLeft + vol_w * vol_pct;
    g.FillEllipse(&white_brush, vx - 3.8f, 33.0f - 3.8f, 7.6f, 7.6f);

    wchar_t vol_buf[16]{};
    swprintf_s(vol_buf, L"%d%%", eff_vol);
    g.DrawString(vol_buf, -1, &small_font,
                 Gdiplus::RectF(97.0f, 22.0f, 36.0f, 22.0f), &left_fmt,
                 &text_muted);

    // 4. Center Transport Controls
    // Prev
    drawHoverBg(HitZone::kPrev, 197.0f, 22.0f, 22.0f, 22.0f);
    {
      g.FillRectangle(&text_white, 202.5f, 28.0f, 2.0f, 10.0f);
      Gdiplus::PointF tri[3] = {
          {213.5f, 28.0f}, {205.5f, 33.0f}, {213.5f, 38.0f}};
      g.FillPolygon(&text_white, tri, 3);
    }

    // -10s
    drawHoverBg(HitZone::kBack10, 222.0f, 22.0f, 22.0f, 22.0f);
    {
      Gdiplus::Pen p(Gdiplus::Color(225, 240, 240, 245), 1.4f);
      g.DrawArc(&p, 226.5f, 26.5f, 13.0f, 13.0f, 210.0f, 290.0f);
      Gdiplus::PointF tip[3] = {
          {227.5f, 27.0f}, {231.0f, 26.0f}, {229.0f, 30.0f}};
      g.FillPolygon(&text_white, tip, 3);
    }

    // Play / Pause Circle
    {
      const bool hot = (hover_zone_ == HitZone::kPlayPause);
      Gdiplus::SolidBrush play_bg(hot ? Gdiplus::Color(245, 255, 59, 76)
                                      : Gdiplus::Color(235, 229, 9, 20));
      g.FillEllipse(&play_bg, 248.0f, 21.0f, 24.0f, 24.0f);
      if (state_.playing) {
        g.FillRectangle(&white_brush, 256.2f, 27.5f, 2.6f, 11.0f);
        g.FillRectangle(&white_brush, 261.2f, 27.5f, 2.6f, 11.0f);
      } else {
        Gdiplus::PointF play_tri[3] = {
            {256.8f, 27.2f}, {265.2f, 33.0f}, {256.8f, 38.8f}};
        g.FillPolygon(&white_brush, play_tri, 3);
      }
    }

    // +10s
    drawHoverBg(HitZone::kFwd10, 276.0f, 22.0f, 22.0f, 22.0f);
    {
      Gdiplus::Pen p(Gdiplus::Color(225, 240, 240, 245), 1.4f);
      g.DrawArc(&p, 280.5f, 26.5f, 13.0f, 13.0f, 270.0f, 290.0f);
      Gdiplus::PointF tip[3] = {
          {292.5f, 27.0f}, {289.0f, 26.0f}, {291.0f, 30.0f}};
      g.FillPolygon(&text_white, tip, 3);
    }

    // Next
    drawHoverBg(HitZone::kNext, 301.0f, 22.0f, 22.0f, 22.0f);
    {
      Gdiplus::PointF tri[3] = {
          {306.5f, 28.0f}, {314.5f, 33.0f}, {306.5f, 38.0f}};
      g.FillPolygon(&text_white, tri, 3);
      g.FillRectangle(&text_white, 315.5f, 28.0f, 2.0f, 10.0f);
    }

    // 5. Right Group: Speed Pill + Quick Settings + Exit Fullscreen
    {
      Gdiplus::GraphicsPath sp_path;
      AddRoundedRectPath(sp_path, 414.0f, 23.5f, 38.0f, 19.0f, 5.0f);
      Gdiplus::SolidBrush sp_bg(hover_zone_ == HitZone::kSpeed
                                    ? Gdiplus::Color(90, 255, 255, 255)
                                    : Gdiplus::Color(48, 255, 255, 255));
      g.FillPath(&sp_bg, &sp_path);
      Gdiplus::Pen sp_pen(Gdiplus::Color(65, 255, 255, 255), 0.9f);
      g.DrawPath(&sp_pen, &sp_path);

      Gdiplus::StringFormat ctr_fmt;
      ctr_fmt.SetAlignment(Gdiplus::StringAlignmentCenter);
      ctr_fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
      const std::wstring rate_str = FormatRateLabel(state_.rate);
      g.DrawString(rate_str.c_str(), -1, &bold_small,
                   Gdiplus::RectF(414.0f, 23.5f, 38.0f, 19.0f), &ctr_fmt,
                   &text_white);
    }

    // Quick Settings (tune icon)
    drawHoverBg(HitZone::kQuickSettings, 458.0f, 22.0f, 22.0f, 22.0f);
    {
      Gdiplus::Pen tp(state_.quick_settings_open
                          ? Gdiplus::Color(240, 229, 9, 20)
                          : Gdiplus::Color(225, 240, 240, 245),
                      1.5f);
      g.DrawLine(&tp, 463.0f, 28.5f, 475.0f, 28.5f);
      g.DrawLine(&tp, 463.0f, 33.0f, 475.0f, 33.0f);
      g.DrawLine(&tp, 463.0f, 37.5f, 475.0f, 37.5f);
      g.FillEllipse(state_.quick_settings_open ? &red_brush : &white_brush,
                    465.5f, 26.8f, 3.4f, 3.4f);
      g.FillEllipse(state_.quick_settings_open ? &red_brush : &white_brush,
                    470.5f, 31.3f, 3.4f, 3.4f);
      g.FillEllipse(state_.quick_settings_open ? &red_brush : &white_brush,
                    464.5f, 35.8f, 3.4f, 3.4f);
    }

    // Fullscreen Exit icon
    drawHoverBg(HitZone::kExitFullscreen, 485.0f, 22.0f, 22.0f, 22.0f);
    {
      Gdiplus::Pen fp(hover_zone_ == HitZone::kExitFullscreen
                          ? Gdiplus::Color(255, 255, 70, 82)
                          : Gdiplus::Color(240, 229, 9, 20),
                      1.6f);
      // 4 inward corners
      g.DrawLine(&fp, 490.0f, 30.5f, 493.5f, 30.5f);
      g.DrawLine(&fp, 493.5f, 27.0f, 493.5f, 30.5f);

      g.DrawLine(&fp, 498.5f, 27.0f, 498.5f, 30.5f);
      g.DrawLine(&fp, 498.5f, 30.5f, 502.0f, 30.5f);

      g.DrawLine(&fp, 490.0f, 35.5f, 493.5f, 35.5f);
      g.DrawLine(&fp, 493.5f, 35.5f, 493.5f, 39.0f);

      g.DrawLine(&fp, 498.5f, 35.5f, 502.0f, 35.5f);
      g.DrawLine(&fp, 498.5f, 35.5f, 498.5f, 39.0f);
    }
  }

  POINT pt_src{0, 0};
  SIZE size_wnd{px_width_, px_height_};
  BLENDFUNCTION blend{};
  blend.BlendOp = AC_SRC_OVER;
  blend.BlendFlags = 0;
  blend.SourceConstantAlpha = 255;
  blend.AlphaFormat = AC_SRC_ALPHA;

  UpdateLayeredWindow(hwnd_, screen_dc, nullptr, &size_wnd, mem_dc, &pt_src, 0,
                      &blend, ULW_ALPHA);

  SelectObject(mem_dc, old_bmp);
  DeleteObject(dib);
  DeleteDC(mem_dc);
  ReleaseDC(nullptr, screen_dc);
}

void FullscreenDockOverlay::HandleMouseMove(int px, int py) {
  if (!tracking_mouse_) {
    TRACKMOUSEEVENT tme{sizeof(tme)};
    tme.dwFlags = TME_LEAVE;
    tme.hwndTrack = hwnd_;
    TrackMouseEvent(&tme);
    tracking_mouse_ = true;
  }
  if (!is_hovered_) {
    is_hovered_ = true;
    if (on_hover_) on_hover_(true);
  }

  const float lx = static_cast<float>(px / dpi_scale_);
  const float ly = static_cast<float>(py / dpi_scale_);

  if (active_drag_ == HitZone::kSeekBar) {
    drag_seek_ratio_ = SeekRatioAt(lx);
    if (on_action_) on_action_("seekTo", drag_seek_ratio_);
    Render();
    return;
  }
  if (active_drag_ == HitZone::kVolumeBar) {
    drag_volume_ = VolumeAt(lx);
    if (on_action_) on_action_("setVolume", static_cast<double>(drag_volume_));
    Render();
    return;
  }

  const HitZone new_zone = HitTest(lx, ly);
  const float new_seek_hover =
      (new_zone == HitZone::kSeekBar) ? SeekRatioAt(lx) : -1.0f;

  if (new_zone != hover_zone_ ||
      std::abs(new_seek_hover - seek_hover_ratio_) > 0.004f) {
    hover_zone_ = new_zone;
    seek_hover_ratio_ = new_seek_hover;
    Render();
  }
}

void FullscreenDockOverlay::HandleLeftDown(int px, int py) {
  const float lx = static_cast<float>(px / dpi_scale_);
  const float ly = static_cast<float>(py / dpi_scale_);
  const HitZone zone = HitTest(lx, ly);
  if (zone == HitZone::kSeekBar) {
    active_drag_ = HitZone::kSeekBar;
    SetCapture(hwnd_);
    drag_seek_ratio_ = SeekRatioAt(lx);
    if (on_action_) on_action_("seekTo", drag_seek_ratio_);
    Render();
  } else if (zone == HitZone::kVolumeBar) {
    active_drag_ = HitZone::kVolumeBar;
    SetCapture(hwnd_);
    drag_volume_ = VolumeAt(lx);
    if (on_action_) on_action_("setVolume", static_cast<double>(drag_volume_));
    Render();
  }
}

void FullscreenDockOverlay::HandleLeftUp(int px, int py) {
  if (active_drag_ != HitZone::kNone) {
    ReleaseCapture();
    active_drag_ = HitZone::kNone;
    drag_seek_ratio_ = -1.0f;
    drag_volume_ = -1;
    Render();
    return;
  }

  const float lx = static_cast<float>(px / dpi_scale_);
  const float ly = static_cast<float>(py / dpi_scale_);
  const HitZone zone = HitTest(lx, ly);
  if (!on_action_) return;

  switch (zone) {
    case HitZone::kMute:
      on_action_("toggleMute", 0.0);
      break;
    case HitZone::kPrev:
      on_action_("prev", 0.0);
      break;
    case HitZone::kBack10:
      on_action_("seekBack10", 0.0);
      break;
    case HitZone::kPlayPause:
      on_action_("playPause", 0.0);
      break;
    case HitZone::kFwd10:
      on_action_("seekFwd10", 0.0);
      break;
    case HitZone::kNext:
      on_action_("next", 0.0);
      break;
    case HitZone::kSpeed:
      on_action_("cycleSpeed", 0.0);
      break;
    case HitZone::kQuickSettings:
      on_action_("toggleQuickSettings", 0.0);
      break;
    case HitZone::kExitFullscreen:
      on_action_("exitFullscreen", 0.0);
      break;
    default:
      break;
  }
}

LRESULT CALLBACK FullscreenDockOverlay::WndProc(HWND hwnd, UINT message,
                                                WPARAM wparam, LPARAM lparam) {
  if (message == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    return TRUE;
  }

  auto* self = reinterpret_cast<FullscreenDockOverlay*>(
      GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (self) {
    switch (message) {
      case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;

      case WM_SETCURSOR:
        SetCursor(LoadCursor(nullptr, self->hover_zone_ != HitZone::kNone
                                          ? IDC_HAND
                                          : IDC_ARROW));
        return TRUE;

      case WM_MOUSEMOVE:
        self->HandleMouseMove(GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam));
        return 0;

      case WM_MOUSELEAVE:
        self->tracking_mouse_ = false;
        self->hover_zone_ = HitZone::kNone;
        self->seek_hover_ratio_ = -1.0f;
        if (self->is_hovered_) {
          self->is_hovered_ = false;
          if (self->on_hover_) self->on_hover_(false);
        }
        self->Render();
        return 0;

      case WM_LBUTTONDOWN:
        self->HandleLeftDown(GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam));
        return 0;

      case WM_LBUTTONUP:
        self->HandleLeftUp(GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam));
        return 0;

      case WM_CAPTURECHANGED:
        self->active_drag_ = HitZone::kNone;
        self->drag_seek_ratio_ = -1.0f;
        self->drag_volume_ = -1;
        return 0;
    }
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}
