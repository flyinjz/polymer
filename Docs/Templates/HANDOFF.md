# Handoff

Where work stands. Every session updates this before it ends. Keep it under
150 lines: finished work moves to `Docs/ARCHITECTURE.md` (how it works) and
`Docs/DECISIONS.md` (why). Facts only; no narrative of what you tried.

## Docs map (read only what the task needs)

| File | Read when |
|---|---|
| `AGENTS.md` | Always (loaded automatically through `CLAUDE.md`). |
| this file | Start of every session. |
| `Docs/ARCHITECTURE.md` | Before changing a module: that module's section only. |
| `Docs/DESIGN.md` | Making an API, look or boundary decision. |
| `Docs/DECISIONS.md` | A choice may already have been made; append new ones. |

## State (YYYY-MM-DD, <machine> session N)

- Last commit: `<hash>` <pushed / not pushed, and why>.
- Build and checks: <command> → <pass / what fails>.
- What exists, one line per module; details in ARCHITECTURE.

## In progress

- <task>: <what's done>, <what's left>, <files touched>. Uncommitted: <yes/no>.
  (Write "Nothing." when nothing is.)

## Next (dependency order)

1. **<piece>:** <one or two lines: what, and what it unblocks>.
2. ...

## Machine notes

- Toolchain, paths, quirks, the quiet check command and its filters.

## Waiting on the owner

- <design-visible question>: <the default in use until answered>.
