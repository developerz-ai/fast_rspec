# Running only the tests that matter now

Two flags of the `fast_rspec` command, for RSpec and Minitest alike. `rspec`, `minitest` and `rails test` do not have them, as their command lines are upstream's.

```bash
bundle exec fast_rspec --failed           # what failed the last time it ran
bundle exec fast_rspec --changed          # what a change since the last such run can affect
bundle exec fast_rspec --changed spec/models -n 4 --tag ~slow
```

Both go together with paths, `-n` and the framework's own flags, but not with each other or with `--partition`: those are errors, with exit code 64.

## `--failed`

Runs the test classes and top-level groups that failed when they last ran, each as a whole, until they pass. If nothing did, it says so, starts no suite and exits with 0. Without a record of an earlier run it exits with 1.

It goes by the [log](usage.md) that runs write to `tmp/fast_rspec/runtime.log`, or to your user's cache directory if the project has no `tmp/`. A run that was told to have a single worker writes none, so what fails with `-n 1` is not known here afterwards; nor does a Rails suite with `parallelize(with: :threads)`.

A failed group has to be found again by its name. Where that is not certain, more runs rather than less: everything in the same file if you have edited it since, and all classes of one name if there are several.

## `--changed`

The first run is a full one, and learns which of the project's files each test file needs. Later ones compare the files with what they were then, by content: it works without git and with work you have not committed. They say what they do in one line:

```
fast_rspec: --changed: 2 of 63 test files: app/models/post.rb changed
fast_rspec: --changed: all 63 test files: config/routes.rb changed
fast_rspec: --changed: none of 63 test files, as nothing has changed that they need
```

What fails runs again until it passes.

A Minitest class can be spread over several files, and have its tests from yet another. So both flags load all of Minitest's test files, or those that you name, and choose among the classes. One that is not known by its name and its tests runs, which is said in a second line:

```
fast_rspec: --changed: and 2 more test classes, which are affected as well, or not known by name and tests
```

| You change | What runs |
|---|---|
| the body of a method or a lambda | the test files that ran code of this file, or read it |
| a view, or a class that only some tests load | those tests |
| the tests in a test file | that file |
| a new test file, or one that has never passed | that file. In a project with RSpec and Minitest, also everything of the other one |
| anything else in a Ruby file that is loaded before the tests: `validates`, a constant, a new method, a helper; in most apps that is every class a `describe` names | everything |
| what a test file does for others: a constant, a class, shared examples, another `require` | everything |
| `config/`, `db/`, `Gemfile.lock`, `.rspec`, YAML, fixtures, cassettes, assets, and any other file nobody can tell the use of | everything |
| any other new file, or one that is gone | everything |

Comments do not count in a Ruby file that is loaded before the tests, unless a test ran code of it.

`tmp/`, `log/`, `coverage/`, `storage/`, `node_modules/`, `vendor/bundle/`, databases in `db/` and the directories of git and editors are left out. A file that the tests themselves write elsewhere, and that git ignores, is recognized after the first run. Is it one that git does not ignore, every run is a full one, and names the file.

### What it costs

Each test class or top-level group runs in a process of its own, forked after the suite is loaded. Otherwise one test would find in memory what another has computed, and nobody could tell that it depends on that code, too. So a full run takes longer: two and a half to three times as long in a suite of 300 files with 20 short tests each, and a tenth longer in a small Rails app with slower tests ([measured](benchmarks.md#what---changed-costs)). Later runs make up for it: about a second if nothing has changed. `before(:suite)` hooks run once for each group. Runs without the flag cost nothing extra, and write nothing.

SimpleCov, and Ruby's `Coverage`, may be on at the same time.

### What it cannot see

- What is not in a file: environment variables, the time, a server, the state of a database.
- A path that a test took by chance: with random data it may run other code the next time.
- Files outside of the project that tests only read, and source files that they read by other means than `File`, `IO`, `Pathname` or Prism. (Ruby files that they load from anywhere are seen, and so are gems with `path:` in the Gemfile.)
- Which code another program runs that a test starts. Such a test, and one with a real browser, runs after every change.

So it is for the time while you write code. Before you merge, and in CI, run everything.

It needs CRuby 3.3 or later and worker processes, and is an error on JRuby, TruffleRuby and with `FAST_RSPEC_POOL=thread`. A Rails suite with `parallelize(workers: 1)` or `with: :threads` runs in a single process, where there is nothing to learn: `--changed` says so and runs everything each time. Without the call, and with it below Rails' threshold of 50 tests, it works as everywhere. What it learns is in `tmp/fast_rspec/changed-rspec` and `changed-minitest`, next to the log. Delete them to start anew.
