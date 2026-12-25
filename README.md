# OminoAuRack

I needed to connect to AU virtual synthesizers from my midi-only sequencer, and python scripts too. This is a tiny lightweight solution to that. It's a self-contained xcode project, should build easily for you. No third-party dependencies. Yes, I let gemini spin it up.

## Features

![screenshot](Resources/ominoAuRackScreenshot.png)

- **Exposes CoreMIDI Virtual Ports**:
  - Each synth gets a CoreMIDI destination, and CoreMIDI source if it sends midi too. You can rename the ports. 
- **Audio Output**
  - Select an audio out, and click "Mute other apps" so only this rack plays on it. So you don't get email chimes on the PA at the gig.
- **Rack Persistence**
  - Saves your setup in `~/Library/Application Support/OminoAuRack/DefaultRack.aurack`, or `Save As...` wherever you like.

## Requirements

- macOS 13.0 or later
- Xcode 15 or later
- **⌘R** should do the trick.

## License

MIT — see [LICENSE](LICENSE).
