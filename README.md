# Legion Toolkit for macOS

<p align="center">
  <b>Language / Ngôn ngữ:</b> &nbsp; <b>English</b> &nbsp;|&nbsp; <a href="README.vi.md">Tiếng Việt</a>
</p>

![macOS](https://img.shields.io/badge/macOS-14.0%2B%20(Sonoma%20%E2%80%93%20Tahoe)-111827?logo=apple&logoColor=white)
![Arch](https://img.shields.io/badge/Universal-x86__64%20%2B%20arm64-2563EB)
![SwiftUI](https://img.shields.io/badge/UI-Native%20SwiftUI-F05138?logo=swift&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-10B981)

Native macOS menu bar & dashboard utility for **Lenovo Legion** laptops running macOS (Hackintosh), powered by [`ReYogaSMC`](https://github.com/Ce1lo/ReYogaSMC) (`IdeaVPC`) and optional `AMDZenPM`.

<p align="center">
  <img src="docs/menubar-popover.png" alt="Legion Toolkit Menu Bar Popover" width="380" />
</p>

---

## Features

- **Universal macOS Binary (`x86_64 + arm64`)** — runs on macOS 14.0+ (Sonoma, Sequoia, Tahoe) and auto-detects your Legion model, CPU, GPU, VRAM, display resolutions/refresh rates, and ITE keyboard controller at runtime.
- **Power & Thermal Modes** (`Quiet`, `Balanced`, `Performance`, `Custom 0xFF`) with live colored menu bar mode icon and CPU/GPU temperature readout (color-coded by thermal threshold).
- **Custom Mode (`0xFF`) Sub-Profiles (macOS-independent)** — keep separate macOS thermal profiles without overwriting your Windows Legion Vantage/Toolkit settings:
  - CPU Sustained (`PL1`/`SPL`), Boost (`PL2`/`fPPT`), Peak (`PL3`), Cross-Load, Temp Limit, APU sPPT
  - GPU Configurable TGP (`cTGP`), Dynamic Boost (`PPAB`), Temp Limit
  - 10-point Custom Fan Curve & Full Speed toggle
  - Optional `AMDZenPM` Turbo Boost & EPP (`0–255`) live tuning via `zenpm-ctl`
- **Dynamic Display & HiDPI Control** — switches HiDPI/native modes & refresh rates directly through SkyLight (no hardcoded resolutions or Hz), plus **Display OverDrive** and post-wake HiDPI restoration.
- **Battery & Hardware Toggles** — Conservation Mode, Rapid Charge, Always-On USB, Fn Lock, Win/Cmd Key Lock, Touchpad Lock, optional external mouse scroll-flip LaunchAgent, and Caffeinate.
- **ITE RGB Keyboard Backlight** — safe non-exclusive vendor-page (`>= 0xFF00`) HID probe across Legion Gen 5–9 PIDs (`048D:C102/C955/C963/C965/C975/C985/C995`). Never opens or seizes keyboard input (`UsagePage 1 / Usage 6`).
- **AC / Battery Power Automation** — automatically switch fan mode, refresh rate, and optional CPU limits when plugging/unplugging power.

---

## Requirements

- **macOS 14.0+** (`x86_64` or `arm64` — Universal binary)
- [`ReYogaSMC`](https://github.com/Ce1lo/ReYogaSMC) (`IdeaVPC`) kext loaded for EC/WMI telemetry, fan modes, battery & hardware toggles
- *(Optional)* `AMDZenPM.kext` + `zenpm-ctl` helper for live AMD Ryzen Boost/EPP tuning
- *(Optional)* Input Monitoring permission only if using ITE RGB keyboard backlight control

---

## Download & Install

1. Grab `LegionToolkit-v1.0.0-macOS-Universal.zip` from [**Releases**](https://github.com/Ce1lo/LegionToolkit-macOS/releases).
2. Unzip and move `LegionToolkit.app` to `/Applications/`.
3. Because the release is ad-hoc signed, clear the macOS quarantine attribute once:
   ```bash
   xattr -dr com.apple.quarantine /Applications/LegionToolkit.app
   open -a /Applications/LegionToolkit.app
   ```
4. *(Optional)* Install the bundled universal `zenpm-ctl` helper for `AMDZenPM` Boost/EPP control:
   ```bash
   sudo install -o root -g wheel -m 755 zenpm-ctl /usr/local/bin/zenpm-ctl
   ```

---

## Build from Source

Requires macOS Command Line Tools (`swiftc`, `clang`, `lipo`).

```bash
git clone https://github.com/Ce1lo/LegionToolkit-macOS.git
cd LegionToolkit-macOS
chmod +x build.sh

# Build Universal binary (x86_64 + arm64, macOS 14.0+) and install to /Applications
./build.sh --install

# Or build a specific architecture / package a release zip
./build.sh --arch x86_64 --install
./build.sh --arch universal --zip
```

---

## Companion Projects

- [`Ce1lo/Lenovo-Legion-5-15ARH7H-Hackintosh`](https://github.com/Ce1lo/Lenovo-Legion-5-15ARH7H-Hackintosh) — Sanitized OpenCore EFI, ACPI sources & post-install daemons
- [`Ce1lo/ReYogaSMC`](https://github.com/Ce1lo/ReYogaSMC) — Lenovo EC/WMI kext & VirtualSMC plugin (`IdeaVPC`)
- [`Ce1lo/NVDriver`](https://github.com/Ce1lo/NVDriver) — macOS NVIDIA GSP-RM Metal 4 driver fork

## License

[MIT License](LICENSE) © 2026 Ce1lo
