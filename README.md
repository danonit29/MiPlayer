# MiPlayer

**MiPlayer** is a modern multimedia player for **Windows**, combining a **Flutter Desktop** UI, a safe **Rust Control Plane (`miplayer_core.dll`)**, and the **LibVLC (`3.0.18 Vetinari`)** decoding engine with a **Direct3D 11 (`HWND`) zero-copy** video surface for smooth 4K HDR10+ playback.

---

## Key Features

- **Smooth 4K HDR10+ Playback (Zero-Copy D3D11)**: Video renders directly onto the native Win32 child window `MIPLAYER_D3D11_VIDEO_SURFACE` via LibVLC without copying pixels through the CPU.
- **Cinema-Grade Fullscreen Mode**:
  - Covers the entire display (`1920x1080`, including the Windows Taskbar) and automatically yields Z-order when switching windows (`Alt+Tab`).
  - Features a translucent **`WS_EX_LAYERED` (`740 × 64 px`)** floating control dock rendered over live video and subtitles, auto-hiding after **1 second** of mouse inactivity and reappearing on pointer movement.
- **Intuitive Controls & Shortcuts**:
  - `←` / `→`: Seek backward / forward 10 seconds (`Shift + ←/→`: 30 seconds).
  - `↑` / `↓`: Volume up / down (`0% – 200%`).
  - `Space`: Play / Pause.
  - `F` / `F11` / `Esc`: Toggle / Exit Fullscreen.
  - `M`: Mute / Unmute.
  - `T`: Theater Mode.
  - `A`: Cycle `A-B` repeat.
- **Playlist & Subtitle Management**:
  - Supports drag-and-drop for media files, `.m3u` / `.m3u8` playlists, and `.srt` / `.ass` / `.ssa` / `.vtt` subtitles.
  - Quick Settings flyout for playback speed (`0.5x – 2.0x`), aspect ratio, Equalizer presets, brightness/contrast/saturation/gamma adjustments, and audio/subtitle track selection.

---

## Architecture

```text
Flutter UI (Dart)  <-- FFI (C ABI) -->  Rust Control Plane (miplayer_core.dll)  -->  LibVLC Engine
       │
       └── MethodChannel ("com.miplayer/host") <--> Win32 Host Bridge (C++)
                                                        ├── MIPLAYER_D3D11_VIDEO_SURFACE (D3D11 HWND + HRGN)
                                                        └── MIPLAYER_FS_LAYERED_DOCK (WS_EX_LAYERED GDI+)
```

### Repository Structure
- `src/rust/miplayer-core/`: Rust Control Plane compiled to `miplayer_core.dll`, managing player lifecycle, FFI snapshots, playlists, and safe subtitle parsing.
- `src/frontend_flutter/miplayer_flutter/`: Flutter Desktop application (Dart + Win32 C++ runner):
  - `lib/controllers/player_controller.dart`: Coordinates playback state, HUD auto-hide, keyboard shortcuts, and FFI/Host communication.
  - `lib/ui/`: Main UI components (`player_shell.dart`, `video_stage.dart`, `cinema_controls.dart`, `playlist_sidebar.dart`, `title_bar.dart`).
  - `windows/runner/miplayer_host_bridge.cpp`: Win32 host bridge (D3D11 child HWND, `SetWindowRgn`, fullscreen, drag-drop, native file dialogs).
  - `windows/runner/fullscreen_dock_overlay.cpp`: GDI+ `WS_EX_LAYERED` translucent fullscreen control dock.

---

## Build & Run (Windows)

### Prerequisites
- **Flutter SDK** (Windows Desktop enabled)
- **Rust toolchain** (`cargo`, `rustc`)
- **Visual Studio Build Tools / CMake** (Desktop development with C++)

### Build Steps
1. **Build Rust Control Plane**:
   ```powershell
   cargo build --release -p miplayer-core
   ```
2. **Analyze & Run Flutter Tests**:
   ```powershell
   cd src/frontend_flutter/miplayer_flutter
   flutter analyze --no-pub
   flutter test --no-pub
   ```
3. **Build Windows Release**:
   ```powershell
   flutter build windows --release
   ```
   The compiled executable is output at:
   `src/frontend_flutter/miplayer_flutter/build/windows/x64/runner/Release/miplayer_flutter.exe`

---

## License

This project uses the **LibVLC** engine (LGPLv2+ / GPLv2+). See `COPYING` and `COPYING.LIB` for details.
