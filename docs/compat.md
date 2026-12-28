# Compat status

Each library's own test suite, at a pinned upstream commit, runs against fast_rspec with
`bin/rake test:oracles` (`ORACLE=<name>` for one). Upstream's library is taken off the load path;
a suite that still loads any of it counts as `blocked`, not as a pass. Every remaining failure is
explained in [`idea/parity-divergences.md`](idea/parity-divergences.md). How the runner works:
[`idea/09-compat-oracles.md`](idea/09-compat-oracles.md).

CI runs the suites whose implementation a change touches. Falling below the pass count in
`apps/fast-rspec/test/oracles/<name>/.floor` fails the change.

## Latest run

2026-12-22, Ruby 4.0.10 on x86_64-linux. Skips are upstream's own: platform and
Ruby version guards, and examples that run in a child process.
WebMock's suites ran with the status service CI starts for them; without it some 160 more fail.

| Suite | Version | Pass | Fail | Skip | Failures are |
|---|---|---|---|---|---|
| rspec-core | 3.13.7 | 2240 | 0 | 19 |  |
| rspec-expectations | 3.13.6 | 2439 | 0 | 17 |  |
| rspec-mocks | 3.13.9 | 1850 | 0 | 11 |  |
| rspec-rails | 8.1.2 | 991 | 11 | 1 | specs that stub a private method of rspec-core (10) or look at the controller class's `view_paths` (1). Run as a project that [asks for the Rails executor](migrating.md#rspec-rails-811-and-the-rails-executor) |
| minitest | 5.27.0 | 446 | 0 | 10 |  |
| minitest | 6.1.0 | 427 | 1 | 4 | `must_verify` is there too: `minitest/autorun` brings our mock under 6 as well |
| factory_bot | 6.7.0 | 785 | 0 | 0 |  |
| faker | 3.8.0 | 2178 | 1 | 0 | a private helper nothing calls |
| vcr | 6.4.1 | 1991 | 7 | 1 | specs that stub VCR's private methods |
| webmock | 3.34.0 | 5647 | 38 | 0 | what WebMock 6 changed |
| webmock | 6.0.0 | 6723 | 1 | 0 | a spec of the hashdiff gem |
| simplecov | 0.22.0 | 357 | 33 | 0 | each of them is [accounted for](idea/parity-divergences.md#the-33-failures-of-simplecov-022s-suite); 31 fail on simplecov 1.3.2 too |
| simplecov | 1.3.2 | 3134 | 924 | 0 | each has [a reason](idea/parity-divergences.md#the-924-failures-of-simplecov-132s-suite); 786 are about parts that upstream marks private or uses only itself. All 372 examples that run a whole project pass |
| database_cleaner | 2.1 (`23fb7a71`) | 87 | 0 | 0 |  |

Also run against fast_rspec, outside the oracle runner: the demo apps' RSpec and Minitest suites
(Rails 8.1 and plain Ruby, with coverage equal to upstream's), the Rails integration suite on
Rails 8.1 and 7.2, and isolation on real PostgreSQL, MySQL, SQLite and Redis.

## JRuby and TruffleRuby

2026-12-22 (with a star: 2026-12-27), JRuby 10.1.3.1 and TruffleRuby 34.0.1 on x86_64-linux, each suite on upstream's library
and on ours on the same Ruby. Some of upstream's specs fail there on upstream's own code, so only the last column is about us.
Where upstream's side did not run, our failures were compared with ours on CRuby.

| Suite | Engine | Upstream: pass / fail / skip | Ours | Failing on ours only |
|---|---|---|---|---|
| minitest 5.27.0 | JRuby | 439 / 4 / 13 | 439 / 4 / 13 | 0 |
| | TruffleRuby | 438 / 5 / 13 | 438 / 5 / 13 | 0 |
| rspec-expectations | JRuby | 2431 / 5 / 5 | 2431 / 5 / 5 | 0 |
| | TruffleRuby | 2405 / 6 / 4 | 2406 / 5 / 4 | 0 |
| rspec-mocks | JRuby | 1832 / 0 / 15 | 1832 / 0 / 15 | 0 |
| | TruffleRuby | 1834 / 0 / 13 | 1834 / 0 / 13 | 0 |
| rspec-core | JRuby | 2190 / 10 / 59 | 2188 / 12 / 59 | 3: they expect `--bisect` to call `Open3.popen3` there; ours calls `capture2e`, and `--bisect` works |
| | TruffleRuby | 2182 / 10 / 67 | 2186 / 6 / 67 | 0 |
| vcr 6.4.1 | JRuby | 1192 / 0 / 1 | 1185 / 7 / 1 | 7, the same as on CRuby |
| | TruffleRuby* | did not run | 1186 / 7 / 1 | 7, the same as on CRuby |
| faker 3.8.0 | JRuby | 2178 / 1 / 0 | 2177 / 2 / 0 | 1: a private helper that nothing calls |
| | TruffleRuby* | did not run | 2178 / 1 / 0 | 1, the same |
| database_cleaner 2.1 | JRuby | 87 / 0 / 0 | 87 / 0 / 0 | 0 |
| | TruffleRuby* | did not run | 87 / 0 / 0 | 0 |
| factory_bot 6.7.0 | JRuby* | 779 / 6 / 0 | 785 / 0 / 0 | 0 |
| | TruffleRuby* | did not run | 784 / 0 / 0 | 0 |
| webmock 3.34.0 | JRuby* | 2191 / 2 / 0 | 2179 / 14 / 0 | 14, as on CRuby what WebMock 6 changed |
| | TruffleRuby* | did not run | 2507 / 33 / 0 | 32, the same as on CRuby. One more is TruffleRuby's own: `force_encoding('UTF-16LE')` raises for an odd number of bytes |
| simplecov 0.22.0 | JRuby* | 380 / 8 / 0 | 357 / 33 / 0 | none that is not on CRuby's [list](idea/parity-divergences.md#the-33-failures-of-simplecov-022s-suite) |
| | TruffleRuby* | did not run | 356 / 31 / 0 | the same. On TruffleRuby 40.1 one more, as there and in Ruby 4.0 `open` starts no commands |
| simplecov 1.3.2, without the specs that start projects | JRuby* | did not run | 2239 / 728 / 0 | 2 that pass on CRuby: a `def` in a branch that is folded away, as after `if false`, counts as a method |
| rspec-rails 8.1.0, Rails 7.2 | JRuby* | 969 / 1 / 20 | 970 / 1 / 20 | 1, on CRuby's list too: the controller class's `view_paths` |

JRuby's database adapter stands still at Rails 7.2, so factory_bot and rspec-rails run with that there. The suites of webmock and vcr
leave out clients with a C extension on both engines; they crash TruffleRuby.

`RBENV_VERSION=jruby-10.1.3.1 bin/rake test:oracles ORACLE=minitest` runs a suite there, after `bin/setup` with the same
variable. Each engine has a floor of its own, `.floor.jruby` and `.floor.truffleruby`; the monthly canary runs those that have one.

On JRuby three more of rspec-core's specs, about "a named (rather than anonymous) module", fail on both if they come after one
with a syntax error in its spec file: that makes JRuby load prism, which adds a module without a name to every object.

rspec-core's suite does not load on TruffleRuby as it is: its helper turns on a warning category that this Ruby does not
know. For both runs a file loaded before it ignores that.

These gems' suites ran there too, on upstream and on ours with one worker and with four threads, the same seed, outcomes
compared one by one:

| Suite | Engine | Tests | One worker | Four threads |
|---|---|---|---|---|
| money, tty-prompt | JRuby | 514, 494 | same | same, also with `FAST_RSPEC_CONFIRM=0` |
| hanami-utils | JRuby | 623 | same but for two that depend on which of them runs first | as with one worker; 13 failures with `FAST_RSPEC_CONFIRM=0` |
| rack, i18n (Minitest) | JRuby | 1309, 1607 | same | same |
| connection_pool (Minitest) | JRuby | 87 | same | same but for one by timing, which fails on upstream |
| money, jwt, tty-prompt, hanami-utils, thor, httparty, mail | TruffleRuby | 514 to 1837 | same number of failures | same number of failures; up to 23 with `FAST_RSPEC_CONFIRM=0` |
| gitlab | TruffleRuby | 1368 | same 7 failures | same 7 failures |

## Public projects, with `bin/try`

2026-12-28, candidates of 1.2.0, Ruby 4.0.10. `bin/try NAME` runs a project's suite as its own CI does, on upstream and on a copy
that was switched as the README says. It compares each test's outcome and message, once with one worker and twice in parallel, all
with the same seed. The commits, and what a project needs to run here, are in `apps/fast-rspec/test/public/projects.yml`.

| Suite | Commit | Tests | Failing on both | Serial | Parallel |
|---|---|---|---|---|---|
| rubocop | `4ab736c` | 38846 | 0 | same | same |
| fastlane | `9da0c9f` | 9709 | 0 | same but for one that fails with WebMock 6 as well; `APP_ENV=test`, [see webmock](idea/parity-divergences.md#simplecov-022-and-webmock-3) | the same |
| sequel, core, model and plugins (Minitest) | `51afb41` | 8179 | 0 | same | same |
| liquid (Minitest) | `7e1eba2` | 5751 | 0 | same | same |
| grape | `644c010` | 3849 | 0 | same | same |
| asciidoctor (Minitest) | `03279a5` | 2939 | 0 | same | same |
| graphql-ruby (Minitest) | `9cd4cac` | 2823 | 6 to 10, by timing | same but for one by timing | the same |
| capybara | `d9ae2d5` | 2374 | 0 | same | same |
| puma (Minitest) | `64269db` | 1515 | 0 | same | same |
| rouge (Minitest) | `8f70612` | 1324 | 0 | same | same |
| rack (Minitest) | `9ea4721` | 1310 | 0 | same | same |
| faraday | `fcbc85f` | 1244 | 0 | same | same |
| sinatra (Minitest) | `2e3f791` | 1118 | 7 | same | same |
| thor | `e0c1eff` | 997 | 0 | same | same, with `exclusive: true` on the files that [share a directory](#two-suites-that-share-a-directory) |
| sidekiq (Minitest) | `db3a06e` | 783 | 1 | same but for one by timing | same |
| jekyll (Minitest) | `97c3bdc` | 966 | 96: two start Node.js, which did not run in the trial's own `HOME` here, and 94 follow from a file that these leave behind | same but for the order of keys in one message | only the two fail |

### Rails applications

The same day, in the same way, with PostgreSQL and Redis in containers. They ran once in parallel, and serially only where it says so.

| Suite | Commit | Tests | Failing on both | Different |
|---|---|---|---|---|
| activerecord on SQLite (Minitest) | `6eac065` | 11370 | 0 | 2 in each of three parallel runs, none serially: they test `ActiveRecord::TestDatabases`, which does nothing in our workers |
| activerecord on PostgreSQL 17, 1 | `6eac065` | 1922 | 1: an old `pg_dump` | 3: `ForeignTableTest` looks for the second database by the name in the configuration, which in a worker is not the one it uses |
| mastodon | `aa68118` | 8006 | 9: ports, OpenSSL and file modes of this machine | 2 by the clock, which fail on upstream as well with a quarter of a CPU |
| discourse, 2 | `0251c03` | 2044 | 2: libvips is too old here | none |
| doorkeeper | `a500300` | 2734 | 0 | none, also serially; three times in parallel |
| lobsters | `af5497b` | 1090 | 1: the build of SQLite on this machine | none, also serially; four times in parallel |
| devise (Minitest) | `05811fb` | 878 | 0 | none, also serially; three times in parallel |
| activeadmin, without the system specs | `d2efb40` | 1892 | 0 | none, also serially; three times in parallel |
| solidus, 3 | `1b847ce` | 853 | 0 | none |
| solidus, its API | `1b847ce` | 753 | 0 | none, also serially; three times in parallel |

1. The files about the adapter, transactions, fixtures, the schema, the connection pool and `insert_all`.
2. Models, serializers, mailers, helpers, multisite and integrity: 88 files, without plugins.
3. Of its core the lib, helpers, subscribers, jobs, mailers and translations.

## Other projects' suites

On 2026-12-22 the RSpec suites of these projects ran on upstream and on fast_rspec, serially and on
forked workers. Only the gems in the Gemfile or gemspec changed. Examples, their order, outcomes,
messages, and progress, documentation and JSON output were compared one by one, with the same seed.
"Same" leaves out what differs between any two runs, such as object ids, and WebMock's own lines in
backtraces, which ours hides. Failures are the project's own, on this machine with Ruby 4.0.10.

| Suite | Commit | Examples | Failing on both | Serial | Parallel |
|---|---|---|---|---|---|
| aruba | `287a779` | 436 | 0 | same | same |
| dry-types | `2a4f7f1` | 1272 | 0 | same | same |
| dry-validation | `9db360e` | 228 | 0 | same | same |
| hanami-utils | `dd4dd91` | 623 | 1 | same | same |
| httparty | `ba2d808` | 1068 | 0 | same | same |
| i18n-tasks | `42f1368` | 693 | 0 | same | unmodified: no failures. Same with the files that share a directory `exclusive: true` ([below](#two-suites-that-share-a-directory)) |
| jwt | `3b90423` | 1359 | 0 | same | same |
| mail | `d645d7b` | 1837 | 0 | same | same |
| monetize | `1ed31b1` | 354 | 0 | same | same |
| money | `7da2765` | 514 | 0 | same | same |
| octokit | `6d02a4b` | 964 | 1, by timing | same | same but for that one |
| omniauth | `67f5604` | 587 | 0 | same | same |
| pry | `cc86253` | 1460 | 0 | same | same but for one that allows a child process one second |
| reek | `2255842` | 1252 | 1, by timing | same | same |
| restforce | `9020216` | 460 | 120 | same | same, but one description comes from a matcher the example before it left behind |
| rspec-collection_matchers | `2ec6325` | 72 | 0 | same | same |
| rspec-its | `8fa34ce` | 65 | 0 | same | same |
| rspec-parameterized | `5caa77b` | 113 | 0 | same | same |
| rubocop-ast | `e7f9ec9` | 2914 | 2 | same | same |
| rubocop-rspec | `2f7b251` | 2559, without the one file that needs yard | 0 | same | same |
| thor | `e0c1eff` | 997 | 0 | same | unmodified: **fails in some runs**. Same with `spec/actions` `exclusive: true` ([below](#two-suites-that-share-a-directory)) |
| tty-prompt | `2c2c44e` | 494 | 0 | same | same |

Five more on 2026-12-24, with fast_rspec 1.0.2, each serially and three times in parallel. JSON, progress and
documentation output were compared, and coverage where the suite measures it:

| Suite | Commit | Examples | Failing on both | Serial | Parallel |
|---|---|---|---|---|---|
| cancancan | `021b13c` | 716 | 0 | same | same |
| dry-schema | `edd31b2` | 3273 | 0 | same | same |
| grape | `4c48fb3` | 3747, without the integration files that its CI leaves out | 0 | same | same |
| hashie | `ae8a731` | 1117, without `spec/integration` | 0 | same | same |
| pundit | `2d665d6` | 155 | 0 | same | same |

With every expectation turned around they fail 9,489 examples on both. One message differed, which led to the repair of
matchers that are given a Hash with a `to_h` of its own.

### Two suites that share a directory

Spec files of i18n-tasks and thor write to one fixed directory, so they fail beside each other. "Same" in their rows is
for a copy with `exclusive: true` on those files. As they are, with nothing but the Gemfile changed, they ran twelve
times each from a clean checkout, six of them with two more runs after it (4 workers, code of `e024319`, only counts
compared):

| Suite | First run, no runtime log | Second and third run | With `FAST_RSPEC_CONFIRM=0` |
|---|---|---|---|
| i18n-tasks | 12 of 12 without a failure; 27 to 36 groups failed at first and passed alone | 12 of 12 without a failure; 0 to 5 groups | 128 to 163 failures |
| thor | 8 of 12 without a failure; 4 to 6 groups failed at first and passed alone | 4 of 12, after the first runs without a failure; no groups | 39 to 52 failures |

In thor's other 4 first runs 1 to 61 examples failed for good. Its `link_file` specs put a symlink to a fixture of the
repository into the shared directory. If another file writes to that path at this moment, it empties the fixture
(`spec/fixtures/command.thor` or `spec/fixtures/doc/README`), and every run fails until Git restores it. So thor needs
`exclusive: true`.

Three more depend on something else than their code, so their runs are not equal:

- faraday (`06fb85c`, 1357 examples) has no network here. The same 130 fail serially on both. In
  parallel 14 of those pass, as they do on upstream when their file runs alone.
- mustermann (`7e7440f`, 4315): two examples compare object ids and depend on the garbage collector.
  Upstream failed one of them, ours none serially and the other in parallel.
- concurrent-ruby (`aa56313`, 2747) measures time, on a busy machine: 7 failures on upstream, 4
  serially and 1 in parallel on ours.

With every expectation turned around, so that what passes fails, aruba, concurrent-ruby, httparty,
i18n-tasks, jwt, mail, monetize, money, pry, restforce, the three `rspec-*` suites and tty-prompt
printed the same 11,000 failures on both.

## Other projects' Minitest suites

2026-12-24, fast_rspec 1.0.2, Ruby 4.0.10, one seed, compared test by test: class, name, result and message. Three runs
in parallel each. "Same" leaves out tests that measure time.

| Suite | Tests | Failing on both | Serial | Parallel |
|---|---|---|---|---|
| activerecord 8.1.4.1, SQLite | 9434 | 1 | same | same but for two that look at `ActiveRecord::TestDatabases`, which does nothing in our workers |
| activesupport 8.1.4.1 | 5818 | 53: time zones, no memcached | same | stays serial, as on upstream: one class says `parallelize(workers: 1)` |
| actionpack 8.1.4.1 | 4138 | 2 | same | same |
| activemodel 8.1.4.1 | 1100 | 0 | same | same |
| sequel 5.111.1, core and model | 3996 | 0 | same | **stopped before its first test** |
| roda 3.111.0 | 2050 | 2 | same | same; an assets test clashed once and passed alone |
| devise 5.0.4 | 878 | 0 | same | same |
| sidekiq 8.1.8 | 776 | 1 | same | one that uses Redis in a Ractor **failed** |
| mocha 3.1.0 | 914 | 0 | same | same |
| minitest-reporters 1.8.0 | 33 | 0 | same | same |

What stopped sequel and failed in sidekiq is repaired: they are [in the table of 2026-12-28](#public-projects-with-bintry).

## Not covered yet

- Eleven of simplecov 1.x's commands, among them `simplecov run`, `status` and `tests` ([the list](usage.md#what-the-tests-do-not-cover)), `SimpleCov::Production` and per-test coverage. The settings
  `track_tests` and `production_coverage` print a warning and the suite runs on.
- rspec-rails' cucumber features and smoke tests, which build Rails apps; the Rails integration
  suite stands in for them.
- On JRuby and TruffleRuby the suite of webmock 6 and the specs of simplecov 1.x that start projects, on TruffleRuby all of simplecov 1.x and
  rspec-rails' suite, and Rails on both but for rspec-rails' suite on JRuby. CI runs only the unit suite there, and the monthly canary the suites that have a floor.
- On TruffleRuby `Coverage` counts lines only, so there is no branch and method coverage.
- Rails on TruffleRuby. While one thread autoloads a class, others see it half-defined. So tests that are the first to
  use Active Record, at the same moment, can fail with `wrong number of arguments`, and pass when they run again. The
  same happens without fast_rspec, to plain threads with Active Record 8.1 on TruffleRuby 34.0.1. Loading everything
  before the tests avoids it: `config.eager_load = true` in `config/environments/test.rb`, or `ActiveRecord.eager_load!`.
