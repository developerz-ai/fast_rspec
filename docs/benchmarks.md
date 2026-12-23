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
