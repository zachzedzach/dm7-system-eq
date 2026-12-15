# DM7 System EQ

Native macOS system audio EQ with a Yamaha DM7 Compact inspired control surface.
The selected channel controls the Mac's stereo mix. Requires macOS 15 or later.
This is an independent project inspired by the Yamaha DM7 Compact.

## Use

Open `~/Applications/DM7 System EQ.app`. Processing starts automatically on the
current default output. The first start may ask for System Audio Recording
permission. **ON AIR** and the red **STOP** button show the route is running.
The input meter, RTA, dynamics meters and output meter show the live signal.
Press **STOP** to return to direct playback. Press **START** to resume.
The app follows the Mac's default output and switches automatically when
headphones or Bluetooth devices connect. Each output remembers its own A/B
banks, current EQ and trim. New outputs start flat. The first output keeps
your existing EQ when upgrading. Choose an output from the picker to route
manually, or enable **Follow Mac output** in the audio menu to resume following
the Mac. The picker hides the app’s internal audio device. Closing the window stops processing.

Drag a window edge or corner to scale the whole console at a fixed aspect
ratio. **Window → Console Size** also offers size presets and restores the
original size. The chosen size and position are remembered.

Start, stop and normal quit blend between direct playback and the full
processed mix over 1 second by default. Trim moves smoothly in decibels
toward unity on stop or quit. Set the duration from **Audio and
output → Audio transition time** between 20 ms and 5 s. Trim, EQ and output
settings stay saved and are restored on start.

The **POST** fader beside the graph sets gain after EQ and dynamics, from
−20 to +20 dB. **AUTO** applies fixed makeup gain from the EQ curve and shows
the correction. It is on by default and does not ride the music's level.
The estimate assumes equal energy per octave and is limited to ±12 dB.
POST remains independent. Both settings are saved with the EQ bank and
output profile. Watch OUT CLIP when adding gain.

The **TRIM** fader beside the PRE EQ meters lowers the signal before EQ and
dynamics. It ranges from −60 to 0 dB and stays active when EQ is bypassed.
For a +16.6 dB bass boost, start around −18 dB of trim and watch the output
meters. Trim changes are smoothed and saved with the bank or scene.

- All four EQ points can move across 20 Hz–20 kHz and cross one another.
  Click a band number or its controls to select it when points overlap.
  Drag a numbered EQ point to change frequency and gain. Hold Shift during a
  drag to change Q while the point stays still. Moving sideways 20 points doubles
  or halves Q. Release Shift to resume moving.
  Hold Command to lock to the first direction of movement.
  Node drags update audio and the band controls live. The final position is
  saved when the drag ends. Knob caps show a rotating white indicator.
- Use the four bands' Q, frequency and gain encoders or edit their readouts.
  Click a numeric field to select it for the **TOUCH & TURN** encoder at the
  right. Drag that encoder vertically to adjust the selected field. This works
  for EQ, filter, gate, compressor, limiter and output values. Double click any encoder
  to restore its default value. Direct encoder drags change audio immediately.
  TOUCH & TURN updates its readout after the drag ends.
  Band 1 is red, 2 orange, 3 yellow and 4 green. Each hue uses the maximum
  chroma at the Display P3 boundary in OKLCH. Graph nodes use subdued SDR
  colors. The tapered, fluted encoders have curved LED windows in the band
  colors. Use the sun button to adjust indicator brightness. At 100%, the LEDs
  use the screen's available HDR headroom. On SDR screens, the same lights
  use standard brightness automatically. The input and output L/R meters use the
  same brightness setting for their green, yellow and red segments. The lights
  have no halo.
  Bands 1 and 4 switch between shelf and bell. Each band and the whole EQ have
  bypass controls. Gain spans ±20 dB.
- HPF covers 20–2,000 Hz with 6, 12, 18 or 24 dB/octave slopes. LPF covers
  20–20,000 Hz with 6 or 12 dB/octave slopes.
  **Flat** resets band gains and leaves the edge filters alone.
- DYN1 is a stereo linked gate; DYN2 is a stereo linked compressor or limiter. Their
  thresholds, timing and other fields affect the system mix. Select the
  DYN2 type to switch between the legacy compressor and peak limiter.
  Both retain their own settings. The limiter has threshold, release and
  makeup controls. Click a dynamics field or a graph's T or R handle to assign
  TOUCH & TURN. Double click a field to type a value. Limiter graphs select
  threshold only.
  The output controls set level, stereo balance, delay and mute. **CUE** auditions the dry system
  mix on the selected output; the output controls remain active.
- A/B banks store EQ settings. Scene slots A–D store EQ, dynamics and output
  settings. Select an empty slot to store it; select a stored slot to recall it.
  Use the slot's menu to replace it with the current mix.

The RTA reads the final stereo output and uses the louder channel in each bin.
Its right-hand scale is −70 to 0 dBFS. **OUT CLIP** holds for two seconds when
an output sample reaches full scale. The EQ curve uses the separate left-hand
gain scale. The app cannot see clipping in the source or after the audio device.

The audio spectrum visualizer (RTA) uses 128 logarithmic bars with smoothing and separate peak caps held for
half a second. The other channel tiles show the console layout; this app
routes one stereo system mix.

## Privacy

Audio is processed locally. The app stores EQ settings and Core Audio device
identifiers in macOS preferences on your Mac. It does not upload audio, device
identifiers or settings.

## Build and check

```sh
./scripts/build.sh
swift test --scratch-path .build
```

The build creates and signs `build/DM7 System EQ.app`. Audio routing uses
[CoreAudioTapKit](https://github.com/CJStanfield/CoreAudioTapKit) and does not
install a virtual driver. The app includes the Allo font and its SIL license,
and the CoreAudioTapKit MIT license.

The build uses ad hoc signing by default. Set `DM7_SIGNING_IDENTITY` to an
installed signing identity for a stable identity across builds. Changing the
signing identity may require a new audio permission grant.

The editable icon artwork is in `Sources/DM7SystemEQ/Resources/AppIcon.svg`.
The traced DM7 Compact wordmark above the dynamics panels is in
`Sources/DM7SystemEQ/Resources/DM7Wordmark.svg`.
The layout is inspired by the DM7 Compact and Yamaha's
[EQ screen guide](https://manual.yamaha.com/pa/mixers/dm7/rm/en-US/10029911307.html).
