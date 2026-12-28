# Agents: read this first

This repository is a monorepo: `polymer/` (engine), `i2s/` (app port), `meimei/` (legacy, read-only, NOT part of this repo).

1. Read `polymer/AGENTS.md` (the rules), then `polymer/Docs/HANDOFF.md` (state, layout, commands and next steps).
2. Work inside the subfolder you change; commands run from there. `i2s/Package.swift` points at `../polymer`.
3. `meimei/` is the source of truth for behaviour (port 1:1) and is never edited, committed here or pushed from here. Its source is encrypted in its own repo.
4. The repo root folder may have a space in its name (`Polymer ` on the Mac): quote every path.
5. Commit as `xpgr` (unsigned), no AI attribution; PUSH after every batch of commits (`git push origin main`, remote github.com/flyinjz/polymer). Unpushed work has already cost the owner time.
