# Polymer Studio

A music studio for house, dubstep and jungle, made with Polymer (`import Polymer` only).

- **Loop**: the whole pattern as a circle. Around it is time, outward is louder or higher. Click to add a note, pull it into shape, drag around the circle to hold it, click it to remove it.
- **Edit**: a piano roll or steps for one track, with velocities and a style per note (vowels, wobble speeds, slides, reversed slices).
- **Arrange**: patterns in order, tracks switched on and off per section, and a mixer. A Build before a Drop gets a riser and an impact.
- **Twenty instruments**, up to sixteen tracks, as many of one instrument as you like. Drums: Kick, Snare, Clap, Hats, Perc, Break. Bass: Sub, Reese, Acid, Growl. Tuned: Chords, Lead, Hoover, String, Siren. Unusual: Voice, Grains, Metal, Bounce, Chaos. Every one has presets and six knobs.
- **Movement** moves any knob by itself in time with the song. **Effect** puts Fold, Ring, Comb, Crush, Gate or Smear on a track.
- **Play it**: the letter keys play the selected track, always in the song's key. Z and X change octave, ⌘R records, 1 to 6 hold Stutter, Crush, Filter, Reverse, Wash and Tape stop, ⌘D builds for two bars and drops.
- Drop a WAV, AIFF or FLAC loop on the window to slice it or to feed Grains. Exports WAV (24-bit) and MIDI.

Nothing is written for you: a new song is empty, or one of three kits with a loop to change.

      swift run -c release PolymerStudio
      bash Tools/build_app.sh        # dist/Polymer Studio.app
      bash Tools/check.sh            # every self-test, side by side; also: check.sh frames demo-jungle
      bash Tools/shots.sh out 2      # every screen as an image

`Model.swift` is the song, `Kits.swift` the presets and starting loops, `Engine.swift` the sequencer and mixer (real-time, no allocation or locks), `Voices.swift` and `Instruments.swift` the instruments, `Circle.swift` the drawing. All sound is synthesised; there are no samples.
