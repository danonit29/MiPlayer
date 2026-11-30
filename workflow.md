# MiPlayer Development Workflow & Architectural Guidelines 🚀

> **Dự án**: MiPlayer (Multimedia Engine & Modern Player Platform)  
> **Nền tảng gốc**: VLC Media Player 4.0 Core (LibVLC 4.0 Engine)  
> **Ngôn ngữ chủ lực**: C (C99/C11 Core), C++17 / Qt (GUI Framework), Rust (Modern Modules)  
> **Phiên bản tài liệu**: 1.0 (Quy chuẩn tích hợp Antigravity IDE)

---

## 1. TỔNG QUAN DỰ ÁN & KIẾN TRÚC HỆ THỐNG (ARCHITECTURE)

MiPlayer là một hệ sinh thái trình phát đa phương tiện và multimedia engine hiệu năng cao, kế thừa kiến trúc mô-đun hóa (plugin-based modular architecture) của VLC Media Player phiên bản 4.0.

### 1.1. Sơ đồ Phân tầng Kiến trúc (Layered Architecture)

```mermaid
flowchart TD
    UI["Giao diện Người dùng (UI / UX)<br/>• Qt5/Qt6 Desktop GUI (modules/gui/qt)<br/>• Skins2 / Minimal GUI<br/>• Mobile App Layer"]
    API["Tầng Giao diện Lập trình (LibVLC Public API)<br/>• include/vlc/vlc.h<br/>• libvlc.dll / libvlc.so"]
    CORE["Lõi Điều phối Trung tâm (LibVLC Core Engine)<br/>• src/ (libvlccore)<br/>• Pipeline Player & Input Clock<br/>• Playlist & Media Library<br/>• Threading, Object Tree & Memory Pool"]
    MODULES["Hệ Thống Mô-đun Động (Dynamic Modules & Plugins)<br/>• Demuxers (mp4, mkv, avi, flv, ts...)<br/>• Decoders/Codecs (FFmpeg/avcodec, a52, vpx...)<br/>• Audio & Video Filters (deinterlace, eq, remap...)<br/>• Outputs (Direct3D11, WASAPI, OpenGL, Vulkan...)"]
    CONTRIB["Thư viện Phụ trợ Bên thứ ba (Contrib Dependencies)<br/>• FFmpeg, HarfBuzz, FreeType, Qt, zlib, libxml2..."]

    UI --> API
    API --> CORE
    CORE --> MODULES
    MODULES --> CONTRIB
```

### 1.2. Bản đồ Cấu trúc Mã nguồn (Directory Map)

- `include/`: Chứa các public header files của LibVLC và LibVLCcore (`include/vlc/vlc.h`, `vlc_common.h`, `vlc_plugin.h`).
- `src/`: Mã nguồn của **LibVLCcore** (`libvlccore.dll`):
  - `input/`: Quản lý luồng đầu vào, clock đồng bộ âm thanh/hình ảnh, streaming, subtitle synchronization.
  - `video_output/`, `audio_output/`: Bộ điều phối xuất hình ảnh và âm thanh của core.
  - `player/`: Lõi trình phát (VLC 4.0 Player State Machine).
  - `misc/`: Các tiện ích đa luồng (`vlc_mutex_t`, `vlc_cond_t`), bộ nhớ, biến đối tượng (`vlc_object_t`).
- `modules/`: Chứa hàng trăm plugin độc lập được nạp động:
  - `modules/gui/qt/`: Giao diện đồ họa chính viết bằng Qt (C++ / QML).
  - `modules/codec/`: Giải mã đa phương tiện (tích hợp FFmpeg `avcodec`, `a52`, `dts`, `flac`, v.v.).
  - `modules/demux/`: Phân tích container (`mkv`, `mp4`, `avi`, `ts`, `playlist`).
  - `modules/video_output/`: Tầng render xuất hình (Direct3D 11, Direct3D 9, OpenGL, Vulkan, Windows Win32 window).
  - `modules/audio_output/`: Tầng xuất âm thanh (WASAPI, DirectSound, MMDevice, ASIO).
  - `modules/access/`: Tầng truy cập dữ liệu nguồn (local file, http, https, rtsp, smb, sftp).
- `contrib/`: Hệ thống tải, vá (patch) và build tự động các thư viện bên thứ 3.
- `extras/package/win32/`: Các script build, đóng gói NSIS và MSI cho Windows.
- `bin/`: Điểm khởi chạy của ứng dụng desktop (`vlc.c`).

---

## 2. QUY CHUẨN LẬP TRÌNH & NGUYÊN TẮC THIẾT KẾ (CODING STANDARDS)

### 2.1. Quy chuẩn Mã nguồn C (Core & Modules)
- **Chuẩn C**: Tuân thủ C99/C11 nghiêm ngặt. Không sử dụng các extension chỉ dành riêng cho MSVC.
- **Quản lý Vòng đời Đối tượng**:
  - Mọi module plugin bắt buộc kế thừa cây phân cấp đối tượng `vlc_object_t`.
  - Luôn sử dụng `vlc_object_create(parent, sizeof(custom_t))` và giải phóng đúng chu kỳ `vlc_object_release(obj)` hoặc `free()`.
- **An toàn Đa luồng (Thread-Safety)**:
  - Tất cả các truy cập trạng thái chia sẻ phải được bảo vệ bằng `vlc_mutex_t` hoặc cơ chế nguyên tử `stdatomic.h`.
  - Cấm giữ mutex khi gọi các callback ngoài hoặc các hàm I/O blocking dài để tránh deadlock.
- **Hệ thống Nhật ký & Ghi vết (Logging)**:
  - **Tuyệt đối cấm** gọi `printf`, `fprintf` hay `std::cout` trực tiếp.
  - Bắt buộc dùng các macro logger chuẩn của hệ thống:
    - `msg_Dbg(p_this, "format", ...)`: Thông tin debug chi tiết.
    - `msg_Info(p_this, "format", ...)`: Trạng thái bình thường.
    - `msg_Warn(p_this, "format", ...)`: Cảnh báo không làm dừng luồng.
    - `msg_Err(p_this, "format", ...)`: Lỗi nghiêm trọng.
- **Khai báo Plugin Descriptor**:
  - Mỗi mô-đun trong `modules/` bắt buộc định nghĩa thông qua block `vlc_module_begin()` ... `vlc_module_end()`, định rõ `set_capability()`, `set_score()`, `set_callbacks(Open, Close)`.

### 2.2. Quy chuẩn Giao diện Người dùng (UI / UX Standards - Qt GUI)
- **Công nghệ**: Qt 5 / Qt 6 kết hợp C++ và QML hiện đại.
- **Kiến trúc UI**: Tách biệt rõ ràng Presentation và Player Logic thông qua `MainCtx`, `PlayerController` và ViewModel.
- **Trải nghiệm Người dùng**:
  - Hỗ trợ đầy đủ High-DPI scaling và các tỷ lệ màn hình 16:9, 21:9.
  - Giao diện mượt mà 60 FPS, không blocking Main Thread (mọi tác vụ đọc file/network phải chạy trên Worker Thread hoặc Coroutine).
  - Hỗ trợ Dark Mode / Light Mode, phím tắt linh hoạt (Hotkeys), hiển thị thông tin OSD (On-Screen Display) rõ ràng, trực quan.

---

## 3. THIẾT LẬP MÔI TRƯỜNG & QUY TRÌNH BIÊN DỊCH (BUILD PIPELINE)

VLC / MiPlayer cho Windows yêu cầu môi trường Unix-like với bộ công cụ `mingw-w64` (GCC hoặc LLVM/Clang) để cross-compile. Quá trình biên dịch trực tiếp bằng MSVC hiện chưa được hỗ trợ.

### 3.1. Các Môi trường Build Khuyến nghị
1. **WSL (Windows Subsystem for Linux - Ubuntu 22.04 LTS)** *(Khuyến nghị số 1: Tối ưu tốc độ)*
2. **MSYS2 (MinGW64 Environment)**
3. **Docker Container (`registry.videolan.org/vlc-debian-llvm-msvcrt`)**

### 3.2. Cài đặt Gói Phụ trợ (Debian / Ubuntu / WSL)

```bash
sudo apt-get update -qq
sudo apt-get install -qqy \
    git wget bzip2 file libwine-dev unzip libtool libtool-bin libltdl-dev pkg-config ant \
    build-essential automake texinfo yasm p7zip-full autopoint \
    gettext cmake zip wine nsis g++-mingw-w64-x86-64 curl gperf flex bison \
    libcurl4-gnutls-dev python3 python3-setuptools python3-mako python3-requests python3-venv \
    gcc make procps ca-certificates \
    openjdk-11-jdk-headless nasm jq gnupg meson autoconf
```

### 3.3. Quy trình Build Tối ưu với Prebuilt Contribs (Tiết kiệm thời gian)

Thay vì biên dịch từ đầu hơn 100 thư viện phụ trợ (mất 2–4 giờ), sử dụng gói prebuilt contribs chính thức:

```bash
# 1. Tạo thư mục build độc lập
mkdir build-win64
cd build-win64

# 2. Lấy mã SHA phù hợp của gói contribs
export VLC_CONTRIB_SHA="$(cd ..; extras/ci/get-contrib-sha.sh win32)"
export VLC_PREBUILT_CONTRIBS_URL="https://artifacts.videolan.org/vlc/win64/vlc-contrib-x86_64-w64-mingw32-${VLC_CONTRIB_SHA}.tar.bz2"

# 3. Kích hoạt build với kiến trúc x86_64 và sử dụng prebuilt (-p)
../extras/package/win32/build.sh -a x86_64 -p
```

### 3.4. Đóng gói & Đầu ra Sản phẩm (Binaries Output)

- **Thư mục thực thi chính**: `win64/vlc-4.0.0-dev/` hoặc `build-win64/bin/`
- **Tệp thực thi Windows**: `vlc.exe`
- **Dynamic Libraries chính**:
  - `libvlccore.dll`: Lõi engine
  - `libvlc.dll`: Thư viện API ngoài
- **Thư mục Plugins**: `win64/vlc-4.0.0-dev/plugins/` (chứa các `.dll` codec, demux, video_output, v.v.)
- **Lệnh tạo bộ cài đặt NSIS**:
  ```bash
  make package-win-common
  make package-win32-exe
  ```

---

## 4. QUY TRÌNH KIỂM THỬ & GỠ LỖI (TESTING & DEBUGGING PROTOCOL)

### 4.1. Khởi động và Kiểm thử với Mức Log Chi tiết
Khi chạy thử nghiệm hoặc kiểm tra sự cố, luôn bật mức độ log tối đa:
```bash
./vlc.exe -vvv --reset-config
```
- `-vvv`: Xuất toàn bộ log trace của Demuxer, Decoder, Video Output, Audio Output.
- `--reset-config`: Khởi tạo môi trường cấu hình sạch để loại trừ xung đột cache cấu hình cũ.

### 4.2. Chạy Kiểm thử Đơn vị Tự động (Unit Tests)
```bash
make check
```
Các bài test nằm trong thư mục `test/` bao gồm kiểm thử clock sync, block pool, playlist logic, v.v.

### 4.3. Gỡ lỗi với Visual Studio / Windows Debugger
- Khi build với toolchain LLVM (`-d`), hệ thống sinh ra file `.pdb`.
- Sử dụng Visual Studio hoặc WinDbg để attach trực tiếp vào tiến trình `vlc.exe`.

---

## 5. NGUYÊN TẮC LÀM VIỆC CỦA ANTIGRAVITY IDE (CORE USER RULES)

Mọi hoạt động phát triển, sửa lỗi và refactor code trong workspace MiPlayer bắt buộc tuân thủ 100% các điều khoản sau:

1. **Ngôn ngữ phản hồi**: Luôn luôn sử dụng **tiếng Việt**.
2. **Kỷ luật Trước khi Viết Code (Pre-coding)**:
   - Đọc kỹ `workflow.md` này để nắm vững kiến trúc trước khi can thiệp.
   - Tuân thủ nguyên lý *"No read, no write"*: Không có bằng chứng đọc file (`read_file` hoặc tìm kiếm chính xác `git grep`) thì tuyệt đối cấm chỉnh sửa.
3. **Kỹ năng Kích hoạt Bắt buộc**:
   - Sử dụng `prompt-optimizer` và `teamwork-preview-protocol` để kiểm soát chất lượng code, triệt tiêu ảo giác, bảo vệ tránh tái phạm lỗi (Regression Defense).
4. **Kiểm chuẩn Build & Tự kiểm thử**:
   - Sau khi hoàn thành mã nguồn, chạy build dứt điểm đạt tiêu chuẩn `0 Error, 0 Warning`.
   - Tự khởi động và kiểm thử ứng dụng để đảm bảo UI hoạt động ổn định, không crash.
5. **Kỷ luật Git & Cam kết Cục bộ (Local Commit Only)**:
   - Sau khi kiểm thử thành công, tự động thực hiện **commit local** với thông điệp rõ ràng theo chuẩn Conventional Commits.
   - **CHỈ ĐƯỢC PHÉP commit local**. Tuyệt đối không tự ý push lên GitHub repository trừ khi người dùng yêu cầu rõ ràng.
6. **Định dạng Báo cáo Trạng thái Bắt buộc**:
   Kết thúc mỗi phiên chỉnh sửa code, luôn cung cấp khối trạng thái theo định dạng chuẩn:
   ```text
   commit local: "<mã hash>"
   commit github: "không"
   path exe và signed apk: "<đường dẫn file exe và signed apk (nếu project hỗ trợ apk), nếu chỉ có windows thì chỉ cần path exe>"
   ```

---
*Tài liệu này là Kim Chỉ Nam kỹ thuật (Single Source of Truth) cho dự án MiPlayer.*
