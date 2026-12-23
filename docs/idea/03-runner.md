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
| small suite | serial when the runtime log says, of its tests or their neighbours, that a second worker would not pay; tests in a directory that is new to it count with a second each | asking for a worker count (`-n`, `FAST_RSPEC_WORKERS`) forces |
| fail fast | honored across workers (broadcast stop) | `--fail-fast` |
| failures | run again, alone, before they count | `FAST_RSPEC_CONFIRM=0`, `FastRspec.configure { \|c\| c.confirm_failures = false }` |
| part of the suite | all of it | `--partition I/N`, `FAST_RSPEC_PARTITION=I/N`; `auto` for the number of the CI job |

## How many workers
`Staffing` decides, `Supervisor` hires. A worker is worth 50 ms of work, and there are no more of them than passing on the results leaves work for (30 µs a test): 10,000 examples of 100 µs get 3 of 8. A run stays serial unless dividing it saves a quarter of a second, or as long as it took last time to get the first worker ready if that is more (a second where each one gets a database), after that time itself and what passing on the results costs. With a complete log all this is known at the start. Without one the first worker starts alone; as soon as a unit is done, or has been running for 30 ms, its pace says what the rest is worth. A worker that boots for longer than that has a database or an app to set up, so all others start at once. Later on nobody is hired who would be ready only when the rest is done.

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
- **A test has failed if it failed both times.** One that passed at first may fail in the second run over a file its first run left behind; that is not its fault (rubyzip has such tests). What the second run did not come to, because such a failure ended it under `--fail-fast` or by a hook of the suite, keeps its first result. If a class runs a test several times and records each time, the test has failed if one of its results is a failure, and all results come from one run. All tests of the unit up to the last that failed run again, in their order, so that a failure that comes from the test before it in the same class comes back (RSpec: the whole unit). Under Rails' `parallelize` only those that failed do: it deals out single tests anyway, and a class of browser tests can take a minute. The runtime log keeps the times of the complete first run.
- That result, and no other, is what formatters, exit status, the `--only-failures` file, JUnit and JSON files see.
- **Nothing is hidden.** The run ends with the name of each unit of which something passed only alone, how it had failed, and the command that repeats what its worker had run. It says so if the second run did not pass but was skipped, or pending. The text has to be true whether the reason is a shared file, the order or chance. Where a formatter for machines writes to stdout it goes to stderr.
- **It learns.** The runtime log marks the group `A3`: for the next 3 complete runs it is exclusive from the start. Each of them that it passes takes one off; then it runs beside others again. If it clashes once more, the mark is `A20`. So a timeout under load costs a few runs in which a large group runs by itself, and a shared directory is met only every now and then. A count, because it depends on nothing but the log, so the same log gives the same queue. A mark for good would, with time, move every flaky file of a large suite to the end, where one runs after the other. Where there is no log, and in a partition, nothing is remembered.
- **Real failures stay cheap.** After five units in a row that failed again the others count as failed without a second run. So they do when the time that went into units that failed again, together with what the next unit is expected to take, comes to more than 3 s and more than a quarter of the run so far: after one quick failure a unit of 6 s has no second run in a short run, though next to nothing has been spent. Expected is what its tests took the first time, only those that would run again; a new worker's start is not in it, so one unit may take more than that. The first always has its turn. One that passes sets both back: then clashes are what this suite has. Units that take more than 3 s have their turn after the others, or a single slow failure would use up the time of many quick ones; and those that also failed in the last run come after all, so that five known failures do not use up the chance of a new one.
- Final at once: a failure in the only worker there has been, after all units before it, as in a serial run; and one of an exclusive unit that was the first in its worker.
- `--fail-fast`: the workers finish what they run and end, the failure is confirmed, and if it was a false alarm new ones go on. The same where a test asks RSpec to quit. A Minitest reporter that ends the run by itself, without an option `fail_fast`, does so when it hears of the failure, after all others.
- A worker that dies, `exit!` in a test, errors in context hooks, a pending example that passes: all are failures of the unit, with a second run.
- A worker in which `before(:suite)` fails takes no units. The others do its share, no more workers are started, and the run mentions it: a serial run would have run the hook once. If it fails in all of them, the run fails as upstream's does. If nobody is left later on, as only a new worker may take what is earlier in the order, runs alone or runs again, a failure counts without its second run, and for all else the run says how many units have not run.
- Ctrl-C: no second run any more. What is waiting for one is reported as it failed.
- Load errors, errors in `after(:suite)`, serial runs, `--bisect` and the replay of a sequence: as before.

**Order of the report.** RSpec's report waits for a unit that runs again, so that it reads as a serial run does, but no longer than 10 s in all: then the run would look as if it hung. It goes on without the failures and shows them last, their groups once more. What is written at the end (failures, pending, JSON, JUnit) is in serial order either way. The alternative was to confirm a failure as soon as the report comes to it, with all other workers sent home. That shows every result in its place and in time, but is dear where units are long or a worker takes long to start. Wall time with 8 workers, median of 6 runs, tests that sleep (2026-12-22, very busy machine, load 35 to 50, so only the differences mean something):

| Suite | The first result counts | Confirmed at the end | Confirmed at once |
|---|---|---|---|
| 80 groups of 0.2 s, one fails | 7.6 s | 8.1 s | 7.9 s |
| 120 groups, every tenth of 2 s, the others of 0.2 s; one fails | 8.9 s | 9.2 s | 10.3 s |
| 200 groups of 0.2 s, 1 s to start a worker; one fails | 9.4 s | 11.2 s | 13.5 s |
| 300 groups of 0.1 s, all fail | 10.2 s | 13.2 s | 12.7 s |

**What running twice leaves behind.** Files, VCR cassettes that the first run recorded, and rows in databases that the user named (ours are cloned anew) are there in the second run, as they are when somebody repeats a failed run by hand. Coverage adds up both runs, so that hits of a unit that ran twice are higher; to leave out the first would take a look at all counters before and after every unit. Reporters that live beside the tests in a forked worker (Buildkite's collector) see and upload both runs. That service takes a test for flaky if it passes and fails on one commit, also within one build, so without the first it would not know. On threads they stay in the parent and hear only what counts. Text that a forked Minitest worker, or a thread that a test started, prints appears twice.

## Threads
JRuby and TruffleRuby have no fork, so all workers share one process. What that takes, beyond a slot of their own for mocks, stubs, cassettes and output:

- **What visibly changes the process runs alone, after the threads.** RSpec's driver searches the spec file's text (`Driver::PROCESS_WIDE`): stubs of constants, `ENV[…] =`, `Money.default_currency =`, `$stdout =`, `$stdout.reopen`, `Dir.chdir`, `Timecop`. That is a guess, there to save second runs. What a helper in another file does it cannot see, and what it misses fails and runs again, alone. A Minitest class shares the process only if it says `parallelize_me!`.
- **A stub is for its own worker.** A replaced method asks who is calling: tests on other workers get the original, whether it was replaced on a class, on one object or with `any_instance`. The worker's own threads and fibers get the stub, as do threads of no worker, such as a server that `before(:suite)` has started. What a test gives to the threads of concurrent-ruby (Active Job's async adapter, `load_async`, futures) is done in the name of its worker. A thread pool of any other library belongs to the worker whose test started it, so another worker's stubs do not reach it: that test fails, and passes alone. Constants have no such door: a stubbed one shows everywhere.
- **One worker at a time replaces methods of an object.** Two would restore each other's stub, which then stays for good, and no second run would help. So the second waits until the example that has replaced something there is over. Classes, `any_instance`, constants, `ENV` and `nil` count as one object. If two examples wait for each other, one of them fails and runs again, alone. What a thread that was ended in mid-test has replaced is put back before the next example starts.
- **Our own lazy constants are loaded before threads start** (`Autoloads`): 2 to 4 s of CPU time. The runtime log keeps how long that took, so the next run stays serial if threads would save less; without a log every run pays, and a small suite takes about twice (JRuby) or three times (TruffleRuby) the CPU time it needs serially. Not done if no unit may share the process, as in most Minitest suites. While one thread loads a file, TruffleRuby lets others see the half-defined class, and JRuby can lock two threads out for ever: autoloading locks the constant, then the file; requiring the file does it the other way round. CRuby has the second problem too.
- **The project's autoloads cannot be loaded up front**; some gems have hundreds, for other gems that are not installed. On JRuby, when no worker has said anything for a second, `Deadlocks` asks the JVM whether threads are in a deadlock and raises in one of them. Its unit fails and runs again, alone. A gem with four autoloads hung in one of five runs before that (2026-12-22).
- **A fiber belongs to its worker.** Threads that a test starts join the ThreadGroup of their creator, by which `WorkerGroup` knows them. JRuby runs each fiber on a (virtual) thread of its own, in no such group; there it goes by fiber storage, which is inherited. That is all that fibers ask of us, so also suites that use the async gem or external enumerators. Neither engine has Ractors.

## Runtime log
`tmp/fast_rspec/runtime.log`. A project without a `tmp/` does not get a directory from us: its log is in the user's cache directory (`$XDG_CACHE_HOME`, `~/.cache`, on macOS `~/Library/Caches`), named after the project's path. There is none for a project in the directory for temporary files, which never comes back, and none where nobody may write. Whoever writes there removes the logs of projects that are gone. One line per test class or top-level example group: seconds, number of tests, whether any failed and for how many runs it is kept apart, file, name. Groups that take more than 1/64 of the run also list their slow tests. Nothing in it depends on how a group was split.

- Times exclude waiting for a CPU (`/proc/thread-self/schedstat`): on a busy machine every suite would look worth more workers. Single tests are timed by the clock and then scaled to what their unit really took.
- **What the first test of a process pays for all others is not its own time.** It loads classes, opens connections and fills caches: 0.2 to 0.8 s in a Rails app. Each worker's first unit says how much longer its first test took than its others; the lower median over all workers is taken off each of them, and kept in the log for runs in one process, where a slow first test cannot be told from a slow start. Before that, one spec file of 0.5 s looked like 2.4 s, was divided among 8 workers forever, and took 7.2 s with the app's boot instead of 6.5, and 9.1 s of CPU instead of 6.0 (measured 2026-12-22, demo app, busy machine).
- An entry is replaced only if it is off by more than a quarter. So the file, and with it the order of the units, is the same from run to run.
- A run of some tests (`-e`, `file:12`, `-n NAME`) records only that something failed.
- Groups that their file no longer has, and files that are gone, are dropped.
- Written to a temporary file and renamed, on top of what other runs have written meanwhile. Runs that end at the same time do so one after another, by a lock on the directory. Where there is none (NFS does not lock directories), two that write in the same milliseconds may lose the times and marks of one of them, which the next run has again; the file is whole all the same. Lines that make no sense are skipped.

## A group that the log does not know
is expected to take as long as others in its directory do, by test, or else in the nearest directory above of which anything is known: a system test says nothing about a model. So the everyday case, a new spec file run alone, needs no workers if its neighbours would need none (Rails demo, 15 new examples: 5.5 s of CPU instead of 9.6, measured 2026-12-22). Only where nothing at all is known does a run start workers to find out. What is a guess stays one for the workers' pace and for the watchman, who go by measured times only. The directories are added up when a run has a new group, once, not in others.

## Timings in the repository
`.fast_rspec_timings` in the project's directory, made by `fast_rspec timings` from the log of a full run or from those of all parts: the runtime log's format without what concerns one machine only (marks, the start of workers), and with slow tests only below groups that take more than a twentieth of the suite, those that take half as long again as their group's average or more. The pieces of a group that ran on several machines are added up. A run goes by its own log and asks this file about what that does not know. So a fresh CI container schedules as well as a machine that has run the suite before.

- **It changes only if a plan would.** Times are rounded to two digits. A line is replaced if its group takes a quarter more or less, by test, than it says, so new tests of the same kind change nothing. Slow tests change if one is off by a quarter and by 5% of its group's time: less would hardly move the place where the group is cut.
- **Only proportions count.** New times are divided by the pace, the median over all groups of how much longer they take than the file says. So it does not matter on whose machine it is made, and a few groups that have become slow do not shift the others.
- Files that were not measured keep their lines as long as they exist.

## Partitions
`fast_rspec --partition 2/5` runs the second of five parts, for CI machines that share a suite; `FAST_RSPEC_PARTITION=2/5` does the same for `rspec`, `rails test` and `rake test`. How to set that up: [docs/ci.md](../ci.md). Each test is in exactly one part, which runs in serial order. Longest first, each class or top-level group goes to the part that has the least: by the timings in the repository, or else by the number of tests. Seed and core count do not matter; groups and tests are sorted before anything is added up, since the sum of the same floats can depend on their order.

- **Every machine has to go by the same data.** The timings are in the commit, so they are the same everywhere. What a machine has measured itself, or has in its `tmp/` or its cache directory, is left out of the plan, with or without that file: if the logs of two machines differ, some tests run twice and others not at all. It only helps the machine to divide its own part among its workers.
- **A part leaves what it has measured** in `tmp/fast_rspec/partition-2-of-5.log`, for `fast_rspec timings`, also with a single worker and in Rails suites that do not call `parallelize`. Nothing of an earlier plan is left in there; the two suites of a project share the file.
- **A group longer than a machine's share is cut** into pieces of half a share at most, if it can be: by the rules for workers (`Planner#divisible?`, `Pieces`). All others stay whole, or what is set up around a class would be set up again for nothing. The cut goes by sorted test names in Minitest, by the order of definition in RSpec, never by the seed's order as slices for workers do. Nor by the number of cores: `parallelize_me!` and Rails' `parallelize` have no effect on a single core, but what they say about the tests counts there as well, whatever number of workers they give: `Etc.nprocessors` may be 1 on one machine only. One way to go wrong remains: names that differ from process to process, so a class with an object's address in one stays whole.
- A divided class or group has no other tests in that run than its own (an option for Minitest's `filter_runnable_methods`, RSpec's `filtered_examples`), as if a filter had left them out. A run that a test starts in the same process is not divided. So everything after the plan works as ever: serial runs, workers, which may cut the piece again, Rails, second runs. The command that repeats a failure in Minitest names the part, as slices are positions among the tests that this machine has.
- **`auto`** takes the part from the variables of CI systems that number parallel jobs (`ParallelJob`). Only if asked: a project may divide its suite by them in some other way. Without a number it is an error, never a run of everything on each machine.
- At the start a run says its share of tests and time, and a checksum of the plan, which has to be the same everywhere. At the end it speaks up only if its groups took half as long again as planned, and 30 s more, with the machine's own pace taken into account.
- A part may be empty (more parts than groups). That is a success, exit code 0, whatever `fail_if_no_examples` says. If the whole selection is empty, as a filter matches nothing, every part ends as a run without parts does: with 1 under `fail_if_no_examples`, and in Minitest where a name was asked for. Each can tell by itself, as it knows all files of the selection.

Slowest part over the ideal share, simulated on the runtime logs of eleven real suites (300 to 14,700 tests, most of them Rails apps), mean (2026-12-22). What can be cut was judged by the test helpers and by the text of the files:

| Machines | By number of tests | Timings off by up to 25%, a fifth of the files unknown | Timings, all groups whole | **Timings** | Least possible |
|---|---|---|---|---|---|
| 2 | 1.29 | 1.14 | 1.02 | 1.01 | 1.00 |
| 4 | 1.72 | 1.39 | 1.32 | 1.10 | 1.06 |
| 8 | 2.99 | 1.98 | 2.25 | 1.39 | 1.29 |

- Three pieces more per suite do that at 8 machines. The limit is then a single test that takes longer than a machine's share. Smaller pieces, or cutting from half a share on, came to the same within 0.02.
- Without the slow tests in the file it would be 1.61: cut by the average, a piece can turn out as the longest part. They take ten lines in a file, on average. With all that the log knows it is 1.35 and 22 lines.
- **Weights by kind of directory** (a browser test as 20 others, a request or controller test as 2) are not worth having without timings: 1.25, 1.74 and 2.73. Other weights did no better, nor did dealing out each kind or directory evenly. Groups of one kind differ more from each other than the kinds do, and in some suites the browser tests are the quick ones.

## Must-haves
- One-line repro on failure: a command with `FAST_RSPEC_SEQUENCE`, the units that the failing worker had run, in their order. For a confirmed failure that is the unit alone.
- Ctrl-C: the first ends the run as upstream would (RSpec finishes the running examples, Minitest does not) and reports everything that has run; the second kills. Workers begin nothing any more that they were given in advance.
- `fast_rspec` with two suites passes a SIGINT on to the one that runs only if that has not had it, or it would count as the second. Ctrl-C and `timeout` reach every process of the group, `kill -INT PID` one. No process is told which it was, so a `cat` stands by, which only the former end. A busy machine may take a while to do so: a SIGINT for the command alone is passed on after a second.
- A SIGINT that a test sends to its own process does what upstream has it do: Minitest's test may rescue the `Interrupt`, and fails if it does not; RSpec ends the run after the example. A worker can tell the two apart as the parent writes `INTERRUPT` on the wire before it passes one on. From a terminal every process gets the signal at once, so the worker waits half a second for that word. Threads cannot tell.
- An exit handler that a test has registered and that raises or calls `exit` with an error, after its worker's last unit: the run fails if upstream's would. RSpec's status is that of the last handler. Minitest's `autorun` has its own handler run last, which sets the status by the tests alone, so there the error is only printed. A worker killed at that point fails the run in both.
- SIGTERM, or an exception in the parent (a formatter's, say): workers get `LEAVE` on their wire and a SIGINT. They cut off what is running, as a signal does, and run `after(:suite)`, their exit hooks and exit handlers: a server that `before(:suite)` has started must not outlive the run. Who is not gone after 3 s is killed, as CI systems kill 5 to 10 s after their SIGTERM. Threads are ended the same way, on CRuby, and so is a unit that runs alone on the calling thread: JRuby and TruffleRuby themselves end a process on SIGTERM, with status 143, and run no `ensure` and no `at_exit`, with us or without. Workers do not trap SIGTERM: tests send it to themselves.
- For a worker that was killed, by us or anybody else, or that ended with an error, the parent runs the hook `worker_lost`, which removes what the worker can no longer remove. So it does if the worker has not got through its exit handlers, where most of that is done: a handler of a test may call `exit!`. The last handler of all says that it has run.
- Death of a worker → its unit runs once more in a new one, when nobody else needs memory any more (with `FAST_RSPEC_CONFIRM=0` at once), then is reported as an error with the cause if it can be told (SIGKILL: probably memory). Units it had not begun go back to the queue.
- A unit that runs for more than a minute, and twice as long as last time, is named on stderr, with its process id and, on threads, the test. Both notices say that this is no failure, as people and AI agents take a backtrace in a log for one. After 4 minutes comes the backtrace, once: it tells a deadlock from a slow machine before a CI job of 10 minutes is over. Neither waits for the report. `Watchman` looks after threads, the calling one included. A forked worker is asked by SIGURG, which processes ignore by default; it is left alone if the suite has a handler for it by the time it boots. A handler that a test sets later is called instead, once, if that test runs for more than 4 minutes. The parent cannot see whose handler it is, and the worker cannot look while a test runs. A second channel would take a thread in every worker to listen to it, and with a thread that waits for input Ruby no longer notices a deadlock: a test that waits for ever, and fails with `No live threads left` on upstream, would hang. Outside of units (while workers boot, or after the last test) nothing is said yet.
- A worker's title says what it runs, for `htop` and `ps`: `fast_rspec worker 3 - UserTest`, as Rails' workers have it.
- When the machine is out of memory, the kernel (or earlyoom, systemd-oomd) should take a worker, whose unit just runs again, and not the parent with all results or somebody's editor. So a worker raises its `oom_score_adj` by 300, as Chrome does for its tabs; what it starts inherits that.
- `Minitest.after_run` blocks that a test registers, to stop a server it has started for one, run at the end of the worker they were registered in, before its database is given back. Those from before the fork are the parent's. The same goes for RSpec's `after(:suite)`.
- No room for more workers (`ulimit -n`, process limit, memory) → go on with those there are.
- A test may fork, close all files, change directory or trap signals without harm to the others' results.
