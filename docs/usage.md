# Using fast_rspec

Commands, how a parallel run works, every setting, and what each built-in part does. For moving an existing suite, see [migrating.md](migrating.md).

- [Commands](#commands) · [Starting from nothing](#starting-from-nothing) · [Several projects in one gem directory](#several-projects-in-one-gem-directory)
- [How a parallel run works](#how-a-parallel-run-works) · [Tests that get in each other's way](#tests-that-get-in-each-others-way) · [Debuggers](#debuggers) · [Databases that stay](#databases-that-stay)
- [Settings](#settings) · [What is included](#what-is-included) · [What the tests do not cover](#what-the-tests-do-not-cover) · [Where it differs from upstream](#where-it-differs-from-upstream)

## Commands

Your commands stay the same, with every flag that they had.

| Command | Runs |
|---|---|
| `bundle exec rspec` | RSpec on all cores |
| `bin/rails test` | Rails' tests on all cores, unless the suite says `parallelize(workers: 1)`: see [below](#rails-tests-with-and-without-parallelize) |
| `bundle exec rake test` | Minitest in plain Ruby, on all cores |
| `bundle exec fast_rspec` | RSpec, Minitest or both, whichever the project has |
| `bundle exec fast_rspec --failed` | the test classes and top-level groups that failed when they last ran, until they pass: see [changed.md](changed.md#--failed) |
| `bundle exec fast_rspec --changed` | those that a change since the last such run can affect: see [changed.md](changed.md#--changed) |
| `bundle exec fast_rspec --watch` | stays, and does that whenever a file has been saved: see [changed.md](changed.md#--watch) |
| `bundle exec fast_rspec doctor` | nothing: says what is left to do after adding the gem, and changes no file |
| `bundle exec fast_rspec doctor --fix` | nothing: makes those changes that are certain, prints each one, and lists the rest |
| `bundle exec fast_rspec report` | nothing: says what failed last, which tests clash with others, and what holds up the next run: see [report.md](report.md) |
| `bundle exec fast_rspec timings` | writes down how long tests take, for [CI machines that share a suite](ci.md#timings) |
| `bundle exec simplecov uncovered` | nothing: lists the files with the least coverage, and more: see [below](#what-the-tests-do-not-cover) |

`fast_rspec` hands on paths and options: `fast_rspec -n 4 spec/models --fail-fast`.

**Spring** works as before, through `bin/rspec` and `bin/rails test`: it saves the start of the app, and the tests still run on every core.

## Starting from nothing

| Project | Command | Writes |
|---|---|---|
| Rails, RSpec | `bin/rails generate rspec:install` | `.rspec`, `spec/spec_helper.rb`, `spec/rails_helper.rb`. From then on `rails generate model` writes specs |
| Ruby, RSpec | `bundle exec rspec --init` | `.rspec`, `spec/spec_helper.rb` |
| Rails, Minitest | none: `rails new` has made `test/` | |

**Factories from `rails generate model`** come once the project mentions FactoryBot, in a helper, a support file, its settings or a first factory. Until then there are none, as a project with fixtures would get factories that it never asked for. One line is enough, in `rails_helper.rb`:

```ruby
RSpec.configure do |config|
  config.include FactoryBot::Syntax::Methods
end
```

With Minitest it is `include FactoryBot::Syntax::Methods` in the `ActiveSupport::TestCase` of `test_helper.rb`. New models then get a factory in place of a fixture.

**Faker, VCR, WebMock and SimpleCov in plain Ruby** need a `require`, as upstream's do. In a Rails app they are there without. One line does it for all of them: `--require fast_rspec` in `.rspec`, or `require 'fast_rspec'` in `test_helper.rb`. They still load only when a test first mentions them. `require 'webmock/rspec'` stays necessary where you want to stub requests.

## Several projects in one gem directory

fast_rspec brings commands called `rspec`, `minitest` and `simplecov`, as the original gems do. Where projects share a gem directory, as with rbenv, asdf or a system Ruby that nobody has set up otherwise, the gem installed last has the command. In the other projects:

| Command | What happens |
|---|---|
| `bundle exec rspec` | the right RSpec runs, that of the project. Bundler may remark that it "is using a binstub that was created for a different gem" and suggest `bundle binstub`: leave it as it is |
| `ruby test/x_test.rb`, `rake`, `irb` or a script, without `bundle exec` | the original gems, where they are installed. fast_rspec runs only for those who ask for it: with Bundler, `gem 'fast_rspec'`, `require 'fast_rspec'` or one of its commands. A Rakefile that loads `bundler/gem_tasks` needs `bundle exec rake` |
| `rspec`, without `bundle exec` | the gem that was installed last. `gem pristine rspec-core --only-executables` gives the command back to RSpec |
| `gem install` of a gem that has such a command: rspec-core, minitest 6, simplecov 1, and rails where minitest is not installed yet | stops with `"minitest" from minitest conflicts with installed executable from fast_rspec`. `bundle install` does not |

`gem install fast_rspec` and `gem exec fast_rspec` stop in the same way where rspec-core, minitest 6 or simplecov 1 is installed, and Ruby 4.0 brings minitest 6 along. You need neither command: `bundle add` does without.

**If only `gem install` is in your way**, add `--force`. It gives that one command back to the original gem and changes nothing else:

```bash
gem install rails --force
```

**To keep the projects apart for good**, let each one that uses fast_rspec have a gem directory of its own. This is a setting of your checkout; Git should ignore `.bundle/` and `vendor/bundle/`.

```bash
bundle config set --local path vendor/bundle
bundle install
```

If fast_rspec is in the shared directory already, take it out when no project needs it there any more, and give the original gems their commands back:

```bash
gem uninstall fast_rspec --all --executables
gem pristine rspec-core minitest --only-executables # and simplecov, if you have it
```

Bundler makes the same remark with spring-commands-rspec, and there, too, the right one runs. `bundle exec fast_rspec` runs the same specs without it.

## How a parallel run works

| Ruby | Workers |
|---|---|
| CRuby | the app loads once, then a process per core is forked from it and shares its memory |
| JRuby, TruffleRuby | a thread per core; what changes the whole process (`stub_const`, `ENV`, `$stdout`) runs alone afterwards |

- **Who runs what.** Workers take the next test class or example group from one shared queue.
- **In which order.** In no process does one run before another that a serial run has before it, so what a test leaves behind does not reach those that usually come first. What failed last time goes ahead, and so does what would hold up the end, as measured in the previous run. In an RSpec suite with an `after(:suite)` hook only the latter does.
- **How many workers.** As many as the suite is worth, up to one per CPU that the container may use. Small runs stay in one process.
- **What each worker has of its own.** A database (PostgreSQL, MySQL, SQLite), Redis keys, caches, uploads, a server port and a temporary directory. `TEST_ENV_NUMBER` is empty in the first, then `2`, `3` and so on. Worker threads share some of these. The whole list: [isolation](idea/07-isolation.md).
- **What you see.** The output reads as if the suite had run serially, and a failure comes with a command that repeats what its worker ran.
- **What it remembers.** Times and failures are in `tmp/fast_rspec/`, or in your cache directory if the project has no `tmp/`.

### Rails' tests, with and without `parallelize`

Rails itself runs tests side by side only if `test_helper.rb` calls `parallelize`, as that of a new app does. fast_rspec does so in any case, each worker with a database of its own. The call still makes a difference:

| | With `parallelize` | Without |
|---|---|---|
| up to 50 tests | one process, as with Rails | workers, if the tests take long enough to be worth it |
| a long test class | is divided among workers | stays whole |
| rows that are in the test database before the run | workers do not get them, only the schema | every worker gets a copy, as a serial run would find them |
| `TEST_ENV_NUMBER` in `database.yml` | does not count: the names are `app_test_0`, `app_test_1`, … | the names in the file are used |
| `PARALLEL_WORKERS=1` | one process | no effect |

`parallelize_setup` blocks run in every worker either way. To stay serial, write `parallelize(workers: 1)` into the `ActiveSupport::TestCase` of `test_helper.rb`, or set `FAST_RSPEC_WORKERS=1` for a single run.

## Tests that get in each other's way

Test files that share a directory, a port or a service are green on upstream, where one runs after the other. Side by side they can fail.

- **What fails in a parallel run runs once more, alone.** It has failed if it fails again. The run says at its end what passed only then, and how it had failed.
- **The next runs keep those files apart from the others**, as long as they find what the last one has remembered. A CI job that starts from nothing does not.
- **That cannot bring back a file of the repository that such a clash has overwritten.** Commit before the first parallel run.

The lasting cure is a directory or port for each test, or with RSpec `exclusive: true`. Examples of both: [migrating.md](migrating.md#tests-that-share-a-directory-or-a-port).

Once your suite has no such tests, `FAST_RSPEC_CONFIRM=0` makes CI stricter: the first failure counts, a worker that dies is one, and files that have failed beside others before are not kept apart.

Where a failure had to do with tests before it or beside it, the run ends with a command that repeats what that worker had run, after `Reproduce:`. Where it came back alone there is none: RSpec's own `rspec ./spec/x_spec.rb:12` is all you need.

## Debuggers

`binding.irb` and `debugger` need a terminal, and several workers cannot share one. In a parallel run they find nobody to talk to: the test goes on, or the debugger quits, and a line on stderr says why. Run what you are after in one process:

```bash
FAST_RSPEC_WORKERS=1 bundle exec rspec spec/models/user_spec.rb:12
```

A single example, or a file that takes a moment, runs in one process without the variable. A long file may get workers.

## Databases that stay

After a parallel run PostgreSQL and MySQL have databases such as `app_test_0` to `app_test_7`, one for each worker. The next run empties them and uses them again, so it need not make them anew. `bin/rails db:drop` leaves them alone. (In Minitest suites on Rails before 8.1 they are called `app_test-0` and so on.) To remove them while no run is going on, on PostgreSQL:

```bash
for n in 0 1 2 3 4 5 6 7; do dropdb --if-exists app_test_$n; done
```

The next run makes them again. Of SQLite nothing stays.

## Settings

None is needed. An environment variable is for one run or for CI, `FastRspec.configure` for the project. An empty variable counts as not set; a wrong value ends the run with one line and exit code 64.

| Setting | Meaning |
|---|---|
| `FAST_RSPEC_WORKERS=4`, `fast_rspec -n 4`, `c.workers = 4` | exactly that many workers; `1` is a plain serial run. In a gem with Active Support but no Rails, also the number of processes that `parallelize` starts |
| `FAST_RSPEC_POOL=thread` or `fork`, `c.pool = :thread` | kind of workers |
| `FAST_RSPEC_CONFIRM=0`, `c.confirm_failures = false` | the first failure counts, without a second run |
| `exclusive: true` (RSpec metadata) | runs alone, after everything else: for examples that share a file, a port or other state |
| `FAST_RSPEC_PARTITION=2/5`, `fast_rspec --partition 2/5` | the second of five parts, for a suite that five CI machines share; `auto` on CI systems that number their jobs. To copy: [ci.md](ci.md) |
| `FAST_RSPEC_COVERAGE=1` | measures coverage without a line of code |
| `FAST_RSPEC_DISABLE=vcr,capybara`, `c.disable :vcr, :capybara` | switches parts off |
| `FAST_RSPEC_DEBUG=1` | says what was found and set up |

```ruby
# spec/spec_helper.rb or test/test_helper.rb
FastRspec.configure do |c|
  c.workers = 4
  c.disable :vcr, :capybara
end
```

`FAST_RSPEC_DISABLE` also takes the names of what each worker has of its own: `databases`, `redis`, `storage`, `cache`, `generators`, `executors`.

## What is included

✅ is our own implementation of the upstream API. 🔌 stays the upstream gem in your Gemfile, and is set up for you in Rails apps.

| | Same API as | Set up for you |
|---|---|---|
| 🧪 RSpec ✅ | rspec-core, -expectations, -mocks, -rails 3.13 / 8 | `.rspec` honoured, workers |
| 🧪 Minitest ✅ | minitest 5 and 6, `ActiveSupport::TestCase` | `parallelize` runs on our workers |
| 🏭 Factories ✅ | factory_bot, factory_bot_rails 6 | definitions found when first needed, `create`/`build` included |
| 🎲 Fake data ✅ | faker 3 | same values for the same seed |
| 📼 HTTP ✅ | vcr 6, webmock 3 to 6 | a loaded but unconfigured VCR finds its cassettes and hooks into WebMock |
| 🧹 Database ✅ | database_cleaner 2 | a database per worker (PostgreSQL, MySQL, SQLite) and Redis keys of its own |
| 📊 Coverage ✅ | simplecov 0.22 and 1 | results of all workers merged |
| 🔍 Matchers 🔌 | shoulda-matchers, -context | integrated with the framework in use |
| 🌐 Browser 🔌 | capybara, cuprite | headless Chrome, a server port per worker |
| 🔐 Sign-in 🔌 | Devise | test helpers included |

- **What you configured yourself wins** over every default.
- **No default changes what a passing test does.** Nothing cleans your database, blocks requests or swaps a job queue unless the project asks for it.
- Where webmock 3 and 6 or simplecov 0.22 and 1 disagree, ours does as the newer one. What a project notices of that: [the list](idea/parity-divergences.md#simplecov-022-and-webmock-3).

## What the tests do not cover

`bundle exec simplecov` answers from the last report, `coverage/coverage.json`, with the options, output and exit codes of simplecov 1's own command:

| Command | Shows or does |
|---|---|
| `simplecov uncovered` | the files with the least coverage. `--missing` names the lines, `--criterion branch` counts branches |
| `simplecov uncovered --annotate github` | a warning at each such line of a pull request; also for `gitlab`, `azure`, `buildkite`, `teamcity` and `rdjson` |
| `simplecov patch --base origin/main` | only what the branch has changed, together with what is not committed yet. `--minimum 90` fails below that |
| `simplecov diff old/coverage.json` | what is better or worse than in another report. `--fail-on-drop` fails if a file is worse; with `--threshold 2` only one that has lost two points or more |
| `simplecov report`, `coverage PATH`, `show PATH` | the totals, the numbers of one file, its source with what never ran |
| `simplecov merge FILES` | one `.resultset.json` out of several |
| `simplecov open`, `clean` | the report in a browser, or removes it |

`simplecov help` lists all options, and most commands have `--json`. Upstream's other commands (`run`, `status`, `history`, `badge`, `tests`, `affected`, `ratchet`, `dead-code`, `serve`, `watch`, `completions`) are not there.

## Where it differs from upstream

Each known difference is in [parity-divergences.md](idea/parity-divergences.md), with its reason. Those that come from several workers are gone in a serial run, `FAST_RSPEC_WORKERS=1`. What is not covered yet: [compat.md](compat.md#not-covered-yet).
