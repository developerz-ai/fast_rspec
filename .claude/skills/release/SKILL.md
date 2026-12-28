---
name: release
description: Prepare the pull request that releases fast_rspec X.Y.Z. Merging it publishes the gem.
argument-hint: X.Y.Z | patch | minor
disable-model-invocation: true
---

# Release

**Merging a change of `apps/fast-rspec/lib/fast_rspec/version.rb` publishes**: `release.yml` runs all of CI, builds, signs and pushes the gem, then tags. To open the pull request is safe.

1. **Look first:** clean tree on fresh `main`, its last CI green; something in `docs/changelog/unreleased.md`; `gem list -re fast_rspec --all` without X.Y.Z. A major needs the owner's word.
2. **Branch** `release/X.Y.Z`: `VERSION`; `git mv docs/changelog/unreleased.md docs/changelog/X.Y.Z.md` with the heading `# X.Y.Z, <today>`, a new `unreleased.md` with the text that it begins with, and a row in `CHANGELOG.md`. Nothing else.
3. `bin/check full`. The tests have to pass at the new version, too.
4. **One commit** and one pull request, both called `release: X.Y.Z`, with that file as its text.
5. **Merge** only with leave to do so and "CI OK" green. Then `gh run watch` on the Release run, until rubygems.org has the version.

A failed Release run: repair on `main`, then "Re-run failed jobs"; each step looks at what is there already. Never tag, `gem push`, `rake release` or use a number twice; `gem yank` is the owner's.
