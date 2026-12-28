---
description: Take a change of fast_rspec from the request to a pull request — explore, build, prove, open
argument-hint: <what you want, in plain language> [issue or reference URLs]
---

# /feature

$ARGUMENTS

`AGENTS.md` is in your context; its non-negotiables decide where the request is silent. Read the intent: "ship it" means to go on until the pull request is merged, if you may merge. A question or a vague wish gets a proposal first. Stop for what breaks drop-in, for anything destructive, and for a version bump, which publishes.

1. **Goal** in one line. For behaviour that upstream has: what does upstream do? Run it, then read `docs/target/`.
2. **Explore** with `ulsp`: the code to change, its callers, the pattern next to it to follow. `gh issue list --search …` for what is known.
3. **Branch** from a clean, fresh `main`: `git switch -c feat/<slug>`. One pull request at a time, small enough to be reviewed; what others build on goes first.
4. **Build** with the test that fails without it. Loop: `bin/test FILE`, `bin/check lint FILE…`, then `bin/check fast`.
5. **Prove.** `bin/changed HEAD` names what else can break:

   | It says | Run |
   |---|---|
   | `oracles=` | `bin/rake test:oracles ORACLE='<names>'` |
   | `integration=` | `bin/integration <names>` |
   | `demo=true` | `demo/ruby/bin/stacks` and `demo/rails/bin/stacks`: upstream, ours in parallel, ours serially |
   | `command_line=true` | `bin/check command-line` |

   Ask `compat-reviewer`, `fork-safety-auditor` or `perf-reviewer` about a change in their area. "Faster" needs the `benchmark` skill.
6. **Open it.** `bin/check` green. `docs/changelog/unreleased.md` and docs in the same change. `git add <paths>`, a Conventional Commit, `gh pr create` with the template filled in. The check that counts is "CI OK"; the summary of a failed job has the command that repeats it.

**With a team** (path-disjoint work only, at most four at a time): each brief names the files its agent owns and those of the others, the evidence so far, and what is only a guess. You alone use git, and run `bin/check` once at the end; agents run their own files.

Report: what changed and the pull request; which checks ran, with their result; what is left out and why.
