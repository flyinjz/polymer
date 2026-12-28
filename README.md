# Polymer

A native Swift application framework for pgr software: SwiftUI-style views, our own GPU renderer,
text, layout, animation, a design system with built-in customization, and a studio-grade audio
engine. It runs natively on macOS and Windows from the same code. One repository, three folders:

| Folder | What it is |
|---|---|
| `polymer/` | The engine. Rules: `polymer/AGENTS.md`. State and next steps: `polymer/Docs/HANDOFF.md`. Design: `polymer/Docs/DESIGN.md`. |
| `i2s/` | The i2s music player on Polymer (`import Polymer` only). Port rules and plan: `polymer/Docs/I2S_PORT.md`. Depends on `../polymer`, so keep the folders side by side. |
| `meimei/` | The legacy SwiftUI i2s, READ-ONLY source for the port. It is its own git-crypt-encrypted repo (github.com/flyinjz/meimei), cloned into this folder and ignored by this repo. |

Build and test from inside a subfolder: `cd polymer && bash Tools/check.sh debug`, `cd i2s && swift run -c release I2S`.
