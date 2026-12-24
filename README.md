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

A drop-in replacement for RSpec **and** Minitest (including Rails' `ActiveSupport::TestCase`), rebuilt lean with the same API. It runs in parallel by default and brings the usual companions along: factories, Faker, VCR, WebMock, database cleaning and coverage. For Rails and plain Ruby, on CRuby, JRuby and TruffleRuby, with zero runtime dependencies.

> Everything below is checked against the upstream projects' own test suites; the numbers are in [`docs/compat.md`](docs/compat.md), known differences in [`docs/idea/parity-divergences.md`](docs/idea/parity-divergences.md). Try it on a branch first and [report](https://github.com/developerz-ai/fast_rspec/issues) what behaves differently.

🤖 **An AI-maintained project, maintained by [developerz.ai](https://developerz.ai).** AI agents write the code, the tests and the docs, review the pull requests and keep up with the gems it replaces. A person decides where it goes. So nothing here asks for blind trust: the upstream projects' own test suites say what is right, and CI runs them on every change that touches their part.

## Install

```ruby
# Gemfile
group :development, :test do
  gem 'fast_rspec', '~> 1.0'
end
```

Then delete the gems it replaces:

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

And ask what is left to do:

```bash
bundle exec fast_rspec doctor
```

It reads your Gemfile, helpers and CI files, changes nothing, and names each line that still matters. What it finds most often:

| If | Then |
|---|---|
| another gem needs minitest, rspec-core or simplecov (minitest-reporters, rspec-its, simplecov-cobertura) | make `require 'fast_rspec'` the first line of `test_helper.rb` or `spec_helper.rb`, so that ours loads first. Those gems keep working |
| the tests were written for Minitest 5 | keep `gem 'minitest', '~> 5.0', require: false`. fast_rspec behaves like the Minitest version in your bundle, and like Minitest 6 if there is none |
| you come from simplecov 0.22 and set `minimum_coverage` | check it against the first report: files that no test loads are counted as in simplecov 1 |
| your own code requires a gem that only the old stack brought along (`diff/lcs`, `addressable`) | add it to the Gemfile |
| CI calls `parallel_rspec` or sets `PARALLEL_WORKERS=1` | call `rspec` or `rails test`, without that variable. Both use every core, Rails' own tests once the suite calls `parallelize` |

## Run

Your commands stay the same:

```bash
bundle exec rspec          # all cores
bin/rails test             # all cores once the suite calls `parallelize`, as in every new Rails app
bundle exec rake test      # plain Ruby + Minitest
bundle exec fast_rspec     # RSpec, Minitest or both, whichever the project has
```

[Spring](https://github.com/rails/spring) works as before, through `bin/rspec` and `bin/rails test`: it saves the start of the app, and the tests still run on every core. With spring-commands-rspec, Bundler remarks that the binstub belongs to a different gem and suggests `bundle binstub rspec-core`: leave it as it is.

Apart from that one first line, no spec, test, helper or support file has to change for ours to take the place of the originals. Tests that share a file or a port may want a mark to run in parallel: see [Parallelism](#parallelism). What you configured yourself wins over every default below, and no default changes what a passing test does: nothing cleans your database, blocks requests or swaps a job queue unless the project asks for it.

## What's included

✅ is our own implementation of the upstream API. 🔌 stays the upstream gem in your Gemfile, and is set up for you in Rails apps.

| | Same API as | Set up for you |
|---|---|---|
| 🧪 RSpec ✅ | rspec-core, -expectations, -mocks, -rails 3.13 / 8 | `.rspec` honoured, workers |
| 🧪 Minitest ✅ | minitest 5 and 6, `ActiveSupport::TestCase` | `parallelize` runs on our workers |
| 🏭 Factories ✅ | factory_bot, factory_bot_rails 6 | definitions found when first needed, `create`/`build` included |
| 🎲 Fake data ✅ | faker 3 | same values for the same seed |
| 📼 HTTP ✅ | vcr 6, webmock 3 to 6 | a loaded but unconfigured VCR finds its cassettes and hooks into WebMock |
| 🧹 Database ✅ | database_cleaner 2 | a database per worker (PostgreSQL, MySQL, SQLite) and Redis keys of its own |
| 📊 Coverage ✅ | simplecov 0.22 and 1 | results of all workers merged; `FAST_RSPEC_COVERAGE=1` measures without a line of code |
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

Workers take the next test class or example group from one shared queue. In no process does one run before another that a serial run has before it, so what a test leaves behind does not reach those that usually come first. What failed last time goes ahead, and so does what would hold up the end, as measured in the previous run. There are as many workers as the suite is worth, up to one per CPU the container may use; small runs stay in one process. The output reads as if the suite had run serially, and a failure comes with a command that repeats what its worker ran.

Test files that share a directory, a port or a service are green on upstream and get in each other's way here. So what fails in a parallel run runs once more, alone, and has failed if it fails again. The run says at its end what passed only then, and how it had failed; the next runs keep those files apart from the others. That cannot bring back a file of the repository that such a clash has overwritten: commit before the first parallel run, and give tests that write to a fixed directory one each, or with RSpec `exclusive: true`.

| | |
|---|---|
| `FAST_RSPEC_WORKERS=4`, `fast_rspec -n 4` | exactly that many workers; `1` is a plain serial run |
| `FAST_RSPEC_PARTITION=2/5`, `fast_rspec --partition 2/5` | the second of five parts, for a suite that five CI machines share; `auto` on CI systems that number their jobs. `fast_rspec timings` makes the parts take equally long. To copy, for GitHub Actions and others: [`docs/ci.md`](docs/ci.md) |
| `FAST_RSPEC_POOL=thread` or `fork` | kind of workers |
| `FAST_RSPEC_CONFIRM=0` | the first failure counts. By default, what fails in a parallel run runs again, alone; if it passes then, the run names it but stays green. Set this in CI for a stricter gate, once your suite has no tests that disturb each other |
| `exclusive: true` (RSpec metadata) | runs alone, after everything else: for examples that share a file, a port or other state |
| `FAST_RSPEC_DEBUG=1` | says what was found and set up |

On 8 cores, whole suites of public projects took between a fifth and two fifths of the time that they take in one process: 2,244 RSpec examples 33 s instead of 179 s, 465 Minitest tests 19 s instead of 46 s. That is the work of the cores. All numbers, also against parallel runners that projects have made for themselves (one of them is ahead by a tenth), and the script that compares the frameworks alone: [`docs/benchmarks.md`](docs/benchmarks.md).

## Contributing

A difference from upstream is a bug, and a small spec or test that shows one is the best contribution there is.

```bash
bin/setup        # Ruby and the bundle, inside tmp/
bin/test         # the unit suite, or single files: bin/test test/unit/cli_test.rb:12
bin/check        # before a pull request: what your change can break
```

The rest is in [`CONTRIBUTING.md`](.github/CONTRIBUTING.md). The gem lives in `apps/fast-rspec/`; the root holds tooling, demo apps and docs.

## Docs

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
