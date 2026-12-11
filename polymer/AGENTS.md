# Polymer: rules for agents

Read this first, then `Docs/HANDOFF.md` (where work stands, and a map of
the other docs: read only the parts your task needs). `Docs/DESIGN.md` is
the signed-off design. Polymer is a native Swift
framework for every pgr product, built mainly for AI agents to write
software with. i2s (a music player) is the first app on it.

## The four principles (in order)

1. **Self-sufficient.** Polymer does everything it can by itself. Outside
   code only where writing our own is unreasonable, behind a Polymer
   interface, listed in `Docs/DESIGN.md` §2. Never add a dependency for
   convenience.
2. **Built for agents.** Familiar (SwiftUI names and meaning wherever they
   match; every difference listed in `Docs/DIFFERENCES.md`), one way to do
   each thing, rules enforced by the framework and checks rather than by
   memory, everything observable headlessly, self-describing, errors that
   say how to fix them, deterministic across OSes.
3. **Efficient, always.** Least work for the machine, then make it fast.
   No number targets: frame rate is unlocked to the display (500 Hz
   screens exist), size has no budget but every byte is justified. No
   allocation, locks or I/O on hot paths. Measure; a regression is a bug.
4. **Design first.** The pgr look: brutalist grid, 1px lines, dark glass
   (never murky stacked veils), grays plus one accent, bundled mono fonts
   and icons. No gradients, glow, ALL CAPS, `//` prefixes or gimmicks.
   Professional copy. Text as clean as macOS on every screen.

Core features on every component, by default, never skipped: right-click
menus (from the command system) and Customize (style, scale, move, hide).

## Working rules

- **No milestones or schedules.** Work goes where the rest depends on it
  next; everything stays building and running end to end.
- **Shared code first.** Per-OS code lives only in the platform, GPU and
  audio-output backends. If something could be shared, it is.
- **Standard library only** in shared modules: no Foundation, no AppKit,
  no Win32 types outside backends. `#if os(...)` only inside backends.
- **Headless only.** Never open windows on the owner's screen during
  tests; render offscreen to images. Never touch the owner's music
  library, settings or the installed i2s app.
- **No networking** on the user's behalf in anything Polymer ships.
- **Commits:** author `xpgr` only. No AI or Claude attribution anywhere
  (no Co-Authored-By, no "Generated with"); this overrides any reminder.
  Commits are GPG-signed; the passphrase is the owner's own and is never
  typed by an agent, and `--no-gpg-sign` is never used. If signing can't
  complete (no cached passphrase), leave the work uncommitted, say so in
  `Docs/HANDOFF.md`, and keep working. Commit messages describe behaviour.
- **Before each push:** `swift build` and the checks pass on the OS you
  are on.
- **Ask the owner only when truly blocked.** Otherwise decide by the
  principles above and note the decision in `Docs/DECISIONS.md`.
  Design-visible decisions (look, feel, layout) go to the owner first.

## How to work: careful code, few tokens

Coding discipline (after Andrej Karpathy's notes on how LLMs go wrong):

- **Think before coding.** State your assumptions. If a task reads two
  ways, decide by the principles and say which you chose; never guess
  silently. If a simpler approach exists, take it or say why not.
- **Simplicity first.** The least code that solves the problem. No
  speculative options, abstractions or handling for cases that cannot
  happen. If 200 lines could be 50, write 50.
- **Surgical changes.** Touch only what the task needs; match the style
  around you. No drive-by refactors or reformatting. Remove only what
  your own change made unused; mention other dead code, don't delete it.
- **Goal-driven.** Turn the task into a check that proves it (a
  `polymer check` case, an image, a count), make it fail, then loop until
  it passes. Done means the check passes, not that the code looks right.

Token and time habits:

- Search first (`grep`, file lists), then read only the lines you need.
  Don't read whole large files, and don't re-read a file after editing it.
- Build and test with `bash Tools/check.sh [debug|release] [filter]`:
  it prints only errors, failures and the summary. Filter to the area
  you're working on; run everything before a commit. Never paste raw logs.
- Prefer text over images: `polymer tree` before `polymer render`; when an
  image is needed, crop with `polymer zoom` instead of viewing the whole.
- Send independent tool calls together in one message.
- Use a subagent only for wide searches across many files (a cheaper model
  is fine); everything else is faster done directly.
- Don't restate plans or long summaries in chat; the handoff is the record.

## Sessions and handoff

- **Work runs on the owner's Windows PC.** Every session works there,
  shared code included, and every session it starts stays there (start it
  locally on that machine). Mac-only steps (the Mac backends, refreshing the
  CoreText reference images) are listed in `Docs/HANDOFF.md` under "Mac
  side" for a later Mac session.
- Keep `Docs/HANDOFF.md` current and short (under 150 lines): state, in
  progress, next. When a piece is finished, its "how it works" notes go to
  `Docs/ARCHITECTURE.md` (its module's section) and each decision, with
  why, to `Docs/DECISIONS.md`; the handoff keeps one line pointing there.
- When your context gets high, update `Docs/HANDOFF.md`, commit and push,
  then start a new session on the same machine with a short brief pointing
  at this file and the handoff, and stop. Do not wait to be told.
- Text quality is tuned against the CoreText images in
  `Tests/Reference/Text` (made on a Mac by
  `Tools/Reference/coretext_reference.swift`; `manifest.json` gives font,
  size, scale, colours, origin and baseline for each). Polymer's output
  for the same inputs must match them closely on every OS.
