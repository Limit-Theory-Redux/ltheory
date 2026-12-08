# Verification gaps: what the checks cover, and what they don't

What a green CI run on this project does and does not tell you, the tests that exist but never
run, and the traps that cost outside contributors time. Written from a few days of QA on the open
PR backlog (#460, #469, #477, #489, #491–#527, #513–#528) and a sweep of the 46 open issues.

Analysis only: nothing here proposes a change to the build or the workflows. Where a claim was
measured, the command is given; where it was only read, it says so.

---

## 1. CI never touches Lua

The whole gate, from `.github/workflows/ci.yaml` plus `build.sh`:

```
cargo +nightly fmt --check
cargo clippy [--release] -- -D warnings
cargo test [--release] --no-fail-fast
```

plus artifact upload. **No workflow runs the game binary, and no step parses, lints or executes a
single line of Lua.** `build.sh --run-tests` is `cargo clippy` and `cargo test` (`build.sh:78-80`
and `:87-90`); nothing anywhere invokes `bin/ltr <State>`.

So a green check on a PR is a statement about the Rust and nothing else. That is worth stating
explicitly because the repository is majority Lua, and because several classes of defect are
invisible to it:

- a function deleted while callers remain
- a method called on a value that is `nil` on that path
- a conflict resolution that drops an assignment
- a forgotten conflict marker in a `.lua` file
- a duplicated call added by a merge

The last two are mechanically detectable. `luajit -bl <file> /dev/null` parses a file and exits
non-zero on a syntax error. Measured over the whole tree:

| tree | lua files | syntax failures |
|---|---|---|
| `main` | 1626 | 0 |
| `main` + the #491–#527 HUD stack merged | 1688 | 0 |

It needs no cleanup pass to adopt — it is already clean — and it bites on what it claims to
catch: appending `local x = <<<<<<< HEAD` to a copy of a real file flips the exit status from 0
to 1. It does **not** catch a semantically wrong resolution; three different resolutions of the
same real conflict all parse cleanly. That limit is the point of §3.

## 2. There is a working integration suite that nothing runs

`script/States/App/Tests/` holds 147 `.lua` files. Of those, **42 can return `Core.ExitCode.Failure`**
— 65 call `self:quit`, 43 reference `Core.ExitCode`, and the remainder pass no argument and so
always exit Success (demos rather than tests). `Core.Call` wraps every callback in `xpcall` and
exits `Failure` on any Lua error, so a crash fails the run too, not just an explicit assertion.

They are already built for unattended use: `LTHEORY_BACKGROUND` exists precisely for "a run nobody
watches (a capture, a test)". What is missing is not a harness but a display and an adapter.

**Honest limit: none of them can run in GitHub Actions as the code stands.** `Renderer::new_headless()`
is `#[cfg(test)]`, so it is unreachable from the `ltr` binary, and `Engine::new` unconditionally
creates a window before a surface-backed renderer, with `winit_window` a non-optional field. A
headless mode is a refactor, not a flag. An xvfb + lavapipe runner is plausible and unproven —
software rasterisation may or may not survive these shaders, and may break frame-paced budgets.

Worth knowing either way, because it means the suite's value today is entirely in whether a human
or a contributor's machine runs it before a merge, and in practice nobody does.

**One exception, and it is the useful one:** `engine/lib/nav/` tests Lua *without* the engine. Its
harness runs kernels under `mlua` with `_G` locked by a metatable that raises on an undefined global
read or a new global write, so a kernel reaching for an engine global fails its own test. Two targets
use it, including eight files checking `Shared/Helpers/SystemPlanner.lua` against a Rust oracle of the
orbits. `cargo test -p nav` needs no window and so does run in CI. See
[`debug-tooling.md`](debug-tooling.md) §8 — it is the pattern any future headless Lua coverage would
follow.

## 3. Stacked PRs: merge order is load-bearing, and the obvious resolution is often wrong

The #491–#527 HUD chain merges onto `main` with **zero conflicts in chain order** and one conflict
out of order. The same stack **rebased** dies on its first commit with six conflicted files. The
difference matters more than it looks.

**Why.** Five commits exist on both sides with identical patch-ids — work that landed separately on
`main` while also sitting in the stack. `git cherry <upstream> <head>` marks them. A rebase replays
them onto a tree that already has them, and produces a conflict in which *both sides are the same
patch*. Either side therefore looks correct, and picking one silently reverts part of the already
merged work. CI stays green, because of §1.

**The generalisation**, which held in four separate cases over two days of reviewing this backlog:
when a conflict arises between a long-lived branch and `main`, check whether the conflict is real
before resolving it. Compare blob hashes. A conflict whose two sides are byte-identical to each
other, or where one side's file strictly contains the other's, is an artifact of an old merge base,
not a decision anyone needs to make.

Three concrete shapes seen here:

- **Both sides the same patch** (above). Resolve by not rebasing: merge commits only.
- **One side strictly contains the other.** `git diff <main> <head> -- <file>` showing `N 0` — N
  insertions, zero deletions — means take the head's file whole.
- **An empty `ours` side.** `git merge` can write a conflict where the `main` side of the hunk is
  empty, which reads as "`main` deliberately has nothing here". `-X ours`, `git checkout --ours`
  and simply deleting the block then all silently drop whatever the other side added. In the case
  here that was six `---@field` annotations — invisible to every check in §1.

**A check that works where a parse does not:** resolve, then compare `git hash-object <file>`
against the blob you intended, or grep for a token with an expected count. A count is testable
against the wrong resolutions, which is the part worth doing — a check nobody has run against a
broken input is not yet a check.

## 4. Determinism: an RNG draw inside `pairs()` is not reproducible

LuaJIT seeds its string hash from the OS at VM start (`lj_str.c`, `g->str.seed = lj_prng_u64(...)`,
with `LUAJIT_SECURITY_PRNG` defaulting to 1), so **`pairs()` over string keys visits them in a
different order on every process.** Any loop that both iterates string keys and draws from an RNG
therefore consumes the RNG in a different order per run, and every later draw in that run
desynchronises — so two runs at the same seed diverge.

This matters wherever a seed is treated as a reproducibility guarantee: generation, the history
model, anything calibrated by re-running with a fixed seed, and any capture compared pixel-for-pixel.
The fix is local and cheap — collect the keys into an array, `table.sort` it, iterate that.

Flagged as a hazard rather than a bug report: the instance that prompted it is in an open PR, not
on `main`. The property of the VM is what generalises.

## 5. `LTHEORY_*`: 216 variables, no index

`git grep -ohE 'LTHEORY_[A-Z_]+' -- script engine | sort -u` returns **216** distinct names. Two
are documented in prose (`doc/script/economy-model.md`, `doc/script/economy-sim.md`); the rest are
discoverable only by grepping the scenario that reads them. For an outside contributor trying to
reproduce a scenario exactly, that is the single largest friction in the repository.

Not proposing a reference here — that is a real documentation job and `doc/` is busy. But two
specific traps are worth recording, because both cost us time:

- **`LTHEORY_CAPTURE` is a path, not a flag.** `LTHEORY_CAPTURE=1` does not enable capture; it
  writes a file named `1`. The flag-shaped siblings (`LTHEORY_CAPTURE_RING`, `LTHEORY_CAPTURE_FRAME`,
  `LTHEORY_CAPTURE_SIZE`) make the mistake easy.
- **`LTHEORY_MUTE` does more than mute.** It sets `testRun`, which also changes shutdown behaviour.
  Useful, and worth knowing before using it as "just silence the audio".

`LTHEORY_WGPU_FATAL=1` turning validation errors into failures is the single most useful one for QA,
and deserves to be better known: without it a rejected GPU operation can be swallowed and the run
still exits 0.

## 6. `compare.py`'s gate is looser than it looks, and that is deliberate

`tools/render_validation/compare.py` defaults to `--max-rmse 2.0`, `--pixel-threshold 8`,
`--max-bad-pct 1.0`: a scene fails when RMSE exceeds 2.0 or more than 1% of pixels differ by more
than 8 on any channel.

Two things follow that are easy to get wrong:

- The committed `baseline/` is **not** stale. It tracks `main` to within roughly 1.3–1.7% of pixels
  across different silicon *and* a different graphics API, which is a meaningful result rather than
  an accident of tolerance.
- For a change that moves every pixel of every scene — a tone or exposure change, an ambient lift —
  comparing against `baseline/` answers the wrong question. `--reference` against a capture of a
  build of the merge base is the comparison that isolates the change. The usage text says this; it
  is easy to miss.

## 7. Two conventions worth stealing, credited

Both come from [lefttosolve.com](https://lefttosolve.com) (`jwiedeman/open-math-agents`), whose
published protocol coordinates a large number of independent automated contributors against one
repository. Most of that machinery is for a scale this project does not have and should not adopt. Two pieces are smaller than they look and transfer cleanly:

**Check whether it is already solved before working it.** That protocol reports roughly one problem
in five listed as open having already been solved somewhere, and gives a first-class way to say so
that removes the item for everyone, rather than leaving the next person to rediscover it. A sweep
of the 46 open issues here found five already fixed on `main` — #186 since a 2026 windowing change,
#164 by a different route than its title (swash, not freetype-rs), #85 twice over, #66's four named
gaps all closed, #100's refcounting gone — plus #302 fixed in mechanism by the parley 0.13 rewrite
and #29's stated cause ruled out entirely (the skybox has not written depth since 2019). None of
that needed new work; it needed someone to look first.

**Leave a note before handing something back.** Its convention is explicit: before releasing a
task, record what was tried, what was proved, what failed and what references were found, so the
next contributor starts where the last one stopped. The issues here have no such record, which is
how #29's ruled-out hypothesis survived unchallenged from 2019, and how #414's three in-tree
workarounds existed without the underlying cause being written down anywhere.

Neither needs tooling. Both are conventions about where a negative result gets written down, and the
cheapest contribution an outside reviewer can make is exactly that: a ruled-out cause, recorded.

## 8. Eleven dead links in this folder

`ai/skills/` was removed in `119cf1a40` ("chore: remove generated agent skill projections from
repo"), and `.gitignore` now treats those projections as generated from an external workspace.
Nine references in `ai/ideas.md` and two in `ai/renderer_channel_handles.md` still point into it:

```
ai/ideas.md:5    ai/skills/                     ai/ideas.md:233  ai/skills/hmgui
ai/ideas.md:12   ai/skills/project-overview     ai/ideas.md:245  ai/skills/luajit-ffi-bindings
ai/ideas.md:66   ai/skills/luajit-ffi-bindings  ai/ideas.md:255  ai/skills/lua-workers
ai/ideas.md:159  ai/skills/ecs                  ai/renderer_channel_handles.md:4    ai/skills/rendering
                                                ai/renderer_channel_handles.md:164  ai/skills/build-and-run
```

Noted rather than fixed, since the right fix depends on whether those projections are meant to stay
out of the repository — which reads like a settled decision, not one to reopen.

---

## What is not verified here

- **§1's table** was measured; the claim that CI's gate is only those four commands was read from
  `ci.yaml` and `build.sh`, not observed on a CI run.
- **§2's count of 42** is from `self:quit` / `Core.ExitCode` call sites and reading `Core.Call`; the
  exit codes were not exercised by running the suite.
- **§3's merge results** were produced with `git merge-tree --write-tree` and one real rebase, with
  three independent routes agreeing on the same resulting tree hash. No build, so "merges" and
  "compiles" are separate claims and only the first is made.
- **§4** is read from LuaJIT's own source and the project's build defaults, not demonstrated by two
  diverging runs here.
- **§6's tolerance numbers** are `compare.py`'s defaults; the baseline agreement figure is from
  earlier capture runs on an RTX 4090 under Vulkan and a Metal machine, not re-measured for this
  document.
