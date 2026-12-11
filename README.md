# Polymer

One repository, three folders:

| Folder | What it is |
|---|---|
| `polymer/` | The engine: the native Swift UI/render/audio framework every pgr product is built on. Start with `polymer/AGENTS.md` and `polymer/Docs/HANDOFF.md`. |
| `i2s/` | The current port of the i2s music player onto Polymer (`import Polymer` only). Plan: `i2s/Docs/PORT_PLAN.md`. Depends on `../polymer`, so keep the folders side by side. |
| `meimei/` | The legacy SwiftUI i2s, READ-ONLY source for the port. It is its own git-crypt-encrypted repo (github.com/flyinjz/meimei), cloned into this folder and ignored by this repo. |

Build and test from inside a subfolder: `cd polymer && bash Tools/check.sh debug`, `cd i2s && swift run -c release I2S`.
