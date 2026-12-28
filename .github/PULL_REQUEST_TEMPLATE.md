## Summary
<!-- Briefly describe what this PR adds or fixes. -->

## Tested Hardware
- **Model / Machine Type:**
- **BIOS:**
- **macOS Version:**
- **Kext:** `ReYogaSMC` / `YogaSMC` / `AMDZenPM`

## Checklist
- [ ] `./build.sh --arch universal --zip` compiles cleanly for both `x86_64` and `arm64`.
- [ ] No hardcoded personal paths, tokens, or serial numbers added.
- [ ] Keyboard HID safety invariant (`UsagePage >= 0xFF00`, non-exclusive) preserved.
- [ ] If adding a model profile JSON under `Resources/HardwareProfiles/`, verified schema fields match `HardwareProfileDefinition`.
