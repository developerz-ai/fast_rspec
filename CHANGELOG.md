# Changelog

## [Unreleased]

### Added

- `fast_rspec --watch` stays open and runs what a change can affect whenever you save a file, beginning with the tests nearest to it. A save during a run comes first. Enter, `a`, `f` and `q` in a terminal; without one it works the same. See `docs/changed.md`.
- `fast_rspec report` says what earlier runs have taught, without starting a test: what failed last and how to repeat it, which tests passed only when they ran again alone and what to do about them, how long the next run takes and which file, test or slow start holds it up, and what is slower than the rest. `-n 16` asks about another number of workers, `--json` is for tools; see `docs/report.md`.
- `fast_rspec report --github`, as a step after the tests, puts the failed tests on the page of a GitHub Actions run and at their lines in the pull request.
- `docs/ci.md` shows how to keep `tmp/fast_rspec` from one CI run to the next.

### Fixed

- **A worker that died left a green run and not a word** with `FAST_RSPEC_CONFIRM=0` or `confirm_failures = false`: its tests ran again. Now they have failed, with the line on how it died.
- **Workers no longer die of a segmentation fault in an old C extension**, such as liquid-c 4.0. Before a longer run the heap was compacted (`Process.warmup`), which such extensions do not survive.
- **Checks that passed wrongly in rspec-rails:** `not_to` with `send_email`, `have_performed_job`, `have_been_performed` and `have_broadcasted_to` fails for any number, as in rspec-rails 8.1.1. Two mails used to pass for none.
- **With threads** (JRuby, TruffleRuby, `FAST_RSPEC_POOL=thread`): `exit` in a thread that a test has started no longer ends the run with "0 examples, 0 failures" and status 0. A test that ends all other threads no longer hangs the run, and an exception from a thread with `abort_on_exception` no longer costs the results of those that run beside it.
- webmock: the body of a form, a multipart form, a file or a stream sent with http.rb is recorded. It was empty, so `with(body: ..)` did not match it and vcr's cassettes lacked it: record those anew.
- On Ruby 3.3 a run no longer hangs where a limit on processes leaves no room for the workers.
- A gem that stands above fast_rspec in the Gemfile and requires a part of RSpec, Minitest or a battery (rspec-its, factory_trace, …) no longer ends `rails server`, `console`, `db:*` and other rake tasks in `upstream rspec-core is running this suite`. What is loaded from upstream by then stays upstream's, with the rest of that library if the bundle has it; a suite still runs on ours or is refused.
- A program that a test starts finds its worker's database also where `database.yml` adds `TEST_ENV_NUMBER` to `DATABASE_URL`. It looked for `app_test_23`.
- A database server without a connection for every worker no longer ends the run with a stack trace. Those that get one do the work, and the run says what to raise.
- A project with a class of its own named `RedisClient`, and without the redis gem, runs. It ended with `undefined method 'register'`.
- MySQL 9: workers start where the test database has MyISAM tables.
- database_cleaner: truncation and deletion work on PostgreSQL 16 and older where a sequence belongs to another role.
- PostgreSQL: a test database with hundreds of tables no longer runs out of locks, which had its copies made anew in every run. A `statement_timeout` of the app's no longer ends the making of a copy, and an Active Record connection that the suite has made by hand no longer keeps it from beginning.
- SQLite: a database file in a directory with the worker's number, as `db/test<%= ENV['TEST_ENV_NUMBER'] %>/primary.sqlite3`, no longer ends the run before its first test.
- webmock: a test may replace a response's `read_body` for a request with a block. It was called once more afterwards, without one.
- A test in which `Tempfile.new` fails, for a directory that is not there say, no longer has a green run end with "an exit handler has ended worker 1".
- Two notices came without a reason: that workers share a database that only one test uses, and that a C extension has a connection open when it is redis-client's with hiredis.
- Faker in a test that stubs `File.read`, `File.binread`, `JSON.parse` or `JSON.load_file`. The first call of Faker in a process read its words through them, so such a test failed by chance, depending on the order.
- Rails 8.2: Active Storage's own hook for workers is no longer taken for the project's.
- rspec-rails: `file_fixture` works in classes that include `RSpec::Rails::FileFixtureSupport`, such as factories, and after a change of directory. `ActiveStorage::FixtureSet` finds the same files.
- rspec-rails loads in suites that keep Capybara out by marking its files as loaded.
- `fast_rspec --changed` works on Ruby 4.1 without `prism` in the Gemfile. A file saved while the tests ran no longer makes the next run a full one, and a SIGTERM at the end of a run no longer loses what it had learned.
- ci-queue's `rspec-queue` works, and so do groups that get examples after they ran empty.
- Minitest: a class with its own `def self.run(*args)` runs once, and `minitest FILE:9-5` no longer crashes.
- Projects that set `backtrace_exclusion_patterns` themselves no longer see fast_rspec's own lines in every failure. Failure messages name `nil` arguments, and examples in groups without a description have the full name that RSpec gives them.
- webmock: `to_rack` works with a lambda where nothing else has loaded Rack. Real responses with trailers keep their status text and headers with curb, and their trailers with async-http. `read_body` with a block is called for an empty body with Net::HTTP, and a text that Patron streams is no longer recorded as binary.
- vcr: with `hook_into :typhoeus`, a response over HTTP/2 plays back with a `status_message`. Cassettes recorded with Excon list several cookies where upstream's do.
- factory_bot: `set_sequence` gives up on a value that cannot be reached also when a test has frozen `Process.clock_gettime`.
- simplecov on JRuby: files that no test loads count with their branches and methods. On TruffleRuby their lines are those that Ruby itself counts.
- RSpec: after a crash or an error in a context hook that did not run again, the run ends with the command that repeats it, as with Minitest.
- On CI without a log of an earlier run, "will run last from now on" was not true. The run says which directory to keep instead.
- `rspec` without `bundle exec` no longer settles the version of the `etc` gem before a `require 'bundler/setup'` in the suite.
- One run on a busy machine could keep later ones on a single worker, and suites with thousands of very short tests could stay on several workers for good, though that took twice as long.
- `fast_rspec --failed` knows of a group whose worker died in the very first run.
- `fast_rspec doctor` finds Minitest's files in `test/` by all four names (`spec_*` and `*_spec` as well), tells a parallel runner of the project's own from the gem whose name it has, asks for no gem that only a generator requires, and in a repository of several gems names the ones that have the tests.

### Changed

- rspec-rails is followed up to 8.1.2, but for one thing: examples run in the Rails executor only if the project's own configuration says `config.active_support.executor_around_test_case = true`. rspec-rails 8.1.1 does it by default, which switches the query cache on and turned specs of three applications red that had been right. See `docs/migrating.md`.
- Active Storage: the directory of a worker is beside the storage of the tests, no longer in it, so that a suite which empties that at its end does not take the files of workers that still run. `tmp/storage` becomes `tmp/storage-fast_rspec-…`.
- Workers begin as soon as they are ready, not when the last one has been started, and get the next tests before the last ones are reported.
- `fast_rspec --changed` runs the tests nearest to the change first, and nothing for a Ruby file or Markdown that no test loads or reads. A new file in `test/` no longer runs all of `spec/`.
- PostgreSQL: with hundreds of tables, workers are ready sooner in the second run and later ones.
- The notice that workers share the keys of a Redis server (Dragonfly, users with few rights) names the setting that turns it off, `FAST_RSPEC_DISABLE=redis`.
- A parallel run no longer loads `etc`. A spec that uses `Etc` needs its `require 'etc'`, as on upstream.
- webmock: stubbed responses of several MB, JSON bodies of that size and suites with many stubs take less time.

## [1.1.0] - 2026-12-24

### Security

- Another user of the same machine could have a run overwrite files of yours, through the directory for locks in `/tmp`. It has to be yours alone now, and links in it are not followed. Locks of runs long over are cleared away.

### Added

- `fast_rspec --failed` runs the test classes and top-level groups that failed when they last ran, until they pass.
- `fast_rspec --changed` runs the tests that a change since the last such run can affect, by the content of the files and without git. When in doubt it runs more. For the time while you write code; see `docs/changed.md`.
- `fast_rspec doctor --fix` takes the gems that fast_rspec replaces out of the Gemfile and gemspec, adds ours, and corrects helpers and binstubs. It says each change, never removes a line that you have not committed, and lists the rest.
- `fast_rspec doctor` names lines that require a parallel runner that is to go, files that are kept apart after a clash, and how to begin where there are no tests.
- A debugger in a parallel run says why it has no prompt, and what to run instead. `fast_rspec` explains a missing number after `-n` and a misspelt command.
- `docs/migrating.md`, a guide for moving an existing suite and for going back, and `docs/usage.md` with every setting.

### Fixed

- **Rows in other databases.** Emptying or filling a worker's database could empty, double or change rows in databases that fast_rspec has not made, while the run stayed green. It took one of these: a MERGE, FEDERATED, SPIDER or CONNECT table or an event on MySQL and MariaDB, a trigger there that the user may not see, a foreign table that inherits from a local one or a trigger for `TRUNCATE` on PostgreSQL, or a `TEMP` trigger on SQLite. Where a role may not switch such a trigger off, it takes a schema file now, or the run stops and says so.
- **Matchers that passed where RSpec's fail.** `have_attributes` always passed with a Hash that has a `to_h` of its own, such as `Hashie::Dash`. Matchers read subclasses of Hash and Array as upstream does, and `contain_exactly` finds NaN inside elements.
- **Tests left out on several CI machines.** A Minitest suite divided with `FAST_RSPEC_PARTITION` could lose tests, with every part green, when classes share a name, are reopened in another file or are named after an object. For RSpec, `fast_rspec timings` refuses logs of parts whose plans differ, as they do where examples come from an unsorted loop.
- **Servers and workers that outlive a run.** After `timeout`, `kill` or Ctrl-C, `after(:suite)` hooks and exit handlers of every worker get up to 3 s to run, so a server that a suite starts ends with it. A second Ctrl-C at the wrong moment no longer leaves workers behind.
- A run no longer waits for ever: where a limit on processes leaves no room for the workers (it takes fewer, or none, and says so), for a worker that was killed in the middle of a message, or when a test has stubbed the clock.
- An error raised in a Rails view (`ActionView::Template::Error`) ended a parallel RSpec run without a report. The same goes for any exception that asks another one for its backtrace.
- A failure message in UTF-16 or UTF-32 no longer costs the whole report, a cause raised on the same line as its effect is shown, and formatters in a parallel run see an exception's own `to_s`.
- A suite that reaps child processes in `trap('CLD')` no longer fails although all its tests passed. After a test has closed every open file, results no longer end up in a file that it opens next.
- What `before(:suite)` reports comes before the first group, the example that called `exit` is named, and `fast_rspec -n=4` works.
- After an exception that RSpec lets through, the results of a unit were taken for those of the next.
- database_cleaner: a table that was empty stayed dirty if a DELETE trigger of another one wrote to it. Deletion on PostgreSQL no longer raises with deferred foreign keys, nor truncation for tables with rules or with `pre_count: true`. `url_allowlist` works with several workers.
- webmock: a request with `?a=1&a[b]=2` no longer passes for a stub of `?a=1`. `basic_auth` works with a user alone, a `?` in a fragment begins no query, and `body_chunks` stay away where a response has no body.
- webmock on JRuby: Manticore requests keep a `User-Agent` with commas in one piece, so `allow: :selenium` lets Selenium through.
- vcr: with `re_record_interval` a damaged cassette shows when it is inserted.
- Redis can be used from Ractors in a forked worker, with that worker's keys.
- `fast_rspec doctor` no longer says that `bundle exec rspec` starts upstream's gem when rspec-core is not in the bundle, nor that Rails suites without `parallelize` run one at a time: they run in parallel. It finds helpers of any name and Minitest specs in `spec/`.
- rspec-rails: `have_enqueued_job.with(nil)` and `.with(false)` match as upstream.
- Without Bundler, projects that share a gem directory with fast_rspec and do not use it get the original RSpec, Minitest, WebMock, VCR and SimpleCov again, and `minitest_bisect` works there with Minitest 5.
- `FAST_RSPEC_WORKERS` also holds in a gem that uses Active Support's `parallelize` without Rails.
- Rails' `parallelize`: `FAST_RSPEC_WORKERS=2` and `fast_rspec -n 2` start two workers however few tests there are, as `PARALLEL_WORKERS=2` does.
- On Linux a worker that is killed the moment it starts leaves no empty `fast_rspec-…` file in the temporary directory.

### Changed

- Parallel Rails runs start sooner: only factories of classes that are loaded are compiled ahead, warming up takes a twentieth of the run at most, and PostgreSQL clones are used again where the test database has rows.
- With threads (JRuby, TruffleRuby), spec files that change settings, as `X.configure`, `X[:a] =` or `$x =` do, run alone.
- With nothing but fast_rspec installed and no Bundler, `require 'minitest/autorun'` loads the Minitest that Ruby brings. `ruby -rfast_rspec` gets ours.
- Suites whose tests take less than 120 µs on average run serially by default: dividing them took longer.
- A run that fails in parallel prints a command only where it says more than RSpec's or Minitest's own. A failure that came back alone needs none.
- An empty `FAST_RSPEC_` variable counts as not set, and a wrong value ends the run with one line and exit code 64 in place of a backtrace. `fast_rspec -n` without a number is an error; RSpec's `--next-failure` has its long name there.
- Long test classes start earlier, so a run waits less at its end when the recorded times are off.
- Truncation on PostgreSQL no longer takes a second or more per clean from about 75 tables on. Merging coverage results, `contain_exactly` on large lists, long chains of `and`, `FactoryBot.modify`, vcr's `uri_without_param` and `fast_rspec doctor` in large projects are faster as well.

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
