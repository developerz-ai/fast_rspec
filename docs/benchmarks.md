# 📊 Benchmarks

Every speed claim in README / llms.txt must point here. Same machine per table; record `ruby -v`, cores, worker count.

## Baselines — upstream (2026-10-31)
Ruby 3.4.7 (+PRISM, YJIT off), x86_64-linux. `require` measured in a fresh process (includes the gem's own dependencies). 10k-example run = one file of 10,000 trivial examples, serial.

| Upstream | LOC | `require` | Allocations | 10k trivial examples |
|---|---|---|---|---|
| rspec-core + -expectations + -mocks (+ -support) 3.13 | ~32.5k | 216 ms | 84k | 2.71 s, 72 MB RSS |
| minitest 6.0.6 | ~5.3k | 92 ms | 48k | 0.45 s, 34 MB RSS |
| webmock 3.34 | ~5.6k | 1291 ms | 381k | — |
| capybara 3.40 | ~26.9k | 553 ms | 171k | — |
| faker 3.8 | ~22.4k + 318 YAML | 428 ms (+ 1016 ms first call) | 121k | — |
| factory_bot 6.6 | ~3.0k | 213 ms | 82k | — |
| vcr 6.4 | ~4.9k | 145 ms | 65k | — |

## fast_rspec against upstream

`bin/rake bench` (`apps/fast-rspec/bench/run.rb`) writes the same generated suites for both and runs
them with upstream's gems and with this checkout. CPU is the whole process tree's.

2026-12-23, median of 5 runs per cell on an idle machine. `ruby 4.0.10 +PRISM`, YJIT off, 8 cores,
rspec-core 3.13.7, minitest 6.1.0.

| Suite | Stack | Wall | CPU | Peak memory |
|---|---|---|---|---|
| RSpec: 5 trivial examples, 1 file | upstream | 0.54 s | 0.53 s | 26 MB |
| | fast_rspec, 1 worker | 0.21 s | 0.20 s | 21 MB |
| | fast_rspec | 0.22 s | 0.22 s | 21 MB |
| RSpec: 10,000 trivial examples, 1 file | upstream | 3.21 s | 3.21 s | 79 MB |
| | fast_rspec, 1 worker | 0.98 s | 0.98 s | 57 MB |
| | fast_rspec | 1.11 s | 1.11 s | 58 MB |
| RSpec: 10,000 trivial examples, 100 files | upstream | 3.02 s | 3.01 s | 76 MB |
| | fast_rspec, 1 worker | 0.95 s | 0.95 s | 37 MB |
| | fast_rspec | 0.99 s | 0.99 s | 38 MB |
| RSpec: 40,000 trivial examples, 2,000 files | upstream | 9.92 s | 9.91 s | 280 MB |
| | fast_rspec, 1 worker | 3.20 s | 3.19 s | 117 MB |
| | fast_rspec | 3.98 s | 3.97 s | 126 MB |
| RSpec: 64 files, 20 examples of 10 ms CPU | upstream | 14.50 s | 14.49 s | 33 MB |
| | fast_rspec, 1 worker | 13.71 s | 13.70 s | 23 MB |
| | fast_rspec | 2.21 s | 13.99 s | 26 MB |
| Minitest: 5 trivial examples, 1 file | upstream | 0.34 s | 0.33 s | 21 MB |
| | fast_rspec, 1 worker | 0.14 s | 0.14 s | 18 MB |
| | fast_rspec | 0.16 s | 0.16 s | 19 MB |
| Minitest: 10,000 trivial examples, 1 file | upstream | 0.60 s | 0.61 s | 41 MB |
| | fast_rspec, 1 worker | 0.47 s | 0.46 s | 40 MB |
| | fast_rspec | 0.51 s | 0.51 s | 40 MB |
| Minitest: 10,000 trivial examples, 100 files | upstream | 0.66 s | 0.65 s | 32 MB |
| | fast_rspec, 1 worker | 0.43 s | 0.42 s | 30 MB |
| | fast_rspec | 0.51 s | 0.50 s | 31 MB |
| Minitest: 40,000 trivial examples, 2,000 files | upstream | 3.53 s | 3.53 s | 86 MB |
| | fast_rspec, 1 worker | 2.13 s | 2.13 s | 80 MB |
| | fast_rspec | 3.34 s | 5.88 s | 81 MB |
| Minitest: 64 files, 20 examples of 10 ms CPU | upstream | 13.65 s | 13.65 s | 24 MB |
| | fast_rspec, 1 worker | 13.97 s | 13.83 s | 20 MB |
| | fast_rspec | 2.17 s | 13.74 s | 23 MB |

- **Where the work is in the tests**, 8 workers took less than a sixth of upstream's time: 6.6× (RSpec) and
  6.3× (Minitest) on 64 files of CPU-bound tests.
- **Where there is almost none**, the gain comes from a leaner framework: RSpec 2.5–3×, Minitest 1.1–2×.
  Workers do not pay there. A run goes by what the last one has measured, so it mostly starts none, but
  near the border it may, and costs more than with `FAST_RSPEC_WORKERS=1` (40,000 trivial examples).

Real suites, same day and machine, median of 3 runs, start of the application included: the demo apps on both
stacks (`demo/*/bin/stacks`).

| Demo app | upstream | fast_rspec |
|---|---|---|
| Rails 8.1, RSpec, 98 examples | 15.6 s | 8.5 s |
| Rails 8.1, Minitest, 98 tests | 10.4 s | 8.3 s |
| Plain Ruby, RSpec, 131 examples | 5.3 s | 2.2 s |
| Plain Ruby, Minitest, 105 tests | 4.7 s | 2.3 s |

Reproduce: `bin/rake bench` (`BENCH_RUNS=N` samples per cell, `BENCH_SUITE=TEXT` for the suites with that
in their title).

## Until a worker has its first unit

The time from the moment a worker is ready until it begins, in the Rails demo app (RSpec, 8 workers), 2026-12-27, Ruby
4.0.10. 1.1.0 and this version in turns, 9 runs each beside other work (load 45 to 60). By the workers' own clocks,
without the time that they waited for a CPU; median and range:

| | 1.1.0 | now |
|---|---|---|
| Mean of the 8 workers | 0.16 s (0.02 to 0.83) | 0.07 s (0.02 to 0.21) |
| The one that waited longest | 0.54 s (0.07 to 1.74) | 0.20 s (0.13 to 0.71) |

1.1.0 forked all workers before it listened to the first. The whole run differs by less than two runs of the same version
do on such a machine.

## What --changed costs

The first run with `--changed` learns which files each group needs, in a process for each. 2026-12-24, 8 cores, Ruby
4.0.10 without YJIT, three alternating rounds beside other work (load 7 to 11). Medians, and the range of the factor:

| Suite | Plain, wall / CPU | First run with `--changed` | Wall | CPU |
|---|---|---|---|---|
| RSpec, 300 files with 20 tests each | 6.3 / 25.1 s | 17.5 / 68.3 s | 2.8 (1.9 to 3.8) | 2.7 (2.6 to 3.3) |
| Minitest, the same | 5.6 / 20.9 s | 12.7 / 49.7 s | 2.5 (2.3 to 2.6) | 2.4 (2.3 to 2.4) |
| Rails demo, RSpec, 14 spec files | 8.6 / 17.7 s | 9.4 / 22.2 s | 1.1 (1.0 to 1.5) | 1.25 (1.2 to 1.8) |

It is a price for each group, not for each test. Later runs, measured once: about 1 s if nothing has changed, and 3.4 s
(RSpec) and 4.2 s (Minitest) for the 6 of 300 files that one changed method affects.

## Whole suites of popular projects

2026-12-28, fast_rspec 1.2.0 (Mastodon: 1.2.1), Ruby 4.0.10, YJIT off, 8 cores, 8 workers, beside little else (load 2 to 6 before each project).
Each project at the commit named, on its own test stack and on a copy that `fast_rspec doctor --fix` has changed, in turns.
Medians of 3 rounds (Discourse (serializers), Mastodon (models): 4; RuboCop, fastlane: 2), after one that does not count: in that one
fast_rspec learns how long the tests take. `bin/try --time NAME` repeats it.
What each project runs, and what it needed: `apps/fast-rspec/test/public/projects.yml`. That the results are the same:
[compat.md](compat.md#public-projects-with-bintry).

| Project | Way | Wall, median (range) | CPU |
|---|---|---|---|
| [RuboCop](https://github.com/rubocop/rubocop) (`4ab736c`), RSpec, 38,846 examples | one process | 709.0 s (694.3 to 723.6) | 772 s |
|  | its own: test-queue | 124.0 s (117.6 to 130.3) | 800 s |
|  | **fast_rspec** | 137.8 s (124.3 to 151.2) | 776 s |
| [Active Record](https://github.com/rails/rails) (`6eac065`), Minitest, 11,370 tests on SQLite | one process | 305.1 s (268.9 to 322.8) | 325 s |
|  | **fast_rspec** | 68.1 s (48.8 to 85.2) | 380 s |
| [fastlane](https://github.com/fastlane/fastlane) (`9da0c9f`), RSpec, 9,709 examples | one process | 245.4 s (245.2 to 245.7) | 256 s |
|  | its own runner | 67.3 s (67.0 to 67.7) | 364 s |
|  | **fast_rspec** | 70.2 s (65.8 to 74.5) | 308 s |
| [Active Admin](https://github.com/activeadmin/activeadmin) (`d2efb40`), RSpec, 1,892 examples | one process | 224.3 s (216.4 to 226.4) | 226 s |
|  | its own: turbo_tests2 | 105.8 s (105.1 to 116.5) | 217 s |
|  | **fast_rspec** | 39.2 s (35.5 to 45.2) | 241 s |
| [Discourse (serializers)](https://github.com/discourse/discourse) (`0251c03`), RSpec, 899 examples | its own: turbo_rspec | 167.2 s (161.5 to 187.2) | 638 s |
|  | **fast_rspec** | 161.6 s (134.6 to 198.1) | 598 s |
| [Mastodon (models)](https://github.com/mastodon/mastodon) (`aa68118`), RSpec, 1,919 examples | its own: flatware | 141.0 s (128.6 to 166.5) | 470 s |
|  | **fast_rspec** | 188.2 s (127.3 to 239.6) | 836 s |
| [Doorkeeper](https://github.com/doorkeeper-gem/doorkeeper) (`a500300`), RSpec, 2,734 examples | one process | 139.9 s (139.0 to 155.3) | 142 s |
|  | **fast_rspec** | 30.0 s (28.9 to 32.6) | 156 s |
| [graphql-ruby](https://github.com/rmosolgo/graphql-ruby) (`9cd4cac`), Minitest, 2,823 tests | one process | 123.6 s (113.3 to 124.2) | 143 s |
|  | its own: parallel_tests | 25.8 s (24.2 to 27.5) | 160 s |
|  | **fast_rspec** | 40.3 s (36.7 to 42.9) | 176 s |
| [Sidekiq](https://github.com/sidekiq/sidekiq) (`db3a06e`), Minitest, 783 tests | one process | 37.8 s (36.2 to 40.5) | 21 s |
|  | **fast_rspec** | 19.8 s (18.3 to 20.4) | 30 s |
| [Sequel](https://github.com/jeremyevans/sequel) (`51afb41`), Minitest, 8,179 tests | one process | 33.8 s (33.7 to 36.2) | 25 s |
|  | **fast_rspec** | 18.7 s (16.8 to 18.7) | 36 s |
| [Grape](https://github.com/ruby-grape/grape) (`644c010`), RSpec, 3,849 examples | one process | 32.5 s (32.4 to 33.6) | 33 s |
|  | **fast_rspec** | 10.2 s (9.9 to 13.5) | 45 s |
| [Liquid](https://github.com/Shopify/liquid) (`7e1eba2`), Minitest, 5,751 tests | one process | 12.8 s (12.2 to 13.9) | 13 s |
|  | **fast_rspec** | 10.7 s (10.3 to 13.3) | 20 s |

- **Against one process** the suites that take minutes gain most. Liquid's is over in 13 s, much of which is starting Ruby six
  times: little to gain there.
- **Against the parallel runner that a project has already**, it depends. Active Admin's `turbo_tests2` starts eight times the
  Rails app, which fast_rspec does once. graphql-ruby's `parallel_tests` is ahead of us: five of its groups go by the clock,
  failed beside others once, and now run alone at the end. `fast_rspec report` says so, and that it costs 8.7 s.
- RuboCop's runner is built on test-queue, whose workers fetch their work as ours do. It is a tenth ahead of us, and both
  vary by more than that from one round to the next.
- **Discourse** is measured with `spec/serializers`, its own runner against ours: about equal. `bin/try` compares the results of a
  larger part, which takes from a quarter to three quarters of an hour.
- **Mastodon** is measured with `spec/models`, its own runner against ours, and flatware is ahead. That comes from one line in a
  spec file, `ActiveRecord.verbose_query_logs = true` in `status/fetch_replies_concern_spec.rb`: from then on Rails looks up
  which line of code each query comes from. It counts for every test of a process that has loaded the file. With `rspec` and
  with ours that is all of them, as workers are forked after loading, and with flatware, whose workers load only their own
  files, one worker's. Without the line both are about level: 177 s (85 to 192) against 144 s (122 to 190), four rounds.
- **On JRuby a short suite gains nothing.** [Hashie](https://github.com/hashie/hashie) (`02ddf74`), RSpec, 1,430 examples, as its
  CI runs them: `rake spec` with coverage, JRuby 10.1.3 with `--debug`, four cores, five rounds in turns, 2026-12-28. Its own
  stack takes 137 s (102 to 161), ours 151 s (127 to 206), and ours with [one line in the Rakefile](migrating.md#a-gem-with-a-gemspec),
  which saves a start of the JVM, 145 s (116 to 180); in CPU 406, 460 and 420 s. One spec file starts the JVM four times, one
  after the other, and takes longer than all others together. The threads have nothing to divide there.
- **How sure this is:** the machine is a virtual server, and its cores are not equally fast all day. In two runs of one and the same
  command, that larger part of Discourse on its own runner, the second took 2.6 times the CPU of the first. So all ways take
  turns, the range stands beside the median, and a difference that is smaller than the range says nothing.
- **CPU** is a little more than in one process: starting workers, and eight busy cores, each of which is slower than one alone.

## Our own public projects

2026-12-23, each project's own suite on its own test stack and on fast_rspec, in turns on the same machine:
`ruby 4.0.10`, 8 cores, 8 workers. The same tests with the same results on all, compared by name. Median of 3
rounds, after one that does not count; 7 rounds for the two parallel ways on PostgreSQL.

| Project | Test stack | Wall |
|---|---|---|
| [magik](https://github.com/developerz-ai/magik) (`9a6740a`), Minitest, 465 tests | one process | 45.7 s |
| | fast_rspec | 18.6 s |
| [ruby2html](https://github.com/sebyx07/ruby2html) (`cefd960`), RSpec, 2,244 examples | one process | 178.5 s |
| | its own gate: four `rspec` at once | 54.8 s |
| | fast_rspec | 33.2 s |
| [better_structure_sql](https://github.com/sebyx07/better_structure_sql) (`a75cc38`), RSpec, 1,956 examples, SQLite | one process | 106.0 s |
| | its own parallel runner | 34.8 s |
| | fast_rspec | 22.8 s |
| the same on PostgreSQL | one process | 328.4 s |
| | its own parallel runner | 61.6 s |
| | fast_rspec | 67.5 s |
| [wurk](https://github.com/developerz-ai/wurk) (`75cc22e`), Minitest, 8,050 tests with coverage, 4 workers, 2 rounds | its own parallel runner | 660 and 710 s |
| | fast_rspec | 644 and 654 s |

- **Against one process** these suites took between a fifth and two fifths of the time, on 8 cores.
- **Against a parallel runner made for the project** it is 1.5× and 1.7× as fast in two cases. On PostgreSQL that runner
  is ahead by a tenth, and both vary: 59 to 76 s, and 65 to 92 s with fast_rspec.
  And wurk, which already ran in parallel with its slowest files balanced by hand, gains about 5 %: less than its own
  two rounds differ by.
- fast_rspec and the runner of better_structure_sql knew from earlier runs how long the tests take. A first run, or one
  in CI that has not cached `tmp/fast_rspec`, can take longer.
