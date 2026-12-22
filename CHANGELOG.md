# Changelog

## [Unreleased]

### Added

- Our own RSpec (core, expectations, mocks, rails) and Minitest (5 and 6), with upstream's commands, require paths, generators and output, on every core.
- Batteries: webmock, vcr, faker, factory_bot (+ rails), database_cleaner and simplecov, loaded when first mentioned and configured only where the project has not.
- Rails: `parallelize` on our workers, a database per worker for PostgreSQL, MySQL and SQLite, a Redis database per worker; shoulda, Capybara and Devise set up.
- Parallel runner: fork pool on CRuby, real threads on JRuby and TruffleRuby, longest-first scheduling from a runtime log, one retry for a crashed worker's file, graceful Ctrl-C.
- Commands `fast_rspec`, `rspec` and `minitest`. `FAST_RSPEC_DISABLE`, `FAST_RSPEC_DEBUG`.

### Changed

- `bin/changed` maps changed paths to checks for both CI and `bin/check`, which runs its stages side by side. CI runs the oracles and integration suites of what changed.
- The repository's own tests run on fast_rspec.

## [0.1.0] - 2026-11-12

- Project skeleton: gemspec, C ext + pure-Ruby twin stubs, docs/idea design set, docs/target compat specs, agent setup (.claude, .dz maintainer, CI OK gate, release-on-version-bump).

### Changed

- Drop README.md and CHANGELOG.md from the packaged gem files; they remain repo-root docs (b8184fe).
- Fix Ruby 3.2 compilation of the native C extension by including `<stdbool.h>` before `<ruby.h>` (d5ad9f3).
- Reframe README.md, llms.txt and the gemspec summary/description as design-phase target contracts; drop unmeasured performance claims and references to env knobs that do not exist yet (b132352).
