# ⚙️ Runner

## Architecture pick: Puma-style preload + fork (decided 2026-10-31)
All cores by default. Same playbook as Puma's `preload_app!`:

1. **Boot clean in the parent**: load app + helpers + support files, eager-load (CI), warm lazy caches (I18n, factories, faker tables).
2. **Make memory fork-friendly**: `Process.warmup` (Ruby 3.3+: compacts, promotes) if the workers will run long enough to earn it back, else one `GC.start`; then close DB/Redis/HTTP sockets. What is old and dense stays shared (copy-on-write) across workers.
3. **Fork as many workers as the work is worth**, up to the number of cores; each reconnects and takes its isolation slot.
4. **Workers pull work** until the queue is empty; the parent only dispatches and reports.

No refork from a worker that has run units (Puma's `fork_worker`): what its tests left behind would be in every later worker, and no command could repeat it.

| Alternative | Verdict |
|---|---|
| Ractors | ❌ v1 — user code, ActiveRecord, globals and mutable constants aren't Ractor-shareable; 🔬 later for the pure engine (scheduler, result encoding) |
| Threads (CRuby) | ❌ GVL serializes Ruby; fine only for IO-bound suites |
| Spawn N processes (parallel_tests) | ❌ pays boot N times (decided 2026-12-21: dropped, engines without fork use threads) |
| Threads (JRuby/TruffleRuby) | ✅ no GVL — real parallelism, one warm JIT for every worker; units touching process-global state run alone after the rest; per-thread isolation ([07-isolation.md](07-isolation.md)) |

## Flow
1. **Discover** files (from args, `.rspec`, `test/**/*_test.rb`). No loading yet beyond the helper.
2. **Preload** helper + app once in the parent (bootsnap honored).
3. **Plan** units: the frontend's driver names them (top-level example group, test class) and splits one that takes longer than a worker's share of the run, by the time its tests take. Under Rails' `parallelize`, which deals out single tests, a class the runtime log knows nothing about is split too, into a slice for each worker at most: counting its tests, three that take minutes would be the last thing to start. One that it knows is split into parts of an eighth of a worker's share, so that the workers end at about the same time.
4. **Order**: the one of a serial run, for every worker (below). What failed last time, and what would hold up the end, goes ahead in a worker of its own. The report keeps the order of a serial run.
5. **Fork** workers (threads without fork); each is handed the next unit when it has answered the last (no idle tail). Units the log knows to be short go several at a time, up to 5 ms of work, so a worker need not wait for the parent after each.
6. **Stream** results back (one length-prefixed Marshal message per unit).
7. **Confirm** what failed: those units run again, alone ([below](#a-failure-runs-again-alone)).
8. **Report** in the parent through upstream's reporter/formatters, de-interleaved.
9. **Persist** runtime log, `--only-failures` status file, merged coverage.

## Defaults
| Knob | Default | Override |
|---|---|---|
| workers | at most one per core, by CPU affinity and cgroup quota (v1, v2); fewer if the work is not worth them or the free memory would not hold a copy of the parent for each; 1 inside a worker or a parallel_tests process | `-n N`, `FAST_RSPEC_WORKERS`: exactly N |
| pool | fork (CRuby), thread (JRuby/Truffle) | `FAST_RSPEC_POOL=fork\|thread` |
| small suite | serial when the runtime log says that a second worker would not pay | asking for a worker count (`-n`, `FAST_RSPEC_WORKERS`) forces |
| fail fast | honored across workers (broadcast stop) | `--fail-fast` |
| failures | run again, alone, before they count | `FAST_RSPEC_CONFIRM=0`, `FastRspec.configure { \|c\| c.confirm_failures = false }` |
| part of the suite | all of it | `--partition I/N`, `FAST_RSPEC_PARTITION=I/N` |

## How many workers
`Staffing` decides, `Supervisor` hires. A worker is worth 50 ms of work, and there are no more of them than passing on the results leaves work for (30 µs a test): 10,000 examples of 100 µs get 3 of 8. A run stays serial unless dividing it saves a quarter of a second, after what passing on the results costs and the time it took last time to get the first worker ready (a second or more where each one gets a database). With a complete log all this is known at the start. Without one the first worker starts alone; as soon as a unit is done, or has been running for 30 ms, its pace says what the rest is worth. A worker that boots for longer than that has a database or an app to set up, so all others start at once. Later on nobody is hired who would be ready only when the rest is done.

## Order of the units
**In no worker does a unit run before one that a serial run has before it.** Suites are written, and stay green, in one order: RSpec's default is the order of definition, and there a file that changes something global goes unnoticed as long as those that mind come first. ransack, audited and blueprinter had failures on four workers that took the longest file first and nowhere else; given ransack's files in that order, upstream fails too.

- One queue in serial order; a worker gets the next unit in it.
- A unit goes ahead of the others if it takes as long as all workers together need for what is left, by the runtime log (else by its number of tests): at the end everybody would wait for it. So does what failed last time, to hear of it soon. Its worker gets only later units from then on, so it is given one only if another worker is there for the earlier ones.
- A worker that has come too far for all that is left ends. If enough is left, a new one is forked in its place: it has run nothing yet, so everything comes after that.
- A unit whose worker died comes first in the new worker, followed only by later ones.
- What is tagged `exclusive: true` runs after all others, in a new worker, in serial order. So does what failed beside others in one of the last runs and passed alone.
- Threads share a process, so a unit sees what any thread did before it. There all units start in serial order, and one goes ahead only if that order is random (Minitest, `--order random`): a suite that comes out green for any seed does not mind. In a defined order a long unit at the end is waited for, the last row below.
- What a unit needs from an earlier one can still be in another worker. Such a suite passes with `FAST_RSPEC_WORKERS=1` only: alone, too, the unit lacks it.

What this costs, simulated on the runtime logs of ten real suites, this repository's own among them, and four made-up ones (uniform, one giant file late or last, long tail), with outsized groups split, times that are off by 25% from the log and 0.3 s to fork a worker. Length of the run over the least possible, mean (2026-12-22):

| Policy | 4 workers | 8 workers | 4, no log | 8, no log |
|---|---|---|---|---|
| Longest first, any order | 1.01 | 1.04 | 1.08 | 1.16 |
| **One queue in serial order, long units ahead** | 1.05 | 1.11 | 1.16 | 1.18 |
| The same, nobody replaces a worker that has come too far | 1.07 | 1.14 | 1.16 | 1.28 |
| Shares fixed at the start, longest to the least loaded; ordered stealing | 1.08 | 1.14 | 1.19 | 1.29 |
| Contiguous blocks; ordered stealing | 1.12 | 1.18 | 1.28 | 1.39 |
| Serial order without exceptions | 1.17 | 1.25 | 1.17 | 1.21 |

Blocks keep eight or nine in ten neighbours together, the queue one in three to five. That would help units that need the one before them, and costs most just where nothing is known, on the first run.

## A failure runs again, alone
Some test files share what no isolation can split: a fixed directory in the project, a port, an external service. They are green on upstream and fail beside each other. So a failure in a parallel run is not final. `Verdicts` decides which result counts; both pools report to it.

- When all others are done, each unit that failed runs once more, with nobody beside it, in a worker forked for it (threads: on the calling thread, in a slot booted for it). A new worker has a new copy of the database, runs `before(:suite)` again and has none of what other units left in memory. Threads share one memory, so there only `$VERBOSE`, `$stdout`, `$stderr`, the working directory and the `ENV` variables that existed at the start are put back; what else other units left stays.
- **A test has failed if it failed both times.** One that passed at first may fail in the second run over a file its first run left behind; that is not its fault (rubyzip has such tests). All tests of the unit up to the last that failed run again, in their order, so that a failure that comes from the test before it in the same class comes back (RSpec: the whole unit). Under Rails' `parallelize` only those that failed do: it deals out single tests anyway, and a class of browser tests can take a minute. The runtime log keeps the times of the complete first run.
- That result, and no other, is what formatters, exit status, the `--only-failures` file, JUnit and JSON files see.
- **Nothing is hidden.** The run ends with the name of each unit of which something passed only alone, how it had failed, and the command that repeats what its worker had run. It says so if the second run did not pass but was skipped, or pending. The text has to be true whether the reason is a shared file, the order or chance. Where a formatter for machines writes to stdout it goes to stderr.
- **It learns.** The runtime log marks the group `A3`: for the next 3 complete runs it is exclusive from the start. Each of them that it passes takes one off; then it runs beside others again. If it clashes once more, the mark is `A20`. So a timeout under load costs a few runs in which a large group runs by itself, and a shared directory is met only every now and then. A count, because it depends on nothing but the log, so the same log gives the same queue. A mark for good would, with time, move every flaky file of a large suite to the end, where one runs after the other. Without a `tmp/`, and in a partition, nothing is remembered.
- **Real failures stay cheap.** After five units in a row that failed again the others count as failed without a second run. So they do when the time that went into units that failed again, together with what the next unit is expected to take, comes to more than 3 s and more than a quarter of the run so far: after one quick failure a unit of 6 s has no second run in a short run, though next to nothing has been spent. Expected is what its tests took the first time, only those that would run again; a new worker's start is not in it, so one unit may take more than that. The first always has its turn. One that passes sets both back: then clashes are what this suite has. Units that also failed in the last run have their turn after the others, so that five known failures do not use up the chance of a new one.
- Final at once: a failure in the only worker there has been, after all units before it, as in a serial run; and one of an exclusive unit that was the first in its worker.
- `--fail-fast`: the workers finish what they run and end, the failure is confirmed, and if it was a false alarm new ones go on. The same where a test asks RSpec to quit. A Minitest reporter that ends the run by itself, without an option `fail_fast`, does so when it hears of the failure, after all others.
- A worker that dies, `exit!` in a test, errors in context hooks, a pending example that passes, a `before(:suite)` that only one worker gets through: all are failures of the unit, with a second run.
- Ctrl-C: no second run any more. What is waiting for one is reported as it failed.
- Load errors, errors in `after(:suite)`, serial runs, `--bisect` and the replay of a sequence: as before.

**Order of the report.** RSpec's report waits for a unit that runs again, so that it reads as a serial run does, but no longer than 10 s in all: then the run would look as if it hung. It goes on without the failures and shows them last, their groups once more. What is written at the end (failures, pending, JSON, JUnit) is in serial order either way. The alternative was to confirm a failure as soon as the report comes to it, with all other workers sent home. That shows every result in its place and in time, but is dear where units are long or a worker takes long to start. Wall time with 8 workers, median of 6 runs, tests that sleep (2026-12-22, very busy machine, load 35 to 50, so only the differences mean something):

| Suite | The first result counts | Confirmed at the end | Confirmed at once |
|---|---|---|---|
| 80 groups of 0.2 s, one fails | 7.6 s | 8.1 s | 7.9 s |
| 120 groups, every tenth of 2 s, the others of 0.2 s; one fails | 8.9 s | 9.2 s | 10.3 s |
| 200 groups of 0.2 s, 1 s to start a worker; one fails | 9.4 s | 11.2 s | 13.5 s |
| 300 groups of 0.1 s, all fail | 10.2 s | 13.2 s | 12.7 s |

**What running twice leaves behind.** Files, VCR cassettes that the first run recorded, and rows in databases that the user named (ours are cloned anew) are there in the second run, as they are when somebody repeats a failed run by hand. Coverage adds up both runs, so that hits of a unit that ran twice are higher; to leave out the first would take a look at all counters before and after every unit. Reporters that live beside the tests (Buildkite's collector) see and upload both runs, which is how that service tells a flaky test. Text that a forked Minitest worker, or a thread that a test started, prints appears twice.

## Threads
JRuby and TruffleRuby have no fork, so all workers share one process. What that takes, beyond a slot of their own for mocks, stubs, cassettes and output:

- **What visibly changes the process runs alone, after the threads.** RSpec's driver searches the spec file's text (`Driver::PROCESS_WIDE`): stubs of constants, `ENV[…] =`, `Money.default_currency =`, `$stdout =`, `Dir.chdir`, `Timecop`. That is a guess, there to save second runs. What a helper in another file does it cannot see, and what it misses fails and runs again, alone. A Minitest class shares the process only if it says `parallelize_me!`.
- **One worker at a time replaces what all use.** Stubs of a class, of `any_instance`, a constant, `ENV` or `nil` wait until the example that has replaced any of these is over. Otherwise two of them would restore each other's stub, which then stays for good, and no second run would help. Stubs on other objects do not wait.
- **Our own lazy constants are loaded before threads start** (`Autoloads`): 2 to 4 s of CPU time. While one thread loads a file, TruffleRuby lets others see the half-defined class, and JRuby can lock two threads out for ever: autoloading locks the constant, then the file; requiring the file does it the other way round. CRuby has the second problem too.
- **The project's autoloads cannot be loaded up front**; some gems have hundreds, for other gems that are not installed. On JRuby, when no worker has said anything for a second, `Deadlocks` asks the JVM whether threads are in a deadlock and raises in one of them. Its unit fails and runs again, alone. A gem with four autoloads hung in one of five runs before that (2026-12-22).
- **A fiber belongs to its worker.** Threads that a test starts join the ThreadGroup of their creator, by which `WorkerGroup` knows them. JRuby runs each fiber on a (virtual) thread of its own, in no such group; there it goes by fiber storage, which is inherited. That is all that fibers ask of us, so also suites that use the async gem or external enumerators. Neither engine has Ractors.

## Runtime log
`tmp/fast_rspec/runtime.log`, only in projects that have a `tmp/`. One line per test class or top-level example group: seconds, number of tests, whether any failed and for how many runs it is kept apart, file, name. Groups that take more than 1/64 of the run also list their slow tests. Nothing in it depends on how a group was split.

- Times exclude waiting for a CPU (`/proc/thread-self/schedstat`): on a busy machine every suite would look worth more workers.
- An entry is replaced only if it is off by more than a quarter. So the file, and with it the order of the units, is the same from run to run.
- A run of some tests (`-e`, `file:12`, `-n NAME`) records only that something failed.
- Groups that their file no longer has, and files that are gone, are dropped.
- Written to a temporary file and renamed, on top of what other runs have written meanwhile. Runs that end at the same time do so one after another, by a lock on the directory. Lines that make no sense are skipped.

## Partitions
`fast_rspec --partition 2/5` runs the second of five parts, for CI machines that share a suite; `FAST_RSPEC_PARTITION=2/5` does the same for `rspec`, `rails test` and `rake test`. Test classes and top-level groups stay whole; each is in exactly one part, which runs in serial order. Longest first, each goes to the part that has the least: by the runtime log if there is one, else by the number of tests. Seed and core count do not matter.

- **Every machine needs the same log, or none**: with different ones some tests would run twice and others not at all. So a partitioned run never changes its log. Take one from a full run and give it to all machines.
- Each run prints a checksum of the plan, which has to be the same everywhere.
- A part may be empty (more parts than groups). That is a success, exit code 0, whatever `fail_if_no_examples` says.

## Must-haves
- One-line repro on failure: a command with `FAST_RSPEC_SEQUENCE`, the units that the failing worker had run, in their order. For a confirmed failure that is the unit alone.
- Ctrl-C: the first ends the run as upstream would (RSpec finishes the running examples, Minitest does not) and reports everything that has run; the second kills. Workers begin nothing any more that they were given in advance.
- A SIGINT that a test sends to its own process does what upstream has it do: Minitest's test may rescue the `Interrupt`, and fails if it does not; RSpec ends the run after the example. A worker can tell the two apart as the parent writes `INTERRUPT` on the wire before it passes one on. From a terminal every process gets the signal at once, so the worker waits half a second for that word. Threads cannot tell.
- An exit handler that a test has registered and that raises or calls `exit` with an error, after its worker's last unit: the run fails if upstream's would. RSpec's status is that of the last handler. Minitest's `autorun` has its own handler run last, which sets the status by the tests alone, so there the error is only printed. A worker killed at that point fails the run in both.
- SIGTERM, or an exception in the parent (a formatter's, say): workers get `LEAVE` on their wire and a SIGINT. They cut off what is running, as a signal does, and run `after(:suite)`, their exit hooks and exit handlers: a server that `before(:suite)` has started must not outlive the run. Who is not gone after 3 s is killed, as CI systems kill 5 to 10 s after their SIGTERM. Threads are ended the same way. Workers do not trap SIGTERM: tests send it to themselves.
- For a worker that was killed, by us or anybody else, or that ended with an error, the parent runs the hook `worker_lost`, which removes what the worker can no longer remove.
- Death of a worker → its unit runs once more in a new one, when nobody else needs memory any more (with `FAST_RSPEC_CONFIRM=0` at once), then is reported as an error with the cause if it can be told (SIGKILL: probably memory). Units it had not begun go back to the queue.
- A unit that runs for more than a minute, and twice as long as last time, is named on stderr, with its process id and, on threads, the test. After 4 minutes comes the backtrace, once: it tells a deadlock from a slow machine before a CI job of 10 minutes is over. Neither waits for the report. `Watchman` looks after threads, the calling one included. A forked worker is asked by SIGURG, which processes ignore by default; it is left alone if the suite has a handler for it. Outside of units (while workers boot, or after the last test) nothing is said yet.
- No room for more workers (`ulimit -n`, process limit, memory) → go on with those there are.
- A test may fork, close all files, change directory or trap signals without harm to the others' results.
