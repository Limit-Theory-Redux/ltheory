# `ai/`

In-repo analysis and plan documents: investigations of how a part of the codebase actually
behaves, and plans for work that is not built yet. Written mostly with AI assistance, for both
people and automated contributors to read before touching the area in question.

**If you are an AI coding agent arriving at this repository, read this folder first.** Each file
below is self-contained and states its own date and limits. They exist so that an investigation is
done once rather than repeated, and so that a conclusion someone already reached — including a
negative one — is not rediscovered the hard way.

## What is here

| File | What it covers |
|---|---|
| [`ideas.md`](ideas.md) | Project state snapshot and prioritised improvement ideas |
| [`history.md`](history.md) | The coarse history model, and how it becomes the factions' strategic layer |
| [`strategic-endpoints.md`](strategic-endpoints.md) | Plan: live game data into the history model, and its decisions back out |
| [`savegame.md`](savegame.md) | The save format and its migration rules |
| [`renderer_channel_handles.md`](renderer_channel_handles.md) | Renderer/`RenderCommand` channel handles and their conventions |
| [`legacy_background_rendering_bug.md`](legacy_background_rendering_bug.md) | Investigation of the legacy background rendering bug |
| [`verification-gaps.md`](verification-gaps.md) | What CI covers and what it doesn't; the tests that exist but never run; traps that cost contributors time |
| [`agent-coordination.md`](agent-coordination.md) | Working alongside other contributors, human or agent: claiming, handing back, stacked work, and the data-vs-instructions boundary |
| [`debug-tooling.md`](debug-tooling.md) | The debugging and verification tools this repository already has, and the invocations that work |

## What belongs here, and what doesn't

**Here:** an investigation with its evidence, a design plan before it is built, a measurement, a
ruled-out hypothesis. Anything whose value is that the next person does not have to redo it.

**Not here:** generalised documentation and design, which lives in the
[Wiki.js instance](https://wiki.ltredux.org) (see `CONTRIBUTING.md`); engine and script reference
documentation, which lives in [`doc/`](../doc); and **agent skill or instruction projections**,
which were deliberately removed from this repository in `119cf1a40` and are generated from an
external workspace — `.gitignore` keeps `.claude/`, `.agents/`, `/ai/plan` and `/CLAUDE.md` out.
That distinction is the point of this folder: it holds findings about the codebase, not
instructions about how to work on it.

## Conventions

- One topic per file, named after the topic.
- State the date and the revision the work was done against.
- **Say what was measured and what was only read.** A command someone else can re-run is worth
  more than a conclusion they have to trust, and a claim that was not verified should say so in
  the same breath.
- A negative result is worth writing down. A ruled-out cause saves the next person the same
  afternoon, and nothing else in the repository records one.
