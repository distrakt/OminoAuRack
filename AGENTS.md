# AGENTS.md — OminoAuRack Guidelines

## Project Overview
- **OminoAuRack** is a native macOS Audio Unit (`aumu`) synthesizer host written in **Objective-C++ / C++17** (macOS 13.0+ app target; `OminoAuRackTests` targets macOS 14.0 to match Xcode's `XCTest.framework`).
- **Zero third-party dependencies:** Use Apple system frameworks only (`AppKit`, `AVFoundation`, `AudioToolbox`, `CoreAudio`, `CoreAudioKit`, `CoreMIDI`, `UniformTypeIdentifiers`). Do not add CocoaPods, SPM packages, Homebrew build dependencies, or extra system frameworks unnecessarily (e.g., prefer `clock_gettime_nsec_np(CLOCK_UPTIME_RAW)` over `QuartzCore` / `CACurrentMediaTime()`).
- Maintain **0 compiler and linker warnings** across Debug, Release, and test targets.

## Build & Testing Rules
- **Always run unit tests after code changes:**
  ```bash
  xcodebuild -project OminoAuRack.xcodeproj -scheme OminoAuRack -configuration Debug -derivedDataPath build/DerivedData test
  ```
  This builds both `OminoAuRack` and `OminoAuRackTests` and runs the headless logic test suite in ~1 second.
- Keep `OminoAuRackTests` as a **headless logic-test bundle** (no `TEST_HOST`) so tests never open windows, touch CoreAudio hardware, load third-party AUs, or modify `~/Library/Application Support/OminoAuRack/DefaultRack.aurack`.
- When adding new pure logic (DSP/metering, MIDI/CC math, XML plist serialization, state rules), add focused `XCTest` coverage in `OminoAuRackTests/`.
- When adding the test, include a concise "motivation" for the feature where possible. This must come from user chat, not inferred..
- After making changes, offer a <=80 character suggested checkin comment. On nearby iterations within a feature, combine last several changes to a suggested checkin comment.

## Working Style
- Check `WHITEBOARD.md` (when present) for current session status, upcoming stages, and deferred cleanups; keep `AGENTS.md` for durable rules and invariants.
- Prefer **minimal, surgical fixes** over sprawling speculative refactors. Verify root causes (e.g., stack traces / concrete reproduction) before changing multiple subsystems.
- When asked to **analyze** or **sketch**, explain options and trade-offs without editing files until confirmed.
- Keep pure logic cleanly separated from AppKit views and audio-thread callbacks (e.g., `AudioLevelMeter` vs. `VUMeterView`, `ThemeManager` vs. view classes) so draw code and logic are easy to edit independently.

## Architecture & Key Invariants

### Monotonic Slot Index (`AudioGraphEngine` / `SynthSlot` / `RackDocument`)
- `AudioGraphEngine.slotIndex` is the **last-used** 1-based slot index (starts at `0`; resets to `0` in `removeAllSlots`; preserved in `.aurack` XML plists).
- Deleting an individual slot preserves gaps (e.g., `[1, 3]`, next add gets `4`).
- `addSynthWithComponentDescription:` validates uniqueness (`>= 1`) and maintains the high-water mark so legacy/corrupt `.aurack` files migrate cleanly.

### Persistent CoreMIDI Unique IDs (`MIDIHub.mm`)
- Virtual endpoints set `kMIDIPropertyUniqueID` via `MIDIObjectSetIntegerProperty` so DAWs (e.g., Reason) reliably reconnect across relaunches:
  - **Virtual Destinations** (MIDI In → AU / DAW MIDI Out): `makeFourCC('O','A','R','0') + slotIndex` (`OAR1`, `OAR2`, …)
  - **Virtual Sources** (AU → MIDI Out / DAW MIDI In): `makeFourCC('o','a','r','0') + slotIndex` (`oar1`, `oar2`, …)
- Keep `'O'`/`'o'` in the MSB and do not alter these formulas once released.

### Plugin UI Windows (`SynthSlot.mm` / `SynthSlotRowView.mm`)
- Keep plugin windows cached ("warm") once created (`releasedWhenClosed = NO`) — calling `requestViewControllerWithCompletionHandler:` repeatedly on the same `AUAudioUnit` breaks on some AUv2/AUv3 plugins.
- 3-state `UI` button: `UI` (not built), `UI ●` (visible), `UI ○` (built & hidden via button or window red close button).
- Plugin windows use `NSNormalWindowLevel` and `hidesOnDeactivate = NO` so they stay visible alongside other apps.
- Editable `NSTextField`s (like slot names) must pin trailing constraints with `constraintEqualToAnchor:` (not `<=`) so Auto Layout cannot collapse them to zero width on resize.

### Clean Quit (`AppDelegate.mm`)
- `applicationWillTerminate:` flushes autosave, calls `[_engine shutdown]`, calls `fflush(nullptr)`, and exits via `_exit(0)` to bypass `__cxa_finalize_ranges`. This prevents third-party AUv2 C++ static destructors (e.g., Reason Rack Plugin calling `pthread_join` on background threads) from hanging quit. Do not remove `_exit(0)` without testing against multi-threaded AUv2 plugins.

### Theming & Visuals (`Theme.{h,mm}` / `VUMeterView.{h,mm}`)
- Keep colors (`0xRRGGBBAA` hex) and metrics in `ThemeManager`'s `std::map<std::string, OminoThemeSpec>` in `OminoAuRack/Theme.mm` (default theme `"omino"`, plus `"dark"`).
- `VUMeterView` supports both `VUMeterModeSingle` (slot post-fader) and `VUMeterModePrePost` (master pre- & post-PeakLimiter) and keeps its drawing self-contained in `VUMeterView.mm`.

### Objective-C++ Hygiene
- Inside async blocks that capture `__weak weakSelf`, always promote to `strongSelf` and never reference `self` or bare `_ivars` (avoids `-Wimplicit-retain-self` warnings and retain cycles).
- Keep `AVAudioNode` meter taps removed before detaching/reconnecting nodes and reinstalled after `reconnectAllNodes`.

## Versioning, Signing & Releases
- Marketing version (`MARKETING_VERSION`) lives in `OminoAuRack.xcodeproj` (Target → General → Identity) and expands into `Info.plist` via `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)`.
- `./scripts/sign.sh` builds a Universal Release archive (`CURRENT_PROJECT_VERSION` = `git rev-list --count HEAD`), signs, notarizes, and staples both `OminoAuRack.app` and `build/release/OminoAuRack-<version>.dmg` + `.sha256` (use `--skip-notarize` for local dry runs).
- **Never commit** `Local.xcconfig`, `Local.release.env`, Apple IDs, app-specific passwords, or personal Team IDs (keep templates in `*.example`).
