# Moving an existing suite to fast_rspec

The Gemfile changes, sometimes the first line of a test helper, and the CI file if it starts a parallel runner. The spec and test files stay as they are, so you can try it on a branch and go back at any time.

The commands and snippets on this page were run on 2026-12-24 with Ruby 4.0.10, on small projects made for the purpose. fast_rspec needs Ruby 3.2 or newer.

- [On a branch, step by step](#on-a-branch-step-by-step)
- Coming from: [RSpec and parallel_tests](#from-rspec-and-parallel_tests) · [Rails' Minitest](#from-minitest-in-rails) · [plain Minitest](#from-plain-minitest) · [a gem with a gemspec](#a-gem-with-a-gemspec)
- What to look out for: [coverage thresholds](#coverage-thresholds-from-simplecov-022) · [Minitest 5 or 6](#minitest-5-or-6) · [tests that share a directory or a port](#tests-that-share-a-directory-or-a-port) · [other things](#other-things)
- [Going back](#going-back)

## On a branch, step by step

1. **Run the old suite once more** and note three numbers: tests, failures, coverage. Commit everything. If two of your tests write to the same file of the repository, a parallel run can damage it, and then Git brings it back.

2. **Add the gem**, next to the old ones for now.

   ```bash
   git switch -c fast_rspec
   bundle add fast_rspec --version "~> 1.0" --group "development, test"
   ```

3. **Let the doctor make the change.**

   ```bash
   bundle exec fast_rspec doctor --fix
   bundle install
   ```

   It takes the old gems out of the Gemfile and the gemspec, makes `require 'fast_rspec'` the first line of a helper where another gem would come first, and corrects `bin/rspec`. For a gem with parallel_tests, simplecov 0.22 and webmock it printed, slightly shortened:

   ```text
   Changed:
     - widget.gemspec: took out rspec, simplecov, webmock

   Left alone:
     - parallel_tests stays in the bundle: .github/workflows/main.yml:32 calls it

   To do:
     - ours counts files that no test loads as simplecov 1.x does, not as 0.x: check `minimum_coverage` in spec/spec_helper.rb against the first report. The next run cannot tell that any more
     - these gems are built in, take them out of the Gemfile or gemspec: bundle remove parallel_tests
     - .github/workflows/main.yml:32 calls parallel_rspec: rspec, minitest and rails test run on every core themselves

   Next: `bundle install`, and then the tests.
   ```

   It leaves alone what you have not committed, and a Gemfile that it does not fully understand: gems from a loop, `eval_gemfile`, a condition around one of the lines. If you would rather change everything yourself, `bundle exec fast_rspec doctor` only lists it. Run that before you take simplecov out: the advice on `minimum_coverage` is there only as long as its line is.

4. **Do what is left on the list**, such as CI files and the coverage threshold. Then run the command again, until it says `Nothing left to do.` It then exits with 0, otherwise with 1. Once nothing calls parallel_tests any more, it takes that out as well.

5. **Run the suite** with the command you always use, twice. The first run does not know yet how long the tests take. Compare the three numbers with those from step 1.

6. **If something fails that passed before**, run it with `FAST_RSPEC_WORKERS=1`, in one process. If it passes there, tests get in each other's way: see [below](#tests-that-share-a-directory-or-a-port). If it fails there too, look at the [known differences](idea/parity-divergences.md). One that is not listed is a bug, and [a report](https://github.com/developerz-ai/fast_rspec/issues/new/choose) is welcome.

What the doctor finds most often (`--fix` takes care of the first row itself):

| If | Then |
|---|---|
| another gem needs minitest, rspec-core or simplecov (minitest-reporters, rspec-its, simplecov-cobertura) | make `require 'fast_rspec'` the first line of `test_helper.rb` or `spec_helper.rb`, so that ours loads first. Those gems keep working |
| the tests were written for Minitest 5 | keep `gem 'minitest', '~> 5.0', require: false`: see [Minitest 5 or 6](#minitest-5-or-6) |
| you come from simplecov 0.22 and set `minimum_coverage` | check it against the first report: see [coverage thresholds](#coverage-thresholds-from-simplecov-022) |
| your own code requires a gem that only the old stack brought along (`diff/lcs`, `addressable`) | add it to the Gemfile |
| CI calls `parallel_rspec` or sets `PARALLEL_WORKERS=1` | call `rspec` or `rails test`, without that variable. Both use every core |

## From RSpec and parallel_tests

| Before | After |
|---|---|
| `bundle exec parallel_rspec spec` | `bundle exec rspec` |
| `parallel_rspec -n 4 spec` | `FAST_RSPEC_WORKERS=4 bundle exec rspec` |
| `rake parallel:setup`, `parallel:create`, `parallel:load_schema`, `parallel:prepare` | `RAILS_ENV=test bin/rails db:test:prepare`. Each worker gets a copy of that database |
| `--only-group` on several CI machines | `FAST_RSPEC_PARTITION=2/4`: see [ci.md](ci.md) |
| options in `.rspec_parallel` | `.rspec` |

In a workflow of GitHub Actions, for a Rails app:

```yaml
      - run: |
          bin/rails db:test:prepare
          bundle exec rspec
        env:
          RAILS_ENV: test
```

**`TEST_ENV_NUMBER` in `config/database.yml`** can go, or stay:

- Without it, fast_rspec names the databases itself. For `shop_test` they are `shop_test_0`, `shop_test_1` and so on.
- With it, the names in the file are used: `shop_test`, `shop_test2`, `shop_test3`. Databases that parallel_tests has made there are used as they are. After the next migration they are out of date, and the run stops and says so. Drop them once; from then on fast_rspec makes them and keeps them up to date.

**`TEST_ENV_NUMBER` in a helper** needs a look. `spec_helper.rb` and `rails_helper.rb` are loaded once, before there are workers, so a constant that is made there of the variable is the same in all of them. Move such a line into a `before(:suite)` hook, which runs in each worker:

```ruby
RSpec.configure do |config|
  config.before(:suite) { $work_dir = Rails.root.join('tmp', "work#{ENV['TEST_ENV_NUMBER']}") }
end
```

Databases, Redis keys and Capybara's port need nothing of the kind: [each worker has its own](idea/07-isolation.md).

**A temporary directory that a helper makes while it loads**, and deletes in `after(:suite)`, is one for all workers. They run such hooks only once no test runs any more. But a test that runs after that, as it is tagged `exclusive: true` or has failed and runs again, no longer finds the directory: `Errno::ENOENT`. Make it in `before(:suite)`, and each worker has its own:

```ruby
RSpec.configure do |config|
  config.before(:suite) { $work_dir = Dir.mktmpdir }
  config.after(:suite) { FileUtils.rm_rf($work_dir) }
end
```

You can keep `parallel_rspec` for a while. Each of its processes then runs with one worker, on our RSpec.

## From Minitest in Rails

`bin/rails test`, `parallelize`, `parallelize_setup` and `parallelize_teardown` mean what they always did. The worker processes are ours.

- **Look out if your suite does not call `parallelize`.** With Rails alone its tests run one after the other. With fast_rspec they run in parallel all the same, each worker with a database of its own, and may meet for the first time: see [Tests that share a directory or a port](#tests-that-share-a-directory-or-a-port). To stay serial for now, write this into `test_helper.rb`:

  ```ruby
  class ActiveSupport::TestCase
    parallelize(workers: 1)
  end
  ```

  For a single run `FAST_RSPEC_WORKERS=1` does the same. What else differs with and without the call: [usage.md](usage.md#rails-tests-with-and-without-parallelize).
- `PARALLEL_WORKERS=1` in a CI file means one process for a suite that calls `parallelize`, and nothing for others. Take it out.
- Rails brings Minitest along, so fast_rspec behaves like the version in your `Gemfile.lock`. If that is 5, read [Minitest 5 or 6](#minitest-5-or-6) before you update it.
- `rails generate model` writes a factory only if the project mentions FactoryBot: see [Starting from nothing](usage.md#starting-from-nothing).
- Something that the app itself uses outside of tests, such as faker for seeds, stays in the Gemfile. The doctor tells the groups apart.

## From plain Minitest

`rake test`, `ruby -Itest test/x_test.rb` and `minitest test/x_test.rb:12` work as before, with `Rake::TestTask` or `Minitest::TestTask`. On CRuby every test class runs in one of the worker processes, with or without `parallelize_me!`.

If Minitest itself stays in the bundle, because you keep a line for version 5 or because a plugin such as minitest-reporters needs it, `test/test_helper.rb` has to load ours first:

```ruby
require 'fast_rspec'
require 'minitest/autorun'
require 'minitest/reporters'
```

Without that line upstream's Minitest runs the suite, and says so at the end of the run.

## A gem with a gemspec

`doctor --fix` takes the old gems out of the gemspec, too. (`bundle remove` does not touch it.)

If other Gemfiles go by the gemspec, such as those in `gemfiles/`, do not begin with `bundle add`, which writes to the Gemfile only. Put the line into the gemspec yourself, then run `bundle install` and `doctor --fix`:

```ruby
spec.add_development_dependency 'fast_rspec', '~> 1.0'
```

The Rakefile stays: `RSpec::Core::RakeTask`, `Minitest::TestTask` and `Rake::TestTask` run on ours.

If rspec-core stays in the bundle, because a gem such as rspec-its needs it, `rake spec` starts upstream's `rspec`, which hands over to ours. On JRuby that costs one more start of the JVM. One line in the Rakefile saves it:

```ruby
require 'fast_rspec' # ahead of the next line
require 'rspec/core/rake_task'
```

If CI also tests Rubies older than 3.2, put the choice into the Gemfile instead:

```ruby
if RUBY_VERSION >= '3.2'
  gem 'fast_rspec', '~> 1.0'
else
  gem 'rspec', '~> 3.13'
  gem 'webmock'
end
```

A gem often has no `tmp/`. fast_rspec then keeps what it has learned about the suite in your cache directory. If you want it in the project, make a `tmp/` and have Git ignore it.

## What to look out for

### Coverage thresholds from simplecov 0.22

Coverage is counted as simplecov 1 does, so the total moves although the tests are the same. Two rules matter most:

- Test files are left out of the report. In 0.22 they were part of it, unless the project used the profile `rails` or filtered them itself.
- Of files that nothing has loaded (`track_files`), only the lines that hold code count.

In the project made for this page the total went from 85 % (74 of 87 lines) to 58 % (11 of 19), as most of the 74 lines were in spec files. Read the first report, then set `minimum_coverage` to what it says. Old settings go on working and name their successors in a warning. All that changes: [the list](idea/parity-divergences.md#simplecov-022-and-webmock-3).

### Minitest 5 or 6

fast_rspec behaves like the Minitest version in your bundle, and like Minitest 6 if there is none. What a suite written for 5 meets in 6:

- `x.must_equal y` is gone. `_(x).must_equal y` works in both.
- `assert_equal nil, x` fails. `assert_nil x` works in both.
- Plugins do not load by themselves. `Minitest.load_plugins` in the test helper loads them.

To stay with 5, keep this line in the Gemfile, and outside of Rails make `require 'fast_rspec'` the first line of `test/test_helper.rb`:

```ruby
gem 'minitest', '~> 5.0', require: false
```

### Tests that share a directory or a port

One after the other they pass. Side by side one test reads what another has written, or finds the port taken. What fails in a parallel run runs once more, alone, so the run still ends green, and names them:

```text
31 examples, 0 failures

Failed with other tests around, passed alone, and will run last from now on:
  ./spec/store_1_spec.rb[1]: Widget::Store in file 1 reads what it wrote (1): expected: "1-1" got: "3-0" (compared using ==)
```

Give each test its own. This is the lasting cure:

```ruby
let(:path) { File.join(Dir.mktmpdir, 'store.txt') }   # needs `require 'tmpdir'`

server = TCPServer.new('127.0.0.1', 0)                # the system picks a free port
port = server.addr[1]
```

If something needs a fixed name, make one of it for each worker, inside the test: `"tmp/out#{ENV['TEST_ENV_NUMBER']}"`.

Where neither is possible, RSpec can run a group alone, after all others. Upstream's RSpec takes the mark for ordinary metadata, so it does no harm there:

```ruby
RSpec.describe Widget::Store, exclusive: true do
```

Minitest has no such mark. There the second run and the memory of the last runs have to do.

Do not leave it at the second run for tests that write to files of the repository: a clash can overwrite a fixture, and running again does not bring that back.

To see whether the suite is clean, count first failures:

```bash
FAST_RSPEC_CONFIRM=0 bundle exec rspec
```

If that stays green, set it in CI, too. A CI job starts without the memory of the last runs, so there such tests clash every time.

**A file that fails only in parallel runs, with `uninitialized constant` or `undefined method`,** may need something that an earlier file loads. It then fails alone as well, with upstream too: `rspec FILE` shows it. Add the `require` to that file. On TruffleRuby it can also be an `autoload` of your own: while one thread loads the file, the others see its module without the methods. Mention the constant in the helper, so that it is loaded before there are threads.

### rspec-rails 8.1.1 and the Rails executor

Since 8.1.1 rspec-rails runs each example in the Rails executor where the app has `executor_around_test_case`, and `load_defaults`
has switched that on since 7.0. So the query cache is on: a spec that asks the database twice gets the first answer again. Three
applications whose suites ran here had specs that fail by it, up to one in 150.

fast_rspec does it only if you say so, in `config/environments/test.rb`:

```ruby
config.active_support.executor_around_test_case = true
```

If your suite was written with rspec-rails 8.1.1 or later, you may want that line. A spec that waits for the database then needs
`ActiveRecord::Base.uncached { … }` around its question.

### Other things

- **Databases.** PostgreSQL and MySQL [keep the workers' databases](usage.md#databases-that-stay) for the next run. The user in `database.yml` needs the right to make them: `CREATEDB` on PostgreSQL. If it is missing, the run says what to do. [Details](idea/07-isolation.md#sql-databases).
- **Other projects on your machine.** If they share a gem directory with this one, they can get a remark by Bundler about a binstub, and `gem install rails` can fail: see [Several projects in one gem directory](usage.md#several-projects-in-one-gem-directory).
- **Debuggers** need `FAST_RSPEC_WORKERS=1`: see [Debuggers](usage.md#debuggers).
- **Datadog CI and the Ruby LSP** look for the old gems by name. The doctor says which line they need.
- **Log parsers.** The coverage summary has simplecov 1's words and goes to stderr.

## Going back

Before the merge:

```bash
git switch main
bundle install
```

After it, revert the merge and install again. The old gems, helpers and CI commands are back, and the test files never changed.

What stays on your machine does no harm and can be deleted: `tmp/fast_rspec/`, and on PostgreSQL and MySQL [the workers' databases](usage.md#databases-that-stay), such as `shop_test_0`. In a gem directory that projects share, fast_rspec itself stays, with its commands: [how to take it out](usage.md#several-projects-in-one-gem-directory).
