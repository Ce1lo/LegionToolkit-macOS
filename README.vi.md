# Legion Toolkit cho macOS (v2.1.0)

<p align="center">
  <b>Ngôn ngữ / Language:</b> &nbsp; <a href="README.md">English</a> &nbsp;|&nbsp; <b>Tiếng Việt</b>
</p>

![macOS](https://img.shields.io/badge/macOS-14.0%2B%20(Sonoma%20%E2%80%93%20Tahoe)-111827?logo=apple&logoColor=white)
![Arch](https://img.shields.io/badge/Universal-x86__64%20%2B%20arm64-2563EB)
![SwiftUI](https://img.shields.io/badge/UI-Native%20SwiftUI-F05138?logo=swift&logoColor=white)
![License](https://img.shields.io/badge/License-GPL--2.0--only-10B981)

Ứng dụng thanh menu & bảng điều khiển macOS gốc (SwiftUI) dành cho laptop **Lenovo Legion** chạy macOS (Hackintosh). Từ **v2.0+**, app được xây dựng trực tiếp trên nền [`ReYogaSMC`](https://github.com/hoaug-tran/ReYogaSMC) (GPL-2.0-only, gốc từ `zhen-zen/YogaSMC`) và tích hợp đầy đủ các tính năng custom của **Legion Toolkit** (bản v1 được giữ nguyên tại nhánh [`v1-legacy`](https://github.com/Ce1lo/LegionToolkit-macOS/tree/v1-legacy)).

<p align="center">
  <img src="docs/menubar-popover.png" alt="Legion Toolkit Menu Bar Popover" width="380" />
</p>

---

## Điểm mới ở v2.1.0

- **Nền tảng `ReYogaSMCApp` v2.2.4 (GPL-2.0-only):** Tổng quan, Giám sát (biểu đồ realtime + xuất CSV), Báo cáo Pin, RGB/Bàn phím, xuất Diagnostics ZIP (kèm `DSDT.aml`), Cài đặt (`vi`/`en`/`zh-Hans`/`it`, Sáng/Tối, Subtle/Colorful, mở cùng macOS, ẩn khi login, kiểm tra quyền).
- **MenuBar Popover SwiftUI đầy đủ + Menu chuột phải:** Click trái mở Popover `364px` (pills Watt/CPU°C/GPU°C/RPM, 4 nút màu chế độ hiệu năng, dropdown **Custom Sub-Profile + nút Boost đỏ**, chọn HiDPI + `60/165Hz` + Display Overdrive, 6 nút bật/tắt nhanh); click phải vẫn mở `NSMenu` native.
- **Hook phím cứng `Fn+Q` xoay cả Custom Mode (`0xFF`):** Tự chuyển `Hiệu năng → Yên tĩnh` sang **Tùy chỉnh (`0xFF`)** để `Fn+Q` xoay đủ 4 chế độ **`Yên tĩnh → Cân bằng → Hiệu năng → Tùy chỉnh → Yên tĩnh`** (có công tắc bật/tắt trong tab Làm mát).
- **Popup HUD `Fn+Q` đổi màu theo chế độ:** Yên tĩnh (xanh dương), Cân bằng (xanh ngọc), Hiệu năng (đỏ), Tùy chỉnh `0xFF` (tím) với icon badge & viền phát sáng.
- **Đủ 8 thanh trượt Custom Mode (`0xFF`):**
  - **5 CPU:** `CPUSustainedPower`, `CPUBoostPower`, `CPUPeakPower`, `CPUCrossLoadPower`, `CPUTempLimit`
  - **3 GPU:** `GPUcTGPPower`, `GPUPPABPower`, `GPUTempLimit`
  - Áp dụng trực tiếp (bỏ hộp thoại cảnh báo lặp lại) + nút **`Mặc định`** từng dòng.
- **`AMDZenPM` & Custom Mode (`0xFF`) Sub-Profiles:** `Mac Hàng Ngày` (tắt Boost, EPP 192), `Cân Bằng Boost` (bật Boost, EPP 128), `Hiệu Năng / Gaming` (bật Boost, EPP 32), telemetry PkgPower/Freq/EPP live — tự ẩn trên Legion Intel không có `AMDZenPM`.
- **Điều khiển Màn hình & HiDPI:** Đổi độ phân giải SkyLight động, `60Hz / 165Hz`, **Display Overdrive**, **trễ Boot LoDPI → HiDPI 1.5s**, **tự về LoDPI 60Hz khi dùng pin**, và tự khôi phục HiDPI sau wake.
- **Đảo cuộn chuột ngoài hybrid & Chống ngủ:** Ưu tiên `CGEventTap` Native khi có Accessibility, tự dùng LaunchAgent dự phòng `com.local.mouse-scroll-flip` nếu chưa cấp quyền mới (không đảo ngược 2 lần), kèm `caffeinate -di`.
- **Tương thích driver độc lập:** Chấp nhận mọi `ReYogaSMC.kext` `2.2+` mà không khóa control khi app & kext khác số phiên bản.

---

## Yêu cầu

- **macOS 14.0+** (`x86_64` hoặc `arm64`)
- Kext [`ReYogaSMC`](https://github.com/Ce1lo/ReYogaSMC) `2.2+` (`IdeaVPC`) để đọc cảm biến EC/WMI, đổi chế độ quạt, pin & khóa phần cứng
- *(Tùy chọn)* `AMDZenPM.kext` + `/usr/local/bin/zenpm-ctl` để chỉnh Boost/EPP Ryzen trực tiếp

---

## Tự build từ mã nguồn

Cần macOS Command Line Tools (`swiftc`, `clang`, `lipo`).

```bash
git clone https://github.com/Ce1lo/LegionToolkit-macOS.git
cd LegionToolkit-macOS
chmod +x build.sh

# Build & cài bản x86_64 (khuyên dùng cho Hackintosh)
./build.sh --arch x86_64 --install

# Hoặc build bản Universal (x86_64 + arm64) và đóng gói zip
./build.sh --arch universal --zip
```

*(Tùy chọn)* Cài helper `zenpm-ctl` để chỉnh Boost/EPP qua `AMDZenPM`:
```bash
sudo install -o root -g wheel -m 755 zenpm-ctl /usr/local/bin/zenpm-ctl
```

---

## Dự án đi kèm & Ghi nhận nguồn

- [`hoaug-tran/ReYogaSMC`](https://github.com/hoaug-tran/ReYogaSMC) & [`zhen-zen/YogaSMC`](https://github.com/zhen-zen/YogaSMC) — mã nguồn gốc (GPL-2.0-only)
- [`Ce1lo/Lenovo-Legion-5-15ARH7H-Hackintosh`](https://github.com/Ce1lo/Lenovo-Legion-5-15ARH7H-Hackintosh) — OpenCore EFI đã làm sạch thông tin cá nhân, mã nguồn ACPI & daemon
- [`Ce1lo/ReYogaSMC`](https://github.com/Ce1lo/ReYogaSMC) — Fork hỗ trợ match PCI `82RD` (`17aa:3afe`), diagnostics & mở ghi CPU limits
- [`Ce1lo/NVDriver`](https://github.com/Ce1lo/NVDriver) — Bản fork driver NVIDIA GSP-RM Metal 4 cho macOS

## Giấy phép

[GPL-2.0-only](LICENSE) — xem [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) để biết chi tiết bản quyền gốc. Copyright © 2020–2024 Zhen & YogaSMC contributors, © 2026 hoaug-tran (ReYogaSMC), © 2026 Ce1lo (Legion Toolkit).
