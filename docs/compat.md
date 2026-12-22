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
| rspec-rails | 8.1.0 | 974 | 11 | 5 | specs that stub a private method of rspec-core (10) or look at the controller class's `view_paths` (1) |
| minitest | 5.27.0 | 446 | 0 | 10 |  |
| minitest | 6.1.0 | 427 | 1 | 4 | `must_verify` is there too: `minitest/autorun` brings our mock under 6 as well |
| factory_bot | 6.7.0 | 785 | 0 | 0 |  |
| faker | 3.8.0 | 2178 | 1 | 0 | a private helper nothing calls |
| vcr | 6.4.1 | 1991 | 7 | 1 | specs that stub VCR's private methods |
| webmock | 3.34.0 | 5646 | 39 | 0 | what WebMock 6 changed (38); a request the suite's own server reset (1) |
| webmock | 6.0.0 | 6722 | 2 | 0 | the wording of a difference inside a list; a spec of the hashdiff gem |
| simplecov | 0.22.0 | 356 | 34 | 0 | what 1.x changed (33); `open("\|cmd")`, which Ruby 4.0 removed (1) |
| simplecov | 1.3.2 | 2591 | 749 | 0 | specs that call, stub or replace private methods and classes (about 640); how branches of a file nothing loads are numbered (42); parts not offered. All 372 examples that run a whole project pass |
| database_cleaner | 2.1 (`23fb7a71`) | 87 | 0 | 0 |  |

Also run against fast_rspec, outside the oracle runner: the demo apps' RSpec and Minitest suites
(Rails 8.1 and plain Ruby, with coverage equal to upstream's), the Rails integration suite on
Rails 8.1 and 7.2, and isolation on real PostgreSQL, MySQL, SQLite and Redis.

## Other projects' suites

On 2026-12-22 the RSpec suites of these projects ran on upstream and on fast_rspec, serially and on
forked workers. The Gemfile or gemspec changed, and some suites required exclusive markings as noted below. Examples, their order, outcomes,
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
| i18n-tasks | `42f1368` | 693 | 0 | same | same once the files that share a directory are `exclusive: true`; 210 failures before |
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
| thor | `e0c1eff` | 997 | 0 | same | same once `spec/actions` is `exclusive: true`; 53 failures before |
| tty-prompt | `2c2c44e` | 494 | 0 | same | same |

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

## Not covered yet

- simplecov 1.x's `simplecov` command, `SimpleCov::Production` and per-test coverage. The settings
  `track_tests` and `production_coverage` print a warning and the suite runs on.
- rspec-rails' cucumber features and smoke tests, which build Rails apps; the Rails integration
  suite stands in for them.
- The oracles on JRuby and TruffleRuby. The unit suite runs there in CI.
