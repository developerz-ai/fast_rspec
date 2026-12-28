# 🏎️ Performance

Claim nothing without numbers in `docs/benchmarks.md`.

| Optimization | Why |
|---|---|
| Preload once, fork | boot is often > 50% of a small run; parallel_tests pays it N times |
| One shared queue in serial order, long units ahead | no idle tail waiting on one slow file, and nothing runs before what a serial run has before it |
| Runtime log | stable plan across runs; timings in the repository do the same for a fresh CI container |
| Template DB clone | seconds → ms per worker vs schema load |
| As many workers as the work is worth, none for tiny runs | a suite is never noticeably slower than serially, and `rspec file:line` stays as fast as stock (agents' inner loop) |
| One message per unit | IPC cost independent of example count |
| What failed runs again alone, five in a row at most | A real failure costs its group once more and one new worker, see [03-runner.md](03-runner.md#a-failure-runs-again-alone) |
| GC before fork | Measured 2026-12-22 (Ruby 4.0.10, 4 workers, busy machine, median of 3). Heap of 800,000 objects, 50 ms of work per worker: without any GC the workers used 1.19 s CPU and 60 MB private memory each; one `GC.start` (95 ms) made that 0.22 s and 7 MB, `Process.warmup` (274 ms) 0.18 s and 4 MB, three `GC.start` with `GC.compact` on top (705 ms) no better. With 1 s of work per worker `warmup` saved 0.5 s CPU over `GC.start`. **`warmup` is out since 2026-12-28**: it compacts the heap, and an extension that keeps an object in a C variable without telling Ruby then has a wrong address. Jekyll's suite, with liquid-c 4.0.1, lost workers to `SIGSEGV` in both parallel runs; `Process.warmup` and one more parse crash without fast_rspec as well. So: one `GC.start` |
| YJIT in workers: left to the user | Measured 2026-12-22 (Ruby 4.0.10, busy machine). Each worker compiles for itself: enabled at boot, a suite of 3 s CPU took 10 s (liquid, 1,094 tests, 8 workers), one of 58 s took 78 s (RuboCop's layout cops, 8 workers). A single process with 92 s of the same kind of work took 76 s. It pays from about half a minute of CPU per worker, at the price of memory in each. `RUBY_YJIT_ENABLE=1` turns it on for parent and workers; Rails apps decide with `config.yjit` |
| GC in workers: Ruby's defaults | Measured 2026-12-21 (Ruby 4.0.10, forked worker, ~600k-object parent heap, 200 units, median of 3, busy machine): deferring major GCs to unit boundaries changed CPU by < 2% (noise) and raised private memory from 46 to 158 MB; disabling GC inside units halved private memory (19 MB) at +3% CPU but lets one long unit grow without bound. Neither earns its complexity |
| GC while spec files load: Ruby's defaults | Measured 2026-12-22 (Ruby 4.0.10, 1 worker, 25 pairs of runs, busy machine), median difference with GC off while loading: 10,000 trivial examples in one file −0.03 s of 0.83 s CPU (faster in 17 of 25 pairs) and +1 MB; 10,000 in 100 files −0.06 s of 1.24 s (16 of 25) and +2 MB; 6,000 fuller examples −0.01 s of 2.19 s (13 of 25, so nothing) and +3 MB. Too little for a heap without a bound while an app loads |
| `fast_rspec` runs a suite in its own process | Measured 2026-12-22 (Ruby 4.0.10, busy machine, least CPU time of 9 runs, without Bundler): one example 383 → 232 ms, one test 296 → 199 ms. With Bundler, and on JRuby, a second process costs more. Two suites are forked from it |
| Options are read without OptionParser | `FastRspec::Switches` takes the definitions made for OptionParser and reads exact names and plain values; whatever else there is (abbreviations, mistakes, `--help`) goes to OptionParser. For one example the options took 43 of 126 ms, loading and all, now 0.3 (paths only) to 11 (a usual `.rspec`). Checked against OptionParser on 37,000 command lines |
| Load on first use | A passing run loads no StringIO, tmpdir, sockets or failure output, and no OptionParser unless its command line needs that. Forked workers get the mocks from the parent rather than each loading them |
| `minitest/spec` loads at once | It registers a class, and the seed shuffles the list of classes: loaded on the first `describe`, a seed would no longer give upstream's order. Costs about 1 ms |

Bench suites: `rake bench` (vs our past self, regression >5% flagged) · `rake bench:vs_stock` (vs `rspec`, `rails test`, parallel_tests, turbo_tests on demo apps). Report wall clock, CPU, peak RSS, per Ruby engine.

## 🪶 Lean engine tricks (why our RSpec/Minitest are faster per example)
| Trick | Upstream today | Ours |
|---|---|---|
| Example = compact struct | `RSpec::Core::Example` + metadata Hash per example (dozens of keys) | struct with fixed fields; metadata Hash built lazily on first `metadata` access |
| Hooks compiled per group at load | resolved per example through hook collections + filters | flat arrays per group, filters pre-applied; zero work per example when no hooks |
| `let` memo | `__memoized` Hash + thread-safe wrapper object | ivar slot per `let` (method defined once), Mutex only under thread pool |
| `expect(x).to eq(y)` | allocates target + matcher + handler each call | fast path for built-ins: no allocation on success; message built only on failure |
| Failure messages / diffs / backtrace filtering | partly eager | 100% lazy, only on failure |
| Descriptions | string-built per example | frozen once at definition |
| Mocks teardown | global space walk | per-example registry of what was touched |
| Reporter notifications | object per event | no events unless a formatter subscribes; progress formatter writes bytes |
| Require cost | ~90 files / 216 ms | single-digit files at boot; matchers, mocks, formatters autoload on first use |
| Minitest assertions | `assert_equal` builds message proc + diff check | message/diff only on failure |

Targets (verified in `docs/benchmarks.md` before any claim): `require` < 20 ms, < 5k allocs; 10k trivial examples serial < 0.5 s (rspec today 2.71 s).

## 🧰 Trick catalog

Every trick ships behind a benchmark. ✅ = default on · ⚙️ = opt-in · 🔜 = planned · 🔬 = research.

### Scheduling
| Trick | Status | Note |
|---|---|---|
| Shared queue | ✅ | a worker gets the next unit when it has answered the last; no static groups |
| Long units ahead of the others | ✅ | one that takes as long as all workers need for the rest; from the runtime log, unknown units by their number of tests |
| Longest-processing-time first (LPT) | ❌ | 4 to 6% shorter in simulations with a log, but breaks suites that only pass in their own order; see [03-runner.md](03-runner.md#order-of-the-units) |
| Split long groups | ✅ | a group or class that takes longer than total/N, by the measured time of its tests; keeps `before(:context)` groups and classes in a fixed order together |
| The next unit before the report | ✅ | a worker that has passed a unit gets the next while the parent still reports the last; one that failed waits, as that may end the run |
| Work for those that are ready while others are forked | ✅ | a fork takes 5 ms of CPU with 75 MB and 15 to 20 ms with 300 MB, so with 8 workers the first waited for 7 of them; measured in [benchmarks.md](../benchmarks.md#until-a-worker-has-its-first-unit) |
| Smaller pieces of long groups | ❌ | simulated 2026-12-27, eight made-up suites, times off by 25%, 8 workers: 1.060 of the least possible with pieces of half a share, 1.051 with an eighth. RSpec and Minitest classes stay in pieces of a half, as each cut is a risk for tests that know each other |
| A worker for the second run, started before the others are done | ❌ | it would save the start of that worker, 0.10 s of the 0.57 s that a second run takes in the Rails demo (2026-12-27, median of 7), and run `before(:suite)` beside tests that may be why the first run failed |
| Several tiny units at a time | ✅ | up to 5 ms of work known to be short waits in the worker, which hides the parent's latency |
| Run last-failed first | ✅ | by the runtime log or `example_status_persistence_file_path`; reported in the usual order |
| Hire workers as the queue proves long | ✅ | the first runs alone until a unit is done or takes 30 ms; see [03-runner.md](03-runner.md#how-many-workers) |
| Serial fallback for tiny runs | ✅ | no fork tax on `rspec file:line`; the log knows how long the suite and the start of a worker take, and has an idea of new files |
| Affinity: same worker for files sharing heavy `before(:context)` | 🔬 | |

### Boot
| Trick | Status | Note |
|---|---|---|
| Compiled code of our files kept in a cache, as bootsnap has it | 🔬 | measured 2026-12-27 on the 114 files that RSpec loads for one example, busy machine: 67 ms to compile, 13 ms to load. Not worth a cache of bytecode in the user's directory so far |
| Preload app once, fork after | ✅ | copy-on-write; boot paid once |
| `GC.start` before fork | ✅ | not `Process.warmup`, see above |
| Eager-load app in parent (CI) / lazy (local) | ✅ | `CI=1` → eager |
| bootsnap honored | ✅ | |
| Warm lazy upstream caches before fork | ✅ | `I18n.backend.eager_load!` (Faker), FactoryBot definitions, Capybara drivers |
| Persistent warm parent (Spring-like server) | 🔬 | `fast_rspec --server` for agent inner loops |

### Data
| Trick | Status | Note |
|---|---|---|
| Template DB + clone per worker | ✅ | schema digest cache; PG `TEMPLATE`, SQLite file copy |
| Transactional tests by default | ✅ | truncation only where needed |
| Unlogged tables / `fsync=off` hints for PG test DB | ⚙️ | documented, not forced |
| Fixtures loaded once per worker | ✅ | Rails fixture cache |
| Factory `build_stubbed` hints | 🔬 | profiler suggests where `create` isn't needed |

### Runtime
| Trick | Status | Note |
|---|---|---|
| Compact results | ✅ | consecutive examples that just passed are one packed string: 3 numbers each, a tenth of the time of as many small arrays |
| Slowest-tests report | ✅ | `--profile`, feeds the runtime log |

### Skipping work
| Trick | Status | Note |
|---|---|---|
| `--failed` / `--next-failure` | ✅ | upstream semantics |
| `--stale` test impact analysis (coverage map → changed files) | 🔬 | ExUnit `--stale`, Crystalball |
| `--partition i/n` for CI | ✅ | balanced by timings in the repository, long groups divided; `auto` takes the numbers of the CI system; see [03-runner.md](03-runner.md#partitions) |

## 🧮 Data structures & algorithms

Hot loops are the parent's dispatch loop and the result path. Pick structures for O(1)/O(log n) there; anything O(n) per message is a bug.

| Concern | Structure / algorithm | Complexity | Why |
|---|---|---|---|
| Dispatch | units in serial order in an array, and sorted by est. duration in another | O(n log n) once, O(log n) per unit | the first that comes after a worker's last; the few long enough to go ahead, no more than there are workers, are at the front of the other |
| Worker readiness | `IO.select` over worker sockets; threads: `Queue` | O(workers) | one syscall wakes on any worker |
| Units on the wire | their index, 4 bytes | O(1) | both sides have the same list |
| Runtime log | flat text file, loaded into a Hash by file and group | O(n) load, O(1) lookup | the last time counts; small differences are ignored, which keeps the file and the order stable |
| Unknown durations | average per test in the same directory, or the nearest above that is known, × number of tests | O(n) once, only in runs with new groups | better than "0" (which sorts slow new files last), and a system test says nothing about a model |
| Ordered output | results wait until everything before them has been reported | O(1) amortized | the output of a serial run |
| Seeding | `seed ⊕ crc32(unit id)` | O(1) | the same random numbers whichever worker runs the unit |
| Sequence offsets (shared-DB mode only) | worker_id × 1_000_000 base | O(1) | disjoint ranges, no coordination |
| Port allocation | base + worker_id, probe-on-bind fallback | O(1) | |
| Test impact map (🔬) | file → bitset of covering tests | O(changed × tests/64) | fast `--stale` lookup |

Rules:
- No allocation per example in the parent's hot loop; reuse buffers.
- Strings frozen and interned; ids are Integers.
- Measure with `stackprof` + `memory_profiler` on the parent before optimizing; record the delta in `docs/benchmarks.md`.
