# FastRspec

**One gem line. Your whole test stack. Every core.**

A drop-in replacement for RSpec **and** Minitest (including Rails' `ActiveSupport::TestCase`), rebuilt lean with the same API. It runs in parallel by default and brings the usual companions along: factories, Faker, VCR, WebMock, database cleaning and coverage. For Rails and plain Ruby, on CRuby, JRuby and TruffleRuby, with zero runtime dependencies.

> **Status: pre-1.0.** Everything below works and is checked against the upstream projects' own test suites; the numbers are in [`docs/compat.md`](docs/compat.md), known differences in [`docs/idea/parity-divergences.md`](docs/idea/parity-divergences.md). Try it on a branch and [report](https://github.com/developerz-ai/fast_rspec/issues) what behaves differently.

## Install

Not released yet: the 0.1.0 on RubyGems is an early scaffold without any of this. Until the next
release, take it from the repository:

```ruby
# Gemfile
group :development, :test do
  gem 'fast_rspec', git: 'https://github.com/developerz-ai/fast_rspec', glob: 'apps/fast-rspec/*.gemspec'
end
```

Then delete the gems it replaces. Do delete them: with `gem 'rspec'` or `gem 'minitest'` still in the Gemfile, upstream's may load first.

```diff
- gem 'rspec'
- gem 'rspec-rails'
- gem 'factory_bot_rails'
- gem 'faker'
- gem 'vcr'
- gem 'webmock'
- gem 'database_cleaner-active_record'
- gem 'simplecov'
- gem 'parallel_tests'
+ gem 'fast_rspec'
```

## Run

Your commands stay the same:

```bash
bundle exec rspec          # all cores
bin/rails test             # all cores once the suite calls `parallelize`, as in every new Rails app
bundle exec rake test      # plain Ruby + Minitest
bundle exec fast_rspec     # RSpec, Minitest or both, whichever the project has
```

No spec, test, `spec_helper.rb`, `rails_helper.rb`, `test_helper.rb` or support file has to change. What you configured yourself wins over every default below, and no default changes what a passing test does: nothing cleans your database, blocks requests or swaps a job queue unless the project asks for it.

## What's included

✅ is our own implementation of the upstream API. 🔌 stays the upstream gem in your Gemfile, and is set up for you in Rails apps.

| | Same API as | Set up for you |
|---|---|---|
| 🧪 RSpec ✅ | rspec-core, -expectations, -mocks, -rails 3.13 / 8 | `.rspec` honoured, workers |
| 🧪 Minitest ✅ | minitest 5 and 6, `ActiveSupport::TestCase` | `parallelize` runs on our workers |
| 🏭 Factories ✅ | factory_bot, factory_bot_rails 6 | definitions found when first needed, `create`/`build` included |
| 🎲 Fake data ✅ | faker 3 | same values for the same seed |
| 📼 HTTP ✅ | vcr 6, webmock 3 | a loaded but unconfigured VCR finds its cassettes and hooks into WebMock |
| 🧹 Database ✅ | database_cleaner 2 | a database per worker (PostgreSQL, MySQL, SQLite) and a Redis database |
| 📊 Coverage ✅ | simplecov 0.22 | results of all workers merged; `FAST_RSPEC_COVERAGE=1` measures without a line of code |
| 🔍 Matchers 🔌 | shoulda-matchers, -context | integrated with the framework in use |
| 🌐 Browser 🔌 | capybara, cuprite | headless Chrome, a server port per worker |
| 🔐 Sign-in 🔌 | Devise | test helpers included |

Turn single ones off with `FAST_RSPEC_DISABLE=vcr,capybara` or in a helper file:

```ruby
FastRspec.configure { |c| c.disable :vcr, :capybara }
```

## Parallelism

| Ruby | How it runs |
|---|---|
| CRuby | the app loads once, then a process per core is forked from it and shares its memory |
| JRuby, TruffleRuby | a thread per core; what changes the whole process (`stub_const`, `ENV`, `$stdout`) runs alone afterwards |

Idle workers take the next file from one shared queue, longest first, measured in the previous run. Small runs stay in one process. The output reads as if the suite had run serially, and a failure comes with a command that repeats what its worker ran.

| | |
|---|---|
| `FAST_RSPEC_WORKERS=4`, `fast_rspec -n 4` | number of workers; `1` is a plain serial run |
| `FAST_RSPEC_POOL=thread` or `fork` | kind of workers |
| `exclusive: true` (RSpec metadata) | never at the same time as other threads |
| `FAST_RSPEC_DEBUG=1` | says what was found and set up |

How it compares to the upstream gems, with the script that measures it: [`docs/benchmarks.md`](docs/benchmarks.md).

## Contributing

The gem lives in `apps/fast-rspec/`; the repository root holds the shared tooling (`bin/`, CI, docs, demos) — **not an application server**. Its contributor cycle is setup → tests → pre-PR checks:

```bash
./bin/setup
./bin/dev
./bin/check
```

### Prerequisites and setup

- Bash, Ruby and Bundler, plus access to RubyGems to install the development bundle. The gem requires Ruby >= 3.2; `mise.toml` and `apps/fast-rspec/.ruby-version` both select Ruby 4.0.
- With `mise` installed, setup installs and selects the configured toolchain. Without `mise`, setup uses the Ruby already on `PATH`; provide a supported Ruby and Bundler yourself.
- CRuby needs a C compiler, make and Ruby development headers for the native extension. Setup's build-tool provisioning uses Debian/Ubuntu's `dpkg` and `apt-get`; if `build-essential` is missing, it requires passwordless `sudo` and package-repository access. This is not a portable OS provisioning script.

`./bin/setup` installs the bundle into `tmp/bundle` and compiles the native extension on CRuby. JRuby and TruffleRuby use the pure-Ruby path and skip that compilation step. Toolchain or dependency installation failures must be resolved before continuing.

`./bin/test path/to/file_test.rb` runs single test files (also `file:line`, `-n NAME`), without arguments the whole unit suite. fast_rspec runs its own tests. `./bin/dev` does the same through `rake test`, which first checks that a failing test still fails. `./bin/stop` is an idempotent no-op; there is currently nothing at the root to stop.

### Checks and packaging

| Command | Stages |
|---|---|
| `./bin/check` | What your change can break, side by side: RuboCop lint and the public-tree guard; with code changes also native compilation on CRuby, unit tests and the package smoke test |
| `./bin/check fast` | RuboCop lint and unit tests; skips compilation |
| `./bin/check full` | Every stage whatever changed, then upstream oracles and demo-app suites |

There is **no configured static typechecker**. The gate returns nonzero if a stage fails. Demo apps have their own dependencies and dual-stack harness; they are not a root development server.

For a build-plus-install smoke test, use:

```bash
./bin/rake smoke
```

That task builds the gem before invoking `./bin/gem-smoke`, which installs it into a temporary gem home and runs an RSpec and a Minitest suite with nothing else in the Gemfile. Direct `./bin/gem-smoke` needs an already-built `apps/fast-rspec/pkg/fast_rspec-*.gem`; it is not a standalone fresh-checkout gate.

## Docs

- [`docs/idea/`](docs/idea/00-seed.md): design and roadmap
- [`AGENTS.md`](AGENTS.md): conventions for contributors and AI agents
- [`llms.txt`](llms.txt): one-file reference for coding agents

## License

MIT
