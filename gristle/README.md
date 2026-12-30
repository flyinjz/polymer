# Gristle

A music studio for house, dubstep and jungle, made with Polymer (`import Polymer` only). A loop is a creature; you grow it.

- **Body**: the creature seen from above. Around the circle is time, outward is louder or higher. Each organ is an instrument: heart (kick), jaw (snare), teeth (hats), ribs (breakbeat), gut (sub), throat (growl), lungs (chords), nerve (lead). Press empty flesh to grow a note, pull it to shape it, drag around the circle to hold it, click it to remove it.
- **Habitat**: a triangle between the three genres. Notes, sounds, tempo and swing follow the point. Filth, Swarm, Depth and Panic change its temperament.
- **Litter**: six children, chosen by ear. Two creatures can breed. Organs marked Keep never change.
- **Hold 1 to 6** for Stutter, Crush, Choke, Reverse, Drown and Tape stop. **D** builds for two bars and drops.
- **Dissect**: a piano roll, velocities and sound controls for one organ.
- **Life**: the arrangement and mixer. "Grow a life" writes a whole track; every part of it can be changed.
- Drop a WAV, AIFF or FLAC loop on the window and the ribs cut it up. Exports WAV (24-bit) and MIDI.

      swift run -c release Gristle
      bash Tools/build_app.sh        # dist/Gristle.app
      bash Tools/check.sh            # every self-test, side by side; also: check.sh frames demo-jungle
      bash Tools/shots.sh out 2      # every screen as an image

`Growth.swift` is the generator (pure functions of seeds), `Engine.swift` the sequencer and mixer (real-time, no allocation or locks), `Voices.swift` the instruments, `Anatomy.swift` the drawing. All sound is synthesised; there are no samples.
