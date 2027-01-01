#!/bin/bash
set -euo pipefail

# One-shot diagnostic & verification helper for Lenovo Legion 5 15ARH7H (82RD)
# when booted on Radeon 660M (Radeonized + LegionDGPUOff).
# Read-only; requires no sudo.

echo "=== Boot Mode & Args ==="
ARGS="$(nvram boot-args 2>/dev/null || true)"
echo "boot-args: $ARGS"
sw_vers

echo
echo "=== RBAMDFramebuffer (Radeonized Display) ==="
ioreg -rl -c RBAMDFramebuffer -d 1 | grep -E \
  '"(model|VRAM,totalMB|RBFBGeoW|RBFBGeoH|RBFBNativeArmed|RBFBNativeMhz|RBFBNativeWhy|RBFBModeArmed|RBFBModeCount|RBFBModeRefuse|RBFBModeCurMhz|RBFBModeList|RBFBModeCtl0|RBFBModeMin0|RBFBModeMax0|RBFBHiDpiArmed|RBFBHiDpiLogicalW|RBFBHiDpiLogicalH|RBFBHiDpiGiven|RBFBBlArmed|RBFBSlArmed|RBFBSlPMUp|RBFBSlDark|RBFBSlDarkens|RBFBSlLightens|RBFBDDCArmed|RBFBDDCReady)"' \
  || echo "RBAMDFramebuffer NOT loaded (are you booted on RTX 3060?)"

echo
echo "=== RembrandtGPUPeer (Accelerator Diag) ==="
ioreg -rl -c RembrandtGPUPeer -d 1 | grep -E \
  '"(irqboot_|pat_state|vblret_|vcnpower_|vcnstatic_|board_)"' \
  || echo "RembrandtGPUPeer NOT loaded"

echo
echo "=== LegionDGPUOff (RTX 3060 D3cold) ==="
ioreg -rl -c LegionDGPUOff -d 1 | grep -E \
  '"(D3ColdActive|PCI_VendorID_Before|PCI_VendorID_After|GSTA_Before|GSTA_After|RetriedS4FG|WakeReapplyCount|Reason)"' \
  || echo "LegionDGPUOff NOT loaded"

echo
echo "=== Battery Draw ==="
ioreg -rn AppleSmartBattery | grep -E '"(InstantAmperage|Voltage|Temperature|IsCharging|ExternalConnected)"' || true
