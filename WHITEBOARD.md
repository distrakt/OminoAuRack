# WHITEBOARD.md — Where We Left Off

> Ephemeral working notes & next steps (erase and rewrite freely).
> Durable rules and architecture invariants live in `AGENTS.md`.

## Current State (v0.5.0+)
- **Shipped & working:**
  - Multi-slot AUv2/AUv3 synth host with CoreMIDI virtual In/Out ports, stable FourCC unique IDs (`OAR1..`, `oar1..`), CoreAudio output selection + Hog Mode, Peak Limiter, and `.aurack` persistence + Finder double-click open.
  - `"omino"` architectural gray/cyan/coral theme (`ThemeManager`), custom app & `.aurack` document icons (`Icons/AppIcon.png`, `Icons/DocumentIcon.png`, built via `scripts/build-icons.sh`), and signed/notarized Universal DMG release pipeline (`scripts/sign.sh`).
  - Horizontal stereo segmented VU meters (per-slot post-fader + master pre/post limiter).
  - **MIDI Activity Stage 1:** Pure-logic `MIDIActivityTracker` + `MIDIActivityCore` (stacked notes per `(ch, pitch)`, 30 s orphan timeout, green attack→sustain / amber control / blue SysEx, Clock `0xF8` & Active Sensing `0xFE` tracked internally without display), 4×4 Active Channels + 16×4 Active Keys grids (bottom-right = pitch 32 upward, walking left; Middle C marked; responsive narrow-window collapse), and upgraded MIDI In/Out LEDs.
  - **MIDI Activity Stage 2:** Interactive click/strum play across any slot's Active Keys grid (1.0 pt cell overlap for 2-note borders & 4-note corners, drag starting from any non-control area and crossing slots, Ch `0`, velocity `70` / live Option `100`, Shift sustain with re-strike on redrag, musical note cursor).
  - Fixed mixer volume assertion on fresh rack load (`AudioGraphEngine` re-asserts slot & master `outputVolume` after attach/connect and `startEngine:`).
  - Headless `XCTest` suite (`OminoAuRackTests`): **27/27 passing**, 0 warnings.

## Next Up
1. **MIDI Activity Stage 3 — ASCII Keyboard Play:**
   - Monitor ASCII keyboard to play directly into an armed/focused slot using the same bottom-right-upward 4-row ergonomic key layout.
   - Ignore keystrokes while editing `_nameField` (`firstResponder` is `NSTextView`) or when `Cmd`/`Ctrl`/`Opt` modifiers are held; suppress key repeat; release held ASCII notes on `windowDidResignKey:`.
   - **Recommended prep:** Extract local MIDI input (mouse strum + ASCII keyboard) out of `MainWindowController.mm` (currently 888 lines) into a focused `LocalMIDIInputController`, combining masks (`mouseMask | sustainedMask | asciiMask`) so mouse and keyboard don't cut off each other's notes.
2. **Nice-to-Have / Future Ideas:**
   - Clickable 4×4 Channel Grid to pick the target channel for local click/strum/keyboard auditioning (remember to exclude it from `RackWindow`'s strum-drag catch-all in `isInteractiveControlView()`).
   - Host-level MIDI CC → AU Parameter mapping (Touch-to-Learn via `parameterTree`, realtime `scheduleParameterBlock`, `.aurack` persistence — especially useful for Reason Rack Plugin AU which lacks internal MIDI Learn).
   - Theme switcher menu (`"omino"` / `"dark"` already defined in `Theme.mm`).
   - Revisit musical note cursor shape if tighter hotspot precision is desired for 1 pt border chords.

## Minor Cleanup Backlog (Low Urgency)
- `SynthSlotRowView.mm`: remove duplicate overwritten `_subtitleLabel.stringValue = ...` line in `refreshUIState`.
- `MIDIHub.mm`: remove unused `#include <atomic>`.
- Optional unit tests for `MIDIHub` UMP→legacy MIDI 1.0 / SysEx7 conversion and `AudioGraphEngine` `slotIndex` validation if those areas are touched.
