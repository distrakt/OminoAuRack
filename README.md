# OminoAuRack

A minimal, self-contained macOS Audio Unit (`aumu`) synthesizer host written in Objective-C++ / C++17 using only system frameworks (`AppKit`, `AVFoundation`, `AudioToolbox`, `CoreAudio`, `CoreAudioKit`, `CoreMIDI`, `UniformTypeIdentifiers`). No third-party dependencies.

## Features

- **Audio Unit Discovery**: Enumerates installed `kAudioUnitType_MusicDevice` (`aumu`) synthesizers via `AVAudioUnitComponentManager`, grouped by manufacturer under **+ Add Synth**.
- **Clean Audio Graph (`AVAudioEngine`)**: Each synth routes through its own per-slot `AVAudioMixerNode` into `mainMixerNode` → `AVAudioUnitEffect` (`PeakLimiter`) → `outputNode`.
- **Plugin UI Hosting**: Presents each AU's `NSViewController` in a floating `NSWindow` via `requestViewControllerWithCompletionHandler:`, falling back to `AUGenericViewController` when a plugin does not provide a custom view.
- **1-to-1 CoreMIDI Virtual Ports**:
  - Creates a dedicated virtual CoreMIDI destination (`OminoAuRack: <Slot Name>`) per loaded synth via `MIDIDestinationCreateWithProtocol` (`kMIDIProtocol_1_0`), forwarding to `AUAudioUnit.scheduleMIDIEventListBlock` (with automatic UMP → MIDI 1.0 fallback to `scheduleMIDIEventBlock` for legacy AUv2 units).
  - If an AU declares MIDI outputs (`MIDIOutputNames.count > 0`), also exposes a matching virtual CoreMIDI source via `MIDISourceCreateWithProtocol` and displays a second (amber) MIDI Out LED below the green MIDI In LED.
  - Renaming a slot inline renames its virtual CoreMIDI port(s) in real time.
- **Output Device Picker & Hog Mode**: Enumerates CoreAudio output devices (with live hot-plug updates), routes `engine.outputNode.audioUnit` via `kAudioOutputUnitProperty_CurrentDevice`, and supports exclusive `kAudioDevicePropertyHogMode` (re-pinning AUHAL when macOS shifts the system default output device, and releasing with `-1` on toggle-off, device switch, or quit).
- **Auto-Saved Rack Persistence**: Saves and restores synth descriptions, sanitized `AUAudioUnit.fullState`, slot names, per-slot volume, master gain, output device UID, and Hog Mode as XML plists. Auto-saves and auto-restores `~/Library/Application Support/OminoAuRack/DefaultRack.aurack`, with `File → New / Open / Save / Save As` support.

## Requirements

- macOS 13.0 or later
- Xcode 15 or later

## Building & Running

### Quick Start (Ad-hoc Local Build)

Open `OminoAuRack.xcodeproj` in Xcode and press **⌘R**, or build from the command line:

```bash
xcodebuild -project OminoAuRack.xcodeproj -scheme OminoAuRack -configuration Release -derivedDataPath build build
```

By default, `Config.xcconfig` uses ad-hoc signing (`-`) with Hardened Runtime and `com.apple.security.cs.disable-library-validation` (required for loading third-party `.component` AU bundles).

### Signing with Your Apple Developer Team

To sign with your own Apple Developer Team without modifying `project.pbxproj`:

1. Copy the template config:
   ```bash
   cp Local.xcconfig.example Local.xcconfig
   ```
2. Edit `Local.xcconfig` (gitignored) with your 10-character Apple Team ID:
   ```xcconfig
   DEVELOPMENT_TEAM = YOUR_10_CHAR_TEAM_ID
   CODE_SIGN_IDENTITY = Apple Development
   ```
3. Build and run normally in Xcode (**⌘R**) or via `xcodebuild`.

For post-build command-line re-signing (e.g. with a `Developer ID Application` certificate):

```bash
./scripts/sign.sh /path/to/OminoAuRack.app "Developer ID Application: Your Name (TEAMID)"
```

## Project Structure

- `OminoAuRack/AudioGraphEngine.{h,mm}` — `AVAudioEngine` graph, AU discovery/instantiation, output device switching, configuration recovery
- `OminoAuRack/AudioDeviceManager.{h,mm}` — CoreAudio output device enumeration, hot-plug & default-device listeners, Hog Mode ownership
- `OminoAuRack/MIDIHub.{h,mm}` — Shared `MIDIClientRef`, virtual CoreMIDI destinations & conditional sources, realtime-safe dispatch & activity tracking
- `OminoAuRack/SynthSlot.{h,mm}` — Per-slot model, `NSWindow` plugin UI hosting, `AUGenericViewController` fallback, `fullState` sanitization
- `OminoAuRack/RackDocument.{h,mm}` — XML plist serialization, debounced auto-save, async rack restoration
- `OminoAuRack/MainWindowController.{h,mm}` & `SynthSlotRowView.{h,mm}` — Native AppKit single-window rack UI
- `OminoAuRack/AppDelegate.{h,mm}` & `main.mm` — App lifecycle and menu bar document plumbing
- `docs/spec.txt` — Original architectural specification

## License

MIT — see [LICENSE](LICENSE).
