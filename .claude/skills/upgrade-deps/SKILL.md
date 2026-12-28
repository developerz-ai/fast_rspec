---
name: upgrade-deps
description: Update the gems that fast_rspec is developed with, or find out what a new release of RSpec, Minitest, Rails or a rebuilt gem asks of us. Use for a red Dependabot pull request, an upstream release, or a red job of the monthly canary.
---

# Dependencies and upstream

The gem itself has none. `Gemfile.lock` is not in the repository: every fresh checkout and CI take the newest versions that `apps/fast-rspec/Gemfile` allows. So a red lint job without a change of ours is usually a new RuboCop.

**Our tools** (RuboCop, Rake): `rm apps/fast-rspec/Gemfile.lock && bin/setup`, then `bin/check`. New cops are on: correct the code, or switch one off in `.rubocop.yml` with the reason.

**A new release of what we replace**
1. `gem list -re <gem>` against the pin (`apps/fast-rspec/test/oracles/<name>/.sha`) and the version in `docs/target/`.
2. Its changelog: what changes for tests that use it? That goes into `docs/target/` first.
3. Move the pin and run the suite (`oracle` skill). One pull request per gem.
4. Upstream removed something: it stays with us, as projects on both versions use us, unless both cannot be had.

**A red canary** (`gh run list --workflow canary.yml --limit 1`, then `gh run view ID --log-failed`): it runs Ruby head, 3.3 and 3.4, Rails' main branch, the next RSpec and Minitest, and the oracles on JRuby and TruffleRuby. Ours to repair is what a released version will do. What was removed upstream needs the test to know the version, not a shim.
