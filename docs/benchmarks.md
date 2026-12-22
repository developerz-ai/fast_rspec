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

2026-12-21, one run per cell on a machine that was busy with other work, so treat differences
under ~20% as noise. `ruby 4.0.10 +PRISM`, YJIT off, 8 cores, rspec-core 3.13.7, minitest 6.1.0.
To be repeated on an idle machine before any claim leans on it.

| Suite | Stack | Wall | CPU | Peak memory |
|---|---|---|---|---|
| RSpec: 10,000 trivial examples, 1 file | upstream | 3.31 s | 3.30 s | 82 MB |
| | fast_rspec, 1 worker | 1.22 s | 1.22 s | 59 MB |
| | fast_rspec | 1.09 s | 1.08 s | 60 MB |
| RSpec: 10,000 trivial examples, 100 files | upstream | 3.79 s | 3.78 s | 75 MB |
| | fast_rspec, 1 worker | 1.33 s | 1.33 s | 40 MB |
| | fast_rspec | 1.53 s | 2.76 s | 42 MB |
| RSpec: 64 files, 20 examples of 10 ms CPU | upstream | 15.04 s | 15.02 s | 33 MB |
| | fast_rspec, 1 worker | 14.91 s | 14.87 s | 24 MB |
| | fast_rspec | 3.53 s | 17.82 s | 26 MB |
| Minitest: 10,000 trivial examples, 1 file | upstream | 0.66 s | 0.67 s | 41 MB |
| | fast_rspec, 1 worker | 0.70 s | 0.49 s | 40 MB |
| | fast_rspec | 0.58 s | 1.09 s | 40 MB |
| Minitest: 10,000 trivial examples, 100 files | upstream | 0.91 s | 0.90 s | 32 MB |
| | fast_rspec, 1 worker | 0.47 s | 0.46 s | 29 MB |
| | fast_rspec | 0.51 s | 0.50 s | 30 MB |
| Minitest: 64 files, 20 examples of 10 ms CPU | upstream | 14.14 s | 14.04 s | 23 MB |
| | fast_rspec, 1 worker | 13.73 s | 13.71 s | 20 MB |
| | fast_rspec | 3.38 s | 16.19 s | 21 MB |

Where the work is in the tests, 8 workers took about a quarter of the time (CPU-bound rows:
4.0–4.2×, on a machine busy with other work). Where there is almost none, the gain comes from a leaner framework, and starting workers can cost more
than it saves (RSpec, 100 trivial files).

Real suites, same day and machine: the demo apps on both stacks (`demo/*/bin/stacks`): Rails
RSpec 20.2 s → 9.8 s, Rails Minitest 13.7 s → 8.8 s; this repository's own unit suite 222 s on
its old serial harness → about 50 s on fast_rspec.

Reproduce: `cd apps/fast-rspec && bundle exec rake bench` (`BENCH_RUNS=N` samples per cell).
