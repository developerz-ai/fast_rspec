# Changelog

## [Unreleased]

### Fixed

- Rails' `parallelize`: `FAST_RSPEC_WORKERS=2` and `fast_rspec -n 2` start two workers however few tests there are, as `PARALLEL_WORKERS=2` does.
- On Linux a worker that is killed the moment it starts leaves no empty `fast_rspec-…` file in the temporary directory.

## [1.0.2] - 2026-12-24

### Fixed

- Names that rspec-rails brings along with Rails' test cases, such as `ActionCable::Channel::ConnectionStub` and `ActionMailbox::TestHelper`, are there in specs of every type, not only once a group of their own type is loaded.
- On Dragonfly the run says that workers share their keys because the server allows less in scripts, and no longer asks for rights that would not help.

## [1.0.1] - 2026-12-24

### Fixed

- `RSpec::Core::RakeTask` on Windows: `pattern` and `exclude_pattern` select the files they name.
- Specs on Rails before 8.1: a worker's database is called `app_test_0`, not `app_test-0`, which SQL has to quote. Under Rails' `parallelize` the names stay those that Rails gives.

## [1.0.0] - 2026-12-23

### Added

- Our own RSpec (core, expectations, mocks, rails) and Minitest (5 and 6), with upstream's commands, require paths, generators and output, on every core.
- Batteries: webmock 6, vcr 6.4, faker 3.8, factory_bot 6.7 (+ rails), database_cleaner 2.1 and simplecov 1.3, loaded when first mentioned and configured only where the project has not. Suites written for webmock 3 and simplecov 0.22 run too; where the majors disagree, ours behaves like the newer one, so check `minimum_coverage` once.
- Rails: `parallelize` on our workers; shoulda, Capybara and Devise set up. Runs through Spring as well.
- Every worker has its own world: a database (PostgreSQL, MySQL, SQLite), Redis keys, Action Cable channels, caches (files, Redis, memcached), uploads, ports and a temporary directory. `DATABASE_URL` leads subprocesses to the worker's database. Two runs of one project at the same time do not meet. Only databases that fast_rspec has made and marked itself are ever dropped or emptied, and only Redis keys with its own prefix are deleted. Workers that are threads have databases and Redis keys of their own and share the rest with their process.
  - Where Redis does not let workers have keys of their own, a flush in a test is refused with an error instead of deleting the keys of the others.
  - A restored dump, a copied file, or a database that somebody remakes under the name of a clone is never taken for a clone.
  - Works with PostgreSQL from 9.5 on, with append-only tables, with tables of another role, and with MySQL views of another user. A database that only `PGDATABASE` names is cloned as well.
  - With worker threads, jobs on concurrent-ruby's pools use the database of the worker that queued them.
  - Ids in a worker's database start where the test database's do, in every run. Under Rails' `parallelize`, which copies no rows, they start at 1, and full-text and R*Tree tables of SQLite are empty, too.
  - A run that stops because a worker cannot start leaves no databases behind. Two runs at once keep apart even where the system's temporary directory cannot be written to.
- Parallel runner: forked workers on CRuby, threads on JRuby and TruffleRuby.
  - On threads, a replaced method (`allow`, `stub`) is replaced for its own worker's tests only, and what changes the whole process (`stub_const`, `ENV`, `$stdout`) runs alone afterwards.
  - Workers keep the order of a serial run. Long classes and groups are split by the time they took before, under Rails' `parallelize` too, and what failed last time runs first.
  - Only as many workers as the suite is worth, within a container's CPU and memory limits. `parallelize(workers:)` is a maximum, and `FAST_RSPEC_WORKERS` goes before it. With an `after_parallel_fork` of minitest-parallel_fork, always as many as `NCPU` says.
  - What fails in a parallel run runs once more, alone, and has failed if it fails again. The run names what passed only then, and the next runs keep it apart. `FAST_RSPEC_CONFIRM=0` or `confirm_failures = false` switches this off.
  - What a crashed worker was running runs once more, too, and the message says how the worker died. Ctrl-C reports everything that has run.
  - A test that runs for more than a minute is named at once, and after four minutes with its backtrace.
  - A run that is cancelled with SIGTERM, as CI systems do, runs `after(:suite)` and the exit hooks in every worker, so servers and databases do not outlive it.
  - `htop` and `ps` show what each worker runs. When memory runs out, the system ends a worker, whose tests run again, rather than the whole run or your editor.
  - Very large suites: planning 50,000 test classes takes under a second.
  - Workers do not share `Net::HTTP` connections that were opened while the suite loaded. Any other such connection is mentioned when a worker uses it.
- Workers find what was in a `Rails.cache` on disk before they started, as a serial run does. What they change or delete there stays their own.
- Redis: a run's keys survive `travel_to`, a wrong clock and a night in a debugger, and those of a killed worker are deleted at once. Where a server or user does not allow dividing the keys (Dragonfly, missing rights), the run says so once.
- `--partition I/N` and `FAST_RSPEC_PARTITION` split a suite among CI machines; `auto` takes the part from GitLab CI, CircleCI, Buildkite, Semaphore, Azure Pipelines, Bitbucket and Heroku CI. `docs/ci.md` has snippets, for GitHub Actions too.
- `fast_rspec timings` writes `.fast_rspec_timings`. Commit it, and the machines get parts that take equally long. Suites that only ever run in parts make it from the logs of the parts. A test class or top-level group that is too long for one machine is divided, if its tests do not depend on each other.
- `fast_rspec doctor` says what is left to do after adding the gem: lines to remove, a helper that needs `require 'fast_rspec'` first, differences of Minitest 6, CI that runs serially, lines that Datadog CI and the Ruby LSP need, libraries that only the old gems brought along, and a `.simplecov` that nothing loads any more. It leaves alone what the app may use outside its tests, such as faker for seeds.
- Where a Rakefile, `m`, a test file or upstream's `rspec` loads upstream's framework first, the process starts over with ours and the same command line. Where it cannot, it says what to change.
- Methods that a project defines at the top level (`sign_in`, `travel_to`, `create`) win over helpers we include.
- Small runs stay in one process, also in a large Rails app: what it takes to warm up a worker no longer counts as the time of its first test.
- A new test file is expected to take as long as others in its directory, and projects without a `tmp/` keep their runtime log in the user's cache directory. So neither starts workers it does not need.
- Small runs start fast: options are read without OptionParser, and `fast_rspec` runs a suite in its own process instead of starting a second Ruby.
- Commands `fast_rspec`, `rspec` and `minitest`. `FAST_RSPEC_DISABLE`, `FAST_RSPEC_DEBUG`.

### Changed

- Pure Ruby: the C extension of 0.1.0, which did nothing yet, is gone. Installing takes no compiler.
- `bin/changed` maps changed paths to checks for both CI and `bin/check`, which runs its stages side by side. CI runs the oracles and integration suites of what changed. `bin/integration` runs the integration suites anywhere, on databases that it starts and removes.
- The repository's own tests run on fast_rspec.

## [0.1.0] - 2026-11-12

- Project skeleton: gemspec, C ext + pure-Ruby twin stubs, docs/idea design set, docs/target compat specs, agent setup (.claude, .dz maintainer, CI OK gate, release-on-version-bump).

### Changed

- Drop README.md and CHANGELOG.md from the packaged gem files; they remain repo-root docs (b8184fe).
- Fix Ruby 3.2 compilation of the native C extension by including `<stdbool.h>` before `<ruby.h>` (d5ad9f3).
- Reframe README.md, llms.txt and the gemspec summary/description as design-phase target contracts; drop unmeasured performance claims and references to env knobs that do not exist yet (b132352).
