#!/bin/bash
set -euo pipefail

# Symmetric 1-command Dual-GPU boot mode switcher for Lenovo Legion 5 15ARH7H (82RD).
# SAFETY: Strictly resolves macOS EFI by UUID 00000F45-A340-86AA-467F-DF238A1E0000.
#         NEVER touches Windows EFI (D4824B64-A776-416A-A8EC-1D59834AD3C6).

MAC_EFI_UUID="00000F45-A340-86AA-467F-DF238A1E0000"
S0IX_ARM="/usr/local/bin/s0ix-arm.sh"
BACKUP_ROOT="/Library/Application Support/LegionToolkit/efi-backups"
MODE="${1:-status}"

if [[ "$MODE" == "status" ]]; then
  ARGS="$(nvram boot-args 2>/dev/null || true)"
  if grep -q -- '-nvrmoff' <<<"$ARGS" && ! grep -q -- '-rbgpuoff' <<<"$ARGS"; then
    echo "660m"
  else
    echo "rtx3060"
  fi
  exit 0
fi

if [[ "$MODE" != "660m" && "$MODE" != "rtx3060" ]]; then
  echo "Usage: $0 <status|660m|rtx3060>" >&2
  exit 1
fi

MAC_EFI="$(diskutil info "$MAC_EFI_UUID" | awk '/Device Identifier:/{print $3}')"
[[ -n "$MAC_EFI" ]] || { echo "ERROR: Cannot resolve macOS EFI UUID $MAC_EFI_UUID" >&2; exit 1; }

if [[ "$(id -u)" -ne 0 ]]; then
  sudo -v
  SUDO="sudo"
else
  SUDO=""
fi

$SUDO diskutil mount "$MAC_EFI" >/dev/null
MNT="$(diskutil info "$MAC_EFI" | awk -F': *' '/Mount Point:/{print $2}')"
[[ -n "$MNT" && -f "$MNT/EFI/OC/config.plist" ]] || {
  echo "ERROR: macOS EFI mount missing config.plist ($MNT)" >&2
  exit 1
}

cleanup() {
  diskutil unmount "$MAC_EFI" >/dev/null 2>&1 || true
}
trap cleanup EXIT

STAMP="$(date +%Y%m%d-%H%M%S)"
BDIR="$BACKUP_ROOT/$STAMP-to-$MODE"
$SUDO mkdir -p "$BDIR"
$SUDO cp "$MNT/EFI/OC/config.plist" "$BDIR/config.plist"
[[ -f "$S0IX_ARM" ]] && $SUDO cp "$S0IX_ARM" "$BDIR/s0ix-arm.sh"

TMP_PLIST="$(mktemp /tmp/legion-config.XXXXXX.plist)"
trap 'rm -f "$TMP_PLIST"; cleanup' EXIT

python3 - "$MNT/EFI/OC/config.plist" "$TMP_PLIST" "$MODE" "$MNT/EFI/OC/Kexts" <<'PY'
import os, plistlib, sys

src, dst, mode, kext_dir = sys.argv[1:5]
with open(src, "rb") as f:
    pl = plistlib.load(f)

guid = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
nv = pl.setdefault("NVRAM", {}).setdefault("Add", {}).setdefault(guid, {})
args = [a for a in nv.get("boot-args", "").split() if a not in ("-rbgpuoff", "-nvrmoff")]
dp = pl.setdefault("DeviceProperties", {}).setdefault("Add", {})
key_660m = "PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)"

kadd = pl.setdefault("Kernel", {}).setdefault("Add", [])
for item in kadd:
    if item.get("BundlePath") == "RembrandtGPU.kext":
        item["Enabled"] = (mode == "660m")
    if item.get("BundlePath") == "LegionDGPUOff.kext":
        item["Enabled"] = (mode == "660m") and os.path.isdir(os.path.join(kext_dir, "LegionDGPUOff.kext"))

if mode == "660m":
    dp.pop(key_660m, None)
    args.append("-nvrmoff")
else:
    dp[key_660m] = {
        "IOName": "#display",
        "class-code": b"\xff\xff\xff\xff",
        "device-id": b"\xff\xff\x00\x00",
        "disable-gpu": b"\x01\x00\x00\x00",
        "name": b"#display\x00",
        "vendor-id": b"\xff\xff\x00\x00",
    }
    args.append("-rbgpuoff")

nv["boot-args"] = " ".join(args)
with open(dst, "wb") as f:
    plistlib.dump(pl, f, sort_keys=True)
print(f"Prepared mode={mode} boot-args={nv['boot-args']}")
PY

plutil -lint "$TMP_PLIST"
$SUDO cp "$TMP_PLIST" "$MNT/EFI/OC/config.plist"

if [[ -f "$S0IX_ARM" ]]; then
  $SUDO python3 - "$S0IX_ARM" "$MODE" <<'PY'
import re, sys
p, mode = sys.argv[1], sys.argv[2]
with open(p, "r") as f:
    txt = f.read()
target = "debug.s0ix.d3=03:00.0" if mode == "660m" else "debug.s0ix.d3=35:00.0,03:00.0"
new_txt = re.sub(r"debug\.s0ix\.d3=\S+", target, txt)
if new_txt != txt:
    with open(p, "w") as f:
        f.write(new_txt)
    print(f"Updated s0ix-arm.sh -> {target}")
PY
fi

$SUDO nvram -d rbgpu-arm 2>/dev/null || true
$SUDO nvram -d rbgpu-safe 2>/dev/null || true
echo "DONE: Switched next boot to $MODE (backup: $BDIR)"
