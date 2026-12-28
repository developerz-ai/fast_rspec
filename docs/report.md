# What earlier runs have taught

`fast_rspec report` starts no test and loads nothing of your project. It reads what runs have left in `tmp/fast_rspec/`, or in your user's cache directory if the project has no `tmp/`, and says what is worth doing about it.

```bash
bundle exec fast_rspec report            # for people
bundle exec fast_rspec report -n 16      # as if the next run had 16 workers
bundle exec fast_rspec report --json     # for tools
bundle exec fast_rspec report --github   # for a step of GitHub Actions: see ci.md
```

```
RSpec: 412 tests in 82 groups, 112 s of work. Once the app has loaded, the next run takes about 46 s on 8 workers.

Failed the last time:
  spec/models/user_spec.rb:12  User is valid without a name
    expected true got false
    bundle exec fast_rspec './spec/models/user_spec.rb[1:3]'

Failed, and passed when run again, alone:
  spec/jobs/export_spec.rb, 3 times: Export writes a file: Errno::ENOENT: No such file or directory @ rb_sysopen - tmp/export.csv. Give it a directory of its own, as from Dir.mktmpdir. Runs alone for 17 more runs.

What holds up the next run:
  spec/x_spec.rb takes 40 s of these 46 s on any number of workers. 30 tests in it stay together, for a before(:context), an after(:context) or a fixed order. Split it, and the run takes about 16 s.

Slower than others:
  11 s of 12 s  spec/system/checkout_spec.rb[1:4]
  4.8 s of 6.1 s  spec/models/order_spec.rb, 120 tests
```

A part with nothing to say is left out, and a project with RSpec and Minitest gets one report for each. The exit code is 0 whatever there is to say, and 1 if nothing is known of an earlier run.

## What it goes by

- **What failed** is from the last run of each framework, also one with a single worker. Below it are groups that failed in a run before that one and have not run since. `fast_rspec --failed` runs the groups of both, but does not know of a run with a single worker.
- **What passed only when it ran again, alone** either clashes with tests that run at the same time or fails by chance. If it has failed with nothing beside it, too, the report says so, and it is chance, the clock, or what ran before it. These are the groups that the next runs keep [apart from the others](usage.md#tests-that-get-in-each-others-way).
- **How long the next run takes** is worked out with the code that hands out the tests in a run, and the times of the last ones. It starts when the app has loaded, as no log knows how long that takes, and counts on a machine that does nothing else and on every test passing. Most runs that we have compared took up to a tenth longer than that, on a busy machine. The number of workers is that of the last run, unless `-n` or `FAST_RSPEC_WORKERS` names one. More workers than the machine has CPUs only help tests that wait for something.
- **What holds up the next run** is there if a run without it would be shorter by a second and by a tenth. A test class or top-level group that takes more than a worker's share is divided if it can be. Whether it can, only a run finds out that knows how long it takes: so after the very first one the report gives two times.
- **Slower than others** are tests that take longer than those around them, and groups whose tests take longer than most in the suite. The first number is what this comes to, and they are in its order; the second is all that they take.

## `--json`

An object with `version`, which is 1; `first_run`, whether the last run had no log of an earlier one to go by, as in a CI job that [keeps none](ci.md#keep-what-a-run-has-learned); and `suites`, one for each framework. New keys may come. If one changes its meaning or goes, `version` goes up. Times are in seconds, files are relative to the project, and `run` is a command line for a shell.

| Key of a suite | |
|---|---|
| `framework` | `rspec` or `minitest` |
| `groups`, `tests`, `seconds` | the test classes or top-level groups that are known, their tests, and how long all of them take one after another |
| `failures` | how many tests failed in the last run |
| `failed` | the first 100 of these, and groups that are marked from runs before: `name`, `file`, `run`, and for a test also `line` and `message`. An error outside of all tests has only a `message` |
| `clashes` | what passed only when it ran again: `name`, `file`, `run`; `beside` and `apart`, how often it failed with others beside it and without; `failure`, how it failed the last time; `cause`; `runs_apart`, for how many more runs it is kept apart. Of a clash that a version before 1.2 has noted, `beside`, `apart`, `failure` and `cause` are `null` |
| `next_run` | `workers`; `seconds`; `start`, how long a worker is busy before its first test is done; `limits`; and `at_worst`, `null` or the `seconds` if the group with this `name` and `file` cannot be divided |
| `slowest` | up to five tests or groups: `name`, `file`, `tests`, `seconds`, `run`, and `saves`, what it takes longer than others |

| `cause` | The failure looks like |
|---|---|
| `port` | a port that somebody else has |
| `file` | a file or directory that somebody else has made or removed |
| `time` | a time limit |
| `chance` | none of these, and it happened with nothing beside it, too |
| `shared` | none of these |

| `kind` of a limit | `seconds` | Other keys |
|---|---|---|
| `group` | of tests in a class or group that stay together | `name`, `file`, `tests` |
| `test` | of a single test | `name`, `file`, `tests` |
| `apart` | of all groups that run alone | `groups`, how many |
| `start` | before the first test of each worker is done | |
| `work` | of all tests: every worker is busy to the end | `workers`, twice as many as now |

`saves` is how much shorter the run would be: with the group divided, without the test, with nothing kept apart, with workers that are ready at once, or with that many workers. The largest comes first. `work` is there only if none of the others is.
