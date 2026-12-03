# MiPlayer

**MiPlayer** là trình phát đa phương tiện hiện đại dành cho **Windows**, kết hợp giao diện **Flutter Desktop**, lớp điều phối an toàn bằng **Rust (`miplayer_core.dll`)** và lõi giải mã **LibVLC (`3.0.18 Vetinari`)** với bề mặt video **Direct3D 11 (`HWND`) zero-copy** cho khả năng phát mượt video 4K HDR10+.

---

## Tính năng nổi bật

- **Phát 4K HDR10+ mượt mà (Zero-Copy D3D11)**: Video được render trực tiếp lên cửa sổ con Win32 `MIPLAYER_D3D11_VIDEO_SURFACE` qua LibVLC, không copy pixel qua CPU.
- **Chế độ Toàn màn hình (Fullscreen) chuẩn điện ảnh**:
  - Phủ kín hoàn toàn màn hình (`1920x1080`, che thanh Taskbar Windows) và tự nhường Z-order khi chuyển cửa sổ (`Alt+Tab`).
  - Thanh điều khiển nổi **`WS_EX_LAYERED` (`740 × 64 px`)** trong suốt mờ nhẹ trên nền video/phụ đề, tự động ẩn sau **1 giây** khi không rê chuột và hiện lại khi di chuyển chuột.
- **Điều khiển & Phím tắt trực quan**:
  - `←` / `→`: Tua lùi / tới 10 giây (`Shift + ←/→`: 30 giây).
  - `↑` / `↓`: Tăng / giảm âm lượng (`0% – 200%`).
  - `Space`: Phát / Tạm dừng.
  - `F` / `F11` / `Esc`: Bật / Thoát Toàn màn hình.
  - `M`: Tắt / Bật tiếng.
  - `T`: Chế độ Rạp chiếu (Theater).
  - `A`: Đánh dấu lặp đoạn `A-B`.
- **Quản lý danh sách phát & Phụ đề**:
  - Hỗ trợ kéo-thả file media, playlist `.m3u` / `.m3u8`, phụ đề `.srt` / `.ass` / `.ssa` / `.vtt`.
  - Quick Settings điều chỉnh tốc độ phát (`0.5x – 2.0x`), tỷ lệ khung hình, Equalizer, độ sáng/tương phản/bão hòa/gamma, chọn track âm thanh & phụ đề.

---

## Kiến trúc hệ thống

```text
Flutter UI (Dart)  <-- FFI (C ABI) -->  Rust Control Plane (miplayer_core.dll)  -->  LibVLC Engine
       │
       └── MethodChannel ("com.miplayer/host") <--> Win32 Host Bridge (C++)
                                                        ├── MIPLAYER_D3D11_VIDEO_SURFACE (D3D11 HWND + HRGN)
                                                        └── MIPLAYER_FS_LAYERED_DOCK (WS_EX_LAYERED GDI+)
```

### Cấu trúc thư mục chính
- `src/rust/miplayer-core/`: Rust Control Plane biên dịch ra `miplayer_core.dll`, quản lý vòng đời player, snapshot FFI, playlist và parser phụ đề an toàn.
- `src/frontend_flutter/miplayer_flutter/`: Ứng dụng Flutter Desktop (Dart + Win32 C++ runner):
  - `lib/controllers/player_controller.dart`: Điều phối trạng thái phát, HUD auto-hide, phím tắt và giao tiếp FFI/Host.
  - `lib/ui/`: Giao diện chính (`player_shell.dart`, `video_stage.dart`, `cinema_controls.dart`, `playlist_sidebar.dart`, `title_bar.dart`).
  - `windows/runner/miplayer_host_bridge.cpp`: Cầu nối Win32 (D3D11 child HWND, `SetWindowRgn`, fullscreen, drag-drop, hộp thoại chọn file).
  - `windows/runner/fullscreen_dock_overlay.cpp`: Thanh điều khiển Toàn màn hình `WS_EX_LAYERED` vẽ bằng GDI+.

---

## Hướng dẫn Build & Chạy (Windows)

### Yêu cầu môi trường
- **Flutter SDK** (hỗ trợ Windows Desktop)
- **Rust toolchain** (`cargo`, `rustc`)
- **Visual Studio Build Tools / CMake** (Desktop development with C++)

### Các bước build
1. **Build Rust Control Plane**:
   ```powershell
   cargo build --release -p miplayer-core
   ```
2. **Kiểm tra & Chạy test Flutter**:
   ```powershell
   cd src/frontend_flutter/miplayer_flutter
   flutter analyze --no-pub
   flutter test --no-pub
   ```
3. **Build bản Windows Release**:
   ```powershell
   flutter build windows --release
   ```
   File thực thi sau khi build nằm tại:
   `src/frontend_flutter/miplayer_flutter/build/windows/x64/runner/Release/miplayer_flutter.exe`

---

## Giấy phép (License)

Dự án sử dụng lõi **LibVLC** (LGPLv2+ / GPLv2+). Vui lòng xem chi tiết trong file `COPYING` và `COPYING.LIB`.
