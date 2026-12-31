# OminoAuRack

I needed to connect to AU virtual synthesizers from my midi-only sequencer, and python scripts too. This is a tiny lightweight solution to that. If you do MIDI stuff, this will be useful.

![screenshot](Resources/ominoAuRackScreenshot.png)

## Who Will Love This?

- If you’re running MIDI sequencers or creative MIDI scripts, this is lighter than a ponderous instance of Logic or Reason
- This is even more streamlined than other AU rack applications
- Just the controls you need: Volume and Mute other apps
- Fun right out of the dmg, you can add some synths and play notes right from the screen
- …You can also play notes, a full chromatic 3 octaves, right from the keyboard. Once you experience Qwerty Play you will want it on every app

## Features

- **Exposes CoreMIDI Virtual Ports**. Each synth gets a publicly visible CoreMIDI destination, and CoreMIDI source if it sends midi too. You can rename the ports. MIDI ids stay stable, documents will connect in the future, even on a new computer.
- **Audio Output**. Select an audio out, and click "Mute other apps" so only this rack plays on it. So you don't get email chimes on the PA at the gig.
- **Rack Persistence**. Saves your setup default setup automatically. Or manage setups with normal `Save As…`.

```
poly@Mac-Studio /: symidi 
MIDI Sources [5]
  Apple Inc.:IAC Driver:xtra_to   '    ' -2117414752
  Apple Inc.:IAC Driver:xtra_fro  'p> U' 1426603632
  ::OminoAuRack: K4r              '9rao' 1868657209
  ::OminoAuRack: Mx1K             '=rao' 1868657213
  ::OminoAuRack: Model D          'Erao' 1868657221

MIDI Destinations [6]
  Apple Inc.:IAC Driver:xtra_to   'Gk4 ' -885757113
  Apple Inc.:IAC Driver:xtra_fro  '+r  ' -592088533
  ::OminoAuRack: K4r              '9RAO' 1329680953
  ::OminoAuRack: Mx1K             '=RAO' 1329680957
  ::OminoAuRack: Model D          'ERAO' 1329680965
  ::OminoAuRack: PolyWave         'FRAO' 1329680966
poly@Mac-Studio /: 
```
## Requirements

- macOS 13.0 or later

## To Fork

- Xcode 15 or later
- **⌘R** should do the trick.

## License

MIT — see [LICENSE](LICENSE).
