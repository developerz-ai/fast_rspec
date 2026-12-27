---
name: debug-parallel
description: Find out why a test or suite passes serially but fails, flakes or hangs with several fast_rspec workers — order, shared state, a gap in the isolation, fork or thread hazards. Use for "passed alone" in a run's output, a red test in CI that is green here, or a difference between fork and thread workers.
---

# Fails only in parallel

## 1. What the run says already

| In the output | Means |
|---|---|
| `Failed with other tests around, passed alone:` | it shares something with tests that ran before it or beside it, or fails by chance |
| `Reproduce: … FAST_RSPEC_SEQUENCE='…' …` | the command repeats what that worker ran, in one process |
| a failure without either line | it failed alone too: an ordinary bug |
| `… has been running for 60 s in worker 2 (process N)` | slow, or a hang: `rbspy dump --pid N` or `/proc/N/task/*/wchan` says what it waits for; or run that class alone |

A CI job has the commands in its summary, and names the tests of a green job that passed only the second time.

## 2. Before it, or beside it?

Run the `Reproduce:` command.
- **Fails:** tests before it. `rspec --bisect --seed N` or `minitest --bisect` finds the smallest set, or halve the sequence by hand.
- **Passes:** tests in other workers. Repeat the whole run with the same `--seed` and `FAST_RSPEC_WORKERS`, with `FAST_RSPEC_CONFIRM=0` so that the first failure counts.
- **`FAST_RSPEC_POOL=thread` and `fork` differ:** state that threads share, or that a fork has copied.
- **Upstream fails as well** in that order: the suite's own bug, not ours.

## 3. What do they share?

`docs/idea/07-isolation.md` lists what each worker has of its own and what is shared on purpose. `FAST_RSPEC_DEBUG=1` says what was set up in this run.

## 4. Repair

| Cause | Where |
|---|---|
| isolation missed a resource | `lib/fast_rspec/isolation/`, with a test on real servers in `test/integration/isolation/` |
| our runner or a battery | there, with a unit test that forces the order of events: no sleeps |
| a test of ours changes the process (`trap`, `ENV`, constants) | undo it in the test, or a child process |
| the user's suite | nothing here: name the pair, and `exclusive: true` or a directory per test |

Without a reproduction there is no repair: say what you ruled out.
