<img src="docs/assets/logo.svg" alt="" width="96" height="96">

# FastRspec

**One gem line. Your whole test stack. Every core.**

[![Gem Version](https://img.shields.io/gem/v/fast_rspec.svg)](https://rubygems.org/gems/fast_rspec)
[![Downloads](https://img.shields.io/gem/dt/fast_rspec.svg)](https://rubygems.org/gems/fast_rspec)
[![CI](https://github.com/developerz-ai/fast_rspec/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/developerz-ai/fast_rspec/actions/workflows/ci.yml)
[![Ruby](https://img.shields.io/badge/ruby-%E2%89%A5%203.2-CC342D.svg)](https://www.ruby-lang.org)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Maintained by developerz.ai](https://img.shields.io/badge/maintained%20by-developerz.ai-8a2be2.svg)](https://developerz.ai)
[![GitHub stars](https://img.shields.io/github/stars/developerz-ai/fast_rspec?style=flat&logo=github)](https://github.com/developerz-ai/fast_rspec/stargazers)

fast_rspec is a Ruby gem that takes the place of RSpec **and** Minitest, Rails' `ActiveSupport::TestCase` included. Your tests, helpers and commands stay as they are. The suite runs on every core, and factories, Faker, VCR, WebMock, database cleaning and coverage are built in.

```diff
  group :development, :test do
-   gem 'rspec-rails'
-   gem 'factory_bot_rails'
-   gem 'faker'
-   gem 'vcr'
-   gem 'webmock'
-   gem 'database_cleaner-active_record'
-   gem 'simplecov'
-   gem 'parallel_tests'
+   gem 'fast_rspec', '~> 1.0'
  end
```

```bash
bundle exec rspec      # the same command, now on all cores
```

It is a drop-in replacement, rebuilt lean with the same API and with zero runtime dependencies. For Rails and plain Ruby, on CRuby, JRuby and TruffleRuby.

## Is it faster?

<a href="docs/benchmarks.md#whole-suites-of-public-projects"><img src="docs/assets/whole-suites.svg" width="800" alt="Seconds for whole suites on 8 cores. magik: 45.7 in one process, 18.6 with fast_rspec. ruby2html: 178.5 in one process, 54.8 with four rspec at once, 33.2 with fast_rspec. better_structure_sql on SQLite: 106.0 in one process, 34.8 with its own parallel runner, 22.8 with fast_rspec. The same on PostgreSQL: 328.4 in one process, 61.6 with its own parallel runner, 67.5 with fast_rspec. wurk: 660 and 710 with its own parallel runner, 644 and 654 with fast_rspec."></a>

On 8 cores the first four took between a fifth and two fifths of the time that they take in one process. That is the work of the cores. Against a parallel runner that the project had already, fast_rspec was 1.5× and 1.7× as fast in two cases, a tenth behind on PostgreSQL, and about level for wurk. A first run, which does not know yet how long the tests take, can take longer.

How it was measured, and the script that compares the frameworks alone: [`docs/benchmarks.md`](docs/benchmarks.md).

## Does it behave the same?

The upstream projects' own test suites are the judge. Each runs against fast_rspec at a pinned commit, and again in CI on every change that touches its part. The run of 2026-12-22, on Ruby 4.0.10:

| Upstream's own suite | Pass | Fail |
|---|---|---|
| rspec-core, -expectations, -mocks 3.13 | 2,240 · 2,439 · 1,850 | 0 · 0 · 0 |
| rspec-rails 8.1 | 974 | 11 |
| minitest 5.27, 6.1 | 446 · 427 | 0 · 1 |
| factory_bot 6.7, faker 3.8, database_cleaner 2.1 | 785 · 2,178 · 87 | 0 · 1 · 0 |
| vcr 6.4, webmock 6.0, webmock 3.34 | 1,991 · 6,723 · 5,647 | 7 · 1 · 38 |
| simplecov 1.3, 0.22 | 2,610 · 357 | 730 · 33 |

Each failure has [a written reason](docs/idea/parity-divergences.md). Of simplecov 1.3's 730, 627 are about parts that upstream marks private or uses only itself; all 372 examples that run a whole project pass.

The RSpec suites of 22 other gems, from aruba to tty-prompt, gave the same results on both when run serially, with nothing changed but the Gemfile or gemspec. In parallel 17 of them did as they are. [`docs/compat.md`](docs/compat.md) explains the other five, and has all numbers: thor, for one, needs a mark on specs that write to a shared directory.

🤖 **An AI-maintained project, maintained by [developerz.ai](https://developerz.ai).** AI agents write the code, the tests and the docs, review the pull requests and keep up with the gems it replaces. A person decides where it goes. So nothing here asks for blind trust: the upstream projects' own test suites say what is right, and CI runs them on every change that touches their part.

## Install

Try it on a branch:

```bash
bundle add fast_rspec --version "~> 1.0" --group "development, test"
bundle exec fast_rspec doctor --fix
bundle install
```

`doctor --fix` takes out the gems that fast_rspec replaces, and changes helpers and binstubs where that is needed. It prints each change, never removes a line that you have not committed, and lists what is left for you, such as CI files. Without `--fix` it changes nothing. Then run your suite as always.

No spec, test or support file has to change. One line in a helper may, and `--fix` adds it: if another gem brings minitest, rspec-core or simplecov along, `require 'fast_rspec'` has to be the first line of `spec_helper.rb` or `test_helper.rb`.

Step by step, from RSpec with parallel_tests, Rails' tests, plain Minitest or a gem with a gemspec, with what to look out for and how to go back: [`docs/migrating.md`](docs/migrating.md). A new project without tests, several projects in one gem directory, or a debugger: [`docs/usage.md`](docs/usage.md). Something behaves differently? [Report it](https://github.com/developerz-ai/fast_rspec/issues/new/choose).

## Run

```bash
bundle exec rspec          # all cores
bin/rails test             # all cores, for Rails' own tests
bundle exec rake test      # plain Ruby + Minitest
bundle exec fast_rspec     # RSpec, Minitest or both, whichever the project has

bundle exec fast_rspec --failed    # what failed the last time it ran
bundle exec fast_rspec --changed   # what your changes since the last such run can affect
bundle exec fast_rspec --watch     # stay, and do that whenever you save a file
bundle exec fast_rspec report      # what failed, what clashes, what holds up the run
```

- **Each worker has its own** database, Redis keys, caches and server port.
- **Rails' tests** run in parallel also if the suite does not call `parallelize`. [What that changes, and how to stay serial](docs/usage.md#rails-tests-with-and-without-parallelize).
- **The output** reads as if the suite had run serially, and a failure comes with a command that repeats it.
- **`--changed`** learns in a first full run which files each test needs, and runs more rather than less when in doubt. It is for the time while you write code: before you merge, run everything. [How it decides](docs/changed.md).
- **Tests that share a file or a port** can fail side by side. What fails runs once more, alone, before it counts, and the run names it. [What to do about them](docs/migrating.md#tests-that-share-a-directory-or-a-port).

The settings you are most likely to need; all others are in [`docs/usage.md`](docs/usage.md):

| Setting | Meaning |
|---|---|
| `FAST_RSPEC_WORKERS=4` | exactly that many workers; `1` is a plain serial run |
| `FAST_RSPEC_CONFIRM=0` | the first failure counts, for a stricter gate in CI |
| `FAST_RSPEC_PARTITION=2/5` | the second of five parts, for a suite that five CI machines share: [`docs/ci.md`](docs/ci.md) |
| `FAST_RSPEC_DISABLE=vcr,capybara` | switches parts off |
| `FAST_RSPEC_DEBUG=1` | says what was found and set up |

## What is included

| Our own implementation | Same API as |
|---|---|
| 🧪 RSpec | rspec-core, -expectations, -mocks, -rails 3.13 / 8 |
| 🧪 Minitest | minitest 5 and 6, `ActiveSupport::TestCase` |
| 🏭 Factories | factory_bot, factory_bot_rails 6 |
| 🎲 Fake data | faker 3 |
| 📼 HTTP | vcr 6, webmock 3 to 6 |
| 🧹 Database | database_cleaner 2 |
| 📊 Coverage | simplecov 0.22 and 1 |

shoulda-matchers, shoulda-context, Capybara, Cuprite and Devise stay in your Gemfile, and are set up for you in Rails apps.

What you configured yourself wins over every default, and no default changes what a passing test does: nothing cleans your database, blocks requests or swaps a job queue unless the project asks for it. What is set up for each part: [`docs/usage.md`](docs/usage.md#what-is-included).

## Contributing

A difference from upstream is a bug, and a small spec or test that shows one is the best contribution there is.

```bash
bin/setup        # Ruby and the bundle, inside tmp/
bin/test         # the unit suite, or single files: bin/test test/unit/cli_test.rb:12
bin/check        # before a pull request: what your change can break
```

The rest is in [`CONTRIBUTING.md`](.github/CONTRIBUTING.md). The gem lives in `apps/fast-rspec/`; the root holds tooling, demo apps and docs.

## Docs

- [`docs/migrating.md`](docs/migrating.md): moving an existing suite, and going back
- [`docs/usage.md`](docs/usage.md): commands, parallel runs, every setting
- [`docs/ci.md`](docs/ci.md): sharing a suite among CI machines
- [`docs/benchmarks.md`](docs/benchmarks.md) and [`docs/compat.md`](docs/compat.md): the numbers
- [`docs/idea/`](docs/idea/00-seed.md): design and roadmap
- [`AGENTS.md`](AGENTS.md): conventions for contributors and AI agents
- [`llms.txt`](llms.txt): one-file reference for coding agents

## Stargazers

<a href="https://star-history.com/#developerz-ai/fast_rspec&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=developerz-ai/fast_rspec&type=Date&theme=dark">
    <img src="https://api.star-history.com/svg?repos=developerz-ai/fast_rspec&type=Date" alt="Stars of developerz-ai/fast_rspec over time" width="600">
  </picture>
</a>

## License

[MIT](LICENSE) © [developerz.ai](https://developerz.ai)
