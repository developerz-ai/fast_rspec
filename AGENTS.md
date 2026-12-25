# AGENTS.md

Canonical guide for AI coding agents working on this repository.
`CLAUDE.md` is a symlink to this file. Edit only `AGENTS.md`; preserve the alias.

## Non-negotiables

- **Drop-in compatibility:** preserve existing spec/test files, helpers, support files, DSLs, constants, require paths, CLI flags, matchers, exit codes and formatter output. Reject speedups that break compatibility.
- **Zero runtime dependencies:** never add one to the gemspec. Implement public behavior from `docs/target/` and upstream oracles; never copy upstream source or internals.
- **User configuration wins:** detect the host stack, never double-configure, make installs idempotent, and give every battery an off switch.
- **Plain Ruby stays plain:** load Rails integration only when `defined?(Rails::Railtie)`.
- **Fork safety:** close DB/Redis/HTTP sockets before fork, reconnect in children, and never share sockets across forks.
- **Determinism:** the same `--seed` and runtime log give the same initial queue, the same order inside each unit and the same Faker values. Which worker takes a unit depends on timing (idle workers pull; failed and crashed units run again last, alone), so failures print a one-line command that replays the failing worker's exact sequence.
- **Pure Ruby:** no C extension. Nothing here has been slow enough in Ruby to earn one; the first would need a benchmark, a pure-Ruby twin for JRuby and TruffleRuby, and byte-identical output of both.
- **Real services:** use real Postgres, MySQL, SQLite and Redis in integration tests; never mock the database or Redis isolation layer.
- **Measured claims:** no “faster than” or “Nx faster” claim in README/llms.txt without numbers in `docs/benchmarks.md`.
- Never add dead code, speculative abstractions or backwards-compat shims. Planned upstream require-path adapters are part of the drop-in API, not permission for unrelated shims.
- Never use `--no-verify`, force-push to `main`, `git stash` or git worktrees. Work in this checkout; split team work into disjoint file ownership.

## Stack and status

**Released. Both frontends, every battery, isolation and the runner work and are checked against the upstream suites.** Never bump `version.rb` along with other work: a merged bump publishes the gem.

| Area | Current stack |
|---|---|
| Runtime | Ruby >= 3.2; development pin Ruby 4.0 (`mise.toml`, `apps/fast-rspec/.ruby-version`); no runtime gem dependencies |
| Tooling | Bundler (gems in `tmp/bundle`, never the machine's), Rake, RuboCop with Minitest/performance/Rake plugins |
| Frameworks | Our RSpec 3.13 and Minitest 5/6 on one runner, including `ActiveSupport::TestCase` and rspec-rails; Rails 7.2+ tested |
| Batteries | Ours: webmock, vcr, faker, factory_bot (+ rails), database_cleaner, simplecov. Upstream, wired: shoulda, Capybara/Cuprite, Devise |
| Platforms | CRuby: preloaded fork pool; JRuby 10+ / TruffleRuby 24+ and anything without fork: thread pool |

## Finding code: ulsp

Ask the `ulsp` MCP server before a grep and read loop: `explore` for where something is and how it works, `relations` for who calls it. Before you change a symbol run `impact`, and fix the cause its callers share. Grep stays right for strings, comments and config.

## Commands

Keep this table aligned with `bin/check` and `apps/fast-rspec/Rakefile`. Unsupported tasks are not green gates.

| Task | Command and actual behavior |
|---|---|
| Install (fresh clone) | `bin/setup`: build-essential if missing, Ruby through mise unless rbenv has it, the bundle in `tmp/bundle`. Then `git config core.hooksPath .githooks` for the rubocop pre-commit hook |
| Default pre-PR gate | `bin/check`: what your change can break, stages side by side: lint, shellcheck where installed, public-tree guard; when code changed also unit and package smoke. A failed stage prints its output |
| What CI runs | lint always; the unit suite on 3.2, 4.0, JRuby and TruffleRuby plus package smoke when code changed; the oracles, demo apps and integration suites whose code changed. On a pull request JRuby and TruffleRuby run only the unit tests that name what changed, unless every run loads it; main runs all. A version bump alone runs the unit tests: `release.yml` runs all of CI on that commit. `bin/changed` is the one path map, read by CI and `bin/check`. Monthly canary: 3.3, 3.4 and Ruby head |
| Fast gate (inner loop) | `bin/check fast`: lint + the unit tests that name what changed since `origin/main`, or all of them when every run loads it. `bin/check fast HEAD`: only what is not committed |
| Resources | These scripts run at a low priority, go first when memory runs out and take at most four fifths of what is free (`bin/support/limits.sh`; `FAST_RSPEC_DEV_LIMITS=off`). `bin/stop` clears up after killed runs only |
| Full gate | `bin/check full`: every stage whatever changed, plus oracles (the pinned upstream suites, where skips-with-reason don't gate), the demo apps (strict), the command lines compared with upstream's, and the integration suites (Docker) |
| Own suite | `bin/rake test`: our own Minitest on every core. Its `test:canary` first checks from outside that failures are still reported. Fails if the suite leaves anything in the temporary directory |
| Single files | `bin/test test/unit/cli_test.rb`, `file.rb:12`, `-n NAME`, `--seed N` |
| Lint | `bundle exec rubocop` (in `apps/fast-rspec/`) |
| Demo stacks | `demo/rails/bin/stacks`, `demo/ruby/bin/stacks`; `bin/rake test:apps` runs both; `STRICT=1`, as in CI, also fails on fast_rspec failures |
| Integration | `bin/integration`, as in CI: `databases` (worker isolation on PostgreSQL, MySQL, Redis and memcached in throwaway containers), `rails-8.1`, `rails-7.2`; one file with `-- FILE`. Underneath: `test/integration/{isolation,rails,command_line}/run`; on servers of your own, `isolation/run` with `FAST_RSPEC_TEST_{POSTGRES,MYSQL,REDIS}_URL` and `FAST_RSPEC_TEST_MEMCACHED_SERVER` |
| Build + install smoke | `bin/rake smoke`: builds, installs into a temporary GEM_HOME, runs an RSpec and a Minitest suite with nothing else in the Gemfile |
| Oracles | `bin/rake test:oracles` (`ORACLE=<name>` for one, `ORACLE='a b'` for several): the pinned upstream suite per `test/oracles/<gem>/.sha` with `lib/compat` shadowed. Falling below the pass count in `.floor` fails; raise the floor when it rises. `ORACLE_PART=1/2` runs a share of `simplecov-1`, whose `.floor` has a line for each part. A suite that loads upstream's own library is `blocked` |
| Benchmarks | `bin/rake bench`: generated suites on upstream and on this checkout, as a markdown table for `docs/benchmarks.md`. Idle machine only |

## Layout

The gem lives under `apps/fast-rspec/`; `bin/`, `demo/` and `docs/` are at the repository root.

| Path | Responsibility |
|---|---|
| `lib/fast_rspec.rb` | What Bundler.require loads: constants on demand, the Railtie |
| `lib/fast_rspec/base.rb` | What everything else requires: autoloads, configuration, the load path |
| `lib/fast_rspec/runner{.rb,/}` | Driver contract, serial/fork/thread pools, second runs of what failed or crashed, lifecycle hooks, runtime log, serial-order scheduling with long units ahead |
| `lib/fast_rspec/rspec/` | core (`parallel/` connects it to the runner), support, expectations, matchers, mocks, rails |
| `lib/fast_rspec/minitest/` | Minitest; `pool/` connects it to the runner |
| `lib/fast_rspec/rails/` | Railtie, `parallelize`, worker hooks, warm-up |
| `lib/fast_rspec/batteries{.rb,/}` | Our implementations; `<name>/wiring.rb` sets each up: `applies?`, `configured_by_user?`, idempotent `install!` |
| `lib/fast_rspec/wiring/` | The same for upstream gems we do not rebuild |
| `lib/fast_rspec/isolation{.rb,/}` | A database, Redis key prefix, caches and tmp per worker |
| `lib/compat/` | Upstream's require paths, each a `require` of ours. First in the gem's `require_paths`. Those a process begins with let upstream go first where nobody asked for us (`upstream/unasked.rb`) |
| `lib/generators/` | rspec-rails' generators, where Rails looks for them |
| `exe/` | `fast_rspec`, `rspec`, `minitest` |
| `test/unit`, `test/integration`, `test/oracles`, `test/canary` | See Commands |

## Conventions

- SOLID, especially SRP: detection has no installation side effects; batteries know nothing about the runner.
- Build against `docs/target/*.md`; load lazily and check allocations. Keep RuboCop `TargetRubyVersion` aligned with the gemspec floor.
- Before wiring anything, check for user configuration. A default must never change what a passing test does: no cleaning, blocking, faking or adapter swaps unless the project asks. Log automatic wiring at `FAST_RSPEC_DEBUG=1`.
- Use frozen string literals everywhere. Comments explain non-obvious reasons, not the code itself.
- Minimize allocations/syscalls in scheduler/reporter loops: one IPC message per unit, not per example; no per-test process spawn.
- Pin the Ruby series, not an exact patch (`4.0`, not `4.0.10`) in `mise.toml` and `apps/fast-rspec/.ruby-version`: CI runner images build only the latest patch of each series, so an exact-patch pin 404s in `ruby/setup-ruby`.

## Testing rules

- Unit tests are Minitest tests on our own Minitest, in parallel: keep process-wide changes (`trap`, constants, `ENV`) inside the test or in a child process.
- Grow coverage through unit → frontends → demo apps → upstream oracles → benchmarks. Prove identical behavior on CRuby, JRuby and TruffleRuby as implementations land.
- Demo apps are acceptance tests: Rails 8.1 and plain Ruby each have RSpec and Minitest suites, unchanged across `STACK=upstream|fast_rspec` via `gemfiles/*.gemfile`. Keep upstream green; never weaken demo tests to make fast_rspec pass.
- Upstream suites are the compatibility specification. A failure is our defect unless documented in `docs/idea/parity-divergences.md`.
- Test against upstream's output and with real services, not mocks of the behavior being implemented.

## Design references

- [Design index](docs/idea/00-seed.md) · [Architecture](docs/idea/02-architecture.md) · [Battery decisions](docs/idea/06-batteries.md)
- [Performance](docs/idea/08-performance.md) · [Compatibility oracles](docs/idea/09-compat-oracles.md) · [Accepted divergences](docs/idea/parity-divergences.md)
- Public API contracts: `docs/target/`. Update the relevant contract when upstream behavior changes, then implement and prove it against the oracle.
