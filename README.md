# Legion Toolkit for macOS (v2.1.0)

<p align="center">
  <b>Language / Ngôn ngữ:</b> &nbsp; <b>English</b> &nbsp;|&nbsp; <a href="README.vi.md">Tiếng Việt</a>
</p>

![macOS](https://img.shields.io/badge/macOS-14.0%2B%20(Sonoma%20%E2%80%93%20Tahoe)-111827?logo=apple&logoColor=white)
![Arch](https://img.shields.io/badge/Universal-x86__64%20%2B%20arm64-2563EB)
![SwiftUI](https://img.shields.io/badge/UI-Native%20SwiftUI-F05138?logo=swift&logoColor=white)
![License](https://img.shields.io/badge/License-GPL--2.0--only-10B981)
![GitHub Stars](https://img.shields.io/github/stars/Ce1lo/LegionToolkit-macOS?style=flat&color=f59e0b)

Native macOS menu bar & dashboard utility for **Lenovo Legion** laptops running macOS (Hackintosh). **v2.0+** is rebuilt directly on top of [`ReYogaSMC`](https://github.com/hoaug-tran/ReYogaSMC) (GPL-2.0-only, derived from `zhen-zen/YogaSMC`) and merges all custom **Legion Toolkit** extensions (v1 preserved on the [`v1-legacy`](https://github.com/Ce1lo/LegionToolkit-macOS/tree/v1-legacy) branch).

<p align="center">
  <img src="docs/menubar-popover.png" alt="Legion Toolkit Menu Bar Popover" width="380" />
  &nbsp;&nbsp;
  <img src="docs/display-dashboard.png" alt="Legion Toolkit Display Dashboard" width="420" />
</p>

---

## What's New in v2.1.0

- **ReYogaSMCApp v2.2.4 Base (GPL-2.0-only):** Overview, Monitoring (live charts + CSV export), Battery Report, RGB/Keyboard settings, Diagnostics ZIP export (with `DSDT.aml`), Settings (in-app `vi`/`en`/`zh-Hans`/`it`, Light/Dark, Subtle/Colorful, Start at Login, Hide on Login, privacy checks).
- **Rich SwiftUI Menu Bar Popover + Native Context Menu:** Left-click opens the 364px popover (live Watt/CPU°C/GPU°C/RPM pills, 2×2 colored mode grid, Custom Sub-Profile dropdown + Boost toggle, HiDPI & `60/165Hz` + Display Overdrive, 6 quick toggle tiles); right-click opens the native `NSMenu`.
- **Hardware `Fn+Q` Custom Mode (`0xFF`) Hook:** Redirects `Performance → Quiet` into **Custom (`0xFF`)** so `Fn+Q` cycles **`Quiet → Balanced → Performance → Custom → Quiet`** (toggleable in Cooling).
- **Color-Coded `Fn+Q` HUD Popup:** Quiet (sky blue), Balanced (emerald/teal), Performance (crimson red), Custom `0xFF` (vivid purple) with tinted icon badge & border.
- **Full 8-Limit Custom Mode (`0xFF`) Sliders:**
  - **5 CPU:** `CPUSustainedPower`, `CPUBoostPower`, `CPUPeakPower`, `CPUCrossLoadPower`, `CPUTempLimit`
  - **3 GPU:** `GPUcTGPPower`, `GPUPPABPower`, `GPUTempLimit`
  - Direct apply with per-row **Default** reset buttons (no nagging confirmation dialog).
- **`AMDZenPM` & Custom Mode (`0xFF`) Sub-Profiles:** `Mac Hàng Ngày` (Boost off, EPP 192), `Cân Bằng Boost` (Boost on, EPP 128), `Hiệu Năng / Gaming` (Boost on, EPP 32), live PkgPower/Freq/EPP telemetry — auto-hidden on Intel Legions without `AMDZenPM`.
- **Display & HiDPI Control:** Dynamic SkyLight mode switcher, `60Hz / 165Hz`, **Display Overdrive**, **Boot LoDPI → HiDPI delay (1.5s)**, **Battery LoDPI 60Hz saver**, and post-wake HiDPI restore.
- **Hybrid External Mouse Scroll Flip & Caffeinate:** Uses native `CGEventTap` when Accessibility is granted or falls back to `com.local.mouse-scroll-flip` LaunchAgent automatically (never double-inverts), plus `caffeinate -di` sleep prevention.
- **Independent Driver Compatibility:** Accepts any `ReYogaSMC.kext` `2.2+` release without falsely locking controls on version mismatch.

---

## Requirements

- **macOS 14.0+** (`x86_64` or `arm64`)
- [`ReYogaSMC`](https://github.com/Ce1lo/ReYogaSMC) `2.2+` (`IdeaVPC`) kext loaded for EC/WMI telemetry, power modes, battery, and hardware toggles
- *(Optional)* `AMDZenPM.kext` + `/usr/local/bin/zenpm-ctl` for live AMD Ryzen Boost/EPP tuning

---

## Build from Source

Requires macOS Command Line Tools (`swiftc`, `clang`, `lipo`).

```bash
git clone https://github.com/Ce1lo/LegionToolkit-macOS.git
cd LegionToolkit-macOS
chmod +x build.sh

# Build & install x86_64 (recommended for Hackintosh)
./build.sh --arch x86_64 --install

# Or build Universal (x86_64 + arm64) and package a release zip
./build.sh --arch universal --zip
```

*(Optional)* Install the universal `zenpm-ctl` helper for `AMDZenPM` Boost/EPP control:
```bash
sudo install -o root -g wheel -m 755 zenpm-ctl /usr/local/bin/zenpm-ctl
```

---

## Companion Projects & Attribution

- [`hoaug-tran/ReYogaSMC`](https://github.com/hoaug-tran/ReYogaSMC) & [`zhen-zen/YogaSMC`](https://github.com/zhen-zen/YogaSMC) — upstream base (GPL-2.0-only)
- [`Ce1lo/Lenovo-Legion-5-15ARH7H-Hackintosh`](https://github.com/Ce1lo/Lenovo-Legion-5-15ARH7H-Hackintosh) — Sanitized OpenCore EFI, ACPI sources & post-install daemons
- [`Ce1lo/ReYogaSMC`](https://github.com/Ce1lo/ReYogaSMC) — Fork with `82RD` PCI matching (`17aa:3afe`), diagnostics & write support
- [`Ce1lo/NVDriver`](https://github.com/Ce1lo/NVDriver) — macOS NVIDIA GSP-RM Metal 4 driver fork

## Support

> If **Legion Toolkit for macOS** makes your Legion Hackintosh daily-driver experience smoother, please consider giving a ⭐ to this repo and the companion EFI [`Lenovo-Legion-5-15ARH7H-Hackintosh`](https://github.com/Ce1lo/Lenovo-Legion-5-15ARH7H-Hackintosh) — it helps more Legion users discover both projects!

---

## License

[GPL-2.0-only](LICENSE) — see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for upstream credits. Copyright © 2020–2024 Zhen & YogaSMC contributors, © 2026 hoaug-tran (ReYogaSMC), © 2026 Ce1lo (Legion Toolkit).
