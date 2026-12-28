---
description: Write a plan for a change of fast_rspec that another agent can carry out without asking
argument-hint: <the change to plan>
---

# /planx

$ARGUMENTS

Plan only: write nothing outside the plan's directory, `docs/plans/<YYYY>/<MM>/<DD>/<NNN>-<slug>/` (from 101, the next free number that day).

1. **Explore** until the plan can cite `file:line`: the code and its callers (`ulsp`), upstream's behaviour (`docs/target/`, or run it), the suites that prove it (`bin/changed` maps paths to them), what `docs/idea/` has decided already.
2. **`overview.md`**: Goal (two lines) · Context · Slices in order · Done when (commands and their expected result) · Risks and open questions.
3. **`<NN>-<aspect>.md`** for each slice, the size of one pull request: Files to change · Steps · Tests, with the one that fails first · What must stay as upstream has it · Done when. Slices that run at the same time share no file.
4. **`status.yml`**, the only place for progress:

   ```yaml
   plan: 101-<slug>
   status: not_started # in_progress, blocked, complete, superseded
   slices:
     - { file: 01-<aspect>.md, status: not_started }
   last_updated: <YYYY-MM-DD>
   ```

Cite instead of repeating. A guess is called one. A slice that would break a non-negotiable of `AGENTS.md` is a risk to name, not a step.

Report the path of `overview.md`, the slices in a line each, and the open questions.
