@AGENTS.md

<!-- Copy this file to a project root as CLAUDE.md, and AGENTS.md (below the
line) as AGENTS.md. Claude Code loads AGENTS.md by itself only when there is
no CLAUDE.md, so this import loads it exactly once. -->

---- AGENTS.md ----

# <Project>: rules for agents

Read this first, then `Docs/HANDOFF.md` (where work stands, and a map of
the other docs: read only the parts your task needs). <One paragraph: what
the project is and who it's for.>

## Principles (in order)

1. <First principle: what wins every tie.>
2. <...>

## Working rules

- <Hard constraints: dependencies, platforms, what never to touch.>
- **Commits:** <author, signing, attribution rules>. Messages describe behaviour.
- **Before each push:** <build and check command> passes.
- **Ask the owner only when truly blocked.** Otherwise decide by the
  principles and note it in `Docs/DECISIONS.md`. Design-visible decisions
  go to the owner first.

## How to work: careful code, few tokens

Coding discipline (after Andrej Karpathy's notes on how LLMs go wrong):

- **Think before coding.** State assumptions. If a task reads two ways,
  pick by the principles and say which; never guess silently.
- **Simplicity first.** The least code that solves the problem. No
  speculative options, abstractions or impossible-case handling.
- **Surgical changes.** Touch only what the task needs; match the style
  around you. No drive-by refactors. Remove only what your change orphaned.
- **Goal-driven.** Turn the task into a check that proves it, make it
  fail, loop until it passes. Done means the check passes.

Token and time habits:

- Search first, then read only the lines you need; never re-read a file
  after editing it.
- Build and test through the quiet script (<command>): errors, failures
  and the summary only. Filter while working; full run before a commit.
- Prefer text output over images; crop images when you need one.
- Send independent tool calls together in one message.
- Subagents only for wide searches across many files.
- Don't restate plans or long summaries in chat; the handoff is the record.

## Sessions and handoff

- Keep `Docs/HANDOFF.md` current and under 150 lines. Finished work's
  notes go to `Docs/ARCHITECTURE.md`, decisions with why to
  `Docs/DECISIONS.md`.
- When your context gets high: update the handoff, commit and push, start
  a new session with a short brief pointing at this file and the handoff,
  and stop.
