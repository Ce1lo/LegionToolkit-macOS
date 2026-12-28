# Legion Toolkit cho macOS

<p align="center">
  <b>Ngôn ngữ / Language:</b> &nbsp; <a href="README.md">English</a> &nbsp;|&nbsp; <b>Tiếng Việt</b>
</p>

![macOS](https://img.shields.io/badge/macOS-14.0%2B%20(Sonoma%20%E2%80%93%20Tahoe)-111827?logo=apple&logoColor=white)
![Arch](https://img.shields.io/badge/Universal-x86__64%20%2B%20arm64-2563EB)
![SwiftUI](https://img.shields.io/badge/UI-Native%20SwiftUI-F05138?logo=swift&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-10B981)

Ứng dụng thanh menu & bảng điều khiển macOS gốc (SwiftUI) dành cho laptop **Lenovo Legion** chạy macOS (Hackintosh) — phát triển theo hướng **Lenovo Legion Toolkit (LLT)** với hệ thống profile phần cứng JSON mở cho cộng đồng đóng góp, hỗ trợ cả [`ReYogaSMC`](https://github.com/Ce1lo/ReYogaSMC) lẫn `YogaSMC` gốc (`IdeaVPC`).

<p align="center">
  <img src="docs/menubar-popover.png" alt="Legion Toolkit Menu Bar Popover" width="380" />
</p>

---

## Tính năng nổi bật

- **Bản build Universal (`x86_64 + arm64`)** — hỗ trợ macOS 14.0+ (Sonoma, Sequoia, Tahoe), tự động nhận diện dòng máy Legion, CPU, GPU, VRAM, danh sách độ phân giải/tần số quét màn hình và bộ điều khiển đèn phím ITE của từng máy.
- **Chế độ hiệu năng & tản nhiệt** (`Yên tĩnh`, `Cân bằng`, `Hiệu năng`, `Tùy chỉnh 0xFF`) kèm icon màu theo chế độ và hiển thị nhiệt độ CPU/GPU ngay trên Menu Bar (tự đổi màu theo ngưỡng nhiệt).
- **Sub-Profile Custom Mode (`0xFF`) độc lập trên macOS** — giữ cấu hình riêng cho macOS mà không ghi đè thiết lập Windows Legion Vantage/Toolkit:
  - CPU Sustained (`PL1`/`SPL`), Boost (`PL2`/`fPPT`), Peak (`PL3`), Cross-Load, Giới hạn nhiệt, APU sPPT
  - GPU Configurable TGP (`cTGP`), Dynamic Boost (`PPAB`), Giới hạn nhiệt
  - Đường cong quạt tùy chỉnh 10 mốc & bật/tắt Full Speed
  - Tùy chọn bật/tắt Turbo Boost & EPP (`0–255`) qua `AMDZenPM` + `zenpm-ctl`
- **Điều khiển màn hình & HiDPI động** — chuyển độ phân giải HiDPI/Gốc & tần số quét trực tiếp qua SkyLight (không hardcode độ phân giải hay Hz), hỗ trợ **Display OverDrive** và tự khôi phục HiDPI sau khi wake.
- **Pin & Khóa phần cứng** — Bảo vệ pin (Conservation Mode), Sạc nhanh (Rapid Charge), Always-On USB, Fn Lock, Khóa phím Win/Cmd, Khóa Touchpad, bật/tắt đảo cuộn chuột ngoài (nếu có LaunchAgent) và Chống ngủ (Caffeinate).
- **Đèn nền bàn phím ITE RGB** — tự quét interface vendor-defined (`>= 0xFF00`) an toàn trên nhiều thế hệ Legion (`048D:C102/C955/C963/C965/C975/C985/C995`). Tuyệt đối không mở hoặc chiếm quyền input bàn phím (`UsagePage 1 / Usage 6`).
- **Tự động hóa theo nguồn điện (AC / Pin)** — tự đổi chế độ quạt, tần số quét và giới hạn CPU khi cắm hoặc rút sạc.

---

## Yêu cầu

- **macOS 14.0+** (`x86_64` hoặc `arm64` — bản Universal)
- Kext [`ReYogaSMC`](https://github.com/Ce1lo/ReYogaSMC) (`IdeaVPC`) để đọc cảm biến EC/WMI, đổi chế độ quạt, pin & khóa phần cứng
- *(Tùy chọn)* `AMDZenPM.kext` + helper `zenpm-ctl` để chỉnh Boost/EPP CPU Ryzen trực tiếp
- *(Tùy chọn)* Quyền **Input Monitoring** chỉ khi bạn dùng chức năng điều khiển đèn phím ITE RGB

---

## Các dòng máy hỗ trợ & Tương thích kext

Danh sách profile nằm trong [`Resources/HardwareProfiles/`](Resources/HardwareProfiles/) và được tự động nạp khi khởi chạy (các dòng Legion / IdeaPad khác sẽ tự fallback về `generic-legion.json`):

| Thế hệ | Dòng máy (Machine Type) | BIOS Family | Trạng thái |
| :--- | :--- | :--- | :--- |
| **Gen 7 (AMD)** | Legion 5 `15ARH7/H` (`82RD`, `82RE`) | `JUCN`, `K9CN` | ✅ Đã test thực tế (`82RD`) |
| **Gen 5–6 (AMD/Intel)** | `15ARH05/H`, `15IMH05/H`, `15/17ACH6/H`, `16ACH6H`, `16ACHg6` | `EUCN`, `FSCN`, `EFCN`, `GKCN` | Profile cộng đồng |
| **Gen 7 (Intel/AMD)** | Legion 5 Pro `16IAH7H` (`82RF`), Legion 7 `16ARHA7` (`82UH`) | `J2CN`, `K9CN` | Profile cộng đồng |
| **Gen 8 (AMD/Intel)** | Legion Pro 5 `16ARX8`/`16IRX8`, Pro 7 `16IRX8H` | `LPCN`, `KWCN` | Profile cộng đồng |
| **Gen 9 (Intel)** | Legion Pro 5 `16IRX9`, Pro 7 `16IRX9H` | `N0CN`, `N2CN` | Profile cộng đồng |
| **Dòng Legion khác** | Fallback `IdeaVPC` chung (`generic-legion.json`) | Mọi BIOS | Tự động nhận diện |

| Kext Backend | Giao thức | Mức hỗ trợ |
| :--- | :--- | :--- |
| **`ReYogaSMC`** (khuyên dùng) | `ControlRequest` + `LastControlResult` (`v1+`) | Đầy đủ (Mode, Custom `0xFF`, PL1/PL2/GPU TGP, Fan Curve, Telemetry) |
| **`YogaSMC` gốc** | Fallback ghi trực tiếp `IORegistryEntrySetCFProperty` | Các điều khiển chính (Fan Mode, Giữ pin, Sạc nhanh, USB, Fn/Touchpad/WinKey Lock) |

> Đang dùng dòng Legion khác? Bạn có thể đóng góp profile mới cực dễ tại [**CONTRIBUTING.md**](CONTRIBUTING.md) hoặc mở [Issue New Model Support](https://github.com/Ce1lo/LegionToolkit-macOS/issues/new/choose)!

---

## Tải về & Cài đặt

1. Tải `LegionToolkit-v1.1.0-macOS-Universal.zip` từ mục [**Releases**](https://github.com/Ce1lo/LegionToolkit-macOS/releases).
2. Giải nén và kéo `LegionToolkit.app` vào `/Applications/`.
3. Do ứng dụng được ký ad-hoc, xóa cờ quarantine của macOS một lần trước khi mở:
   ```bash
   xattr -dr com.apple.quarantine /Applications/LegionToolkit.app
   open -a /Applications/LegionToolkit.app
   ```
4. *(Tùy chọn)* Cài đặt helper `zenpm-ctl` (Universal) để chỉnh Boost/EPP qua `AMDZenPM`:
   ```bash
   sudo install -o root -g wheel -m 755 zenpm-ctl /usr/local/bin/zenpm-ctl
   ```

---

## Tự build từ mã nguồn

Cần macOS Command Line Tools (`swiftc`, `clang`, `lipo`).

```bash
git clone https://github.com/Ce1lo/LegionToolkit-macOS.git
cd LegionToolkit-macOS
chmod +x build.sh

# Build bản Universal (x86_64 + arm64, macOS 14.0+) và cài vào /Applications
./build.sh --install

# Hoặc build riêng từng kiến trúc / đóng gói release zip
./build.sh --arch x86_64 --install
./build.sh --arch universal --zip
```

---

## Dự án đi kèm

- [`Ce1lo/Lenovo-Legion-5-15ARH7H-Hackintosh`](https://github.com/Ce1lo/Lenovo-Legion-5-15ARH7H-Hackintosh) — OpenCore EFI đã làm sạch thông tin cá nhân, mã nguồn ACPI & daemon
- [`Ce1lo/ReYogaSMC`](https://github.com/Ce1lo/ReYogaSMC) — Kext EC/WMI Lenovo & plugin VirtualSMC (`IdeaVPC`)
- [`Ce1lo/NVDriver`](https://github.com/Ce1lo/NVDriver) — Bản fork driver NVIDIA GSP-RM Metal 4 cho macOS

## Giấy phép

[MIT License](LICENSE) © 2026 Ce1lo
