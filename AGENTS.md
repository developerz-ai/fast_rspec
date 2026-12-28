# AGENTS.md

For AI agents and people who work on this repository. `CLAUDE.md` is a symlink to this file: edit only `AGENTS.md`.

fast_rspec replaces RSpec, Minitest, WebMock, VCR, Faker, factory_bot, DatabaseCleaner and SimpleCov by one gem that runs a suite on every core, without a change to its tests. The gem is in `apps/fast-rspec/`. It is released: what is in the tree works.

## Non-negotiables

- **Drop-in:** spec, test, helper and support files, DSLs, constants, require paths, matchers, CLI flags, exit codes and formatter output stay as upstream has them. Reject speedups that break that. Upstream's behaviour is the specification: a difference is our defect, unless `docs/idea/parity-divergences.md` gives its reason.
- **Zero runtime dependencies**, and never upstream's source or internals: implement the public behaviour from `docs/target/` and the oracles.
- **User configuration wins:** look for it before you wire anything, never configure twice, make installs idempotent, give every battery an off switch. A default never changes what a passing test does: no cleaning, blocking, faking or adapter swaps unless the project asks.
- **Plain Ruby stays plain:** Rails code loads only when `defined?(Rails::Railtie)`.
- **Fork safety:** close DB, Redis and HTTP sockets before the fork, reconnect in the children, never share one.
- **Determinism:** the same `--seed` and runtime log give the same initial queue, the same order inside each unit and the same Faker values. Which worker takes a unit depends on timing, so a failure prints the command that replays its worker's exact sequence.
- **Pure Ruby:** a first C extension would need a benchmark, and a Ruby twin for JRuby and TruffleRuby with byte-identical output.
- **Real services:** integration tests use real PostgreSQL, MySQL, SQLite and Redis. Never mock the isolation of databases or Redis, nor the behaviour under test.
- **Measured claims:** no "faster" in README or llms.txt without numbers in `docs/benchmarks.md`.
- No dead code, speculative abstractions or backwards-compat shims. Upstream's require paths in `lib/compat/` are API.
- Never `--no-verify`, a force-push to `main`, `git stash` or worktrees. A team shares this checkout and divides the files.
- Merging a change of `version.rb` publishes the gem: never bump it along with other work.

## Commands

From any directory. The scripts find the Ruby (series 4.0; a plain `bundle exec` needs `RBENV_VERSION=4.0.x` with rbenv) and keep the gems in `tmp/bundle`, never among the machine's. `bin/check --help` lists them all.

| Command | What it does |
|---|---|
| `bin/setup` | once per clone; with `RBENV_VERSION=jruby-10.1.3.1` for another Ruby |
| `bin/test test/unit/cli_test.rb:12` | the inner loop: files, lines, `-n NAME`, `--seed N` |
| `bin/check lint FILE…` | RuboCop on these files |
| `bin/check fast` | lint and the unit tests that name what changed since `origin/main`; `fast HEAD`: what is not committed |
| `bin/check` | before a pull request: lint, all unit tests and the package, as far as the change can break them |
| `bin/check full` | everything, for long: once, in the background |
| `bin/changed HEAD` | the oracles, demo apps and integration suites that the change can break. CI goes by the same map |
| `bin/rake test:oracles ORACLE=webmock` | upstream's own suite on our code. Fewer passes than `.floor` fail; raise the floor when more pass |
| `bin/integration databases` | also `redis`, `rails-8.1`, `rails-7.2`; Docker. One file: `-- test/integration/isolation/clones_test.rb` |
| `demo/ruby/bin/stacks`, `demo/rails/bin/stacks` | the same tests on upstream, on ours with four workers and in one process: all green, the same number |
| `bin/rake bench` | for `docs/benchmarks.md`; idle machine only |

While others work in the checkout, name your files: `bin/check fast` and `bin/check` judge everybody's changes.

Ask the `ulsp` MCP server where something is and who calls it (`explore`), and what breaks before you change a symbol (`impact`). Grep is right for strings, comments and config.

## Layout

In `apps/fast-rspec/`:

| Path | Responsibility |
|---|---|
| `lib/fast_rspec.rb`, `base.rb` | what `Bundler.require` loads; autoloads, configuration and load path for everything else |
| `lib/fast_rspec/runner/` | forked workers on CRuby, threads on JRuby 10+ and TruffleRuby 24+; queue, second runs of what failed, runtime log. Knows neither frontend |
| `lib/fast_rspec/rspec/`, `minitest/` | the frontends: RSpec 3.13 with rspec-rails, Minitest 5 and 6. `rspec/core/parallel/` and `minitest/pool/` connect them to the runner |
| `lib/fast_rspec/rails/` | Railtie, `parallelize`, worker hooks; Rails 7.2+ |
| `lib/fast_rspec/batteries/` | ours: webmock, vcr, faker, factory_bot, database_cleaner, simplecov. `<name>/wiring.rb` has `applies?`, `configured_by_user?`, `install!` |
| `lib/fast_rspec/wiring/` | the same for gems that stay upstream's: shoulda, Capybara with Cuprite, Devise |
| `lib/fast_rspec/isolation/` | a database, Redis keys, caches and files per worker |
| `lib/compat/` | upstream's require paths, each a `require` of ours |
| `test/{unit,integration,oracles,canary}`, `bench/` | see [testing and CI](docs/idea/10-testing-ci.md) |

## Conventions

- Detection installs nothing; what is wired is said under `FAST_RSPEC_DEBUG=1`; batteries know nothing about the runner; one reason to change per class.
- Load lazily. No per-example object, message or syscall in the loops of scheduler and reporter: one message per unit, no process per test.
- `# frozen_string_literal: true` everywhere. Comments give reasons that the code cannot.
- Keep RuboCop's `TargetRubyVersion` at the gemspec's floor (3.2). Pin the Ruby series (`4.0`), never a patch: CI images have only the latest one.
- Changed behaviour gets a test that fails without the change. Unit tests run on our own Minitest, in parallel: what changes the process (`trap`, constants, `ENV`) stays inside the test or in a child process.
- Behaviour that upstream has is proven on upstream first. Never weaken a demo test or an oracle to make ours pass.
- Update with the code: `docs/target/` when upstream's API changes, `docs/changelog/unreleased.md` when users notice it (`CHANGELOG.md` is the index).

## More

[Design](docs/idea/00-seed.md) · [architecture](docs/idea/02-architecture.md) · [runner](docs/idea/03-runner.md) · [isolation](docs/idea/07-isolation.md) · [performance](docs/idea/08-performance.md) · [batteries](docs/idea/06-batteries.md) · [upstream's APIs](docs/target/README.md) · [divergences](docs/idea/parity-divergences.md)
