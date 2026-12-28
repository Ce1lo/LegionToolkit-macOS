# Contributing to Legion Toolkit for macOS

Thank you for helping make **Legion Toolkit for macOS** work across more Lenovo Legion models!

## Adding Support for a New Legion Model

Hardware definitions live under `Resources/HardwareProfiles/*.json` and are loaded automatically at runtime (including any new ITE keyboard PIDs).

1. **Collect your hardware info on macOS:**
   ```bash
   ioreg -r -c IdeaVPC -l > ideavpc_dump.txt
   ioreg -r -c IOHIDDevice -l | grep -B 4 -A 16 -i "048d\|ITE" > ite_hid_dump.txt
   ```
   *(Review dumps before sharing and remove any personal serial numbers or identifiers.)*
2. **Add a JSON profile** in `Resources/HardwareProfiles/<model>.json`:
   ```json
   {
     "id": "legion-example-genX",
     "name": "Lenovo Legion Example 16XXX",
     "generation": "Gen X",
     "cpuPlatform": "amd",
     "machineTypes": ["82XX"],
     "biosFamilies": ["XXCN"],
     "iteKeyboardPIDs": ["0xC9XX"],
     "supportsCustomMode": true,
     "defaultSustainedMin": 15,
     "defaultSustainedMax": 85,
     "defaultBoostMin": 25,
     "defaultBoostMax": 115,
     "notes": "Verified live on macOS ..."
   }
   ```
3. **Build & test locally:**
   ```bash
   ./build.sh --install
   open -a /Applications/LegionToolkit.app
   ```
4. **Open a Pull Request** describing which features work (Fan modes, Custom `0xFF`, PL1/PL2, Conservation Mode, Rapid Charge, Fn Lock, Display OverDrive, RGB Keyboard, HiDPI).

---

## Đóng góp (Tiếng Việt)

Cảm ơn bạn đã đóng góp để **Legion Toolkit for macOS** hỗ trợ thêm nhiều dòng máy Lenovo Legion!

### Cách thêm profile cho dòng máy Legion mới
1. Xuất thông tin `IdeaVPC` và bộ điều khiển đèn phím ITE trên macOS (nhớ kiểm tra và xóa số serial nếu có trước khi gửi):
   ```bash
   ioreg -r -c IdeaVPC -l > ideavpc_dump.txt
   ioreg -r -c IOHIDDevice -l | grep -B 4 -A 16 -i "048d\|ITE" > ite_hid_dump.txt
   ```
2. Tạo file JSON mới trong `Resources/HardwareProfiles/<ten-may>.json` theo cấu trúc mẫu ở trên (`machineTypes`, `biosFamilies`, `iteKeyboardPIDs`, giới hạn công suất mặc định...). App sẽ tự động nạp JSON và nhận thêm PID đèn phím ITE khi khởi chạy.
3. Build và kiểm thử trên máy thật bằng `./build.sh --install`.
4. Mở Pull Request (hoặc tạo Issue bằng mẫu **New Model Support**) ghi rõ các tính năng đã test thành công.

## Safety Rules for Contributors
- **Never** open, grab, or seize standard keyboard HID input (`UsagePage 1 / Usage 6`) in `KeyboardLightBridge`. Only vendor-defined pages (`>= 0xFF00`) with non-exclusive access are allowed.
- Keep pull requests free of personal paths, tokens, or real SMBIOS/serial values.
