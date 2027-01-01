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
  - **MIDI Activity Stage 3 ("Qwerty Play"):** ASCII keyboard play on the last-interacted slot (cyan border highlight; clicking outside all slots clears focus), 4-row chromatic crawling up & left anchored at `m/j/u/7` = Middle C (`60..63`, `/ = 48`, `v = 72`, `z = 84`), sharing Option velocity (`70`/`100`) and Shift sustain/re-strike with mouse strum, extracted cleanly into `LocalMIDIInputController.{h,mm}`.
  - **Document-open loading placeholders:** Fully drawn equal-luminance cyan-tinted placeholder slots (`slotLoadingBg`) appear immediately when opening a `.aurack` document and flip top-to-bottom into live `slotBg` as each AU finishes loading.
  - **Window sizing & frame persistence:** AUv3 `NSRemoteView` `preferredContentSize` constraints cleared so resizable AUv3s (e.g. PolyWave, Model D) cap cleanly and resize freely; `.aurack` saves & restores main rack `windowFrame` on every open (clamped to connected screens via `OminoSanitizedWindowFrame`) and remembers per-slot `uiWindowFrame` without auto-reopening plugin UIs.
  - Fixed mixer volume assertion on fresh rack load (`AudioGraphEngine` re-asserts slot & master `outputVolume` after attach/connect and `startEngine:`).
  - Headless `XCTest` suite (`OminoAuRackTests`): **31/31 passing**, 0 warnings.

## Next Up / Future Ideas
- **Clickable 4×4 Channel Grid:** Click a channel cell to pick the target MIDI channel for local click/strum/Qwerty auditioning (remember to opt it out of `RackWindow`'s strum-drag catch-all in `isInteractiveControlView()`).
- **Host-level MIDI CC → AU Parameter Mapping:** Touch-to-Learn via `parameterTree`, realtime `scheduleParameterBlock`, `.aurack` persistence (especially useful for Reason Rack Plugin AU which lacks internal MIDI Learn).
- **Effect Inserts (very tentative):** Optional single `aufx` insert per slot (pre-fader: `instrument → fx → slotMixer`) and one on Master (pre-limiter: `mainMixer → fx → peakLimiter`), sharing warm window/state/bypass plumbing and growing a slot row vertically only when an FX is loaded. Watch-outs: large `aufx` menus need manufacturer submenus + caching, and mono/incompatible plugins need safe rollback on connect failure.
- **Theme switcher menu:** `"omino"` and `"dark"` are already defined in `Theme.mm`.
- **Cursor polish:** Revisit musical note cursor shape if tighter hotspot precision is desired for 1 pt border chords.

## Minor Cleanup Backlog (Low Urgency)
- Optional unit tests for `MIDIHub` UMP→legacy MIDI 1.0 / SysEx7 conversion and `AudioGraphEngine` `slotIndex` validation if those areas are touched.
