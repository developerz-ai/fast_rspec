## What & why

<!-- One or two sentences. Link issues: Fixes #123 -->

## Changes

-

## Checklist

- [ ] A test that fails without the change
- [ ] `bin/check` passes, and so do the suites that `bin/changed` names for it (CI runs them too)
- [ ] Drop-in: no user file needs editing; flags, output and exit codes are upstream's, or the difference is in `docs/idea/parity-divergences.md`
- [ ] `CHANGELOG.md` `## [Unreleased]` for what users notice; `AGENTS.md`, `README.md`, `docs/` where commands or behaviour changed

## Performance (only if this claims or risks speed)

<!-- Before and after on the same machine, taking turns, at least 5 pairs. `ruby -v`, YJIT, number of workers. -->

| Suite | Before (s) | After (s) | Ratio |
|---|---|---|---|
