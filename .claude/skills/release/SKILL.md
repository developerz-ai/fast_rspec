---
name: release
description: Prepare the pull request that releases fast_rspec X.Y.Z. Merging it publishes the gem.
argument-hint: X.Y.Z | patch | minor
disable-model-invocation: true
---

# Release

**Merging a change of `apps/fast-rspec/lib/fast_rspec/version.rb` publishes**: `release.yml` runs all of CI, builds, signs and pushes the gem, then tags. To open the pull request is safe.

1. **Look first:** clean tree on fresh `main`, its last CI green; something under `## [Unreleased]`; `gem list -re fast_rspec --all` without X.Y.Z. A major needs the owner's word.
2. **Branch** `release/X.Y.Z`: `VERSION`, and in `CHANGELOG.md` a new `## [X.Y.Z] - <today>` below an empty `## [Unreleased]`. Nothing else.
3. `bin/check full`. The tests have to pass at the new version, too.
4. **One commit** and one pull request, both called `release: X.Y.Z`, with that section of the changelog as its text.
5. **Merge** only with leave to do so and "CI OK" green. Then `gh run watch` on the Release run, until rubygems.org has the version.

A failed Release run: repair on `main`, then "Re-run failed jobs"; each step looks at what is there already. Never tag, `gem push`, `rake release` or use a number twice; `gem yank` is the owner's.
