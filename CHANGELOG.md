# Changelog

## [Unreleased]

### Added

- Our own RSpec (core, expectations, mocks, rails) and Minitest (5 and 6), with upstream's commands, require paths, generators and output, on every core.
- Batteries: webmock 6, vcr 6.4, faker 3.8, factory_bot 6.7 (+ rails), database_cleaner 2.1 and simplecov 1.3, loaded when first mentioned and configured only where the project has not. Suites written for webmock 3 and simplecov 0.22 run too; where the majors disagree, ours behaves like the newer one, so check `minimum_coverage` once.
- Rails: `parallelize` on our workers; shoulda, Capybara and Devise set up.
- Every worker has its own world: a database (PostgreSQL, MySQL, SQLite), Redis databases, Action Cable channels, file caches, uploads, ports and a temporary directory, which `DATABASE_URL` and `REDIS_URL` lead subprocesses to as well. Two runs of one project at the same time do not meet, and Redis databases that hold data are never touched.
- Parallel runner: forked workers on CRuby, threads on JRuby and TruffleRuby.
  - Workers keep the order of a serial run. Long classes and groups are split by the time they took before, and what failed last time runs first.
  - Only as many workers as the suite is worth, within a container's CPU and memory limits. `parallelize(workers:)` is a maximum.
  - What fails in a parallel run runs once more, alone, and has failed if it fails again. The run names what passed only then, and the next runs keep it apart. `FAST_RSPEC_CONFIRM=0` or `confirm_failures = false` switches this off.
  - What a crashed worker was running runs once more, too, and the message says how the worker died. Ctrl-C reports everything that has run.
- `--partition I/N` and `FAST_RSPEC_PARTITION` split a suite among CI machines.
- `fast_rspec doctor` says what is left to do after adding the gem: lines to remove, a helper that needs `require 'fast_rspec'` first, differences of Minitest 6, CI that runs serially.
- A warning when upstream's framework runs the suite although fast_rspec is in the bundle. Where another gem brings rspec-core along, its `rspec` command and Rake task hand over to ours once a helper loads fast_rspec.
- Commands `fast_rspec`, `rspec` and `minitest`. `FAST_RSPEC_DISABLE`, `FAST_RSPEC_DEBUG`.

### Changed

- Pure Ruby: the C extension of 0.1.0, which did nothing yet, is gone. Installing takes no compiler.
- `bin/changed` maps changed paths to checks for both CI and `bin/check`, which runs its stages side by side. CI runs the oracles and integration suites of what changed.
- The repository's own tests run on fast_rspec.

## [0.1.0] - 2026-11-12

- Project skeleton: gemspec, C ext + pure-Ruby twin stubs, docs/idea design set, docs/target compat specs, agent setup (.claude, .dz maintainer, CI OK gate, release-on-version-bump).

### Changed

- Drop README.md and CHANGELOG.md from the packaged gem files; they remain repo-root docs (b8184fe).
- Fix Ruby 3.2 compilation of the native C extension by including `<stdbool.h>` before `<ruby.h>` (d5ad9f3).
- Reframe README.md, llms.txt and the gemspec summary/description as design-phase target contracts; drop unmeasured performance claims and references to env knobs that do not exist yet (b132352).
