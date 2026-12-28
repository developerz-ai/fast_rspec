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

**Rails' Active Record, 11,370 tests: 305 s → 68 s. Doorkeeper's specs: 140 s → 30 s. Active Admin's: 106 s with its own parallel runner → 39 s. Not one test was changed.** ([All results](#how-fast), also those where we are not ahead)

It is a drop-in replacement, rebuilt lean with the same API and with zero runtime dependencies. For Rails and plain Ruby, on CRuby, JRuby and TruffleRuby.

✅ **Ready for production.** 15 projects of ours run their suites on it in CI, live web applications among them. [What you can rely on](#ready-for-production)

## How fast?

<a href="docs/benchmarks.md#whole-suites-of-popular-projects"><img src="docs/assets/popular-suites.svg" width="800" alt="Seconds for whole suites on 8 cores. RuboCop: 709.0 in one process, 124.0 with test-queue, 137.8 with fast_rspec. Active Record: 305.1 in one process, 68.1 with fast_rspec. fastlane: 245.4 in one process, 67.3 with its own runner, 70.2 with fast_rspec. Active Admin: 224.3 in one process, 105.8 with turbo_tests2, 39.2 with fast_rspec. Discourse (serializers): 167.2 with turbo_rspec, 161.6 with fast_rspec. Mastodon (models): 141.0 with flatware, 188.2 with fast_rspec. Doorkeeper: 139.9 in one process, 30.0 with fast_rspec. graphql-ruby: 123.6 in one process, 25.8 with parallel_tests, 40.3 with fast_rspec. Sidekiq: 37.8 in one process, 19.8 with fast_rspec. Sequel: 33.8 in one process, 18.7 with fast_rspec. Grape: 32.5 in one process, 10.2 with fast_rspec. Liquid: 12.8 in one process, 10.7 with fast_rspec."></a>

Against one process, these suites take between a sixth and a good half of the time on 8 cores (Liquid, over in 13 s, gains little). Against the parallel runner that a project already has: 2.7× as fast for Active Admin. About level: fastlane, Discourse (serializers). Behind it: RuboCop (124 s against 138 s), graphql-ruby (26 s against 40 s), Mastodon (models) (141 s against 188 s), and [we say why](docs/benchmarks.md#whole-suites-of-popular-projects). A first run, which does not know yet how long the tests take, can take longer.

And our own open source projects, which run on it every day:

<a href="docs/benchmarks.md#our-own-public-projects"><img src="docs/assets/whole-suites.svg" width="800" alt="Seconds for whole suites on 8 cores. magik: 45.7 in one process, 18.6 with fast_rspec. ruby2html: 178.5 in one process, 54.8 with four rspec at once, 33.2 with fast_rspec. better_structure_sql on SQLite: 106.0 in one process, 34.8 with its own parallel runner, 22.8 with fast_rspec. The same on PostgreSQL: 328.4 in one process, 61.6 with its own parallel runner, 67.5 with fast_rspec. wurk: 660 and 710 with its own parallel runner, 644 and 654 with fast_rspec."></a>

Where a good parallel runner is in place already, there is less to gain: on PostgreSQL better_structure_sql's own one is a tenth faster, and for wurk both are about level.

How it was measured, and the script that compares the frameworks alone: [`docs/benchmarks.md`](docs/benchmarks.md).

## Ready for production

fast_rspec belongs in your `development` and `test` groups, so none of it runs in your live app. What has to be right is its verdict, as you deploy on green. That rests on this:

- **Daily use.** 15 projects of ours, live web applications among them, run their suites on it in CI with every change.
- **Others are the judges.** CI runs the upstream projects' own suites, some 28,000 tests that pass, and a change that has fewer pass is red. On top of that come 26 suites of popular projects, more than 110,000 tests, compared one by one: [both tables](#does-it-behave-the-same).
- **Green means that everything ran.** If a worker dies, its tests run again or count as failed. None is passed over in silence.
- **Tested where you run it.** Ruby 3.2 to 4.0, JRuby and TruffleRuby, Rails 7.2 and 8.1, on real PostgreSQL, MySQL, MariaDB, SQLite and Redis.
- **Releases that you can check.** CI builds, signs and publishes every version, with an attestation on rubygems.org.
- **A way back.** No test has to change, so [going back](docs/migrating.md#going-back) is one `git revert`.

Good to know before you switch: it is young, 1.0 came out on 23 December 2026. Every [known difference](docs/idea/parity-divergences.md) has its reason written down; most are in simplecov 1.3. Tests that share a file or a port may need [a hint](docs/migrating.md#tests-that-share-a-directory-or-a-port). So let it run on a branch first, and compare the number of tests with what you have now.

## Distilled from the best

Test gems are good at their own jobs. What costs you is what lies between them: cassettes that two workers write, coverage that nobody merges, ports, databases, seeds. So this is one gem, and that is solved once.

For it we went through the test libraries and parallel runners of Ruby, and those of Elixir, Python and JavaScript. We took the best idea of each, built it anew, measured it, and kept what paid:

| Idea | From |
|---|---|
| Load the app once, fork, and let workers fetch their work | test-queue, flatware, pytest-xdist |
| Know how long everything takes, and divide by that | parallel_tests, knapsack |
| One report, as if the suite had run serially | turbo_tests |
| What failed last goes first, small runs start no workers | Jest |
| Tests that run alone, databases that belong to somebody | ExUnit, Ecto |
| Every failure with the command that repeats it | ci-queue |
| Run only what a change can affect | Mix, Crystalball |

What we made of each, what made it fast, and what sounded right but did not pay: [**Why one gem, and what makes it fast**](docs/why.md).

## Does it behave the same?

**The suites of popular projects** say so. Each ran on its own test stack and on fast_rspec, compared test by test, with one worker and in parallel, with nothing changed but what `fast_rspec doctor --fix` changes:

| | Tests | On fast_rspec |
|---|---|---|
| RuboCop | 38,846 | ✅ the same |
| fastlane | 9,709 | ✅ the same with `APP_ENV=test`, but for one that fails with WebMock 6 as well |
| Sequel · Liquid · Grape | 8,179 · 5,751 · 3,849 | ✅ the same |
| Asciidoctor · Doorkeeper · Capybara | 2,939 · 2,734 · 2,374 | ✅ the same |
| Active Admin · Puma · Rouge · Rack | 1,892 · 1,515 · 1,324 · 1,310 | ✅ the same |
| Mastodon, in parallel only | 8,006 | 2 that go by the clock differ |
| Active Record on SQLite | 11,370 | 2 differ in parallel: they test Rails' own hook for parallel databases, whose work we do |

These and a dozen others, with every difference explained and every commit named: [`docs/compat.md`](docs/compat.md#public-projects-with-bintry). `bin/try rubocop` repeats it on your machine.

**The upstream projects' own suites** are the judge in CI, on every change that touches their part:

| Upstream's own suite | Pass | Fail |
|---|---|---|
| rspec-core, -expectations, -mocks 3.13 | 2,240 · 2,439 · 1,850 | 0 · 0 · 0 |
| rspec-rails 8.1 | 991 | 11 |
| minitest 5.27, 6.1 | 446 · 427 | 0 · 1 |
| factory_bot 6.7, faker 3.8, database_cleaner 2.1 | 785 · 2,178 · 87 | 0 · 1 · 0 |
| vcr 6.4, webmock 6.0, webmock 3.34 | 1,991 · 6,723 · 5,647 | 7 · 1 · 38 |
| simplecov 1.3, 0.22 | 3,134 · 357 | 924 · 33 |

Each failure has [a written reason](docs/idea/parity-divergences.md). Of simplecov 1.3's 924, 786 are about parts that upstream marks private or uses only itself; all 372 examples that run a whole project pass.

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
| 📊 Coverage | simplecov 0.22 and 1, `simplecov uncovered` included |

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

- [`docs/why.md`](docs/why.md): why one gem, whose ideas are in it, and what makes it fast
- [`docs/migrating.md`](docs/migrating.md): moving an existing suite, and going back
- [`docs/usage.md`](docs/usage.md): commands, parallel runs, every setting
- [`docs/ci.md`](docs/ci.md): sharing a suite among CI machines
- [`docs/benchmarks.md`](docs/benchmarks.md) and [`docs/compat.md`](docs/compat.md): the numbers
- [`docs/idea/`](docs/idea/00-seed.md): design and roadmap
- [`CHANGELOG.md`](CHANGELOG.md): what is new in each version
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
